use base64::Engine;
use mifibar_core::PreferencesStore;
use serde_json::{Map, Value};
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

const RAW_BYTES_SENTINEL_KEY: &str = "__mifibar_raw_b64";
const DEFAULT_FLUSH_DEBOUNCE: Duration = Duration::from_millis(300);
const MAX_COALESCE_WINDOW: Duration = Duration::from_millis(1_000);

struct StorageState {
    values: Map<String, Value>,
    dirty_gen: u64,
    flushed_gen: u64,
    shutting_down: bool,
}

struct StorageInner {
    file_path: PathBuf,
    debounce: Option<Duration>,
    state: Mutex<StorageState>,
    condvar: Condvar,
    io_lock: Mutex<()>,
}

impl StorageInner {
    fn serialize_values(map: &Map<String, Value>) -> Option<Vec<u8>> {
        let mut payload = serde_json::to_vec_pretty(map).ok()?;
        payload.push(b'\n');
        Some(payload)
    }

    fn write_payload_atomic(&self, payload: &[u8], generation: u64) -> bool {
        let Some(parent) = self.file_path.parent() else {
            return false;
        };
        if fs::create_dir_all(parent).is_err() {
            return false;
        }
        let tmp_path = parent.join(format!(
            "config.json.tmp.{}.{}",
            std::process::id(),
            generation
        ));
        let write_ok = (|| -> std::io::Result<()> {
            let mut file = File::create(&tmp_path)?;
            file.write_all(payload)?;
            file.sync_all()?;
            Ok(())
        })();
        if write_ok.is_err() {
            let _ = fs::remove_file(&tmp_path);
            return false;
        }

        if atomic_replace_file_with_retry(&tmp_path, &self.file_path).is_err() {
            let _ = fs::remove_file(&tmp_path);
            return false;
        }
        true
    }

    fn flush_now(&self) -> bool {
        let (target_gen, payload) = {
            let g = self.state.lock().unwrap();
            if g.dirty_gen <= g.flushed_gen {
                return true;
            }
            let Some(bytes) = Self::serialize_values(&g.values) else {
                return false;
            };
            (g.dirty_gen, bytes)
        };

        let _io_guard = self.io_lock.lock().unwrap();
        // Re-check after acquiring io_lock in case another thread already flushed up to or past `target_gen`.
        {
            let g = self.state.lock().unwrap();
            if g.flushed_gen >= target_gen {
                return true;
            }
        }
        if self.write_payload_atomic(&payload, target_gen) {
            let mut g = self.state.lock().unwrap();
            if target_gen > g.flushed_gen {
                g.flushed_gen = target_gen;
            }
            self.condvar.notify_all();
            true
        } else {
            false
        }
    }

    fn mark_dirty_and_schedule(&self, g: &mut StorageState) {
        g.dirty_gen = g.dirty_gen.wrapping_add(1);
        if self.debounce.is_some() {
            self.condvar.notify_one();
        }
    }
}

/// Atomic JSON preferences & traffic ledger store at `%APPDATA%\com.mifibar.app\config.json`.
/// Production mode (`open_default`) coalesces rapid bursts on a dedicated background writer thread
/// while serving all reads directly from memory and offering `flush_sync()` for sleep/exit barriers.
pub struct JsonFilePreferencesStore {
    inner: Arc<StorageInner>,
}

impl Drop for JsonFilePreferencesStore {
    fn drop(&mut self) {
        {
            let mut g = self.inner.state.lock().unwrap();
            g.shutting_down = true;
            self.inner.condvar.notify_all();
        }
        self.inner.flush_now();
    }
}

impl JsonFilePreferencesStore {
    pub fn open_default() -> Self {
        let dir = Self::default_config_dir();
        Self::open_at_debounced(dir.join("config.json"), DEFAULT_FLUSH_DEBOUNCE)
    }

    /// Opens a synchronous store (immediate atomic flush on dirty mutation, used by deterministic tests).
    #[cfg(test)]
    pub fn open_at(file_path: PathBuf) -> Self {
        Self::open_with_mode(file_path, None)
    }

    /// Opens a coalesced store that batches rapid writes on a dedicated writer thread.
    pub fn open_at_debounced(file_path: PathBuf, debounce: Duration) -> Self {
        Self::open_with_mode(file_path, Some(debounce))
    }

    fn open_with_mode(file_path: PathBuf, debounce: Option<Duration>) -> Self {
        let values = fs::read(&file_path)
            .ok()
            .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
            .and_then(|val| match val {
                Value::Object(map) => Some(map),
                _ => None,
            })
            .unwrap_or_default();

        let inner = Arc::new(StorageInner {
            file_path,
            debounce,
            state: Mutex::new(StorageState {
                values,
                dirty_gen: 0,
                flushed_gen: 0,
                shutting_down: false,
            }),
            condvar: Condvar::new(),
            io_lock: Mutex::new(()),
        });

        if let Some(delay) = debounce {
            let writer_inner = inner.clone();
            let _ = std::thread::Builder::new()
                .name("mifibar-cfg-io".to_string())
                .spawn(move || {
                    loop {
                        let first_dirty_at = {
                            let mut g = writer_inner.state.lock().unwrap();
                            while g.dirty_gen <= g.flushed_gen && !g.shutting_down {
                                g = writer_inner.condvar.wait(g).unwrap();
                            }
                            if g.shutting_down {
                                break;
                            }
                            Instant::now()
                        };

                        // Coalesce burst mutations up to `delay` quiet period or `MAX_COALESCE_WINDOW`.
                        loop {
                            let mut g = writer_inner.state.lock().unwrap();
                            if g.shutting_down {
                                break;
                            }
                            let observed_gen = g.dirty_gen;
                            let elapsed = first_dirty_at.elapsed();
                            if elapsed >= MAX_COALESCE_WINDOW {
                                break;
                            }
                            let wait_dur = delay.min(MAX_COALESCE_WINDOW - elapsed);
                            let (after, timeout_res) =
                                writer_inner.condvar.wait_timeout(g, wait_dur).unwrap();
                            g = after;
                            if g.shutting_down
                                || timeout_res.timed_out()
                                || g.dirty_gen == observed_gen
                            {
                                break;
                            }
                        }

                        if !writer_inner.flush_now() {
                            // Back off on persistent I/O errors (e.g. read-only disk) while waking early on new writes or shutdown.
                            let g = writer_inner.state.lock().unwrap();
                            if !g.shutting_down {
                                let _ = writer_inner
                                    .condvar
                                    .wait_timeout(g, Duration::from_secs(5));
                            }
                        }
                    }
                    let _ = writer_inner.flush_now();
                });
        }

        Self { inner }
    }

    /// Synchronously flushes any pending dirty state to disk (call before OS sleep or app exit).
    pub fn flush_sync(&self) {
        let _ = self.inner.flush_now();
    }

    pub fn default_config_dir() -> PathBuf {
        #[cfg(target_os = "windows")]
        {
            if let Some(appdata) = std::env::var_os("APPDATA") {
                return PathBuf::from(appdata).join("com.mifibar.app");
            }
        }
        if let Some(home) = std::env::var_os("HOME") {
            return PathBuf::from(home)
                .join(".config")
                .join("com.mifibar.app");
        }
        std::env::temp_dir().join("com.mifibar.app")
    }

    fn set_value_if_changed(&self, key: &str, new_val: Value) {
        let needs_sync_flush = {
            let mut g = self.inner.state.lock().unwrap();
            if g.values.get(key) == Some(&new_val) {
                return;
            }
            g.values.insert(key.to_string(), new_val);
            self.inner.mark_dirty_and_schedule(&mut g);
            self.inner.debounce.is_none()
        };
        if needs_sync_flush {
            self.inner.flush_now();
        }
    }
}

fn atomic_replace_file_with_retry(src: &Path, dst: &Path) -> std::io::Result<()> {
    const MAX_ATTEMPTS: usize = 3;
    let mut last_err = None;
    for attempt in 0..MAX_ATTEMPTS {
        match atomic_replace_file(src, dst) {
            Ok(()) => return Ok(()),
            Err(err) => {
                let retryable = is_transient_replace_error(&err);
                last_err = Some(err);
                if retryable && attempt + 1 < MAX_ATTEMPTS {
                    std::thread::sleep(Duration::from_millis(15 * (attempt as u64 + 1)));
                    continue;
                }
                break;
            }
        }
    }
    Err(last_err.unwrap_or_else(|| std::io::Error::other("atomic replace failed")))
}

#[cfg(target_os = "windows")]
fn is_transient_replace_error(err: &std::io::Error) -> bool {
    use windows_sys::Win32::Foundation::{ERROR_ACCESS_DENIED, ERROR_SHARING_VIOLATION};
    matches!(
        err.raw_os_error().map(|c| c as u32),
        Some(ERROR_ACCESS_DENIED | ERROR_SHARING_VIOLATION)
    )
}

#[cfg(not(target_os = "windows"))]
fn is_transient_replace_error(err: &std::io::Error) -> bool {
    err.kind() == std::io::ErrorKind::PermissionDenied
}

#[cfg(target_os = "windows")]
fn atomic_replace_file(src: &Path, dst: &Path) -> std::io::Result<()> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::{
        MoveFileExW, MOVEFILE_REPLACE_EXISTING, MOVEFILE_WRITE_THROUGH,
    };

    let src_wide: Vec<u16> = src.as_os_str().encode_wide().chain(Some(0)).collect();
    let dst_wide: Vec<u16> = dst.as_os_str().encode_wide().chain(Some(0)).collect();
    let ok = unsafe {
        MoveFileExW(
            src_wide.as_ptr(),
            dst_wide.as_ptr(),
            MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH,
        )
    };
    if ok != 0 {
        Ok(())
    } else {
        Err(std::io::Error::last_os_error())
    }
}

#[cfg(not(target_os = "windows"))]
fn atomic_replace_file(src: &Path, dst: &Path) -> std::io::Result<()> {
    fs::rename(src, dst)
}

impl PreferencesStore for JsonFilePreferencesStore {
    fn has_key(&self, key: &str) -> bool {
        self.inner.state.lock().unwrap().values.contains_key(key)
    }

    fn get_bytes(&self, key: &str) -> Option<Vec<u8>> {
        let guard = self.inner.state.lock().unwrap();
        let val = guard.values.get(key)?;
        if let Value::Object(obj) = val {
            if obj.len() == 1 {
                if let Some(Value::String(b64)) = obj.get(RAW_BYTES_SENTINEL_KEY) {
                    return base64::engine::general_purpose::STANDARD.decode(b64).ok();
                }
            }
        }
        serde_json::to_vec(val).ok()
    }

    fn set_bytes(&self, key: &str, value: &[u8]) {
        let json_val = match serde_json::from_slice::<Value>(value) {
            Ok(parsed) => parsed,
            Err(_) => {
                let mut wrapper = Map::new();
                wrapper.insert(
                    RAW_BYTES_SENTINEL_KEY.to_string(),
                    Value::String(base64::engine::general_purpose::STANDARD.encode(value)),
                );
                Value::Object(wrapper)
            }
        };
        self.set_value_if_changed(key, json_val);
    }

    fn get_string(&self, key: &str) -> Option<String> {
        let guard = self.inner.state.lock().unwrap();
        guard.values.get(key)?.as_str().map(str::to_string)
    }

    fn set_string(&self, key: &str, value: &str) {
        self.set_value_if_changed(key, Value::String(value.to_string()));
    }

    fn get_bool(&self, key: &str) -> Option<bool> {
        let guard = self.inner.state.lock().unwrap();
        guard.values.get(key)?.as_bool()
    }

    fn set_bool(&self, key: &str, value: bool) {
        self.set_value_if_changed(key, Value::Bool(value));
    }

    fn get_f64(&self, key: &str) -> Option<f64> {
        let guard = self.inner.state.lock().unwrap();
        guard.values.get(key)?.as_f64()
    }

    fn set_f64(&self, key: &str, value: f64) {
        let Some(num) = serde_json::Number::from_f64(value) else {
            return;
        };
        self.set_value_if_changed(key, Value::Number(num));
    }

    fn get_string_array(&self, key: &str) -> Option<Vec<String>> {
        let guard = self.inner.state.lock().unwrap();
        let arr = guard.values.get(key)?.as_array()?;
        let mut out = Vec::with_capacity(arr.len());
        for item in arr {
            if let Some(s) = item.as_str() {
                out.push(s.to_string());
            }
        }
        Some(out)
    }

    fn set_string_array(&self, key: &str, value: &[String]) {
        let arr = value
            .iter()
            .map(|s| Value::String(s.clone()))
            .collect::<Vec<_>>();
        self.set_value_if_changed(key, Value::Array(arr));
    }

    fn remove(&self, key: &str) {
        let needs_sync_flush = {
            let mut g = self.inner.state.lock().unwrap();
            if g.values.remove(key).is_none() {
                return;
            }
            self.inner.mark_dirty_and_schedule(&mut g);
            self.inner.debounce.is_none()
        };
        if needs_sync_flush {
            self.inner.flush_now();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use mifibar_core::{CivilTimeZone, SimCardOption, SimSlotScheme, TrafficLedgerStore};
    use std::sync::Arc;
    use std::time::UNIX_EPOCH;

    #[test]
    fn atomic_json_preferences_and_ledger_roundtrip() {
        let dir = std::env::temp_dir().join(format!("mifibar-storage-test-{}", std::process::id()));
        let path = dir.join("config.json");
        let store = Arc::new(JsonFilePreferencesStore::open_at(path.clone()));

        store.set_string("com.mifibar.pref.appearance", "dark");
        store.set_bool("com.mifibar.pref.autoHide", true);
        store.set_f64("com.mifibar.pref.ts", 12345.5);
        store.set_string_array(
            "com.mifibar.pref.cards",
            &["11".to_string(), "12".to_string()],
        );

        let tz = CivilTimeZone::utc_plus_hours(8);
        let now = tz.make_time(2026, 12, 6, 14, 0, 0).unwrap_or(UNIX_EPOCH);
        let ledger =
            TrafficLedgerStore::new(store.clone(), TrafficLedgerStore::DEFAULT_STORAGE_KEY, tz);
        ledger.save_quota(
            SimCardOption::Sim1,
            SimSlotScheme::F50ProDualPhysicalAndEsim,
            100.0,
            1,
            now,
        );
        ledger.calibrate_usage(
            SimCardOption::Sim1,
            SimSlotScheme::F50ProDualPhysicalAndEsim,
            12.5,
            None,
            false,
            now,
        );

        // Reload from disk and verify atomic persistence + JSON schema fidelity.
        let reloaded = Arc::new(JsonFilePreferencesStore::open_at(path.clone()));
        assert_eq!(
            reloaded.get_string("com.mifibar.pref.appearance").as_deref(),
            Some("dark")
        );
        assert_eq!(reloaded.get_bool("com.mifibar.pref.autoHide"), Some(true));
        assert_eq!(reloaded.get_f64("com.mifibar.pref.ts"), Some(12345.5));
        assert_eq!(
            reloaded.get_string_array("com.mifibar.pref.cards"),
            Some(vec!["11".to_string(), "12".to_string()])
        );

        let reloaded_ledger = TrafficLedgerStore::new(
            reloaded,
            TrafficLedgerStore::DEFAULT_STORAGE_KEY,
            tz,
        );
        let summary = reloaded_ledger.summary(
            Some(SimCardOption::Sim1),
            SimSlotScheme::F50ProDualPhysicalAndEsim,
            None,
            now,
        );
        assert!((summary.quota_gb - 100.0).abs() < 0.001);
        assert!((summary.used_gb - 12.5).abs() < 0.001);

        let raw_disk = fs::read_to_string(&path).unwrap();
        assert!(raw_disk.contains("\"quotaGB\": 100.0"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn dirty_check_skips_unchanged_and_debounced_flush_sync_persists() {
        let dir = std::env::temp_dir().join(format!(
            "mifibar-storage-debounce-test-{}",
            std::process::id()
        ));
        let path = dir.join("config.json");
        let store =
            JsonFilePreferencesStore::open_at_debounced(path.clone(), Duration::from_millis(50));

        store.set_string("k", "v1");
        let gen_after_first = store.inner.state.lock().unwrap().dirty_gen;
        store.set_string("k", "v1");
        assert_eq!(
            store.inner.state.lock().unwrap().dirty_gen,
            gen_after_first,
            "unchanged value must not mark dirty"
        );
        assert_eq!(store.get_string("k").as_deref(), Some("v1"));

        store.flush_sync();
        let reloaded = JsonFilePreferencesStore::open_at(path.clone());
        assert_eq!(reloaded.get_string("k").as_deref(), Some("v1"));

        let _ = fs::remove_dir_all(&dir);
    }
}
