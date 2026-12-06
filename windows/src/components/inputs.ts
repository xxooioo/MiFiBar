import { HostIpc } from "../ipc";

let isImeCurrentlySuspended = false;
const composingElements = new WeakSet<HTMLElement>();

export function isElementComposing(el: HTMLElement): boolean {
  return composingElements.has(el);
}

/**
 * Installs delegated IME & input-safety guards on the root container:
 * 1. `data-ascii="true"` inputs suspend Windows IME (`ImmAssociateContext`) on focus
 *    and strip non-ASCII characters (unless `data-allow-spaces="true"` is omitted/set).
 * 2. `data-pinyin-safe="true"` inputs lock `isComposing` between `compositionstart` and
 *    `compositionend` so Chromium's post-input `compositionend` never drops Chinese Pinyin characters.
 */
export function installGlobalInputGuards(
  root: HTMLElement,
  onCommittedValue: (el: HTMLInputElement | HTMLTextAreaElement) => void,
): void {
  const syncAsciiImeForTarget = (target: EventTarget | null) => {
    const el =
      target instanceof Element ? target.closest("[data-ascii='true']") : null;
    const shouldSuspend = Boolean(el);
    if (shouldSuspend !== isImeCurrentlySuspended) {
      isImeCurrentlySuspended = shouldSuspend;
      void HostIpc.setAsciiImeMode(shouldSuspend);
    }
  };

  root.addEventListener("focusin", (ev) => {
    syncAsciiImeForTarget(ev.target);
  });

  root.addEventListener("focusout", (ev) => {
    // Defer slightly so moving directly from one ASCII field to another doesn't flicker IME.
    queueMicrotask(() => {
      syncAsciiImeForTarget(document.activeElement);
    });
    const t = ev.target;
    if (t instanceof HTMLElement) {
      composingElements.delete(t);
    }
  });

  window.addEventListener("blur", () => {
    if (isImeCurrentlySuspended) {
      isImeCurrentlySuspended = false;
      void HostIpc.setAsciiImeMode(false);
    }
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
  // Keep printable ASCII 0x20..0x7E (preserving spaces for passwords; strip control/non-ASCII).
  const raw = el.value;
  let cleaned = "";
  for (let i = 0; i < raw.length; i++) {
    const code = raw.charCodeAt(i);
    if (code >= 0x20 && code <= 0x7e) {
      cleaned += raw[i];
    }
  }
  if (cleaned !== raw) {
    const pos = el.selectionStart ?? cleaned.length;
    const diff = raw.length - cleaned.length;
    el.value = cleaned;
    const nextPos = Math.max(0, pos - diff);
    try {
      el.setSelectionRange(nextPos, nextPos);
    } catch {
      // Ignore input types that don't support selection ranges.
    }
  }
}
