use base64::Engine;
use mifibar_core::PreferencesStore;
use serde_json::{Map, Value};
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

const RAW_BYTES_SENTINEL_KEY: &str = "__mifibar_raw_b64";

/// Atomic JSON preferences & traffic ledger store at `%APPDATA%\com.mifibar.app\config.json`.
pub struct JsonFilePreferencesStore {
    file_path: PathBuf,
    values: Mutex<Map<String, Value>>,
}

impl JsonFilePreferencesStore {
    pub fn open_default() -> Self {
        let dir = Self::default_config_dir();
        Self::open_at(dir.join("config.json"))
    }

    pub fn open_at(file_path: PathBuf) -> Self {
        let values = fs::read(&file_path)
            .ok()
            .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
            .and_then(|val| match val {
                Value::Object(map) => Some(map),
                _ => None,
            })
            .unwrap_or_default();
        Self {
            file_path,
            values: Mutex::new(values),
        }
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

    fn flush_locked(&self, map: &Map<String, Value>) {
        let Some(parent) = self.file_path.parent() else {
            return;
        };
        if fs::create_dir_all(parent).is_err() {
            return;
        }
        let Ok(mut payload) = serde_json::to_vec_pretty(&Value::Object(map.clone())) else {
            return;
        };
        payload.push(b'\n');

        let tmp_path = parent.join(format!(
            "config.json.tmp.{}",
            std::process::id()
        ));
        let write_ok = (|| -> std::io::Result<()> {
            let mut file = File::create(&tmp_path)?;
            file.write_all(&payload)?;
            file.sync_all()?;
            Ok(())
        })();
        if write_ok.is_err() {
            let _ = fs::remove_file(&tmp_path);
            return;
        }

        if atomic_replace_file(&tmp_path, &self.file_path).is_err() {
            let _ = fs::remove_file(&tmp_path);
        }
    }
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
        self.values.lock().unwrap().contains_key(key)
    }

    fn get_bytes(&self, key: &str) -> Option<Vec<u8>> {
        let guard = self.values.lock().unwrap();
        let val = guard.get(key)?;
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
        let mut guard = self.values.lock().unwrap();
        guard.insert(key.to_string(), json_val);
        self.flush_locked(&guard);
    }

    fn get_string(&self, key: &str) -> Option<String> {
        let guard = self.values.lock().unwrap();
        guard.get(key)?.as_str().map(str::to_string)
    }

    fn set_string(&self, key: &str, value: &str) {
        let mut guard = self.values.lock().unwrap();
        guard.insert(key.to_string(), Value::String(value.to_string()));
        self.flush_locked(&guard);
    }

    fn get_bool(&self, key: &str) -> Option<bool> {
        let guard = self.values.lock().unwrap();
        guard.get(key)?.as_bool()
    }

    fn set_bool(&self, key: &str, value: bool) {
        let mut guard = self.values.lock().unwrap();
        guard.insert(key.to_string(), Value::Bool(value));
        self.flush_locked(&guard);
    }

    fn get_f64(&self, key: &str) -> Option<f64> {
        let guard = self.values.lock().unwrap();
        guard.get(key)?.as_f64()
    }

    fn set_f64(&self, key: &str, value: f64) {
        let Some(num) = serde_json::Number::from_f64(value) else {
            return;
        };
        let mut guard = self.values.lock().unwrap();
        guard.insert(key.to_string(), Value::Number(num));
        self.flush_locked(&guard);
    }

    fn get_string_array(&self, key: &str) -> Option<Vec<String>> {
        let guard = self.values.lock().unwrap();
        let arr = guard.get(key)?.as_array()?;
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
        let mut guard = self.values.lock().unwrap();
        guard.insert(key.to_string(), Value::Array(arr));
        self.flush_locked(&guard);
    }

    fn remove(&self, key: &str) {
        let mut guard = self.values.lock().unwrap();
        if guard.remove(key).is_some() {
            self.flush_locked(&guard);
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
        let ledger = TrafficLedgerStore::new(store.clone(), TrafficLedgerStore::DEFAULT_STORAGE_KEY, tz);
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
}
