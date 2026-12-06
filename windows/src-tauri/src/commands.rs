use mifibar_core::{
    AppAppearance, AppUpdateState, AvailableRelease, BlockedDevice, ConnectedDevice, MainTab,
    MiFiViewModel, OverviewSnapshot, PlatformHooks, PresetAccent, SimCardOption, SimSlotScheme,
    SimTrafficSummary, SmsComposerHelper, SmsCounterInfo, SmsItem,
};
use serde::Serialize;
use tauri::{AppHandle, Manager, State, WebviewWindow};

use crate::win_platform::tray_flyout::{
    apply_dwm_flyout_style, resolve_effective_dark, FlyoutController,
};
use crate::win_platform::webview_tune::{set_ascii_ime_suspended, sync_webview_background_color};
use crate::win_platform::WinPlatformHooks;

pub struct ManagedAppState {
    pub vm: MiFiViewModel,
    pub flyout: FlyoutController,
    pub hooks: WinPlatformHooks,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SimCardSlotDto {
    pub raw_value: String,
    pub short_title: String,
    pub full_title: String,
    #[serde(rename = "isBuiltInESIM")]
    pub is_built_in_esim: bool,
    pub cycle_used_label: String,
    pub traffic: SimTrafficSummary,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReleaseDto {
    pub version: String,
    pub tag_name: String,
    pub release_notes: String,
    pub html_url: String,
    pub is_prerelease: bool,
}

impl From<&AvailableRelease> for ReleaseDto {
    fn from(rel: &AvailableRelease) -> Self {
        Self {
            version: rel.version.clone(),
            tag_name: rel.tag_name.clone(),
            release_notes: rel.release_notes.clone(),
            html_url: rel.html_url.clone(),
            is_prerelease: rel.is_prerelease,
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateStateDto {
    pub kind: &'static str,
    pub checked_version: Option<String>,
    pub progress: Option<f64>,
    pub message: Option<String>,
    pub release: Option<ReleaseDto>,
}

impl From<&AppUpdateState> for UpdateStateDto {
    fn from(st: &AppUpdateState) -> Self {
        match st {
            AppUpdateState::Idle => Self {
                kind: "idle",
                checked_version: None,
                progress: None,
                message: None,
                release: None,
            },
            AppUpdateState::Checking => Self {
                kind: "checking",
                checked_version: None,
                progress: None,
                message: None,
                release: None,
            },
            AppUpdateState::UpToDate { checked_version } => Self {
                kind: "upToDate",
                checked_version: Some(checked_version.clone()),
                progress: None,
                message: None,
                release: None,
            },
            AppUpdateState::Available(rel) => Self {
                kind: "available",
                checked_version: None,
                progress: None,
                message: None,
                release: Some(ReleaseDto::from(rel)),
            },
            AppUpdateState::Downloading { release, progress } => Self {
                kind: "downloading",
                checked_version: None,
                progress: Some(*progress),
                message: None,
                release: Some(ReleaseDto::from(release)),
            },
            AppUpdateState::Verifying(rel) => Self {
                kind: "verifying",
                checked_version: None,
                progress: None,
                message: None,
                release: Some(ReleaseDto::from(rel)),
            },
            AppUpdateState::Installing(rel) => Self {
                kind: "installing",
                checked_version: None,
                progress: None,
                message: None,
                release: Some(ReleaseDto::from(rel)),
            },
            AppUpdateState::Failed {
                message,
                fallback_release,
            } => Self {
                kind: "failed",
                checked_version: None,
                progress: None,
                message: Some(message.clone()),
                release: fallback_release.as_ref().map(ReleaseDto::from),
            },
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AppViewStateDto {
    pub appearance: AppAppearance,
    pub effective_dark: bool,
    pub preset_accent: PresetAccent,
    pub custom_accent_hex: Option<String>,
    pub resolved_accent_hex: String,
    #[serde(rename = "gatewayIP")]
    pub gateway_ip: String,
    pub has_saved_password: bool,
    pub launch_at_login: bool,
    pub needs_login_item_approval: bool,
    pub auto_hide_when_disconnected: bool,
    pub auto_check_updates: bool,
    pub include_prerelease_updates: bool,
    pub allow_unverified_zte_writes: bool,
    pub is_exporting_diagnostic: bool,

    pub selected_tab: MainTab,
    pub is_settings_open: bool,
    pub is_online: bool,
    pub is_connecting: bool,
    pub is_on_target_network: bool,
    pub is_initial_bootstrap_pending: bool,
    pub is_write_busy: bool,
    pub switching_target_sim: Option<SimCardOption>,

    pub snapshot: Option<OverviewSnapshot>,
    pub current_sim_slot_scheme: SimSlotScheme,
    pub supports_sim_switching: bool,
    pub preferred_quota_sim: SimCardOption,
    pub card_details: Vec<SimCardSlotDto>,
    pub active_traffic: SimTrafficSummary,
    #[serde(rename = "totalTodayTrafficUsedGB")]
    pub total_today_traffic_used_gb: f64,
    #[serde(rename = "totalTrafficUsedGB")]
    pub total_traffic_used_gb: f64,
    pub last_offline_traffic_hint: String,

    pub online_devices: Vec<ConnectedDevice>,
    pub blocked_devices: Vec<BlockedDevice>,
    pub acl_mode: String,

    pub sms_items: Vec<SmsItem>,
    pub sms_used_count: usize,
    pub sms_total_capacity: usize,
    pub unread_sms_list_count: usize,
    pub deletable_sms_count: usize,
    pub oldest_20_deletable_count: usize,
    pub sms_draft_recipient: String,
    pub sms_draft_body: String,
    pub sms_counter: SmsCounterInfo,

    pub toast_text: Option<String>,
    pub toast_shows_open_settings: bool,
    pub connection_feedback_text: Option<String>,
    pub connection_feedback_is_error: bool,
    pub footer_status_text: String,

    pub app_version: String,
    pub can_perform_in_place_update: bool,
    pub has_available_update_badge: bool,
    pub update_state: UpdateStateDto,
}

pub fn build_view_state_dto(vm: &MiFiViewModel) -> AppViewStateDto {
    let appearance = vm.appearance();
    let effective_dark = resolve_effective_dark(appearance);
    let preset_accent = vm.preset_accent();
    let custom_accent_hex = vm.custom_accent_hex();
    let resolved_accent_hex = custom_accent_hex.clone().unwrap_or_else(|| {
        if effective_dark {
            preset_accent.dark_hex().to_string()
        } else {
            preset_accent.light_hex().to_string()
        }
    });

    let gateway_ip = vm.gateway_ip();
    let has_saved_password = vm.has_saved_password(&gateway_ip);
    let snapshot = vm.snapshot();
    let scheme = vm.current_sim_slot_scheme();
    let supported_cards = vm.supported_cards();
    let supports_sim_switching = vm.supports_sim_switching();
    let preferred_quota_sim = vm.preferred_quota_sim();

    let mut card_details = Vec::with_capacity(supported_cards.len());
    for card in &supported_cards {
        let traffic = vm.traffic_summary(Some(*card));
        let cycle_used_label = traffic.cycle_used_label().to_string();
        card_details.push(SimCardSlotDto {
            raw_value: card.raw_value().to_string(),
            short_title: card.short_title_for(scheme).to_string(),
            full_title: card.full_title_for(scheme).to_string(),
            is_built_in_esim: card.is_built_in_esim_for(scheme),
            cycle_used_label,
            traffic,
        });
    }

    let active_sim = snapshot.as_ref().and_then(|s| s.active_sim);
    let active_traffic = vm.traffic_summary(active_sim);
    let sms_draft_recipient = vm.sms_draft_recipient();
    let sms_draft_body = vm.sms_draft_body();
    let sms_counter = SmsComposerHelper::counter_info(&sms_draft_body);
    let unread_sms_list_count = vm.unread_sms_items().len();
    let deletable_sms_count = vm.non_unread_sms_items().len();
    let oldest_20_deletable_count = vm.oldest_non_unread_sms_items(20).len();
    let update_state_raw = vm.update_state();

    AppViewStateDto {
        appearance,
        effective_dark,
        preset_accent,
        custom_accent_hex,
        resolved_accent_hex,
        gateway_ip,
        has_saved_password,
        launch_at_login: vm.launch_at_login(),
        needs_login_item_approval: vm.needs_login_item_approval(),
        auto_hide_when_disconnected: vm.auto_hide_when_disconnected(),
        auto_check_updates: vm.auto_check_updates(),
        include_prerelease_updates: vm.include_prerelease_updates(),
        allow_unverified_zte_writes: vm.allow_unverified_zte_writes(),
        is_exporting_diagnostic: vm.is_exporting_diagnostic(),

        selected_tab: vm.selected_tab(),
        is_settings_open: vm.is_settings_open(),
        is_online: vm.is_online(),
        is_connecting: vm.is_connecting(),
        is_on_target_network: vm.is_on_target_network(),
        is_initial_bootstrap_pending: vm.is_initial_bootstrap_pending(),
        is_write_busy: vm.is_write_busy(),
        switching_target_sim: vm.switching_target_sim(),

        snapshot,
        current_sim_slot_scheme: scheme,
        supports_sim_switching,
        preferred_quota_sim,
        card_details,
        active_traffic,
        total_today_traffic_used_gb: vm.total_today_traffic_used_gb(),
        total_traffic_used_gb: vm.total_traffic_used_gb(),
        last_offline_traffic_hint: vm.last_offline_traffic_hint(),

        online_devices: vm.online_devices(),
        blocked_devices: vm.blocked_devices(),
        acl_mode: vm.acl_mode(),

        sms_items: vm.sms_items(),
        sms_used_count: vm.sms_used_count(),
        sms_total_capacity: vm.sms_total_capacity(),
        unread_sms_list_count,
        deletable_sms_count,
        oldest_20_deletable_count,
        sms_draft_recipient,
        sms_draft_body,
        sms_counter,

        toast_text: vm.toast_text(),
        toast_shows_open_settings: vm.toast_shows_open_settings(),
        connection_feedback_text: vm.connection_feedback_text(),
        connection_feedback_is_error: vm.connection_feedback_is_error(),
        footer_status_text: vm.footer_status_text(),

        app_version: vm.current_app_version(),
        can_perform_in_place_update: vm.can_perform_in_place_update(),
        has_available_update_badge: vm.has_available_update_badge(),
        update_state: UpdateStateDto::from(&update_state_raw),
    }
}

#[tauri::command]
pub fn webview_ready(app: AppHandle, state: State<'_, ManagedAppState>) -> AppViewStateDto {
    state.flyout.mark_frontend_ready(&app, &state.vm);
    build_view_state_dto(&state.vm)
}

#[tauri::command]
pub fn get_view_state(state: State<'_, ManagedAppState>) -> AppViewStateDto {
    build_view_state_dto(&state.vm)
}

#[tauri::command]
pub async fn refresh_now(state: State<'_, ManagedAppState>) -> Result<(), String> {
    state.vm.refresh_now().await;
    Ok(())
}

#[tauri::command]
pub fn select_tab(tab: MainTab, state: State<'_, ManagedAppState>) {
    state.vm.set_selected_tab(tab);
}

#[tauri::command]
pub fn set_settings_open(open: bool, state: State<'_, ManagedAppState>) {
    state.vm.set_is_settings_open(open);
}

#[tauri::command]
pub fn dismiss_toast(state: State<'_, ManagedAppState>) {
    state.vm.clear_toast();
}

#[tauri::command]
pub fn set_appearance(
    mode: AppAppearance,
    app: AppHandle,
    state: State<'_, ManagedAppState>,
) {
    state.vm.set_appearance(mode);
    if let Some(window) = app.get_webview_window("main") {
        let is_dark = resolve_effective_dark(mode);
        apply_dwm_flyout_style(&window, is_dark);
        sync_webview_background_color(&window, is_dark);
    }
}

#[tauri::command]
pub fn select_preset_accent(accent: PresetAccent, state: State<'_, ManagedAppState>) {
    state.vm.select_preset_accent(accent);
}

#[tauri::command]
pub fn select_custom_accent(hex: String, state: State<'_, ManagedAppState>) -> bool {
    let trimmed = hex.trim().strip_prefix('#').unwrap_or(hex.trim());
    if trimmed.len() != 6 || !trimmed.bytes().all(|b| b.is_ascii_hexdigit()) {
        return false;
    }
    state.vm.select_custom_accent(trimmed);
    true
}

#[tauri::command]
pub fn set_auto_hide(enabled: bool, state: State<'_, ManagedAppState>) {
    state.vm.set_auto_hide(enabled);
}

#[tauri::command]
pub fn set_launch_at_login(enabled: bool, state: State<'_, ManagedAppState>) -> bool {
    state.vm.set_launch_at_login(enabled)
}

#[tauri::command]
pub fn dismiss_login_item_banner(state: State<'_, ManagedAppState>) {
    state.vm.dismiss_login_item_approval_banner();
}

#[tauri::command]
pub fn open_startup_settings(state: State<'_, ManagedAppState>) {
    state.vm.open_login_items_system_settings();
}

#[tauri::command]
pub fn save_local_quota(
    card_raw: String,
    quota_gb: f64,
    reset_day: i32,
    state: State<'_, ManagedAppState>,
) -> bool {
    let Some(card) = SimCardOption::from_raw(card_raw.trim()) else {
        return false;
    };
    state.vm.save_local_quota(card, quota_gb, reset_day);
    true
}

#[tauri::command]
pub fn calibrate_local_usage(
    card_raw: String,
    used_gb: f64,
    state: State<'_, ManagedAppState>,
) -> bool {
    let Some(card) = SimCardOption::from_raw(card_raw.trim()) else {
        return false;
    };
    state.vm.calibrate_local_usage(card, used_gb);
    true
}

#[tauri::command]
pub fn reset_local_usage(card_raw: String, state: State<'_, ManagedAppState>) -> bool {
    let Some(card) = SimCardOption::from_raw(card_raw.trim()) else {
        return false;
    };
    state.vm.reset_local_usage(card);
    true
}

#[tauri::command]
pub fn show_validation_toast(message: String, state: State<'_, ManagedAppState>) {
    state.vm.show_toast(message, false, None);
}

#[tauri::command]
pub fn check_has_saved_password(ip: String, state: State<'_, ManagedAppState>) -> bool {
    state.vm.has_saved_password(&ip)
}

#[tauri::command]
pub async fn save_and_test_connection(
    gateway_ip: String,
    credential_input: Option<String>,
    state: State<'_, ManagedAppState>,
) -> Result<bool, String> {
    Ok(state
        .vm
        .save_and_test_connection(&gateway_ip, credential_input.as_deref())
        .await)
}

#[tauri::command]
pub fn clear_saved_password(target_ip: Option<String>, state: State<'_, ManagedAppState>) {
    state.vm.clear_saved_password(target_ip.as_deref());
}

#[tauri::command]
pub fn clear_connection_feedback(state: State<'_, ManagedAppState>) {
    state.vm.clear_connection_feedback();
}

#[tauri::command]
pub fn set_allow_unverified_writes(enabled: bool, state: State<'_, ManagedAppState>) {
    state.vm.set_allow_unverified_zte_writes(enabled);
}

#[tauri::command]
pub async fn copy_diagnostic_snapshot(state: State<'_, ManagedAppState>) -> Result<(), String> {
    state.vm.copy_diagnostic_snapshot().await;
    Ok(())
}

#[tauri::command]
pub async fn check_for_updates(state: State<'_, ManagedAppState>) -> Result<(), String> {
    state.vm.check_for_updates().await;
    Ok(())
}

#[tauri::command]
pub async fn install_available_update(state: State<'_, ManagedAppState>) -> Result<(), String> {
    state.vm.install_available_update().await;
    Ok(())
}

#[tauri::command]
pub fn cancel_update_download(state: State<'_, ManagedAppState>) {
    state.vm.cancel_update_download();
}

#[tauri::command]
pub fn set_auto_check_updates(enabled: bool, state: State<'_, ManagedAppState>) {
    state.vm.set_auto_check_updates(enabled);
}

#[tauri::command]
pub fn set_include_prerelease_updates(enabled: bool, state: State<'_, ManagedAppState>) {
    state.vm.set_include_prerelease_updates(enabled);
}

#[tauri::command]
pub fn open_release_page(explicit_url: Option<String>, state: State<'_, ManagedAppState>) {
    state.vm.open_update_release_page(explicit_url.as_deref());
}

#[tauri::command]
pub fn open_web_admin(state: State<'_, ManagedAppState>) {
    state.vm.open_web_admin();
}

#[tauri::command]
pub fn open_external_url(url: String, state: State<'_, ManagedAppState>) {
    state.vm.open_external_url(&url);
}

#[tauri::command]
pub fn copy_text(text: String, toast: Option<String>, state: State<'_, ManagedAppState>) {
    state.hooks.copy_to_clipboard(&text);
    if let Some(msg) = toast.filter(|m| !m.is_empty()) {
        state.vm.show_toast(msg, false, None);
    }
}

#[tauri::command]
pub async fn copy_otp(
    sms_id: String,
    code: String,
    state: State<'_, ManagedAppState>,
) -> Result<(), String> {
    if let Some(item) = state.vm.sms_items().into_iter().find(|s| s.id == sms_id) {
        state.vm.copy_otp(&item, &code).await;
    } else {
        state.hooks.copy_to_clipboard(&code);
        state.vm.show_toast(format!("已复制验证码 {code}"), false, None);
    }
    Ok(())
}

#[tauri::command]
pub fn set_ascii_ime_mode(suspended: bool, window: WebviewWindow) {
    set_ascii_ime_suspended(&window, suspended);
}

#[tauri::command]
pub async fn switch_sim(card_raw: String, state: State<'_, ManagedAppState>) -> Result<bool, String> {
    let Some(card) = SimCardOption::from_raw(card_raw.trim()) else {
        return Ok(false);
    };
    Ok(state.vm.switch_sim(card).await)
}

#[tauri::command]
pub async fn rename_device(
    device_id: String,
    new_name: String,
    state: State<'_, ManagedAppState>,
) -> Result<bool, String> {
    let Some(dev) = state
        .vm
        .online_devices()
        .into_iter()
        .find(|d| d.id == device_id)
    else {
        return Ok(false);
    };
    Ok(state.vm.rename_device(&dev, &new_name).await)
}

#[tauri::command]
pub async fn block_device(
    device_id: String,
    state: State<'_, ManagedAppState>,
) -> Result<bool, String> {
    let Some(dev) = state
        .vm
        .online_devices()
        .into_iter()
        .find(|d| d.id == device_id)
    else {
        return Ok(false);
    };
    Ok(state.vm.block_device(&dev).await)
}

#[tauri::command]
pub async fn unblock_device(
    device_id: String,
    state: State<'_, ManagedAppState>,
) -> Result<bool, String> {
    let Some(dev) = state
        .vm
        .blocked_devices()
        .into_iter()
        .find(|d| d.id == device_id)
    else {
        return Ok(false);
    };
    Ok(state.vm.unblock_device(&dev).await)
}

#[tauri::command]
pub async fn mark_sms_read(sms_id: String, state: State<'_, ManagedAppState>) -> Result<(), String> {
    if let Some(item) = state.vm.sms_items().into_iter().find(|s| s.id == sms_id) {
        state.vm.mark_sms_read(&item).await;
    }
    Ok(())
}

#[tauri::command]
pub async fn mark_all_sms_read(state: State<'_, ManagedAppState>) -> Result<bool, String> {
    Ok(state.vm.mark_all_sms_read().await)
}

#[tauri::command]
pub async fn delete_sms(sms_id: String, state: State<'_, ManagedAppState>) -> Result<bool, String> {
    let Some(item) = state.vm.sms_items().into_iter().find(|s| s.id == sms_id) else {
        return Ok(false);
    };
    Ok(state.vm.delete_sms(&item).await)
}

#[tauri::command]
pub async fn delete_oldest_sms(
    limit: usize,
    state: State<'_, ManagedAppState>,
) -> Result<bool, String> {
    let targets = state.vm.oldest_non_unread_sms_items(limit);
    Ok(state.vm.delete_sms_batch(&targets).await)
}

#[tauri::command]
pub async fn delete_all_read_sms(state: State<'_, ManagedAppState>) -> Result<bool, String> {
    let targets = state.vm.non_unread_sms_items();
    Ok(state.vm.delete_sms_batch(&targets).await)
}

#[tauri::command]
pub fn update_sms_draft(
    recipient: String,
    body: String,
    state: State<'_, ManagedAppState>,
) -> SmsCounterInfo {
    state.vm.set_sms_draft_recipient(recipient);
    state.vm.set_sms_draft_body(&body);
    SmsComposerHelper::counter_info(&body)
}

#[tauri::command]
pub fn preview_sms_counter(body: String) -> SmsCounterInfo {
    SmsComposerHelper::counter_info(&body)
}

#[tauri::command]
pub async fn send_sms(
    recipient: String,
    body: String,
    state: State<'_, ManagedAppState>,
) -> Result<bool, String> {
    Ok(state.vm.send_sms(&recipient, &body).await)
}

#[tauri::command]
pub fn quit_app(app: AppHandle) {
    app.exit(0);
}
