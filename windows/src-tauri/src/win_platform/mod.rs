pub mod credentials;
pub mod network;
pub mod power_autostart;
pub mod tray_flyout;
pub mod webview_tune;

use mifibar_core::PlatformHooks;
#[cfg(not(target_os = "windows"))]
use std::sync::{Arc, Mutex};

/// Native Win32 clipboard & safe external URL launcher (`http://`, `https://`, `ms-settings:`).
#[derive(Clone, Default)]
pub struct WinPlatformHooks {
    #[cfg(not(target_os = "windows"))]
    fallback_clipboard: Arc<Mutex<String>>,
}

impl WinPlatformHooks {
    pub fn new() -> Self {
        Self::default()
    }
}

impl PlatformHooks for WinPlatformHooks {
    fn copy_to_clipboard(&self, text: &str) {
        #[cfg(target_os = "windows")]
        {
            copy_text_to_windows_clipboard(text);
        }
        #[cfg(not(target_os = "windows"))]
        {
            *self.fallback_clipboard.lock().unwrap() = text.to_string();
        }
    }

    fn open_external_url(&self, url: &str) {
        let trimmed = url.trim();
        let has_ctrl = trimmed.chars().any(|c| matches!(c, '\r' | '\n' | '\0'));
        let allowed = !has_ctrl
            && (trimmed.starts_with("http://")
                || trimmed.starts_with("https://")
                || trimmed.starts_with("ms-settings:"));
        if allowed {
            #[cfg(target_os = "windows")]
            {
                open_url_with_shell_execute(trimmed);
            }
        }
    }
}

#[cfg(target_os = "windows")]
pub fn allow_any_foreground_window() {
    use windows_sys::Win32::UI::WindowsAndMessaging::{AllowSetForegroundWindow, ASFW_ANY};
    unsafe {
        let _ = AllowSetForegroundWindow(ASFW_ANY);
    }
}

#[cfg(not(target_os = "windows"))]
pub fn allow_any_foreground_window() {}

#[cfg(target_os = "windows")]
fn copy_text_to_windows_clipboard(text: &str) {
    use std::ptr;
    use windows_sys::Win32::Foundation::GlobalFree;
    use windows_sys::Win32::System::DataExchange::{
        CloseClipboard, EmptyClipboard, OpenClipboard, SetClipboardData,
    };
    use windows_sys::Win32::System::Memory::{
        GlobalAlloc, GlobalLock, GlobalUnlock, GMEM_MOVEABLE,
    };

    const CF_UNICODETEXT: u32 = 13;

    let wide: Vec<u16> = text.encode_utf16().chain(Some(0)).collect();
    let byte_len = wide.len() * std::mem::size_of::<u16>();

    unsafe {
        let mut opened = false;
        for attempt in 0..5 {
            if OpenClipboard(ptr::null_mut()) != 0 {
                opened = true;
                break;
            }
            if attempt < 4 {
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
        }
        if !opened {
            return;
        }
        let _ = EmptyClipboard();
        let hmem = GlobalAlloc(GMEM_MOVEABLE, byte_len);
        if !hmem.is_null() {
            let dst = GlobalLock(hmem) as *mut u16;
            if !dst.is_null() {
                ptr::copy_nonoverlapping(wide.as_ptr(), dst, wide.len());
                let _ = GlobalUnlock(hmem);
                if SetClipboardData(CF_UNICODETEXT, hmem).is_null() {
                    let _ = GlobalFree(hmem);
                }
            } else {
                let _ = GlobalFree(hmem);
            }
        }
        let _ = CloseClipboard();
    }
}

#[cfg(target_os = "windows")]
fn open_url_with_shell_execute(url: &str) {
    use std::ptr;
    use windows_sys::Win32::UI::Shell::ShellExecuteW;
    use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

    let verb: Vec<u16> = "open".encode_utf16().chain(Some(0)).collect();
    let target: Vec<u16> = url.encode_utf16().chain(Some(0)).collect();
    unsafe {
        let _ = ShellExecuteW(
            ptr::null_mut(),
            verb.as_ptr(),
            target.as_ptr(),
            ptr::null(),
            ptr::null(),
            SW_SHOWNORMAL,
        );
    }
}
