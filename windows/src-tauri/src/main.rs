#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod commands;
mod storage;
mod win_platform;

use mifibar_core::{
    AppUpdateError, AppUpdater, BackgroundSamplingConfig, MiFiViewModel, MiFiViewModelOptions,
    RouterClient, TrafficLedgerStore, UpdateEnvironmentProviding, WindowsPePackageVerifier,
};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Manager, WindowEvent};

use crate::commands::{graceful_shutdown, ManagedAppState, StateChangeDispatcher, TRAY_ID};
use crate::storage::JsonFilePreferencesStore;
use crate::win_platform::credentials::WinCredentialStore;
use crate::win_platform::network::{build_native_route_monitor, spawn_network_change_watcher};
use crate::win_platform::power_autostart::{
    spawn_power_and_system_broadcast_watcher, WinLoginItemController,
};
use crate::win_platform::tray_flyout::{
    apply_dwm_flyout_style, is_system_taskbar_light, refresh_system_theme_cache,
    render_tray_signal_icon, resolve_effective_dark, sync_tray_visuals, FlyoutController,
};
use crate::win_platform::webview_tune::apply_initial_webview_tuning;
use crate::win_platform::{allow_any_foreground_window, WinPlatformHooks};

const MENU_SHOW_ID: &str = "show_panel";
const MENU_REFRESH_ID: &str = "refresh_now";
const MENU_SETTINGS_ID: &str = "open_settings";
const MENU_QUIT_ID: &str = "quit_app";
const POST_UPDATE_ARG: &str = "--post-update";
const WINDOWS_UPDATER_INSTALLER_ARGS: [&str; 5] =
    ["/P", "/UPDATE", "/R", "/ARGS", POST_UPDATE_ARG];
const DETACHED_UPDATER_PS_SCRIPT: &str = r#"
$ErrorActionPreference = 'SilentlyContinue'
$oldPid = 0
[void][int]::TryParse($env:MIFIBAR_OLD_PID, [ref]$oldPid)
if ($oldPid -gt 0) {
    try {
        $proc = [System.Diagnostics.Process]::GetProcessById($oldPid)
        if ($proc -and -not $proc.HasExited) {
            if (-not $proc.WaitForExit(5000)) {
                Stop-Process -Id $oldPid -Force -ErrorAction SilentlyContinue
                [void]$proc.WaitForExit(3000)
            }
        }
    } catch {}
}
Start-Sleep -Milliseconds 300
$installer = $env:MIFIBAR_INSTALLER_PATH
if ($installer -and (Test-Path -LiteralPath $installer)) {
    Start-Process -FilePath $installer -ArgumentList '/P', '/UPDATE', '/R', '/ARGS', '--post-update'
}
"#;

fn has_post_update_flag<I, S>(args: I) -> bool
where
    I: IntoIterator<Item = S>,
    S: AsRef<str>,
{
    args.into_iter().any(|arg| arg.as_ref() == POST_UPDATE_ARG)
}

fn can_update_windows_install_path(exe_path: &Path) -> bool {
    exe_path
        .parent()
        .is_some_and(|dir| dir.join("uninstall.exe").is_file())
}

fn resolve_powershell_executable() -> PathBuf {
    if let Ok(root) = std::env::var("SystemRoot") {
        let candidate = PathBuf::from(root)
            .join("System32")
            .join("WindowsPowerShell")
            .join("v1.0")
            .join("powershell.exe");
        if candidate.is_file() {
            return candidate;
        }
    }
    PathBuf::from("powershell.exe")
}

#[cfg(target_os = "windows")]
fn spawn_detached_windows_installer(
    staged_installer_path: &Path,
    old_pid: u32,
) -> std::io::Result<()> {
    use std::os::windows::process::CommandExt;
    use std::process::{Command, Stdio};

    const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;

    let ps_exe = resolve_powershell_executable();
    let detached_res = Command::new(&ps_exe)
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-ExecutionPolicy",
            "Bypass",
            "-Command",
            DETACHED_UPDATER_PS_SCRIPT,
        ])
        .env("MIFIBAR_OLD_PID", old_pid.to_string())
        .env("MIFIBAR_INSTALLER_PATH", staged_installer_path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .creation_flags(CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW)
        .spawn();

    match detached_res {
        Ok(_) => Ok(()),
        Err(_) => Command::new(staged_installer_path)
            .args(WINDOWS_UPDATER_INSTALLER_ARGS)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .creation_flags(CREATE_NEW_PROCESS_GROUP)
            .spawn()
            .map(|_| ()),
    }
}

#[cfg(not(target_os = "windows"))]
fn spawn_detached_windows_installer(
    staged_installer_path: &Path,
    _old_pid: u32,
) -> std::io::Result<()> {
    std::process::Command::new(staged_installer_path)
        .args(WINDOWS_UPDATER_INSTALLER_ARGS)
        .spawn()
        .map(|_| ())
}

struct TauriUpdateEnvironment {
    version: String,
    install_path: PathBuf,
    prefs: Arc<JsonFilePreferencesStore>,
    app_handle: Mutex<Option<AppHandle>>,
}

impl TauriUpdateEnvironment {
    fn new(version: impl Into<String>, prefs: Arc<JsonFilePreferencesStore>) -> Self {
        let exe = std::env::current_exe().unwrap_or_else(|_| PathBuf::from("MiFiBar.exe"));
        Self {
            version: version.into(),
            install_path: exe,
            prefs,
            app_handle: Mutex::new(None),
        }
    }

    fn attach_app_handle(&self, handle: AppHandle) {
        *self.app_handle.lock().unwrap() = Some(handle);
    }
}

impl UpdateEnvironmentProviding for TauriUpdateEnvironment {
    fn current_version(&self) -> &str {
        &self.version
    }

    fn current_app_id(&self) -> &str {
        "com.mifibar.app"
    }

    fn current_install_path(&self) -> PathBuf {
        self.install_path.clone()
    }

    fn can_update_in_place(&self) -> bool {
        can_update_windows_install_path(&self.install_path)
    }

    fn launch_detached_installer_and_relaunch(
        &self,
        staged_installer_path: &Path,
        _target_install_path: &Path,
        _staging_directory: &Path,
    ) -> Result<(), AppUpdateError> {
        if let Some(app) = self.app_handle.lock().unwrap().as_ref() {
            if let Some(state) = app.try_state::<ManagedAppState>() {
                state.vm.flush_pending_persistence();
            }
            if let Some(win) = app.get_webview_window("main") {
                let _ = win.hide();
            }
            let _ = app.remove_tray_by_id(TRAY_ID);
        }
        self.prefs.flush_sync();
        spawn_detached_windows_installer(staged_installer_path, std::process::id())
            .map_err(|_| AppUpdateError::InstallerLaunchFailed)?;
        Ok(())
    }

    fn terminate_current_app(&self) {
        self.prefs.flush_sync();
        if let Some(app) = self.app_handle.lock().unwrap().clone() {
            graceful_shutdown(&app, &self.prefs);
            // Failsafe hard exit if WebView2 teardown stalls, so the detached
            // installer helper never waits unnecessarily on old process handles.
            std::thread::spawn(|| {
                std::thread::sleep(Duration::from_millis(1200));
                std::process::exit(0);
            });
        } else {
            std::process::exit(0);
        }
    }
}

fn main() {
    // Allow an existing hidden tray instance to claim foreground focus if we are a 2nd launch.
    allow_any_foreground_window();
    let launched_post_update = has_post_update_flag(std::env::args());

    let tokio_rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .expect("failed to build Tokio multi-thread runtime");
    let rt_handle = tokio_rt.handle().clone();
    tauri::async_runtime::set(rt_handle.clone());
    let _rt_enter = tokio_rt.enter();

    let prefs = Arc::new(JsonFilePreferencesStore::open_default());
    let credentials = Arc::new(WinCredentialStore::new());
    let router_client = RouterClient::with_reqwest(credentials.clone());
    let ledger_store = TrafficLedgerStore::with_defaults(prefs.clone());
    let route_monitor = build_native_route_monitor();
    let login_items = Arc::new(WinLoginItemController::new());
    let hooks = WinPlatformHooks::new();

    let update_env = Arc::new(TauriUpdateEnvironment::new(
        env!("CARGO_PKG_VERSION"),
        prefs.clone(),
    ));
    let app_updater = AppUpdater::new(
        AppUpdater::default_sources(),
        None,
        Arc::new(WindowsPePackageVerifier),
        update_env.clone(),
    );

    let vm = MiFiViewModel::new(
        prefs.clone(),
        credentials.clone(),
        router_client,
        ledger_store,
        MiFiViewModelOptions {
            route_monitor: route_monitor.clone(),
            login_items,
            app_updater,
            platform_hooks: Arc::new(hooks.clone()),
            background_sampling: BackgroundSamplingConfig::production(),
            now_provider: Arc::new(SystemTime::now),
        },
    );
    let flyout = FlyoutController::new();
    let dispatcher = StateChangeDispatcher::new();

    let creds_for_open = credentials.clone();
    let dispatcher_for_reveal = dispatcher.clone();
    flyout.set_lifecycle_hooks(
        Some(Arc::new(move || {
            creds_for_open.invalidate_presence_cache();
        })),
        Some(Arc::new(move |app, vm_ref| {
            dispatcher_for_reveal.emit_forced(app, vm_ref);
        })),
    );

    let vm_for_single_instance = vm.clone();
    let flyout_for_single_instance = flyout.clone();
    let rt_for_single_instance = rt_handle.clone();

    let prefs_for_setup = prefs.clone();
    let dispatcher_for_setup = dispatcher.clone();

    let builder = tauri::Builder::default()
        // Keep single-instance plugin FIRST in the chain so 2nd launches immediately forward & exit.
        .plugin(tauri_plugin_single_instance::init(move |app, argv, _cwd| {
            let is_autostart = argv.iter().any(|arg| arg == "--autostart");
            if !is_autostart {
                let _g = rt_for_single_instance.enter();
                flyout_for_single_instance.open_flyout(app, &vm_for_single_instance, true, false);
            }
        }))
        .manage(ManagedAppState {
            vm: vm.clone(),
            flyout: flyout.clone(),
            hooks,
            prefs: prefs.clone(),
            dispatcher: dispatcher.clone(),
        })
        .setup(move |app| {
            let app_handle = app.handle().clone();
            update_env.attach_app_handle(app_handle.clone());
            let _ = refresh_system_theme_cache();

            // Clean up any stale `%TEMP%\mifibar-update-*` staging directories (>10 min old) off the UI thread.
            rt_handle.spawn(async {
                let _ = tokio::task::spawn_blocking(|| {
                    AppUpdater::cleanup_stale_staging_dirs(Duration::from_secs(600));
                })
                .await;
            });

            // Configure main flyout WebView2 before first show (zero white flash + DWM rounded corners).
            if let Some(window) = app.get_webview_window("main") {
                let is_dark = resolve_effective_dark(vm.appearance());
                apply_dwm_flyout_style(&window, is_dark);
                apply_initial_webview_tuning(&window, is_dark);
                flyout.mark_initial_theme_applied(is_dark);

                let app_for_win = app_handle.clone();
                let vm_for_win = vm.clone();
                let flyout_for_win = flyout.clone();
                let rt_for_win = rt_handle.clone();
                window.on_window_event(move |event| {
                    let _g = rt_for_win.enter();
                    match event {
                        WindowEvent::Focused(false) => {
                            flyout_for_win.handle_window_blur(&app_for_win, &vm_for_win);
                        }
                        WindowEvent::CloseRequested { api, .. } => {
                            api.prevent_close();
                            flyout_for_win.close_flyout(&app_for_win, &vm_for_win, false);
                        }
                        _ => {}
                    }
                });
            }

            // Build native right-click tray menu & 4-bar signal tray icon.
            let show_item = MenuItem::with_id(app, MENU_SHOW_ID, "显示 MiFiBar", true, None::<&str>)?;
            let refresh_item =
                MenuItem::with_id(app, MENU_REFRESH_ID, "立即刷新", true, None::<&str>)?;
            let settings_item =
                MenuItem::with_id(app, MENU_SETTINGS_ID, "打开设置…", true, None::<&str>)?;
            let sep = PredefinedMenuItem::separator(app)?;
            let quit_item =
                MenuItem::with_id(app, MENU_QUIT_ID, "退出 MiFiBar", true, None::<&str>)?;
            let tray_menu =
                Menu::with_items(app, &[&show_item, &refresh_item, &settings_item, &sep, &quit_item])?;

            let initial_icon =
                render_tray_signal_icon(32, false, 4, is_system_taskbar_light());

            let vm_for_menu = vm.clone();
            let flyout_for_menu = flyout.clone();
            let rt_for_menu = rt_handle.clone();
            let prefs_for_menu = prefs_for_setup.clone();

            let vm_for_tray = vm.clone();
            let flyout_for_tray = flyout.clone();
            let rt_for_tray = rt_handle.clone();

            let tray = TrayIconBuilder::with_id(TRAY_ID)
                .icon(initial_icon)
                .tooltip("MiFiBar 未连接")
                .menu(&tray_menu)
                .show_menu_on_left_click(false)
                .on_menu_event(move |app_h, event| {
                    let _g = rt_for_menu.enter();
                    match event.id().as_ref() {
                        MENU_SHOW_ID => {
                            flyout_for_menu.open_flyout(app_h, &vm_for_menu, true, true);
                        }
                        MENU_REFRESH_ID => {
                            let vm_c = vm_for_menu.clone();
                            rt_for_menu.spawn(async move {
                                vm_c.refresh_now().await;
                            });
                        }
                        MENU_SETTINGS_ID => {
                            vm_for_menu.set_is_settings_open(true);
                            flyout_for_menu.open_flyout(app_h, &vm_for_menu, true, true);
                        }
                        MENU_QUIT_ID => {
                            graceful_shutdown(app_h, &prefs_for_menu);
                        }
                        _ => {}
                    }
                })
                .on_tray_icon_event(move |tray_icon, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        rect,
                        ..
                    } = event
                    {
                        let _g = rt_for_tray.enter();
                        let app_h = tray_icon.app_handle();
                        flyout_for_tray.handle_tray_left_click_up(app_h, &vm_for_tray, rect);
                    }
                })
                .build(app)?;

            sync_tray_visuals(&tray, &vm);

            // Push reactive ViewModel updates to the system tray (cached) and WebView2 (diff-deduped when open).
            let app_for_state = app_handle.clone();
            let vm_for_state = vm.clone();
            let dispatcher_for_state = dispatcher_for_setup.clone();
            vm.set_on_state_changed(Some(Arc::new(move || {
                if let Some(t) = app_for_state.tray_by_id(TRAY_ID) {
                    sync_tray_visuals(&t, &vm_for_state);
                }
                if vm_for_state.is_popover_open() {
                    if let Some(win) = app_for_state.get_webview_window("main") {
                        if win.is_visible().unwrap_or(false) {
                            dispatcher_for_state.emit_if_changed(&app_for_state, &vm_for_state);
                        }
                    }
                }
            })));

            // Start zero-packet route & power/theme watchers with explicit Tokio runtime handles.
            vm.start_monitoring();
            spawn_network_change_watcher(route_monitor.clone(), rt_handle.clone());

            // When relaunched automatically by the NSIS updater (`/ARGS --post-update`),
            // proactively open the flyout panel and confirm the new version to the user.
            if launched_post_update {
                let _g = rt_handle.enter();
                vm.show_toast(
                    format!("已更新至 v{}", env!("CARGO_PKG_VERSION")),
                    false,
                    Some(4.0),
                );
                flyout.open_flyout(&app_handle, &vm, true, false);
            }

            let vm_sleep = vm.clone();
            let prefs_sleep = prefs_for_setup.clone();
            let dispatcher_sleep = dispatcher_for_setup.clone();
            let dispatcher_wake = dispatcher_for_setup.clone();
            let vm_clock = vm.clone();
            let app_theme = app_handle.clone();
            let vm_theme = vm.clone();
            let flyout_theme = flyout.clone();
            let dispatcher_theme = dispatcher_for_setup.clone();
            spawn_power_and_system_broadcast_watcher(
                route_monitor,
                rt_handle.clone(),
                Arc::new(move || {
                    vm_sleep.flush_pending_persistence();
                    prefs_sleep.flush_sync();
                    dispatcher_sleep.clear();
                }),
                Arc::new(move || {
                    dispatcher_wake.clear();
                }),
                Arc::new(move || {
                    vm_clock.notify_system_clock_or_timezone_changed();
                }),
                Arc::new(move || {
                    let _ = refresh_system_theme_cache();
                    if let Some(t) = app_theme.tray_by_id(TRAY_ID) {
                        sync_tray_visuals(&t, &vm_theme);
                    }
                    if let Some(win) = app_theme.get_webview_window("main") {
                        let is_dark = resolve_effective_dark(vm_theme.appearance());
                        flyout_theme.sync_window_theme(&win, is_dark);
                        if vm_theme.is_popover_open() && win.is_visible().unwrap_or(false) {
                            dispatcher_theme.emit_if_changed(&app_theme, &vm_theme);
                        }
                    }
                }),
            );

            // Optional deterministic smoke-test auto-exit (`MIFIBAR_SMOKE_EXIT_AFTER=1.5`).
            if let Ok(raw) = std::env::var("MIFIBAR_SMOKE_EXIT_AFTER") {
                if let Ok(secs) = raw.trim().parse::<f64>() {
                    if secs > 0.0 && secs.is_finite() {
                        let smoke_app = app_handle.clone();
                        let smoke_prefs = prefs_for_setup.clone();
                        rt_handle.spawn(async move {
                            tokio::time::sleep(Duration::from_secs_f64(secs)).await;
                            graceful_shutdown(&smoke_app, &smoke_prefs);
                        });
                    }
                }
            }

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            commands::webview_ready,
            commands::get_view_state,
            commands::refresh_now,
            commands::select_tab,
            commands::set_settings_open,
            commands::dismiss_toast,
            commands::set_appearance,
            commands::select_preset_accent,
            commands::select_custom_accent,
            commands::set_auto_hide,
            commands::set_launch_at_login,
            commands::dismiss_login_item_banner,
            commands::open_startup_settings,
            commands::save_local_quota,
            commands::calibrate_local_usage,
            commands::reset_local_usage,
            commands::show_validation_toast,
            commands::check_has_saved_password,
            commands::save_and_test_connection,
            commands::clear_saved_password,
            commands::clear_connection_feedback,
            commands::set_allow_unverified_writes,
            commands::copy_diagnostic_snapshot,
            commands::check_for_updates,
            commands::install_available_update,
            commands::cancel_update_download,
            commands::set_auto_check_updates,
            commands::set_include_prerelease_updates,
            commands::open_release_page,
            commands::open_web_admin,
            commands::open_external_url,
            commands::copy_text,
            commands::copy_otp,
            commands::set_ascii_ime_mode,
            commands::switch_sim,
            commands::rename_device,
            commands::block_device,
            commands::unblock_device,
            commands::mark_sms_read,
            commands::mark_all_sms_read,
            commands::delete_sms,
            commands::delete_oldest_sms,
            commands::delete_all_read_sms,
            commands::update_sms_draft,
            commands::preview_sms_counter,
            commands::send_sms,
            commands::quit_app,
        ]);

    builder
        .run(tauri::generate_context!())
        .expect("error while running MiFiBar Tauri application");
}

#[cfg(test)]
mod updater_launch_tests {
    use super::*;

    #[test]
    fn post_update_flag_and_installer_args_contract() {
        assert!(has_post_update_flag(["MiFiBar.exe", "--post-update"]));
        assert!(!has_post_update_flag(["MiFiBar.exe", "--autostart"]));
        assert!(!has_post_update_flag(["MiFiBar.exe"]));

        // `/ARGS` must remain last so NSIS FileFunc `GetOptions` captures `--post-update` verbatim.
        assert_eq!(
            WINDOWS_UPDATER_INSTALLER_ARGS,
            ["/P", "/UPDATE", "/R", "/ARGS", "--post-update"]
        );
        assert!(DETACHED_UPDATER_PS_SCRIPT.contains("MIFIBAR_OLD_PID"));
        assert!(DETACHED_UPDATER_PS_SCRIPT.contains("MIFIBAR_INSTALLER_PATH"));
        assert!(DETACHED_UPDATER_PS_SCRIPT.contains("WaitForExit"));
        assert!(DETACHED_UPDATER_PS_SCRIPT.contains("'--post-update'"));
    }

    #[test]
    fn can_update_in_place_requires_sibling_uninstaller() {
        let dir = std::env::temp_dir().join(format!(
            "mifibar-install-check-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let exe = dir.join("MiFiBar.exe");
        std::fs::write(&exe, b"exe").unwrap();
        assert!(!can_update_windows_install_path(&exe));

        std::fs::write(dir.join("uninstall.exe"), b"uninst").unwrap();
        assert!(can_update_windows_install_path(&exe));

        let _ = std::fs::remove_dir_all(&dir);
    }
}
