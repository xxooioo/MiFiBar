use std::sync::Arc;
use tauri::WebviewWindow;
#[cfg(target_os = "windows")]
use std::collections::HashMap;
#[cfg(target_os = "windows")]
use std::sync::atomic::{AtomicBool, Ordering};
#[cfg(target_os = "windows")]
use std::sync::{Mutex, OnceLock};

/// Applies initial WebView2 anti-flash solid background color (`#F4F5F7` / `#16171B`),
/// disables browser accelerator keys (`F5`, `Ctrl+F`, `Ctrl+P`), zoom controls,
/// and native form autofill / password autosave popups (`Chrome_WidgetWin_1`).
pub fn apply_initial_webview_tuning(window: &WebviewWindow, is_dark: bool) {
    let bg = canvas_bg_color(is_dark);
    let _ = window.set_background_color(Some(tauri::window::Color(bg.0, bg.1, bg.2, 255)));

    #[cfg(target_os = "windows")]
    {
        let _ = window.with_webview(move |wv| unsafe {
            use webview2_com::Microsoft::Web::WebView2::Win32::{
                ICoreWebView2Controller2, ICoreWebView2Settings3, ICoreWebView2Settings4,
                COREWEBVIEW2_COLOR,
            };
            use windows_core::Interface;

            let controller = wv.controller();
            if let Ok(ctrl2) = controller.cast::<ICoreWebView2Controller2>() {
                let _ = ctrl2.SetDefaultBackgroundColor(COREWEBVIEW2_COLOR {
                    A: 255,
                    R: bg.0,
                    G: bg.1,
                    B: bg.2,
                });
            }
            if let Ok(core) = controller.CoreWebView2() {
                if let Ok(settings) = core.Settings() {
                    let _ = settings.SetIsZoomControlEnabled(false);
                    let _ = settings.SetIsStatusBarEnabled(false);
                    if let Ok(settings3) = settings.cast::<ICoreWebView2Settings3>() {
                        let _ = settings3.SetAreBrowserAcceleratorKeysEnabled(false);
                    }
                    if let Ok(settings4) = settings.cast::<ICoreWebView2Settings4>() {
                        let _ = settings4.SetIsGeneralAutofillEnabled(false);
                        let _ = settings4.SetIsPasswordAutosaveEnabled(false);
                    }
                }
            }
        });
    }
}

pub fn sync_webview_background_color(window: &WebviewWindow, is_dark: bool) {
    let bg = canvas_bg_color(is_dark);
    let _ = window.set_background_color(Some(tauri::window::Color(bg.0, bg.1, bg.2, 255)));

    #[cfg(target_os = "windows")]
    {
        let _ = window.with_webview(move |wv| unsafe {
            use webview2_com::Microsoft::Web::WebView2::Win32::{
                ICoreWebView2Controller2, COREWEBVIEW2_COLOR,
            };
            use windows_core::Interface;

            let controller = wv.controller();
            if let Ok(ctrl2) = controller.cast::<ICoreWebView2Controller2>() {
                let _ = ctrl2.SetDefaultBackgroundColor(COREWEBVIEW2_COLOR {
                    A: 255,
                    R: bg.0,
                    G: bg.1,
                    B: bg.2,
                });
            }
        });
    }
}

/// Suspends WebView2 after 30s of continuous closed-flyout idle (`~100 MB` -> `~20 MB` working set).
/// Re-checks `should_suspend` on the WebView2 UI thread right before `SetIsVisible(false)` + `TrySuspend`
/// to eliminate the race where the user clicks open while the suspend closure is still queued.
pub fn suspend_webview_for_idle(
    window: &WebviewWindow,
    should_suspend: Arc<dyn Fn() -> bool + Send + Sync>,
) {
    #[cfg(target_os = "windows")]
    {
        let _ = window.with_webview(move |wv| unsafe {
            use webview2_com::Microsoft::Web::WebView2::Win32::ICoreWebView2_3;
            use webview2_com::TrySuspendCompletedHandler;
            use windows_core::Interface;

            if !should_suspend() {
                return;
            }
            let controller = wv.controller();
            let _ = controller.SetIsVisible(false);
            if let Ok(core) = controller.CoreWebView2() {
                if let Ok(core3) = core.cast::<ICoreWebView2_3>() {
                    let handler = TrySuspendCompletedHandler::create(Box::new(|_hr, _ok| Ok(())));
                    let _ = core3.TrySuspend(&handler);
                }
            }
        });
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = (window, should_suspend);
    }
}

/// Resumes WebView2 before showing the flyout panel.
pub fn resume_webview_from_idle(window: &WebviewWindow) {
    #[cfg(target_os = "windows")]
    {
        let _ = window.with_webview(|wv| unsafe {
            use webview2_com::Microsoft::Web::WebView2::Win32::ICoreWebView2_3;
            use windows_core::Interface;

            let controller = wv.controller();
            if let Ok(core) = controller.CoreWebView2() {
                if let Ok(core3) = core.cast::<ICoreWebView2_3>() {
                    let _ = core3.Resume();
                }
            }
            let _ = controller.SetIsVisible(true);
        });
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = window;
    }
}

/// Suspends or restores Windows IME (`ImmAssociateContext`) on the WebView2 input HWND hierarchy
/// when ASCII-only inputs (`IP` / `password` / `quota` / `hex` / `phone`) gain or lose focus.
pub fn set_ascii_ime_suspended(window: &WebviewWindow, suspended: bool) {
    #[cfg(target_os = "windows")]
    {
        if let Ok(hwnd) = window.hwnd() {
            win32_set_ime_suspended(hwnd.0, suspended);
        }
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = (window, suspended);
    }
}

fn canvas_bg_color(is_dark: bool) -> (u8, u8, u8) {
    if is_dark {
        (0x16, 0x17, 0x1B) // #16171B Magpie Dark canvas
    } else {
        (0xF4, 0xF5, 0xF7) // #F4F5F7 Magpie Light canvas
    }
}

#[cfg(target_os = "windows")]
static IME_SUSPENDED: AtomicBool = AtomicBool::new(false);

#[cfg(target_os = "windows")]
fn saved_himc_map() -> &'static Mutex<HashMap<usize, usize>> {
    static MAP: OnceLock<Mutex<HashMap<usize, usize>>> = OnceLock::new();
    MAP.get_or_init(|| Mutex::new(HashMap::new()))
}

#[cfg(target_os = "windows")]
fn win32_set_ime_suspended(root_hwnd: *mut core::ffi::c_void, suspended: bool) {
    use std::ptr;
    use windows_sys::core::BOOL;
    use windows_sys::Win32::Foundation::{HWND, LPARAM};
    use windows_sys::Win32::UI::Input::Ime::{
        ImmAssociateContext, ImmAssociateContextEx, HIMC, IACE_DEFAULT,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::{EnumChildWindows, IsWindow};

    let mut map = saved_himc_map().lock().unwrap();
    if !suspended && !IME_SUSPENDED.swap(false, Ordering::SeqCst) && map.is_empty() {
        return;
    }

    unsafe extern "system" fn collect_child(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let vec = &mut *(lparam as *mut Vec<usize>);
        vec.push(hwnd as usize);
        1
    }

    let mut targets = vec![root_hwnd as usize];
    unsafe {
        if IsWindow(root_hwnd) != 0 {
            let _ = EnumChildWindows(
                root_hwnd,
                Some(collect_child),
                (&mut targets as *mut Vec<usize>) as LPARAM,
            );
        }
    }

    if suspended {
        IME_SUSPENDED.store(true, Ordering::SeqCst);
        for raw_hwnd in targets {
            let hwnd = raw_hwnd as HWND;
            if unsafe { IsWindow(hwnd) } == 0 {
                continue;
            }
            let prev = unsafe { ImmAssociateContext(hwnd, ptr::null_mut()) };
            if !prev.is_null() {
                map.entry(raw_hwnd).or_insert(prev as usize);
            }
        }
    } else {
        for raw_hwnd in targets {
            let hwnd = raw_hwnd as HWND;
            if unsafe { IsWindow(hwnd) } == 0 {
                map.remove(&raw_hwnd);
                continue;
            }
            if let Some(saved) = map.remove(&raw_hwnd) {
                unsafe {
                    let _ = ImmAssociateContext(hwnd, saved as HIMC);
                }
            } else {
                unsafe {
                    let _ = ImmAssociateContextEx(hwnd, ptr::null_mut(), IACE_DEFAULT);
                }
            }
        }
        // Also restore any remaining valid child HWND entries if hierarchy changed.
        for (raw_hwnd, saved) in map.drain() {
            let hwnd = raw_hwnd as HWND;
            if unsafe { IsWindow(hwnd) } != 0 {
                unsafe {
                    let _ = ImmAssociateContext(hwnd, saved as HIMC);
                }
            }
        }
    }
}
