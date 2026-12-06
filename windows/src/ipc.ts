import { invoke } from "@tauri-apps/api/core";
import { listen, type UnlistenFn } from "@tauri-apps/api/event";
import type {
  AppAppearance,
  AppViewStateDto,
  MainTab,
  PresetAccent,
  SmsCounterInfo,
} from "./types";

/**
 * Pure Tauri IPC bridge — frontend NEVER makes direct HTTP requests to router gateways
 * and NEVER maintains polling timers or localStorage traffic ledgers.
 */
export const HostIpc = {
  webviewReady(): Promise<AppViewStateDto> {
    return invoke<AppViewStateDto>("webview_ready");
  },

  getViewState(): Promise<AppViewStateDto> {
    return invoke<AppViewStateDto>("get_view_state");
  },

  onStateChanged(handler: (state: AppViewStateDto) => void): Promise<UnlistenFn> {
    return listen<AppViewStateDto>("state-changed", (ev) => {
      handler(ev.payload);
    });
  },

  refreshNow(): Promise<void> {
    return invoke<void>("refresh_now");
  },

  selectTab(tab: MainTab): Promise<void> {
    return invoke<void>("select_tab", { tab });
  },

  setSettingsOpen(open: boolean): Promise<void> {
    return invoke<void>("set_settings_open", { open });
  },

  dismissToast(): Promise<void> {
    return invoke<void>("dismiss_toast");
  },

  setAppearance(mode: AppAppearance): Promise<void> {
    return invoke<void>("set_appearance", { mode });
  },

  selectPresetAccent(accent: PresetAccent): Promise<void> {
    return invoke<void>("select_preset_accent", { accent });
  },

  selectCustomAccent(hex: string): Promise<boolean> {
    return invoke<boolean>("select_custom_accent", { hex });
  },

  setAutoHide(enabled: boolean): Promise<void> {
    return invoke<void>("set_auto_hide", { enabled });
  },

  setLaunchAtLogin(enabled: boolean): Promise<boolean> {
    return invoke<boolean>("set_launch_at_login", { enabled });
  },

  dismissLoginItemBanner(): Promise<void> {
    return invoke<void>("dismiss_login_item_banner");
  },

  openStartupSettings(): Promise<void> {
    return invoke<void>("open_startup_settings");
  },

  saveLocalQuota(cardRaw: string, quotaGb: number, resetDay: number): Promise<boolean> {
    return invoke<boolean>("save_local_quota", { cardRaw, quotaGb, resetDay });
  },

  calibrateLocalUsage(cardRaw: string, usedGb: number): Promise<boolean> {
    return invoke<boolean>("calibrate_local_usage", { cardRaw, usedGb });
  },

  resetLocalUsage(cardRaw: string): Promise<boolean> {
    return invoke<boolean>("reset_local_usage", { cardRaw });
  },

  dismissTrafficGapWarning(cardRaw: string): Promise<boolean> {
    return invoke<boolean>("dismiss_traffic_gap_warning", { cardRaw });
  },

  showValidationToast(message: string): Promise<void> {
    return invoke<void>("show_validation_toast", { message });
  },

  checkHasSavedPassword(ip: string): Promise<boolean> {
    return invoke<boolean>("check_has_saved_password", { ip });
  },

  saveAndTestConnection(
    gatewayIp: string,
    credentialInput: string | null,
  ): Promise<boolean> {
    return invoke<boolean>("save_and_test_connection", {
      gatewayIp,
      credentialInput,
    });
  },

  clearSavedPassword(targetIp: string | null): Promise<void> {
    return invoke<void>("clear_saved_password", { targetIp });
  },

  clearConnectionFeedback(): Promise<void> {
    return invoke<void>("clear_connection_feedback");
  },

  setAllowUnverifiedWrites(enabled: boolean): Promise<void> {
    return invoke<void>("set_allow_unverified_writes", { enabled });
  },

  copyDiagnosticSnapshot(): Promise<void> {
    return invoke<void>("copy_diagnostic_snapshot");
  },

  checkForUpdates(): Promise<void> {
    return invoke<void>("check_for_updates");
  },

  installAvailableUpdate(): Promise<void> {
    return invoke<void>("install_available_update");
  },

  cancelUpdateDownload(): Promise<void> {
    return invoke<void>("cancel_update_download");
  },

  setAutoCheckUpdates(enabled: boolean): Promise<void> {
    return invoke<void>("set_auto_check_updates", { enabled });
  },

  setIncludePrereleaseUpdates(enabled: boolean): Promise<void> {
    return invoke<void>("set_include_prerelease_updates", { enabled });
  },

  openReleasePage(explicitUrl: string | null = null): Promise<void> {
    return invoke<void>("open_release_page", { explicitUrl });
  },

  openWebAdmin(): Promise<void> {
    return invoke<void>("open_web_admin");
  },

  openExternalUrl(url: string): Promise<void> {
    return invoke<void>("open_external_url", { url });
  },

  copyText(text: string, toast: string | null = null): Promise<void> {
    return invoke<void>("copy_text", { text, toast });
  },

  copyOtp(smsId: string, code: string): Promise<void> {
    return invoke<void>("copy_otp", { smsId, code });
  },

  setAsciiImeMode(suspended: boolean): Promise<void> {
    return invoke<void>("set_ascii_ime_mode", { suspended });
  },

  switchSim(cardRaw: string): Promise<boolean> {
    return invoke<boolean>("switch_sim", { cardRaw });
  },

  renameDevice(deviceId: string, newName: string): Promise<boolean> {
    return invoke<boolean>("rename_device", { deviceId, newName });
  },

  blockDevice(deviceId: string): Promise<boolean> {
    return invoke<boolean>("block_device", { deviceId });
  },

  unblockDevice(deviceId: string): Promise<boolean> {
    return invoke<boolean>("unblock_device", { deviceId });
  },

  markSmsRead(smsId: string): Promise<void> {
    return invoke<void>("mark_sms_read", { smsId });
  },

  markAllSmsRead(): Promise<boolean> {
    return invoke<boolean>("mark_all_sms_read");
  },

  deleteSms(smsId: string): Promise<boolean> {
    return invoke<boolean>("delete_sms", { smsId });
  },

  deleteOldestSms(limit: number): Promise<boolean> {
    return invoke<boolean>("delete_oldest_sms", { limit });
  },

  deleteAllReadSms(): Promise<boolean> {
    return invoke<boolean>("delete_all_read_sms");
  },

  updateSmsDraft(recipient: string, body: string): Promise<SmsCounterInfo> {
    return invoke<SmsCounterInfo>("update_sms_draft", { recipient, body });
  },

  previewSmsCounter(body: string): Promise<SmsCounterInfo> {
    return invoke<SmsCounterInfo>("preview_sms_counter", { body });
  },

  sendSms(recipient: string, body: string): Promise<boolean> {
    return invoke<boolean>("send_sms", { recipient, body });
  },

  quitApp(): Promise<void> {
    return invoke<void>("quit_app");
  },
};
