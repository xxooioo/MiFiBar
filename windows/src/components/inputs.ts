import { HostIpc } from "../ipc";
import { sanitizeInputValue, type InputSanitizeMode } from "./inputSanitize";

let isImeCurrentlySuspended = false;
const composingElements = new WeakSet<HTMLElement>();

export function isElementComposing(el: HTMLElement): boolean {
  return composingElements.has(el);
}

function syncAsciiImeForTarget(target: EventTarget | null): void {
  const el =
    target instanceof Element ? target.closest("[data-ascii='true']") : null;
  const shouldSuspend = Boolean(el);
  if (shouldSuspend !== isImeCurrentlySuspended) {
    isImeCurrentlySuspended = shouldSuspend;
    void HostIpc.setAsciiImeMode(shouldSuspend);
  }
}

/**
 * Reconciles Windows IME suspension state against the live `document.activeElement`.
 * Must be called after DOM updates that may remove a focused `[data-ascii="true"]` input
 * (e.g. Enter-submitting custom hex / calibration or switching to built-in eSIM),
 * because browsers do not fire `focusout` on removed nodes.
 */
export function syncAsciiImeWithActiveElement(): void {
  syncAsciiImeForTarget(document.activeElement);
}

/**
 * Installs delegated IME & input-safety guards on the root container:
 * 1. `data-ascii="true"` inputs suspend Windows IME (`ImmAssociateContext`) on focus
 *    and strip non-ASCII characters — except `data-field="router-cred"` which strictly
 *    strips only `\r\n` so spaces and any non-ASCII password chars are never silently mutated.
 * 2. `data-pinyin-safe="true"` inputs lock `isComposing` between `compositionstart` and
 *    `compositionend` so Chromium's post-input `compositionend` never drops Chinese Pinyin characters.
 * 3. `window.focus` re-syncs IME suspension when the flyout reopens with an ASCII field still focused.
 */
export function installGlobalInputGuards(
  root: HTMLElement,
  onCommittedValue: (el: HTMLInputElement | HTMLTextAreaElement) => void,
  onCompositionSettled?: () => void,
): void {
  root.addEventListener("focusin", (ev) => {
    syncAsciiImeForTarget(ev.target);
  });

  root.addEventListener("focusout", (ev) => {
    // Defer slightly so moving directly from one ASCII field to another doesn't flicker IME.
    queueMicrotask(() => {
      syncAsciiImeForTarget(document.activeElement);
    });
    const t = ev.target;
    if (t instanceof HTMLElement && composingElements.has(t)) {
      composingElements.delete(t);
      onCompositionSettled?.();
    }
  });

  window.addEventListener("blur", () => {
    if (isImeCurrentlySuspended) {
      isImeCurrentlySuspended = false;
      void HostIpc.setAsciiImeMode(false);
    }
    const active = document.activeElement;
    if (active instanceof HTMLElement && composingElements.has(active)) {
      composingElements.delete(active);
      onCompositionSettled?.();
    }
  });

  window.addEventListener("focus", () => {
    syncAsciiImeForTarget(document.activeElement);
  });

  root.addEventListener("compositionstart", (ev) => {
    if (ev.target instanceof HTMLElement) {
      composingElements.add(ev.target);
    }
  });

  root.addEventListener("compositionend", (ev) => {
    const t = ev.target;
    if (t instanceof HTMLInputElement || t instanceof HTMLTextAreaElement) {
      composingElements.delete(t);
      sanitizeAsciiIfNeeded(t);
      onCommittedValue(t);
      onCompositionSettled?.();
    }
  });

  root.addEventListener("input", (ev) => {
    const t = ev.target;
    if (!(t instanceof HTMLInputElement || t instanceof HTMLTextAreaElement)) {
      return;
    }
    if (composingElements.has(t)) {
      return;
    }
    sanitizeAsciiIfNeeded(t);
    onCommittedValue(t);
  });
}

function sanitizeAsciiIfNeeded(
  el: HTMLInputElement | HTMLTextAreaElement,
): void {
  if (el.dataset.ascii !== "true") {
    return;
  }
  const field = el.dataset.field;
  const mode: InputSanitizeMode =
    field === "router-cred"
      ? "password"
      : field === "reset-day"
        ? "integer"
        : field === "quota-gb" || field === "calibrate-gb"
          ? "decimal"
          : "ascii";
  const res = sanitizeInputValue(el.value, el.selectionStart, mode);
  if (res.changed) {
    el.value = res.value;
    try {
      el.setSelectionRange(res.caret, res.caret);
    } catch {
      // Ignore input types that don't support selection ranges.
    }
  }
}
