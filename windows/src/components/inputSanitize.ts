/**
 * Pure input sanitization helpers shared by `inputs.ts` and unit tests.
 *
 * - `"password"` mode (`data-field="router-cred"`): strictly strips only `\r` and `\n`,
 *   preserving leading/trailing spaces AND any non-ASCII password characters (AGENTS.md redline #3).
 * - `"ascii"` mode (IP, quota, reset day, hex color, phone): retains printable ASCII `0x20..0x7E`
 *   and computes exact caret restoration offset by counting kept chars strictly before `selectionStart`.
 */

export type InputSanitizeMode = "ascii" | "password";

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
