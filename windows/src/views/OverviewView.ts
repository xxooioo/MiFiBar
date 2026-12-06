import { escapeHtml } from "../components/chrome";
import { renderMagpieScroll } from "../components/scrollbar";
import type { AppViewStateDto, SignalGrade, ThermalLevel } from "../types";

function formatSpeed(mbps: number): string {
  return mbps >= 100 ? mbps.toFixed(0) : mbps.toFixed(1);
}

function formatMetricNumber(val: number): string {
  return Math.abs(Math.round(val) - val) < 0.05 ? val.toFixed(0) : val.toFixed(1);
}

function formatQuotaNumber(gb: number): string {
  return Math.abs(Math.round(gb) - gb) < 0.001 ? gb.toFixed(0) : gb.toFixed(1);
}

function formatSummaryGb(gb: number): string {
  return gb >= 1000 ? `${gb.toFixed(1)} GB` : `${gb.toFixed(2)} GB`;
}

function gradeClass(grade: SignalGrade | null): string {
  switch (grade) {
    case "优秀":
      return "grade-excellent";
    case "良好":
      return "grade-good";
    case "一般":
      return "grade-fair";
    case "较差":
      return "grade-poor";
    default:
      return "";
  }
}

function thermalClass(level: ThermalLevel): string {
  switch (level) {
    case "normal":
      return "thermal-normal";
    case "warm":
      return "thermal-warm";
    case "hot":
      return "thermal-hot";
    default:
      return "thermal-unknown";
  }
}

function resolveBandAndQciFooter(state: AppViewStateDto): string {
  const snap = state.snapshot;
  if (!snap) return "—";
  const parts: string[] = [];
  if (snap.bandSummary && snap.bandSummary !== "—") {
    parts.push(snap.bandSummary);
  }
  let qci = snap.qciLabel?.trim() || "";
  if (!qci && snap.qciSummary.startsWith("QCI ")) {
    qci = snap.qciSummary.split(" · ")[0] || "";
  }
  if (qci) {
    parts.push(qci);
  }
  return parts.length > 0 ? parts.join(" · ") : "—";
}

function resolveModulationFooter(state: AppViewStateDto): string {
  const raw = state.snapshot?.modulationSummary?.trim() || "";
  if (!raw || raw === "调制 —") {
    return "—";
  }
  return raw
    .replace(/^调制\s*/, "")
    .replace(/DL\s+/g, "下行 ")
    .replace(/UL\s+/g, "上行 ");
}

function renderBatteryPill(
  pct: number | null,
  isCharging: boolean,
): string {
  if (pct === null || pct === undefined) {
    return "";
  }
  const isLow = pct <= 20 && !isCharging;
  const cls = isCharging ? "charging" : isLow ? "low" : "";
  const boltSvg = isCharging
    ? `<svg width="9" height="10" viewBox="0 0 10 12" fill="currentColor" aria-hidden="true"><path d="M6.1 0.8L1.5 6.8H5.1L3.9 11.2L8.5 5.2H4.9L6.1 0.8Z"/></svg>`
    : `<svg width="12" height="9" viewBox="0 0 14 10" fill="none" aria-hidden="true"><rect x="0.8" y="1.4" width="10.8" height="7.2" rx="1.6" stroke="currentColor" stroke-width="1.25"/><path d="M12.8 3.6V6.4" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/><rect x="2.3" y="2.9" width="${Math.max(
        1.2,
        Math.min(7.8, (pct / 100) * 7.8),
      ).toFixed(1)}" height="4.2" rx="0.7" fill="currentColor"/></svg>`;

  return `<span class="battery-pill ${cls}" data-key="ov-battery">${boltSvg}<span>${pct}%</span></span>`;
}

function renderSpeedArrowSvg(direction: "down" | "up"): string {
  const path =
    direction === "down"
      ? "M5 1.5V8.5M5 8.5L2.2 5.7M5 8.5L7.8 5.7"
      : "M5 8.5V1.5M5 1.5L2.2 4.3M5 1.5L7.8 4.3";
  return `<svg width="10" height="10" viewBox="0 0 10 10" fill="none" style="color:var(--subtle);flex-shrink:0" aria-hidden="true"><path d="${path}" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
}

function renderSignalTile(
  label: string,
  val: number | null,
  unit: string,
  grade: SignalGrade | null,
): string {
  const gradeHtml = grade
    ? `<span class="grade-tag ${gradeClass(grade)}"><span class="status-dot"></span>${grade}</span>`
    : "";
  const valHtml =
    val !== null && val !== undefined
      ? `<span class="tile-big">${formatMetricNumber(val)}</span><span class="tile-unit">${unit}</span>`
      : `<span class="tile-big muted">—</span>`;

  return `
    <div class="metric-tile">
      <div class="tile-top">
        <span class="tile-label">${label}</span>
        ${gradeHtml}
      </div>
      <div class="tile-value-row">${valHtml}</div>
    </div>
  `;
}

export function renderOverviewView(state: AppViewStateDto): string {
  const snap = state.snapshot;
  const dl = snap?.downloadMbps ?? null;
  const ul = snap?.uploadMbps ?? null;
  const temp = snap?.cpuTempC ?? null;
  const tCls = thermalClass(snap?.thermalLevel ?? "unknown");

  const traffic = state.activeTraffic;
  const activeCardRaw = snap?.activeSim ?? state.preferredQuotaSim;
  const hasGap = Boolean(traffic.hasPossibleGap);
  const gapTooltip = `${traffic.gapNoticeText || "检测到随身 Wi-Fi 曾重启，离线期间流量可能漏记"}，点击前往校准`;
  const hasQuota = traffic.quotaGB > 0;
  const pct = Math.max(0, Math.min(1, traffic.progressFraction));
  const fillStyle =
    pct > 0 ? `width: max(4px, ${(pct * 100).toFixed(2)}%)` : "width: 0%";
  const fillCls = traffic.isOverQuota
    ? "over"
    : traffic.progressFraction >= 0.85
      ? "warn"
      : "";

  const trafficRightHtml = hasQuota
    ? `<div class="traffic-right">
         <span class="traffic-used ${traffic.isOverQuota ? "over" : ""}">${traffic.usedGB.toFixed(2)} GB</span>
         <span class="traffic-quota">/ ${formatQuotaNumber(traffic.quotaGB)} GB</span>
       </div>`
    : `<div class="traffic-right" style="gap:6px">
         <span style="display:inline-flex;align-items:baseline;gap:3px">
           <span class="traffic-quota">已用</span>
           <span class="traffic-used">${traffic.usedGB.toFixed(2)} GB</span>
         </span>
         <button type="button" class="link-btn" data-action="open-settings">设置套餐 ›</button>
       </div>`;

  const todayLabel = state.supportsSimSwitching ? "今日合计" : "今日已用";
  const monthLabel = state.supportsSimSwitching ? "本月合计" : "本月已用";
  const bandQci = resolveBandAndQciFooter(state);
  const modFooter = resolveModulationFooter(state);

  const stackHtml = `
    <div class="scroll-stack">
      <!-- Card 1: Speed & CPU Temperature -->
      <section class="magpie-card" data-key="ov-speed" style="padding:12px 14px">
        <div class="card-header-row">
          <span class="card-title">实时速率与温度</span>
          ${renderBatteryPill(
            snap?.batteryPercent ?? null,
            snap?.isBatteryCharging ?? false,
          )}
        </div>
        <div class="metric-grid-3">
          <div class="metric-tile">
            <div class="tile-top">
              <span class="tile-label">下行速率</span>
              ${renderSpeedArrowSvg("down")}
            </div>
            <div class="tile-value-row">
              ${
                dl !== null
                  ? `<span class="tile-big">${formatSpeed(dl)}</span><span class="tile-unit">Mb/s</span>`
                  : `<span class="tile-big muted">—</span>`
              }
            </div>
          </div>

          <div class="metric-tile">
            <div class="tile-top">
              <span class="tile-label">上行速率</span>
              ${renderSpeedArrowSvg("up")}
            </div>
            <div class="tile-value-row">
              ${
                ul !== null
                  ? `<span class="tile-big">${formatSpeed(ul)}</span><span class="tile-unit">Mb/s</span>`
                  : `<span class="tile-big muted">—</span>`
              }
            </div>
          </div>

          <div class="metric-tile">
            <div class="tile-top">
              <span class="tile-label">CPU温度</span>
            </div>
            <div class="tile-value-row">
              ${
                temp !== null
                  ? `<span class="tile-big ${tCls}">${temp}</span><span class="tile-unit ${tCls}" style="font-weight:500">°C</span>`
                  : `<span class="tile-big muted">—</span>`
              }
            </div>
          </div>
        </div>
      </section>

      <!-- Card 2: Cellular Signal -->
      <section class="magpie-card" data-key="ov-signal" style="padding:12px 14px">
        <div class="card-header-row">
          <span class="card-title">蜂窝信号</span>
        </div>
        <div class="metric-grid-3">
          ${renderSignalTile("RSRP", snap?.rsrp ?? null, "dBm", snap?.rsrpGrade ?? null)}
          ${renderSignalTile("SINR", snap?.sinr ?? null, "dB", snap?.sinrGrade ?? null)}
          ${renderSignalTile("RSRQ", snap?.rsrq ?? null, "dB", snap?.rsrqGrade ?? null)}
        </div>
        <div class="radio-footer-row">
          <span title="${escapeHtml(bandQci)}">${escapeHtml(bandQci)}</span>
          <span title="${escapeHtml(modFooter)}">${escapeHtml(modFooter)}</span>
        </div>
      </section>

      <!-- Card 3: Local Traffic Ledger -->
      <section class="magpie-card" data-key="ov-traffic">
        <div class="traffic-top">
          <div class="card-header-row">
            <div class="traffic-title-group">
              <span class="card-title">本卡流量</span>
              ${
                hasGap
                  ? `<span class="traffic-gap-pill" data-key="ov-traffic-gap">
                       <button type="button" class="traffic-gap-open" data-action="open-settings-calibrate" data-card="${escapeHtml(activeCardRaw)}" title="${escapeHtml(gapTooltip)}">
                         <span class="traffic-gap-dot"></span>
                         <span>可能漏记 ›</span>
                       </button>
                       <span class="traffic-gap-sep"></span>
                       <button type="button" class="traffic-gap-dismiss" data-action="dismiss-traffic-gap" data-card="${escapeHtml(activeCardRaw)}" title="忽略本次漏记提示">×</button>
                     </span>`
                  : ""
              }
            </div>
            ${trafficRightHtml}
          </div>
          ${
            hasQuota
              ? `<div class="progress-track" data-key="ov-progress"><div class="progress-fill ${fillCls}" style="${fillStyle}"></div></div>`
              : ""
          }
        </div>
        <div class="hairline-divider"></div>
        <div class="traffic-totals">
          <div class="traffic-total-row">
            <span class="traffic-total-label">${todayLabel}</span>
            <span class="traffic-total-val">${formatSummaryGb(state.totalTodayTrafficUsedGB)}</span>
          </div>
          <div class="traffic-total-row">
            <span class="traffic-total-label">${monthLabel}</span>
            <span class="traffic-total-val">${formatSummaryGb(state.totalTrafficUsedGB)}</span>
          </div>
        </div>
      </section>
    </div>
  `;

  return renderMagpieScroll("overview", stackHtml);
}
