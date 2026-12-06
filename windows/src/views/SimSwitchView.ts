import { escapeHtml } from "../components/chrome";
import { renderMagpieScroll } from "../components/scrollbar";
import type { AppViewStateDto, SimCardRaw, SimCardSlotDto } from "../types";

export interface SimSwitchUiState {
  pendingCardRaw: SimCardRaw | null;
}

function formatSlotTraffic(slot: SimCardSlotDto, compact: boolean): string {
  const t = slot.traffic;
  const used = t.usedGB >= 1000 ? t.usedGB.toFixed(1) : t.usedGB.toFixed(2);
  if (t.quotaGB > 0) {
    const q =
      Math.abs(Math.round(t.quotaGB) - t.quotaGB) < 0.001
        ? t.quotaGB.toFixed(0)
        : t.quotaGB.toFixed(1);
    return compact ? `已用 ${used}/${q} GB` : `已用 ${used} / ${q} GB`;
  }
  return `${slot.cycleUsedLabel} ${used} GB`;
}

function renderSlotCard(
  slot: SimCardSlotDto,
  state: AppViewStateDto,
  ui: SimSwitchUiState,
  compact: boolean,
): string {
  const snap = state.snapshot;
  const isCurrent = snap?.activeSim === slot.rawValue;
  const isPending = ui.pendingCardRaw === slot.rawValue && !isCurrent;

  let subtitle: string;
  if (isCurrent && snap) {
    const carrier = snap.carrierName.trim();
    subtitle = carrier ? `${carrier} · ${snap.networkBadge}` : snap.networkBadge;
  } else {
    subtitle = slot.isBuiltInESIM ? "纯流量通道" : "支持收发短信";
  }

  const borderStyle = isCurrent
    ? "border-color: var(--accent); background: var(--accent-soft);"
    : isPending
      ? "border-color: color-mix(in srgb, var(--orange) 65%, transparent);"
      : "";

  const usageColor = slot.traffic.isOverQuota ? "var(--red)" : "var(--muted)";

  return `
    <button
      type="button"
      class="magpie-card sim-slot-btn ${isCurrent ? "current" : ""}"
      data-key="sim-slot:${slot.rawValue}"
      data-action="pick-sim-slot"
      data-card="${slot.rawValue}"
      style="flex:1;min-width:0;text-align:left;padding:10px ${compact ? "8px" : "10px"};cursor:pointer;display:flex;flex-direction:column;gap:4px;${borderStyle}"
    >
      <div style="display:flex;align-items:center;justify-content:space-between;gap:${compact ? "2px" : "4px"};min-height:18px">
        <span class="text-ellipsis" style="font-size:12px;font-weight:600;color:${isCurrent ? "var(--accent)" : "var(--text)"}">${escapeHtml(slot.shortTitle)}</span>
        ${
          isCurrent
            ? `<span style="font-size:10.5px;font-weight:500;padding:1.5px ${compact ? "4.5px" : "6px"};border-radius:4px;background:var(--accent);color:var(--on-accent);flex-shrink:0">当前</span>`
            : ""
        }
      </div>
      <div class="text-ellipsis" style="font-size:11.5px;color:var(--muted)">${escapeHtml(subtitle)}</div>
      <div class="tabular text-ellipsis" style="font-size:11px;color:${usageColor}">${escapeHtml(formatSlotTraffic(slot, compact))}</div>
    </button>
  `;
}

export function renderSimSwitchView(
  state: AppViewStateDto,
  ui: SimSwitchUiState,
): string {
  const scheme = state.currentSimSlotScheme;
  const snap = state.snapshot;
  const physicalSlots = state.cardDetails.filter(
    (c) => c.rawValue === "11" || c.rawValue === "12",
  );
  const esimSlots =
    scheme === "dualSlot01" || scheme === "singlePhysical"
      ? []
      : state.cardDetails.filter(
          (c) => c.rawValue === "0" || c.rawValue === "1" || c.rawValue === "2",
        );

  const primaryTitle =
    scheme === "dualSlot01"
      ? "可用卡槽"
      : scheme === "v50SinglePhysicalAndEsim"
        ? "外置 SIM 卡槽"
        : "实体 SIM 卡槽";

  const activeSlot = state.cardDetails.find(
    (c) => c.rawValue === snap?.activeSim,
  );
  const showSmartSwitchHint =
    Boolean(snap?.isDualSimSmartSwitchOn) && Boolean(activeSlot?.isBuiltInESIM);

  const switchingSlot = state.cardDetails.find(
    (c) => c.rawValue === state.switchingTargetSim,
  );
  const pendingSlot = state.cardDetails.find(
    (c) => c.rawValue === ui.pendingCardRaw,
  );

  let bottomBoxHtml: string;
  if (switchingSlot) {
    bottomBoxHtml = `
      <div class="magpie-card" data-key="sim-bottom-switching" style="padding:12px;background:var(--accent-soft);border-color:var(--accent-border);display:flex;align-items:center;gap:10px">
        <span class="spinner-sm"></span>
        <div>
          <div style="font-size:12px;font-weight:600;color:var(--text)">正在切换至 ${escapeHtml(switchingSlot.shortTitle)}…</div>
          <div style="font-size:11.5px;color:var(--muted);margin-top:2px">预计 15～30 秒，收起面板也会持续跟踪进度，请勿断电。</div>
        </div>
      </div>
    `;
  } else if (pendingSlot && pendingSlot.rawValue !== snap?.activeSim) {
    bottomBoxHtml = `
      <div class="magpie-card" data-key="sim-bottom-confirm" style="padding:12px;display:flex;flex-direction:column;gap:8px;background:linear-gradient(var(--orange-soft),var(--orange-soft)),var(--card);border-color:var(--orange-border)">
        <div style="font-size:12px;font-weight:600;color:var(--text)">确认切换至 ${escapeHtml(pendingSlot.fullTitle)}？</div>
        <div style="font-size:11.5px;color:var(--muted);line-height:1.45">切换将中断当前网络连接约 15～30 秒，完成后自动重连。</div>
        <div style="display:flex;justify-content:flex-end;gap:8px">
          <button type="button" class="btn btn-card" data-action="cancel-sim-switch" style="padding:4px 10px;font-weight:400">取消</button>
          <button
            type="button"
            class="btn btn-primary"
            data-action="confirm-sim-switch"
            data-card="${pendingSlot.rawValue}"
            style="padding:4px 12px"
            ${state.isWriteBusy ? "disabled" : ""}
          >${state.isWriteBusy ? "切换中…" : "确认切卡"}</button>
        </div>
      </div>
    `;
  } else {
    const isConnected = Boolean(snap?.isConnected);
    bottomBoxHtml = `
      <div class="magpie-card row-between" data-key="sim-bottom-idle" style="padding:10px 14px">
        <span style="font-size:12px;color:var(--muted)">当前联网状态</span>
        <span style="font-size:12px;font-weight:500;color:${isConnected ? "var(--green)" : "var(--muted)"}">${escapeHtml(snap?.pppStatusText || "未连接")}</span>
      </div>
    `;
  }

  const stackHtml = `
    <div class="scroll-stack">
      ${
        physicalSlots.length > 0
          ? `<section data-key="sim-physical" style="display:flex;flex-direction:column;gap:6px">
               <div style="font-size:11.5px;font-weight:500;color:var(--muted)">${primaryTitle}</div>
               <div style="display:flex;gap:8px">
                 ${physicalSlots.map((s) => renderSlotCard(s, state, ui, false)).join("")}
               </div>
             </section>`
          : ""
      }

      ${
        esimSlots.length > 0
          ? `<section data-key="sim-esim" style="display:flex;flex-direction:column;gap:6px">
               <div style="font-size:11.5px;font-weight:500;color:var(--muted)">${esimSlots.length >= 3 ? "内置官方三网 eSIM" : "内置官方流量 eSIM"}</div>
               <div style="display:flex;gap:8px">
                 ${esimSlots.map((s) => renderSlotCard(s, state, ui, esimSlots.length >= 3)).join("")}
               </div>
             </section>`
          : ""
      }

      ${
        showSmartSwitchHint
          ? `<div data-key="sim-smart-hint" style="display:flex;align-items:flex-start;gap:6px;padding:6px 10px;border-radius:9px;background:var(--accent-soft);font-size:11px;color:var(--muted)">
               <svg width="12" height="12" viewBox="0 0 16 16" fill="none" style="color:var(--accent);flex-shrink:0;margin-top:1.5px" aria-hidden="true">
                 <path d="M13.2 5.5A5.5 5.5 0 0 0 3.3 4.8M2.8 2.6V5.2H5.4M2.8 10.5A5.5 5.5 0 0 0 12.7 11.2M13.2 13.4V10.8H10.6" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
               </svg>
               <span>网页后台已开启「智能切卡」，无信号或未激活时可能自动切回另一张卡</span>
             </div>`
          : ""
      }

      ${bottomBoxHtml}
    </div>
  `;

  return renderMagpieScroll("sim", stackHtml);
}
