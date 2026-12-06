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
