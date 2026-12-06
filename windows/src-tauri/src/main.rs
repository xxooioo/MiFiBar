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
use tauri::{AppHandle, Emitter, Manager, WindowEvent};

use crate::commands::{build_view_state_dto, ManagedAppState};
use crate::storage::JsonFilePreferencesStore;
use crate::win_platform::credentials::WinCredentialStore;
use crate::win_platform::network::{build_native_route_monitor, spawn_network_change_watcher};
use crate::win_platform::power_autostart::{
    spawn_power_and_system_broadcast_watcher, WinLoginItemController,
};
use crate::win_platform::tray_flyout::{
    apply_dwm_flyout_style, render_tray_signal_icon, resolve_effective_dark, sync_tray_visuals,
    FlyoutController,
};
use crate::win_platform::webview_tune::{
    apply_initial_webview_tuning, sync_webview_background_color,
};
use crate::win_platform::{allow_any_foreground_window, WinPlatformHooks};

const TRAY_ID: &str = "mifibar-tray";
const MENU_SHOW_ID: &str = "show_panel";
const MENU_REFRESH_ID: &str = "refresh_now";
const MENU_SETTINGS_ID: &str = "open_settings";
const MENU_QUIT_ID: &str = "quit_app";

struct TauriUpdateEnvironment {
    version: String,
    install_path: PathBuf,
    app_handle: Mutex<Option<AppHandle>>,
}

impl TauriUpdateEnvironment {
    fn new(version: impl Into<String>) -> Self {
        let exe = std::env::current_exe().unwrap_or_else(|_| PathBuf::from("MiFiBar.exe"));
        Self {
            version: version.into(),
            install_path: exe,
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
        true
    }

    fn launch_detached_installer_and_relaunch(
        &self,
        staged_installer_path: &Path,
        _target_install_path: &Path,
        _staging_directory: &Path,
    ) -> Result<(), AppUpdateError> {
        if let Some(app) = self.app_handle.lock().unwrap().as_ref() {
            let _ = app.remove_tray_by_id(TRAY_ID);
        }
        std::process::Command::new(staged_installer_path)
            .args(["/S", "/UPDATE", "/R"])
            .spawn()
            .map_err(|_| AppUpdateError::InstallerLaunchFailed)?;
        Ok(())
    }

    fn terminate_current_app(&self) {
        if let Some(app) = self.app_handle.lock().unwrap().clone() {
            app.exit(0);
        } else {
            std::process::exit(0);
        }
    }
}

fn main() {
    // Allow an existing hidden tray instance to claim foreground focus if we are a 2nd launch.
    allow_any_foreground_window();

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

    let update_env = Arc::new(TauriUpdateEnvironment::new(env!("CARGO_PKG_VERSION")));
    let app_updater = AppUpdater::new(
        AppUpdater::default_sources(),
        None,
        Arc::new(WindowsPePackageVerifier),
        update_env.clone(),
    );

    let vm = MiFiViewModel::new(
        prefs,
        credentials,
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

    let vm_for_single_instance = vm.clone();
    let flyout_for_single_instance = flyout.clone();
    let rt_for_single_instance = rt_handle.clone();

    let builder = tauri::Builder::default()
        // Keep single-instance plugin FIRST in the chain so 2nd launches immediately forward & exit.
        .plugin(tauri_plugin_single_instance::init(move |app, argv, _cwd| {
            let is_autostart = argv.iter().any(|arg| arg == "--autostart");
            if !is_autostart {
                let _g = rt_for_single_instance.enter();
                flyout_for_single_instance.open_flyout(app, &vm_for_single_instance, true);
                let dto = build_view_state_dto(&vm_for_single_instance);
                let _ = app.emit("state-changed", dto);
            }
        }))
        .manage(ManagedAppState {
            vm: vm.clone(),
            flyout: flyout.clone(),
            hooks,
        })
        .setup(move |app| {
            let app_handle = app.handle().clone();
            update_env.attach_app_handle(app_handle.clone());

            // Configure main flyout WebView2 before first show (zero white flash + DWM rounded corners).
            if let Some(window) = app.get_webview_window("main") {
                let is_dark = resolve_effective_dark(vm.appearance());
                apply_dwm_flyout_style(&window, is_dark);
                apply_initial_webview_tuning(&window, is_dark);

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

            let initial_icon = render_tray_signal_icon(
                32,
                false,
                4,
                win_platform::tray_flyout::is_system_taskbar_light(),
            );

            let vm_for_menu = vm.clone();
            let flyout_for_menu = flyout.clone();
            let rt_for_menu = rt_handle.clone();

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
                            flyout_for_menu.open_flyout(app_h, &vm_for_menu, true);
                            let _ = app_h.emit("state-changed", build_view_state_dto(&vm_for_menu));
                        }
                        MENU_REFRESH_ID => {
                            let vm_c = vm_for_menu.clone();
                            rt_for_menu.spawn(async move {
                                vm_c.refresh_now().await;
                            });
                        }
                        MENU_SETTINGS_ID => {
                            vm_for_menu.set_is_settings_open(true);
                            flyout_for_menu.open_flyout(app_h, &vm_for_menu, true);
                            let _ = app_h.emit("state-changed", build_view_state_dto(&vm_for_menu));
                        }
                        MENU_QUIT_ID => {
                            app_h.exit(0);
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
                        if app_h
                            .get_webview_window("main")
                            .and_then(|w| w.is_visible().ok())
                            .unwrap_or(false)
                        {
                            let _ = app_h.emit("state-changed", build_view_state_dto(&vm_for_tray));
                        }
                    }
                })
                .build(app)?;

            sync_tray_visuals(&tray, &vm);

            // Push reactive ViewModel updates to the system tray (always) and WebView2 (when visible).
            let app_for_state = app_handle.clone();
            let vm_for_state = vm.clone();
            vm.set_on_state_changed(Some(Arc::new(move || {
                if let Some(t) = app_for_state.tray_by_id(TRAY_ID) {
                    sync_tray_visuals(&t, &vm_for_state);
                }
                if let Some(win) = app_for_state.get_webview_window("main") {
                    if win.is_visible().unwrap_or(false) {
                        let dto = build_view_state_dto(&vm_for_state);
                        let _ = app_for_state.emit("state-changed", dto);
                    }
                }
            })));

            // Start zero-packet route & power/theme watchers inside the Tokio runtime context.
            vm.start_monitoring();
            spawn_network_change_watcher(route_monitor.clone());

            let vm_clock = vm.clone();
            let rt_clock = rt_handle.clone();
            let app_theme = app_handle.clone();
            let vm_theme = vm.clone();
            spawn_power_and_system_broadcast_watcher(
                route_monitor,
                Arc::new(move || {
                    let _g = rt_clock.enter();
                    vm_clock.notify_system_clock_or_timezone_changed();
                }),
                Arc::new(move || {
                    if let Some(t) = app_theme.tray_by_id(TRAY_ID) {
                        sync_tray_visuals(&t, &vm_theme);
                    }
                    if let Some(win) = app_theme.get_webview_window("main") {
                        let is_dark = resolve_effective_dark(vm_theme.appearance());
                        apply_dwm_flyout_style(&win, is_dark);
                        sync_webview_background_color(&win, is_dark);
                        if win.is_visible().unwrap_or(false) {
                            let _ = app_theme.emit("state-changed", build_view_state_dto(&vm_theme));
                        }
                    }
                }),
            );

            // Optional deterministic smoke-test auto-exit (`MIFIBAR_SMOKE_EXIT_AFTER=1.5`).
            if let Ok(raw) = std::env::var("MIFIBAR_SMOKE_EXIT_AFTER") {
                if let Ok(secs) = raw.trim().parse::<f64>() {
                    if secs > 0.0 && secs.is_finite() {
                        let smoke_app = app_handle.clone();
                        rt_handle.spawn(async move {
                            tokio::time::sleep(Duration::from_secs_f64(secs)).await;
                            let _ = smoke_app.remove_tray_by_id(TRAY_ID);
                            smoke_app.exit(0);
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
