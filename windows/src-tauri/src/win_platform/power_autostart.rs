use mifibar_core::{
    GatewayRouteMonitor, LoginItemControlling, LoginItemError, LoginItemStatus, PlatformHooks,
};
#[cfg(not(target_os = "windows"))]
use mifibar_core::InMemoryLoginItemController;
use std::sync::Arc;

use super::WinPlatformHooks;

/// Windows Registry (`HKCU\...\Run` + `StartupApproved\Run`) login item controller.
#[derive(Clone, Default)]
pub struct WinLoginItemController {
    #[cfg(not(target_os = "windows"))]
    fallback: InMemoryLoginItemController,
}

impl WinLoginItemController {
    pub const RUN_SUBKEY: &'static str = r"Software\Microsoft\Windows\CurrentVersion\Run";
    pub const APPROVED_SUBKEY: &'static str =
        r"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    pub const VALUE_NAME: &'static str = "MiFiBar";

    pub fn new() -> Self {
        let _ = (Self::RUN_SUBKEY, Self::APPROVED_SUBKEY, Self::VALUE_NAME);
        Self::default()
    }
}

impl LoginItemControlling for WinLoginItemController {
    fn is_translocated_or_read_only_volume(&self) -> bool {
        #[cfg(target_os = "windows")]
        {
            if let Ok(exe) = std::env::current_exe() {
                let s = exe.to_string_lossy();
                // Block registering temporary or network-share UNC binaries as persistent startup items.
                return s.starts_with(r"\\") && !s.starts_with(r"\\?\");
            }
            false
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.fallback.is_translocated_or_read_only_volume()
        }
    }

    fn status(&self) -> LoginItemStatus {
        #[cfg(target_os = "windows")]
        {
            win32_query_startup_status()
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.fallback.status()
        }
    }

    fn register(&self) -> Result<(), LoginItemError> {
        #[cfg(target_os = "windows")]
        {
            win32_register_startup()
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.fallback.register()
        }
    }

    fn unregister(&self) -> Result<(), LoginItemError> {
        #[cfg(target_os = "windows")]
        {
            win32_unregister_startup()
        }
        #[cfg(not(target_os = "windows"))]
        {
            self.fallback.unregister()
        }
    }

    fn open_system_settings_login_items(&self) {
        WinPlatformHooks::new().open_external_url("ms-settings:startupapps");
    }
}

#[cfg(target_os = "windows")]
fn win32_query_startup_status() -> LoginItemStatus {
    use std::ptr;
    use windows_sys::Win32::Foundation::ERROR_SUCCESS;
    use windows_sys::Win32::System::Registry::{
        RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_BINARY, RRF_RT_REG_SZ,
    };

    let run_subkey: Vec<u16> = WinLoginItemController::RUN_SUBKEY
        .encode_utf16()
        .chain(Some(0))
        .collect();
    let val_name: Vec<u16> = WinLoginItemController::VALUE_NAME
        .encode_utf16()
        .chain(Some(0))
        .collect();

    let mut data_bytes: u32 = 0;
    let rc = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            run_subkey.as_ptr(),
            val_name.as_ptr(),
            RRF_RT_REG_SZ,
            ptr::null_mut(),
            ptr::null_mut(),
            &mut data_bytes,
        )
    };
    if rc != ERROR_SUCCESS || data_bytes == 0 {
        return LoginItemStatus::NotRegistered;
    }

    // Check StartupApproved\Run: odd first byte (e.g. 0x03) means user disabled it in Windows Settings.
    let approved_subkey: Vec<u16> = WinLoginItemController::APPROVED_SUBKEY
        .encode_utf16()
        .chain(Some(0))
        .collect();
    let mut approved_buf = [0u8; 24];
    let mut approved_len = approved_buf.len() as u32;
    let rc_app = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            approved_subkey.as_ptr(),
            val_name.as_ptr(),
            RRF_RT_REG_BINARY,
            ptr::null_mut(),
            approved_buf.as_mut_ptr() as *mut _,
            &mut approved_len,
        )
    };
    if rc_app == ERROR_SUCCESS && approved_len >= 1 && (approved_buf[0] & 1) == 1 {
        return LoginItemStatus::RequiresApproval;
    }

    LoginItemStatus::Enabled
}

#[cfg(target_os = "windows")]
fn win32_register_startup() -> Result<(), LoginItemError> {
    use std::ptr;
    use windows_sys::Win32::Foundation::ERROR_SUCCESS;
    use windows_sys::Win32::System::Registry::{
        RegCloseKey, RegCreateKeyExW, RegSetValueExW, HKEY, HKEY_CURRENT_USER, KEY_SET_VALUE,
        REG_OPTION_NON_VOLATILE, REG_SZ,
    };

    let exe_path = std::env::current_exe()
        .map_err(|e| LoginItemError::new(-1, format!("无法定位当前程序路径：{e}")))?;
    let exe_str = exe_path.to_string_lossy();
    let clean_exe = exe_str.strip_prefix(r"\\?\").unwrap_or(&exe_str);
    let cmd_str = format!("\"{clean_exe}\" --autostart");

    let run_subkey: Vec<u16> = WinLoginItemController::RUN_SUBKEY
        .encode_utf16()
        .chain(Some(0))
        .collect();
    let val_name: Vec<u16> = WinLoginItemController::VALUE_NAME
        .encode_utf16()
        .chain(Some(0))
        .collect();
    let cmd_wide: Vec<u16> = cmd_str.encode_utf16().chain(Some(0)).collect();

    let mut hkey: HKEY = ptr::null_mut();
    let open_rc = unsafe {
        RegCreateKeyExW(
            HKEY_CURRENT_USER,
            run_subkey.as_ptr(),
            0,
            ptr::null(),
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE,
            ptr::null(),
            &mut hkey,
            ptr::null_mut(),
        )
    };
    if open_rc != ERROR_SUCCESS {
        return Err(LoginItemError::new(
            open_rc as i32,
            format!("打开注册表启动项失败 ({open_rc})"),
        ));
    }

    let set_rc = unsafe {
        RegSetValueExW(
            hkey,
            val_name.as_ptr(),
            0,
            REG_SZ,
            cmd_wide.as_ptr() as *const u8,
            (cmd_wide.len() * 2) as u32,
        )
    };
    unsafe {
        let _ = RegCloseKey(hkey);
    }

    if set_rc != ERROR_SUCCESS {
        return Err(LoginItemError::new(
            set_rc as i32,
            format!("写入注册表启动项失败 ({set_rc})"),
        ));
    }

    if win32_query_startup_status() == LoginItemStatus::RequiresApproval {
        return Err(LoginItemError::new(
            11,
            "系统设置已禁用 MiFiBar 开机启动，请在系统「启动应用」中重新开启",
        ));
    }

    Ok(())
}

#[cfg(target_os = "windows")]
fn win32_unregister_startup() -> Result<(), LoginItemError> {
    use std::ptr;
    use windows_sys::Win32::Foundation::{ERROR_FILE_NOT_FOUND, ERROR_SUCCESS};
    use windows_sys::Win32::System::Registry::{
        RegCloseKey, RegDeleteValueW, RegOpenKeyExW, HKEY, HKEY_CURRENT_USER, KEY_SET_VALUE,
    };

    let run_subkey: Vec<u16> = WinLoginItemController::RUN_SUBKEY
        .encode_utf16()
        .chain(Some(0))
        .collect();
    let val_name: Vec<u16> = WinLoginItemController::VALUE_NAME
        .encode_utf16()
        .chain(Some(0))
        .collect();

    let mut hkey: HKEY = ptr::null_mut();
    let open_rc = unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            run_subkey.as_ptr(),
            0,
            KEY_SET_VALUE,
            &mut hkey,
        )
    };
    if open_rc == ERROR_FILE_NOT_FOUND {
        return Ok(());
    }
    if open_rc != ERROR_SUCCESS {
        return Err(LoginItemError::new(
            open_rc as i32,
            format!("打开注册表启动项失败 ({open_rc})"),
        ));
    }

    let del_rc = unsafe { RegDeleteValueW(hkey, val_name.as_ptr()) };
    unsafe {
        let _ = RegCloseKey(hkey);
    }
    if del_rc == ERROR_SUCCESS || del_rc == ERROR_FILE_NOT_FOUND {
        Ok(())
    } else {
        Err(LoginItemError::new(
            del_rc as i32,
            format!("删除注册表启动项失败 ({del_rc})"),
        ))
    }
}

/// Spawns a hidden 0x0 top-level broadcast listener window for `WM_POWERBROADCAST`
/// (including Modern Standby via `RegisterSuspendResumeNotification`), `WM_TIMECHANGE`,
/// and `WM_SETTINGCHANGE` (`ImmersiveColorSet` theme transitions).
pub fn spawn_power_and_system_broadcast_watcher(
    route_monitor: GatewayRouteMonitor,
    rt_handle: tokio::runtime::Handle,
    on_will_sleep_flush: Arc<dyn Fn() + Send + Sync>,
    on_did_wake: Arc<dyn Fn() + Send + Sync>,
    on_clock_changed: Arc<dyn Fn() + Send + Sync>,
    on_theme_changed: Arc<dyn Fn() + Send + Sync>,
) {
    #[cfg(target_os = "windows")]
    {
        win32_spawn_broadcast_window(
            route_monitor,
            rt_handle,
            on_will_sleep_flush,
            on_did_wake,
            on_clock_changed,
            on_theme_changed,
        );
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = (
            route_monitor,
            rt_handle,
            on_will_sleep_flush,
            on_did_wake,
            on_clock_changed,
            on_theme_changed,
        );
    }
}

#[cfg(target_os = "windows")]
fn win32_spawn_broadcast_window(
    route_monitor: GatewayRouteMonitor,
    rt_handle: tokio::runtime::Handle,
    on_will_sleep_flush: Arc<dyn Fn() + Send + Sync>,
    on_did_wake: Arc<dyn Fn() + Send + Sync>,
    on_clock_changed: Arc<dyn Fn() + Send + Sync>,
    on_theme_changed: Arc<dyn Fn() + Send + Sync>,
) {
    use std::ptr;
    use std::sync::Mutex;
    use std::time::{Duration, Instant};
    use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows_sys::Win32::System::Power::{
        RegisterSuspendResumeNotification, UnregisterSuspendResumeNotification,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        CreateWindowExW, DefWindowProcW, DispatchMessageW, GetMessageW, GetWindowLongPtrW,
        RegisterClassW, SetWindowLongPtrW, TranslateMessage, DEVICE_NOTIFY_WINDOW_HANDLE,
        GWLP_USERDATA, MSG, PBT_APMRESUMEAUTOMATIC, PBT_APMSUSPEND, WM_POWERBROADCAST,
        WM_SETTINGCHANGE, WM_TIMECHANGE, WNDCLASSW, WS_EX_TOOLWINDOW, WS_POPUP,
    };

    struct BroadcastContext {
        route_monitor: GatewayRouteMonitor,
        rt_handle: tokio::runtime::Handle,
        on_will_sleep_flush: Arc<dyn Fn() + Send + Sync>,
        on_did_wake: Arc<dyn Fn() + Send + Sync>,
        on_clock_changed: Arc<dyn Fn() + Send + Sync>,
        on_theme_changed: Arc<dyn Fn() + Send + Sync>,
        last_wake_at: Mutex<Option<Instant>>,
    }

    unsafe fn is_immersive_color_set(lparam: LPARAM) -> bool {
        if lparam == 0 {
            return false;
        }
        let ptr_u16 = lparam as *const u16;
        let mut len = 0usize;
        while len < 64 && *ptr_u16.add(len) != 0 {
            len += 1;
        }
        let name = String::from_utf16_lossy(std::slice::from_raw_parts(ptr_u16, len));
        name.eq_ignore_ascii_case("ImmersiveColorSet")
    }

    unsafe extern "system" fn wnd_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> LRESULT {
        let user_ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *const BroadcastContext;
        if !user_ptr.is_null() {
            let ctx = &*user_ptr;
            // Never allow a Rust panic to unwind across the Win32 `extern "system"` boundary.
            let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                let _rt_guard = ctx.rt_handle.enter();
                match msg {
                    WM_POWERBROADCAST => {
                        let event = wparam as u32;
                        if event == PBT_APMSUSPEND {
                            (ctx.on_will_sleep_flush)();
                            ctx.route_monitor.trigger_will_sleep();
                        } else if event == PBT_APMRESUMEAUTOMATIC {
                            let should_fire = {
                                let mut g = ctx
                                    .last_wake_at
                                    .lock()
                                    .unwrap_or_else(|e| e.into_inner());
                                let now = Instant::now();
                                if g.is_some_and(|prev| {
                                    now.duration_since(prev) < Duration::from_secs(1)
                                }) {
                                    false
                                } else {
                                    *g = Some(now);
                                    true
                                }
                            };
                            if should_fire {
                                crate::win_platform::network::invalidate_adapter_cache();
                                (ctx.on_did_wake)();
                                ctx.route_monitor.trigger_sleep_or_wake();
                            }
                        }
                    }
                    WM_TIMECHANGE => {
                        (ctx.on_clock_changed)();
                    }
                    WM_SETTINGCHANGE if unsafe { is_immersive_color_set(lparam) } => {
                        (ctx.on_theme_changed)();
                    }
                    _ => {}
                }
            }));
        }
        DefWindowProcW(hwnd, msg, wparam, lparam)
    }

    std::thread::Builder::new()
        .name("mifibar-win-bcast".to_string())
        .spawn(move || unsafe {
            let hinstance = GetModuleHandleW(ptr::null());
            let class_name: Vec<u16> = "MiFiBarBroadcastHiddenWnd\0".encode_utf16().collect();
            let wc = WNDCLASSW {
                lpfnWndProc: Some(wnd_proc),
                hInstance: hinstance,
                lpszClassName: class_name.as_ptr(),
                ..core::mem::zeroed()
            };
            let _ = RegisterClassW(&wc);

            let hwnd = CreateWindowExW(
                WS_EX_TOOLWINDOW,
                class_name.as_ptr(),
                class_name.as_ptr(),
                WS_POPUP,
                0,
                0,
                0,
                0,
                ptr::null_mut(),
                ptr::null_mut(),
                hinstance,
                ptr::null(),
            );
            if hwnd.is_null() {
                return;
            }

            let ctx = Box::into_raw(Box::new(BroadcastContext {
                route_monitor,
                rt_handle,
                on_will_sleep_flush,
                on_did_wake,
                on_clock_changed,
                on_theme_changed,
                last_wake_at: Mutex::new(None),
            }));
            let _ = SetWindowLongPtrW(hwnd, GWLP_USERDATA, ctx as isize);

            // Subscribe to Modern Standby (S0ix) suspend/resume broadcasts in addition to legacy WM_POWERBROADCAST.
            let power_notify =
                RegisterSuspendResumeNotification(hwnd, DEVICE_NOTIFY_WINDOW_HANDLE);

            let mut msg: MSG = core::mem::zeroed();
            while GetMessageW(&mut msg, ptr::null_mut(), 0, 0) > 0 {
                let _ = TranslateMessage(&msg);
                let _ = DispatchMessageW(&msg);
            }

            if power_notify != 0 {
                let _ = UnregisterSuspendResumeNotification(power_notify);
            }
        })
        .ok();
}
