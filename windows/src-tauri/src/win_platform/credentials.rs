use mifibar_core::CredentialStoring;
#[cfg(not(target_os = "windows"))]
use mifibar_core::InMemoryCredentialStore;

/// Windows Credential Manager (`CredWriteW` / `CredReadW` / `CredDeleteW`) adapter.
/// Stores UTF-16LE router admin credentials under `com.mifibar.router:admin@<ip>` (`CRED_TYPE_GENERIC`).
/// Strips only newline characters (`\r`, `\n`), strictly preserving leading/trailing spaces.
#[derive(Clone, Default)]
pub struct WinCredentialStore {
    #[cfg(not(target_os = "windows"))]
    fallback: InMemoryCredentialStore,
}

impl WinCredentialStore {
    pub const TARGET_PREFIX: &'static str = "com.mifibar.router:admin@";

    pub fn new() -> Self {
        Self::default()
    }

    pub fn target_name(ip: &str) -> String {
        format!("{}{}", Self::TARGET_PREFIX, ip.trim())
    }

    fn strip_newlines(raw: &str) -> &str {
        raw.trim_matches(|c: char| {
            matches!(
                c,
                '\r' | '\n' | '\u{000B}' | '\u{000C}' | '\u{0085}' | '\u{2028}' | '\u{2029}'
            )
        })
    }
}

impl CredentialStoring for WinCredentialStore {
    fn has_password(&self, ip: &str) -> bool {
        self.read_password(ip).is_some()
    }

    fn read_password(&self, ip: &str) -> Option<String> {
        let _ = (Self::strip_newlines, Self::target_name(ip));
        #[cfg(target_os = "windows")]
        {
            win32_read_password(&Self::target_name(ip))
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.fallback.read_password(ip)
        }
    }

    fn save_password(&self, password: &str, ip: &str) -> Result<(), String> {
        let clean = Self::strip_newlines(password);
        if clean.is_empty() {
            return Err("密码不能为空".to_string());
        }
        #[cfg(target_os = "windows")]
        {
            win32_save_password(&Self::target_name(ip), ip.trim(), clean)
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.fallback.save_password(clean, ip)
        }
    }

    fn delete_password(&self, ip: &str) {
        #[cfg(target_os = "windows")]
        {
            win32_delete_password(&Self::target_name(ip));
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.fallback.delete_password(ip);
        }
    }
}

#[cfg(target_os = "windows")]
fn win32_read_password(target: &str) -> Option<String> {
    use std::ptr;
    use windows_sys::Win32::Security::Credentials::{
        CredFree, CredReadW, CREDENTIALW, CRED_TYPE_GENERIC,
    };

    let target_wide: Vec<u16> = target.encode_utf16().chain(Some(0)).collect();
    let mut pcred: *mut CREDENTIALW = ptr::null_mut();
    let ok = unsafe { CredReadW(target_wide.as_ptr(), CRED_TYPE_GENERIC, 0, &mut pcred) };
    if ok == 0 || pcred.is_null() {
        return None;
    }

    let result = unsafe {
        let cred = &*pcred;
        if cred.CredentialBlob.is_null() || cred.CredentialBlobSize == 0 {
            None
        } else if cred.CredentialBlobSize.is_multiple_of(2) {
            let u16_len = (cred.CredentialBlobSize as usize) / 2;
            let mut units = Vec::with_capacity(u16_len);
            let src = cred.CredentialBlob as *const u16;
            for idx in 0..u16_len {
                units.push(ptr::read_unaligned(src.add(idx)));
            }
            String::from_utf16(&units).ok().filter(|s| !s.is_empty())
        } else {
            let slice =
                std::slice::from_raw_parts(cred.CredentialBlob, cred.CredentialBlobSize as usize);
            std::str::from_utf8(slice)
                .ok()
                .map(str::to_string)
                .filter(|s| !s.is_empty())
        }
    };

    unsafe {
        CredFree(pcred as *const _);
    }
    result
}

#[cfg(target_os = "windows")]
fn win32_save_password(target: &str, ip: &str, secret: &str) -> Result<(), String> {
    use windows_sys::Win32::Security::Credentials::{
        CredWriteW, CREDENTIALW, CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC,
    };

    let mut target_wide: Vec<u16> = target.encode_utf16().chain(Some(0)).collect();
    let mut account_wide: Vec<u16> = format!("admin@{ip}")
        .encode_utf16()
        .chain(Some(0))
        .collect();
    let blob_u16: Vec<u16> = secret.encode_utf16().collect();
    let mut blob_bytes: Vec<u8> = Vec::with_capacity(blob_u16.len() * 2);
    for unit in blob_u16 {
        blob_bytes.extend_from_slice(&unit.to_le_bytes());
    }

    let cred = CREDENTIALW {
        Type: CRED_TYPE_GENERIC,
        TargetName: target_wide.as_mut_ptr(),
        CredentialBlobSize: blob_bytes.len() as u32,
        CredentialBlob: blob_bytes.as_mut_ptr(),
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        UserName: account_wide.as_mut_ptr(),
        ..Default::default()
    };

    let ok = unsafe { CredWriteW(&cred, 0) };
    if ok != 0 {
        Ok(())
    } else {
        let code = std::io::Error::last_os_error().raw_os_error().unwrap_or(-1);
        Err(format!("写入系统凭据管理器失败 (Win32 {code})"))
    }
}

#[cfg(target_os = "windows")]
fn win32_delete_password(target: &str) {
    use windows_sys::Win32::Security::Credentials::{CredDeleteW, CRED_TYPE_GENERIC};

    let target_wide: Vec<u16> = target.encode_utf16().chain(Some(0)).collect();
    unsafe {
        let _ = CredDeleteW(target_wide.as_ptr(), CRED_TYPE_GENERIC, 0);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn credential_store_preserves_spaces_and_strips_newlines() {
        let store = WinCredentialStore::new();
        let test_ip = "10.255.255.254";
        store.delete_password(test_ip);
        assert!(!store.has_password(test_ip));

        let spaced = ["  alpha beta  ", "\r\n"].concat();
        store.save_password(&spaced, test_ip).unwrap();
        assert!(store.has_password(test_ip));
        assert_eq!(store.read_password(test_ip).as_deref(), Some("  alpha beta  "));

        store.delete_password(test_ip);
        assert!(!store.has_password(test_ip));
        assert_eq!(store.read_password(test_ip), None);
    }
}
