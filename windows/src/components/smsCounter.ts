import type { SmsCounterInfo } from "../types";

const SINGLE_PART_LIMIT = 70;
const CONCAT_PART_SIZE = 67;
const MAX_PARTS = 5;
const MAX_CODE_UNITS = 335; // 5 * 67

/**
 * 1:1 local UTF-16 code-unit SMS counter matching Rust `SmsComposerHelper::counter_info`
 * and Swift `SmsComposerHelper.counterInfo(for:)`.
 *
 * Normalizes `\r\n` and standalone `\r` -> `\n` first; JS `string.length` natively measures
 * UTF-16 code units (Emoji surrogate pairs count as 2 units, matching `text.encode_utf16().count()`).
 */
export function computeSmsCounterLocal(text: string): SmsCounterInfo {
  const normalized = text.includes("\r")
    ? text.replace(/\r\n/g, "\n").replace(/\r/g, "\n")
    : text;
  const units = normalized.length;
  if (units <= SINGLE_PART_LIMIT) {
    return {
      codeUnits: units,
      currentCap: SINGLE_PART_LIMIT,
      parts: 1,
      maxParts: MAX_PARTS,
      isOverLimit: false,
    };
  }
  const parts = Math.ceil(units / CONCAT_PART_SIZE);
  const isOverLimit = units > MAX_CODE_UNITS;
  const currentCap = isOverLimit ? MAX_CODE_UNITS : parts * CONCAT_PART_SIZE;
  return {
    codeUnits: units,
    currentCap,
    parts,
    maxParts: MAX_PARTS,
    isOverLimit,
  };
}
