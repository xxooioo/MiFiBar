/**
 * Pure input sanitization helpers shared by `inputs.ts` and unit tests.
 *
 * - `"password"` mode (`data-field="router-cred"`): strictly strips only `\r` and `\n`,
 *   preserving leading/trailing spaces AND any non-ASCII password characters (AGENTS.md redline #3).
 * - `"integer"` mode (`data-field="reset-day"`): retains ASCII digits `0-9` only.
 * - `"decimal"` mode (`data-field="quota-gb" | "calibrate-gb"`): retains ASCII digits `0-9` and at most one `.`.
 * - `"ascii"` mode (IP, hex color, phone): retains printable ASCII `0x20..0x7E`.
 * All modes compute the exact caret restoration offset by counting kept chars strictly before `selectionStart`.
 */

export type InputSanitizeMode = "ascii" | "password" | "integer" | "decimal";

export interface SanitizeResult {
  value: string;
  changed: boolean;
  caret: number;
}

export function sanitizeInputValue(
  raw: string,
  selectionStart: number | null,
  mode: InputSanitizeMode,
): SanitizeResult {
  const pos =
    selectionStart === null || selectionStart < 0
      ? raw.length
      : Math.min(selectionStart, raw.length);

  let cleaned = "";
  let keptBeforeCaret = 0;

  if (mode === "password") {
    for (let i = 0; i < raw.length; i++) {
      const ch = raw[i];
      if (ch !== "\r" && ch !== "\n") {
        cleaned += ch;
        if (i < pos) keptBeforeCaret += 1;
      }
    }
  } else if (mode === "integer") {
    for (let i = 0; i < raw.length; i++) {
      const code = raw.charCodeAt(i);
      if (code >= 0x30 && code <= 0x39) {
        cleaned += raw[i];
        if (i < pos) keptBeforeCaret += 1;
      }
    }
  } else if (mode === "decimal") {
    let seenDot = false;
    for (let i = 0; i < raw.length; i++) {
      const code = raw.charCodeAt(i);
      const isDigit = code >= 0x30 && code <= 0x39;
      const isFirstDot = code === 0x2e && !seenDot;
      if (isDigit || isFirstDot) {
        if (isFirstDot) seenDot = true;
        cleaned += raw[i];
        if (i < pos) keptBeforeCaret += 1;
      }
    }
  } else {
    for (let i = 0; i < raw.length; i++) {
      const code = raw.charCodeAt(i);
      if (code >= 0x20 && code <= 0x7e) {
        cleaned += raw[i];
        if (i < pos) keptBeforeCaret += 1;
      }
    }
  }

  return {
    value: cleaned,
    changed: cleaned !== raw,
    caret: keptBeforeCaret,
  };
}
