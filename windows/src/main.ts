import "./styles/theme.css";
import {
  renderBottomStatusBar,
  renderOfflineGateView,
  renderReadAuthGateView,
  renderSegmentedTabBar,
  renderToastOverlay,
  renderTopHeaderBar,
} from "./components/chrome";
import { installGlobalInputGuards, isElementComposing } from "./components/inputs";
import {
  installOverlayScrollbarGuards,
  isScrollbarDragging,
  isWheelScrolling,
  syncOverlayScrollbars,
} from "./components/scrollbar";
import { HostIpc } from "./ipc";
import type {
  AppAppearance,
  AppViewStateDto,
  MainTab,
  PresetAccent,
  SimCardRaw,
} from "./types";
import {
  renderDevicesView,
  type DevicesUiState,
  validateDeviceNameClient,
} from "./views/DevicesView";
import { renderOverviewView } from "./views/OverviewView";
import {
  renderSettingsView,
  type SettingsUiState,
} from "./views/SettingsView";
import {
  renderSimSwitchView,
  type SimSwitchUiState,
} from "./views/SimSwitchView";
import {
  normalizeSmsRecipient,
  renderSmsView,
  type SmsUiState,
} from "./views/SmsView";

const appRoot = document.getElementById("app") as HTMLElement;

let currentState: AppViewStateDto | null = null;
let deferredStateWhileComposing: AppViewStateDto | null = null;
let deferredStateWhilePressed: AppViewStateDto | null = null;
let isPointerDownOnAction = false;
let isManualRefreshing = false;
let copyOtpGeneration = 0;

const devicesUi: DevicesUiState = {
  filterMode: "online",
  editingDeviceId: null,
  renameDraft: "",
  renameError: null,
  confirmBlockId: null,
  confirmUnblockId: null,
};

const smsUi: SmsUiState = {
  isComposeOpen: false,
  isConfirmingSend: false,
  isCleanupOpen: false,
  pendingCleanupMode: null,
  confirmDeleteId: null,
  copiedSmsId: null,
};

const simUi: SimSwitchUiState = {
  pendingCardRaw: null,
};

const settingsUi: SettingsUiState = {
  isCustomColorOpen: false,
  customHexDraft: "",
  customHexInvalid: false,
  selectedQuotaSim: null,
  quotaGbDraft: "0",
  resetDayDraft: "1",
  isQuotaDraftInitializedForSim: null,
  isCalibrateOpen: false,
  calibrateGbDraft: "0.00",
  isConfirmingZeroReset: false,
  gatewayIpDraft: "192.168.0.1",
  isGatewayDraftInitialized: false,
  credDraft: "",
  isCredVisible: false,
  isTestingConnection: false,
  hasSavedCredForDraftIp: false,
  isConfirmingClearCred: false,
};

function openSettingsWithFreshDrafts(): void {
  settingsUi.isGatewayDraftInitialized = false;
  settingsUi.selectedQuotaSim = null;
  settingsUi.isQuotaDraftInitializedForSim = null;
  settingsUi.credDraft = "";
  settingsUi.isCredVisible = false;
  settingsUi.isConfirmingClearCred = false;
  settingsUi.isCustomColorOpen = false;
  settingsUi.customHexInvalid = false;
  settingsUi.isCalibrateOpen = false;
  settingsUi.isConfirmingZeroReset = false;
  void HostIpc.clearConnectionFeedback();
  if (currentState) {
    currentState.connectionFeedbackText = null;
    currentState.isSettingsOpen = true;
    renderApp();
  }
  void HostIpc.setSettingsOpen(true);
}

function hexToRgb(hex: string): [number, number, number] {
  const clean = hex.replace(/^#/, "");
  if (clean.length !== 6) return [79, 70, 229];
  const n = Number.parseInt(clean, 16);
  if (Number.isNaN(n)) return [79, 70, 229];
  return [(n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff];
}

/** WCAG 2.x relative luminance (`L > 0.42` -> `#111827`, else `#FFFFFF`). */
function computeOnAccentHex(r: number, g: number, b: number): string {
  const lin = (v: number) => {
    const c = v / 255;
    return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
  };
  const lum = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
  return lum > 0.42 ? "#111827" : "#FFFFFF";
}

function applyThemeVariables(state: AppViewStateDto): void {
  const root = document.documentElement;
  const theme = state.effectiveDark ? "dark" : "light";
  root.dataset.theme = theme;
  root.style.backgroundColor = state.effectiveDark ? "#16171B" : "#F4F5F7";
  try {
    window.sessionStorage.setItem(
      "mifibar.theme.dark",
      state.effectiveDark ? "1" : "0",
    );
  } catch {
    // Ignore storage errors.
  }

  const [r, g, b] = hexToRgb(state.resolvedAccentHex);
  const softAlpha = state.effectiveDark ? 0.18 : 0.12;
  const softHoverAlpha = state.effectiveDark ? 0.26 : 0.18;
  const borderAlpha = state.effectiveDark ? 0.45 : 0.32;
  const focusAlpha = state.effectiveDark ? 0.28 : 0.18;

  root.style.setProperty("--accent", state.resolvedAccentHex);
  root.style.setProperty("--on-accent", computeOnAccentHex(r, g, b));
  root.style.setProperty("--accent-soft", `rgba(${r}, ${g}, ${b}, ${softAlpha})`);
  root.style.setProperty(
    "--accent-soft-hover",
    `rgba(${r}, ${g}, ${b}, ${softHoverAlpha})`,
  );
  root.style.setProperty(
    "--accent-border",
    `rgba(${r}, ${g}, ${b}, ${borderAlpha})`,
  );
  root.style.setProperty("--focus-ring", `rgba(${r}, ${g}, ${b}, ${focusAlpha})`);
}

function renderMainShell(state: AppViewStateDto): string {
  const snap = state.snapshot;
  const isWarmBootstrapping = state.isInitialBootstrapPending && snap !== null;
  const showOfflineGate =
    !state.isOnline &&
    state.switchingTargetSim === null &&
    !isWarmBootstrapping;

  let bodyHtml: string;
  let showTabs = false;
  let toastHtml = "";
  if (showOfflineGate) {
    bodyHtml = renderOfflineGateView(state);
  } else if (snap?.isLockedAwaitingReadPassword) {
    bodyHtml = renderReadAuthGateView(state);
    toastHtml = renderToastOverlay(state, false);
  } else {
    showTabs = true;
    toastHtml = renderToastOverlay(state, true);
    switch (state.selectedTab) {
      case "devices":
        bodyHtml = renderDevicesView(state, devicesUi);
        break;
      case "sms":
        bodyHtml = renderSmsView(state, smsUi);
        break;
      case "sim":
        bodyHtml = renderSimSwitchView(state, simUi);
        break;
      default:
        bodyHtml = renderOverviewView(state);
        break;
    }
  }

  return `
    <div class="shell-root">
      ${renderTopHeaderBar(state, isManualRefreshing)}
      ${showTabs ? renderSegmentedTabBar(state) : ""}
      <main class="shell-body">
        ${bodyHtml}
        ${toastHtml}
      </main>
      ${renderBottomStatusBar(state.footerStatusText)}
    </div>
  `;
}

function renderApp(nextState?: AppViewStateDto): void {
  if (nextState) {
    currentState = nextState;
  }
  const state = currentState;
  if (!state) return;

  // Never tear down an input currently mid-Pinyin composition,
  // and never replace DOM nodes between pointerdown and pointerup on a button or scrollbar!
  const activeEl = document.activeElement;
  if (activeEl instanceof HTMLElement && isElementComposing(activeEl)) {
    deferredStateWhileComposing = state;
    return;
  }
  if (
    (isPointerDownOnAction || isScrollbarDragging() || isWheelScrolling()) &&
    nextState
  ) {
    deferredStateWhilePressed = state;
    return;
  }

  // Reconcile transient UI guards with latest backend state.
  if (state.switchingTargetSim !== null) {
    simUi.pendingCardRaw = null;
  }
  if (
    state.snapshot?.activeSim &&
    simUi.pendingCardRaw === state.snapshot.activeSim
  ) {
    simUi.pendingCardRaw = null;
  }
  const activeSlot = state.cardDetails.find(
    (c) => c.rawValue === state.snapshot?.activeSim,
  );
  if (activeSlot?.isBuiltInESIM) {
    smsUi.isComposeOpen = false;
    smsUi.isConfirmingSend = false;
  }
  if (state.smsItems.length === 0) {
    smsUi.isCleanupOpen = false;
    smsUi.pendingCleanupMode = null;
  }
  if (state.deletableSmsCount === 0) {
    smsUi.pendingCleanupMode = null;
  }

  applyThemeVariables(state);

  let focusId: string | null = null;
  let selStart: number | null = null;
  let selEnd: number | null = null;
  let activeDraftVal: string | null = null;
  if (
    (activeEl instanceof HTMLInputElement ||
      activeEl instanceof HTMLTextAreaElement) &&
    activeEl.id
  ) {
    focusId = activeEl.id;
    activeDraftVal = activeEl.value;
    try {
      selStart = activeEl.selectionStart;
      selEnd = activeEl.selectionEnd;
    } catch {
      selStart = null;
      selEnd = null;
    }
  }

  const nextHtml = state.isSettingsOpen
    ? renderSettingsView(state, settingsUi)
    : renderMainShell(state);

  patchAppDomPreservingScroll(appRoot, nextHtml);
  syncOverlayScrollbars(appRoot);

  if (focusId) {
    const restored = document.getElementById(focusId);
    if (
      restored instanceof HTMLInputElement ||
      restored instanceof HTMLTextAreaElement
    ) {
      if (activeDraftVal !== null && restored.value !== activeDraftVal) {
        restored.value = activeDraftVal;
      }
      restored.focus({ preventScroll: true });
      if (selStart !== null && selEnd !== null) {
        try {
          restored.setSelectionRange(selStart, selEnd);
        } catch {
          // Ignore non-selectable input types.
        }
      }
    }
  }
}

async function handleCommittedInput(
  el: HTMLInputElement | HTMLTextAreaElement,
): Promise<void> {
  const field = el.dataset.field;
  if (!field) return;

  switch (field) {
    case "custom-hex":
      settingsUi.customHexDraft = el.value;
      settingsUi.customHexInvalid = false;
      renderApp();
      break;
    case "quota-gb":
      settingsUi.quotaGbDraft = el.value;
      renderApp();
      break;
    case "reset-day":
      settingsUi.resetDayDraft = el.value;
      renderApp();
      break;
    case "calibrate-gb":
      settingsUi.calibrateGbDraft = el.value;
      break;
    case "gateway-ip": {
      settingsUi.gatewayIpDraft = el.value;
      settingsUi.isConfirmingClearCred = false;
      void HostIpc.clearConnectionFeedback();
      const hasSaved = await HostIpc.checkHasSavedPassword(el.value.trim());
      settingsUi.hasSavedCredForDraftIp = hasSaved;
      renderApp();
      break;
    }
    case "router-cred":
      settingsUi.credDraft = el.value;
      void HostIpc.clearConnectionFeedback();
      break;
    case "device-rename":
      devicesUi.renameDraft = el.value;
      if (devicesUi.renameError) {
        devicesUi.renameError = null;
        renderApp();
      }
      break;
    case "sms-recipient":
    case "sms-body": {
      const rcpt =
        (document.getElementById("sms-recipient-input") as HTMLInputElement | null)
          ?.value ??
        currentState?.smsDraftRecipient ??
        "";
      const body =
        (document.getElementById("sms-body-textarea") as HTMLTextAreaElement | null)
          ?.value ??
        currentState?.smsDraftBody ??
        "";
      smsUi.isConfirmingSend = false;
      const counter = await HostIpc.updateSmsDraft(rcpt, body);
      if (currentState) {
        currentState.smsDraftRecipient = rcpt;
        currentState.smsDraftBody = body;
        currentState.smsCounter = counter;
      }
      const label = document.getElementById("sms-counter-label");
      if (label) {
        label.textContent = `${counter.codeUnits} / ${counter.currentCap} 字符 (${counter.parts} 条)`;
        label.style.color = counter.isOverLimit ? "var(--red)" : "var(--muted)";
      }
      break;
    }
    default:
      break;
  }

  if (deferredStateWhileComposing) {
    const pending = deferredStateWhileComposing;
    deferredStateWhileComposing = null;
    renderApp(pending);
  }
}

function dispatchAction(action: string, dataset: DOMStringMap): void {
  switch (action) {
    case "refresh-now": {
      if (isManualRefreshing) return;
      isManualRefreshing = true;
      renderApp();
      const started = performance.now();
      void HostIpc.refreshNow().finally(() => {
        const elapsed = performance.now() - started;
        const rem = (680 - (elapsed % 680)) % 680;
        window.setTimeout(() => {
          isManualRefreshing = false;
          renderApp();
        }, rem);
      });
      break;
    }
    case "open-web-admin":
      void HostIpc.openWebAdmin();
      break;
    case "open-settings":
      openSettingsWithFreshDrafts();
      break;
    case "close-settings":
      if (currentState) {
        currentState.isSettingsOpen = false;
        renderApp();
      }
      void HostIpc.setSettingsOpen(false);
      break;
    case "select-tab": {
      const tab = dataset.tab as MainTab | undefined;
      if (tab) {
        if (currentState) {
          currentState.selectedTab = tab;
          renderApp();
        }
        void HostIpc.selectTab(tab);
      }
      break;
    }
    case "quit-app":
      void HostIpc.quitApp();
      break;

    // Appearance & Accent
    case "set-appearance": {
      const mode = dataset.mode as AppAppearance | undefined;
      if (mode) void HostIpc.setAppearance(mode);
      break;
    }
    case "select-preset-accent": {
      const accent = dataset.accent as PresetAccent | undefined;
      if (accent) {
        settingsUi.isCustomColorOpen = false;
        settingsUi.customHexInvalid = false;
        void HostIpc.selectPresetAccent(accent);
      }
      break;
    }
    case "toggle-custom-color":
      if (!settingsUi.isCustomColorOpen && currentState) {
        settingsUi.customHexDraft =
          currentState.customAccentHex || currentState.resolvedAccentHex;
      }
      settingsUi.isCustomColorOpen = !settingsUi.isCustomColorOpen;
      settingsUi.customHexInvalid = false;
      renderApp();
      break;
    case "pick-inline-hex": {
      const hex = dataset.hex;
      if (hex) {
        settingsUi.customHexDraft = hex;
        settingsUi.customHexInvalid = false;
        void HostIpc.selectCustomAccent(hex);
      }
      break;
    }
    case "apply-custom-hex": {
      const cleaned = settingsUi.customHexDraft.trim().replace(/^#/, "");
      if (!/^[0-9A-Fa-f]{6}$/.test(cleaned)) {
        settingsUi.customHexInvalid = true;
        renderApp();
      } else {
        const normalized = `#${cleaned.toUpperCase()}`;
        settingsUi.customHexDraft = normalized;
        settingsUi.customHexInvalid = false;
        settingsUi.isCustomColorOpen = false;
        void HostIpc.selectCustomAccent(normalized);
      }
      break;
    }

    // Local Quota & Calibration
    case "select-quota-sim": {
      const card = dataset.card as SimCardRaw | undefined;
      if (card) {
        settingsUi.selectedQuotaSim = card;
        settingsUi.isQuotaDraftInitializedForSim = null;
        settingsUi.isCalibrateOpen = false;
        renderApp();
      }
      break;
    }
    case "save-quota": {
      const card =
        settingsUi.selectedQuotaSim ?? currentState?.preferredQuotaSim ?? "11";
      const trimmedQ = settingsUi.quotaGbDraft.trim();
      const q = trimmedQ === "" ? 0 : Number(trimmedQ);
      const trimmedD = settingsUi.resetDayDraft.trim();
      const d = trimmedD === "" ? 1 : Number(trimmedD);
      if (!Number.isFinite(q) || q < 0 || q > 999999) {
        void HostIpc.showValidationToast(
          "请输入合法的月套餐额度（纯数字 GB，0 为不限）",
        );
        return;
      }
      if (!Number.isInteger(d) || d < 1 || d > 28) {
        void HostIpc.showValidationToast("清零日需为 1 至 28 之间的整数");
        return;
      }
      settingsUi.isQuotaDraftInitializedForSim = null;
      void HostIpc.saveLocalQuota(card, q, d);
      break;
    }
    case "toggle-calibrate": {
      settingsUi.isCalibrateOpen = !settingsUi.isCalibrateOpen;
      settingsUi.isConfirmingZeroReset = false;
      if (settingsUi.isCalibrateOpen && currentState) {
        const slot = currentState.cardDetails.find(
          (c) => c.rawValue === settingsUi.selectedQuotaSim,
        );
        if (slot) {
          settingsUi.calibrateGbDraft = slot.traffic.usedGB.toFixed(2);
        }
      }
      renderApp();
      break;
    }
    case "confirm-calibrate": {
      const card =
        settingsUi.selectedQuotaSim ?? currentState?.preferredQuotaSim ?? "11";
      const val = Number(settingsUi.calibrateGbDraft.trim());
      if (!Number.isFinite(val) || val < 0 || val > 999999) {
        void HostIpc.showValidationToast("请输入有效的已用流量数值 (GB)");
        return;
      }
      settingsUi.isCalibrateOpen = false;
      settingsUi.isConfirmingZeroReset = false;
      void HostIpc.calibrateLocalUsage(card, val);
      break;
    }
    case "zero-reset-step": {
      if (!settingsUi.isConfirmingZeroReset) {
        settingsUi.isConfirmingZeroReset = true;
        renderApp();
      } else {
        const card =
          settingsUi.selectedQuotaSim ?? currentState?.preferredQuotaSim ?? "11";
        settingsUi.isConfirmingZeroReset = false;
        settingsUi.isCalibrateOpen = false;
        void HostIpc.resetLocalUsage(card);
      }
      break;
    }

    // Connection & Credentials
    case "toggle-cred-visible":
      settingsUi.isCredVisible = !settingsUi.isCredVisible;
      renderApp();
      break;
    case "toggle-experimental-writes":
      if (currentState) {
        void HostIpc.setAllowUnverifiedWrites(
          !currentState.allowUnverifiedZteWrites,
        );
      }
      break;
    case "prompt-clear-cred":
      settingsUi.isConfirmingClearCred = true;
      renderApp();
      break;
    case "cancel-clear-cred":
      settingsUi.isConfirmingClearCred = false;
      renderApp();
      break;
    case "confirm-clear-cred":
      settingsUi.isConfirmingClearCred = false;
      settingsUi.hasSavedCredForDraftIp = false;
      settingsUi.credDraft = "";
      void HostIpc.clearSavedPassword(settingsUi.gatewayIpDraft.trim());
      break;
    case "save-and-test-connection": {
      if (settingsUi.isTestingConnection || currentState?.isWriteBusy) return;
      const ip = settingsUi.gatewayIpDraft;
      const cred = settingsUi.credDraft.length > 0 ? settingsUi.credDraft : null;
      settingsUi.isTestingConnection = true;
      renderApp();
      void HostIpc.saveAndTestConnection(ip, cred)
        .then(async (ok) => {
          if (ok) {
            settingsUi.credDraft = "";
            settingsUi.isCredVisible = false;
            settingsUi.hasSavedCredForDraftIp =
              await HostIpc.checkHasSavedPassword(ip.trim());
          }
        })
        .finally(() => {
          settingsUi.isTestingConnection = false;
          renderApp();
        });
      break;
    }

    // System Preferences & Updates
    case "toggle-launch-at-login":
      if (currentState) {
        void HostIpc.setLaunchAtLogin(!currentState.launchAtLogin);
      }
      break;
    case "open-startup-settings":
      void HostIpc.openStartupSettings();
      break;
    case "dismiss-startup-banner":
      void HostIpc.dismissLoginItemBanner();
      break;
    case "toggle-auto-hide":
      if (currentState) {
        void HostIpc.setAutoHide(!currentState.autoHideWhenDisconnected);
      }
      break;
    case "check-updates":
      void HostIpc.checkForUpdates();
      break;
    case "install-update":
      void HostIpc.installAvailableUpdate();
      break;
    case "cancel-update":
      void HostIpc.cancelUpdateDownload();
      break;
    case "open-release-page": {
      const url = dataset.url?.trim() || null;
      void HostIpc.openReleasePage(url);
      break;
    }
    case "toggle-auto-check-updates":
      if (currentState) {
        void HostIpc.setAutoCheckUpdates(!currentState.autoCheckUpdates);
      }
      break;
    case "toggle-prerelease-updates":
      if (currentState) {
        void HostIpc.setIncludePrereleaseUpdates(
          !currentState.includePrereleaseUpdates,
        );
      }
      break;
    case "copy-diagnostic":
      void HostIpc.copyDiagnosticSnapshot();
      break;
    case "open-external": {
      const url = dataset.url;
      if (url) void HostIpc.openExternalUrl(url);
      break;
    }

    // SIM Switch
    case "pick-sim-slot": {
      if (currentState?.isWriteBusy) {
        void HostIpc.showValidationToast("正在执行操作，请稍候");
        return;
      }
      const card = dataset.card as SimCardRaw | undefined;
      if (!card) return;
      if (currentState?.snapshot?.activeSim === card) {
        simUi.pendingCardRaw = null;
      } else {
        simUi.pendingCardRaw = card;
      }
      renderApp();
      break;
    }
    case "cancel-sim-switch":
      simUi.pendingCardRaw = null;
      renderApp();
      break;
    case "confirm-sim-switch": {
      const card = dataset.card;
      simUi.pendingCardRaw = null;
      if (card) void HostIpc.switchSim(card);
      break;
    }

    // Devices
    case "set-device-filter": {
      const mode = dataset.mode as "online" | "blocked" | undefined;
      if (mode) {
        devicesUi.filterMode = mode;
        devicesUi.editingDeviceId = null;
        devicesUi.renameError = null;
        devicesUi.confirmBlockId = null;
        devicesUi.confirmUnblockId = null;
        renderApp();
      }
      break;
    }
    case "start-rename-device": {
      const id = dataset.id;
      const name = dataset.name ?? "";
      if (id) {
        devicesUi.confirmBlockId = null;
        devicesUi.renameError = null;
        devicesUi.editingDeviceId = id;
        devicesUi.renameDraft = name;
        renderApp();
        const input = document.getElementById(`rename-input-${id}`);
        if (input instanceof HTMLInputElement) {
          input.focus();
          input.select();
        }
      }
      break;
    }
    case "cancel-device-inline":
      devicesUi.editingDeviceId = null;
      devicesUi.renameError = null;
      devicesUi.confirmBlockId = null;
      devicesUi.confirmUnblockId = null;
      renderApp();
      break;
    case "submit-rename-device": {
      const id = dataset.id;
      if (!id || currentState?.isWriteBusy) return;
      const err = validateDeviceNameClient(devicesUi.renameDraft);
      if (err) {
        devicesUi.renameError = err;
        renderApp();
        return;
      }
      devicesUi.renameError = null;
      void HostIpc.renameDevice(id, devicesUi.renameDraft.trim()).then((ok) => {
        if (ok) {
          devicesUi.editingDeviceId = null;
          devicesUi.renameError = null;
          renderApp();
        }
      });
      break;
    }
    case "prompt-block-device": {
      const id = dataset.id;
      if (id) {
        devicesUi.editingDeviceId = null;
        devicesUi.renameError = null;
        devicesUi.confirmBlockId = id;
        renderApp();
      }
      break;
    }
    case "confirm-block-device": {
      const id = dataset.id;
      if (id) {
        void HostIpc.blockDevice(id).then((ok) => {
          if (ok) {
            devicesUi.confirmBlockId = null;
            renderApp();
          }
        });
      }
      break;
    }
    case "prompt-unblock-device": {
      const id = dataset.id;
      if (id) {
        devicesUi.confirmUnblockId =
          devicesUi.confirmUnblockId === id ? null : id;
        renderApp();
      }
      break;
    }
    case "confirm-unblock-device": {
      const id = dataset.id;
      if (id) {
        void HostIpc.unblockDevice(id).then((ok) => {
          if (ok) {
            devicesUi.confirmUnblockId = null;
            renderApp();
          }
        });
      }
      break;
    }

    // SMS
    case "toggle-sms-cleanup":
      smsUi.isComposeOpen = false;
      smsUi.isConfirmingSend = false;
      smsUi.pendingCleanupMode = null;
      smsUi.confirmDeleteId = null;
      smsUi.isCleanupOpen = !smsUi.isCleanupOpen;
      renderApp();
      break;
    case "open-sms-cleanup":
      smsUi.isComposeOpen = false;
      smsUi.isConfirmingSend = false;
      smsUi.pendingCleanupMode = null;
      smsUi.isCleanupOpen = true;
      renderApp();
      break;
    case "toggle-sms-compose":
      smsUi.isCleanupOpen = false;
      smsUi.pendingCleanupMode = null;
      smsUi.confirmDeleteId = null;
      smsUi.isConfirmingSend = false;
      smsUi.isComposeOpen = !smsUi.isComposeOpen;
      renderApp();
      break;
    case "copy-otp": {
      const id = dataset.id;
      const code = dataset.code;
      if (id && code) {
        copyOtpGeneration += 1;
        const gen = copyOtpGeneration;
        smsUi.copiedSmsId = id;
        renderApp();
        void HostIpc.copyOtp(id, code);
        window.setTimeout(() => {
          if (copyOtpGeneration === gen && smsUi.copiedSmsId === id) {
            smsUi.copiedSmsId = null;
            renderApp();
          }
        }, 1800);
      }
      break;
    }
    case "mark-sms-read": {
      const id = dataset.id;
      if (id) void HostIpc.markSmsRead(id);
      break;
    }
    case "mark-all-sms-read":
      smsUi.pendingCleanupMode = null;
      void HostIpc.markAllSmsRead();
      break;
    case "prompt-sms-cleanup": {
      const mode = dataset.mode as "oldest20" | "allRead" | undefined;
      if (mode) {
        smsUi.pendingCleanupMode =
          smsUi.pendingCleanupMode === mode ? null : mode;
        renderApp();
      }
      break;
    }
    case "cancel-sms-cleanup-confirm":
      smsUi.pendingCleanupMode = null;
      renderApp();
      break;
    case "confirm-sms-cleanup": {
      const mode = dataset.mode;
      const runBatch =
        mode === "oldest20"
          ? HostIpc.deleteOldestSms(20)
          : mode === "allRead"
            ? HostIpc.deleteAllReadSms()
            : null;
      if (runBatch) {
        void runBatch.then((ok) => {
          if (ok) {
            smsUi.pendingCleanupMode = null;
            smsUi.confirmDeleteId = null;
            smsUi.isCleanupOpen = false;
            renderApp();
          }
        });
      }
      break;
    }
    case "prompt-delete-sms": {
      const id = dataset.id;
      if (id) {
        smsUi.confirmDeleteId = smsUi.confirmDeleteId === id ? null : id;
        renderApp();
      }
      break;
    }
    case "cancel-sms-delete":
      smsUi.confirmDeleteId = null;
      renderApp();
      break;
    case "confirm-delete-sms": {
      const id = dataset.id;
      if (id) {
        void HostIpc.deleteSms(id).then((ok) => {
          if (ok) {
            smsUi.confirmDeleteId = null;
            renderApp();
          }
        });
      }
      break;
    }
    case "prompt-send-sms": {
      if (!currentState) return;
      const to = normalizeSmsRecipient(currentState.smsDraftRecipient);
      const bodyTrimmed = currentState.smsDraftBody.trim();
      if (!to || !bodyTrimmed) {
        void HostIpc.showValidationToast("请先填写收件人号码和短信内容");
        return;
      }
      if (to.length > 20 || !/^[+*#0-9]+$/.test(to)) {
        void HostIpc.showValidationToast(
          "收件人号码格式不正确（1~20 位数字或 + 号）",
        );
        return;
      }
      if (currentState.smsCounter.isOverLimit) {
        void HostIpc.showValidationToast(
          "短信长度超出上限（最多 5 条 / 335 字符）",
        );
        return;
      }
      smsUi.isConfirmingSend = true;
      renderApp();
      break;
    }
    case "cancel-send-sms":
      smsUi.isConfirmingSend = false;
      renderApp();
      break;
    case "confirm-send-sms": {
      if (!currentState) return;
      const rcpt = normalizeSmsRecipient(currentState.smsDraftRecipient);
      const body = currentState.smsDraftBody;
      void HostIpc.sendSms(rcpt, body).then((ok) => {
        if (ok) {
          smsUi.isConfirmingSend = false;
          smsUi.isComposeOpen = false;
          renderApp();
        }
      });
      break;
    }
    default:
      break;
  }
}

function handleActionClick(ev: MouseEvent): void {
  const target =
    ev.target instanceof Element
      ? ev.target.closest<HTMLElement>("[data-action]")
      : null;
  if (!target || (target as HTMLButtonElement).disabled) return;

  const action = target.dataset.action;
  if (!action) return;
  dispatchAction(action, target.dataset);
}

function stripSpinDelayAttr(html: string): string {
  return html.replace(/\s*style="animation-delay:\s*-[0-9.]+ms"/g, "");
}

function syncNonSpineChildren(
  liveParent: Element,
  anchor: Node | null,
  curSlice: Element[],
  nxtSlice: Element[],
): void {
  if (curSlice.length === nxtSlice.length) {
    for (let i = 0; i < curSlice.length; i++) {
      const cur = curSlice[i];
      const nxt = nxtSlice[i];
      if (stripSpinDelayAttr(cur.outerHTML) !== stripSpinDelayAttr(nxt.outerHTML)) {
        cur.replaceWith(nxt);
      }
    }
    return;
  }
  for (const cur of curSlice) {
    cur.remove();
  }
  for (const nxt of nxtSlice) {
    liveParent.insertBefore(nxt, anchor);
  }
}

/**
 * Updates `liveRoot` while keeping `.magpie-scroll-wrap` (`.magpie-scroll` + `.magpie-scrollbar-rail`)
 * mounted in-place whenever `data-scroll-key` is unchanged, preventing Chromium compositor wheel-latch
 * resets and scrollbar mount flashes during background 2s/3s telemetry polls.
 */
function patchAppDomPreservingScroll(
  liveRoot: HTMLElement,
  nextHtml: string,
): void {
  const liveScroller = liveRoot.querySelector<HTMLElement>(
    ".magpie-scroll[data-scroll-key]",
  );
  if (!liveScroller || !liveScroller.parentElement) {
    liveRoot.innerHTML = nextHtml;
    return;
  }

  const tpl = document.createElement("template");
  tpl.innerHTML = nextHtml;
  const nextScroller = tpl.content.querySelector<HTMLElement>(
    ".magpie-scroll[data-scroll-key]",
  );
  if (
    !nextScroller ||
    !nextScroller.parentElement ||
    liveScroller.dataset.scrollKey !== nextScroller.dataset.scrollKey
  ) {
    liveRoot.innerHTML = nextHtml;
    return;
  }

  const liveWrap = liveScroller.parentElement;
  const nextWrap = nextScroller.parentElement;

  const liveChain: Element[] = [];
  for (let cur: Element | null = liveWrap; cur; cur = cur.parentElement) {
    liveChain.push(cur);
    if (cur === liveRoot) break;
  }
  liveChain.reverse();

  const nextChain: Array<Element | DocumentFragment> = [];
  for (let cur: Node | null = nextWrap; cur; cur = cur.parentNode) {
    if (cur instanceof Element || cur instanceof DocumentFragment) {
      nextChain.push(cur);
    }
  }
  nextChain.reverse();

  if (
    liveChain[0] !== liveRoot ||
    liveChain.length !== nextChain.length ||
    liveChain.length < 2
  ) {
    liveRoot.innerHTML = nextHtml;
    return;
  }

  for (let d = 0; d < liveChain.length - 1; d++) {
    const liveParent = liveChain[d];
    const liveSpine = liveChain[d + 1];
    const nextParent = nextChain[d];
    const nextSpine = nextChain[d + 1];
    if (!(nextSpine instanceof Element)) {
      liveRoot.innerHTML = nextHtml;
      return;
    }

    const liveKids = Array.from(liveParent.children);
    const liveIdx = liveKids.indexOf(liveSpine);
    const nextKids = Array.from(nextParent.children);
    const nextIdx = nextKids.indexOf(nextSpine);
    if (liveIdx < 0 || nextIdx < 0) {
      liveRoot.innerHTML = nextHtml;
      return;
    }

    syncNonSpineChildren(
      liveParent,
      liveSpine,
      liveKids.slice(0, liveIdx),
      nextKids.slice(0, nextIdx),
    );
    syncNonSpineChildren(
      liveParent,
      null,
      liveKids.slice(liveIdx + 1),
      nextKids.slice(nextIdx + 1),
    );
  }

  const liveStack = liveScroller.firstElementChild;
  const nextStack = nextScroller.firstElementChild;
  if (
    liveStack instanceof HTMLElement &&
    nextStack instanceof HTMLElement &&
    liveStack.innerHTML !== nextStack.innerHTML
  ) {
    liveStack.innerHTML = nextStack.innerHTML;
  }
}

async function bootstrap(): Promise<void> {
  const flushDeferredIfIdle = () => {
    if (
      !isPointerDownOnAction &&
      !isScrollbarDragging() &&
      !isWheelScrolling() &&
      deferredStateWhilePressed
    ) {
      const pending = deferredStateWhilePressed;
      deferredStateWhilePressed = null;
      renderApp(pending);
    }
  };

  installGlobalInputGuards(appRoot, (el) => {
    void handleCommittedInput(el);
  });
  installOverlayScrollbarGuards(appRoot, flushDeferredIfIdle);

  const releasePressedGuard = () => {
    if (!isPointerDownOnAction) return;
    isPointerDownOnAction = false;
    window.setTimeout(flushDeferredIfIdle, 0);
  };

  appRoot.addEventListener("pointerdown", (ev) => {
    if (ev.target instanceof Element && ev.target.closest("[data-action]")) {
      isPointerDownOnAction = true;
    }
  });
  window.addEventListener("pointerup", releasePressedGuard);
  window.addEventListener("pointercancel", releasePressedGuard);
  window.addEventListener("blur", releasePressedGuard);

  appRoot.addEventListener("click", handleActionClick);

  // Submit single-line `<input data-submit-action="...">` on Enter when not composing Pinyin.
  appRoot.addEventListener("keydown", (ev) => {
    if (ev.key !== "Enter") return;
    const t = ev.target;
    if (!(t instanceof HTMLInputElement)) return;
    if (ev.isComposing || isElementComposing(t)) return;
    const submitAction = t.dataset.submitAction;
    if (!submitAction) return;
    ev.preventDefault();
    dispatchAction(submitAction, t.dataset);
  });

  // Prevent browser right-click context menu on non-input UI chrome.
  window.addEventListener("contextmenu", (ev) => {
    const t = ev.target;
    if (
      t instanceof HTMLInputElement ||
      t instanceof HTMLTextAreaElement ||
      (t instanceof Element &&
        (t.closest("[style*='user-select:text']") ||
          t.closest(".sms-body-text")))
    ) {
      return;
    }
    ev.preventDefault();
  });

  await HostIpc.onStateChanged((next) => {
    renderApp(next);
  });

  const initial = await HostIpc.webviewReady();
  renderApp(initial);
}

void bootstrap();
