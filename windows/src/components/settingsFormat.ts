import type { OverviewSnapshot } from "../types";

/**
 * Strictly validates and normalizes a 6-digit hex color string (`#RRGGBB`),
 * returning `null` for any invalid / potentially unsafe value (defense-in-depth for inline styles).
 */
export function sanitizeStrictHex(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const cleaned = raw.trim().replace(/^#/, "");
  return /^[0-9A-Fa-f]{6}$/.test(cleaned) ? `#${cleaned.toUpperCase()}` : null;
}

/**
 * Formats the "型号 / 固件" label in SettingsView matching macOS `SettingsView.swift:1249-1262`:
 * displays `model · fw`, `model`, or `fw` when only firmware is present, falling back to `"未连接"`.
 */
export function formatModelFirmwareText(
  snap: Pick<OverviewSnapshot, "modelName" | "deviceDisplayName" | "firmwareVersion"> | null,
): string {
  if (!snap) return "未连接";
  const model = (snap.modelName || snap.deviceDisplayName || "").trim();
  const fw = (snap.firmwareVersion || "").trim();
  if (!model && !fw) return "未连接";
  if (!fw) return model;
  if (!model) return fw;
  return `${model} · ${fw}`;
}

/**
 * Validates a manual traffic calibration input (GB) against the card's current displayed usage.
 * Returns `null` when empty, out-of-range, unchanged, or matching the 2-decimal rounded display
 * (preventing `Number("") === 0` accidental zeroing and sub-0.01 GB precision loss).
 */
export function parseValidCalibrationGb(
  draft: string,
  currentUsedGb: number,
): number | null {
  const trimmed = draft.trim();
  if (trimmed === "") return null;
  const gb = Number(trimmed);
  if (!Number.isFinite(gb) || gb < 0 || gb > 999999) return null;
  if (Math.abs(gb - currentUsedGb) < 0.0001) return null;
  const displayed = currentUsedGb.toFixed(2);
  if (gb.toFixed(2) === displayed && Math.abs(gb - currentUsedGb) < 0.005) {
    const dotIdx = trimmed.indexOf(".");
    if (dotIdx === -1 || trimmed.length - dotIdx - 1 <= 2) {
      return null;
    }
  }
  return gb;
}
