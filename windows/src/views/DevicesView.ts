import { escapeHtml } from "../components/chrome";
import { renderMagpieScroll } from "../components/scrollbar";
import type { AppViewStateDto, BlockedDevice, ConnectedDevice } from "../types";

export interface DevicesUiState {
  filterMode: "online" | "blocked";
  editingDeviceId: string | null;
  renameDraft: string;
  renameError: string | null;
  confirmBlockId: string | null;
  confirmUnblockId: string | null;
}

export function validateDeviceNameClient(raw: string): string | null {
  const trimmed = raw.trim();
  if (!trimmed || trimmed.length > 32) {
    return "名称需为 1~32 个字符，且不能包含 + ; \" \\";
  }
  for (let i = 0; i < trimmed.length; i++) {
    const ch = trimmed[i];
    const code = trimmed.charCodeAt(i);
    if (code < 0x20 || code === 0x7f || ch === "+" || ch === ";" || ch === '"' || ch === "\\") {
      return "名称需为 1~32 个字符，且不能包含 + ; \" \\";
    }
  }
  return null;
}

function renderOnlineCard(
  dev: ConnectedDevice,
  state: AppViewStateDto,
  ui: DevicesUiState,
): string {
  const locked = state.isWriteBusy;
  const isWhitelist = state.aclMode === "1";
  const isEditing = ui.editingDeviceId === dev.id;
  const isConfirmingBlock = ui.confirmBlockId === dev.id;

  const selfBadge = dev.isSelf
    ? `<span style="font-size:11px;font-weight:500;padding:1px 6px;border-radius:4px;background:var(--green-soft);color:var(--green);flex-shrink:0">本机</span>`
    : "";

  const blockBtnHtml = dev.isSelf
    ? `<button type="button" class="btn btn-canvas" style="padding:2.5px 8px;border-radius:6px;font-size:11.5px;font-weight:400;color:var(--muted)" disabled title="禁止拉黑当前本机，防止断开管理连接">拉黑</button>`
    : `<button
         type="button"
         class="btn btn-danger-soft"
         data-action="prompt-block-device"
         data-id="${escapeHtml(dev.id)}"
         style="padding:2.5px 8px;border-radius:6px;font-size:11.5px;font-weight:400"
         ${locked || isWhitelist ? "disabled" : ""}
       >拉黑</button>`;

  const editRowHtml = isEditing
    ? `
      <div style="display:flex;flex-direction:column;gap:4px;padding-top:2px">
        <div style="display:flex;gap:6px">
          <div class="input-box compact" style="flex:1">
            <input
              id="rename-input-${escapeHtml(dev.id)}"
              type="text"
              class="magpie-input"
              data-pinyin-safe="true"
              data-field="device-rename"
              data-submit-action="submit-rename-device"
              data-id="${escapeHtml(dev.id)}"
              maxlength="32"
              placeholder="输入设备备注名（1~32 字符）"
              value="${escapeHtml(ui.renameDraft)}"
            />
          </div>
          <button
            type="button"
            class="btn btn-primary"
            data-action="submit-rename-device"
            data-id="${escapeHtml(dev.id)}"
            style="padding:5px 9px;border-radius:6px;font-size:11.5px"
            ${locked ? "disabled" : ""}
          >${locked ? "保存中…" : "保存"}</button>
          <button
            type="button"
            class="btn btn-card"
            data-action="cancel-device-inline"
            style="padding:5px 8px;border-radius:6px;font-size:11.5px;font-weight:400"
          >取消</button>
        </div>
        ${ui.renameError ? `<div style="font-size:11px;color:var(--red)">${escapeHtml(ui.renameError)}</div>` : ""}
      </div>
    `
    : "";

  const confirmBlockHtml =
    isConfirmingBlock && !dev.isSelf
      ? `
        <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px;margin-top:2px;border-radius:8px;background:var(--red-soft);border:1px solid var(--red-border)">
          <span style="font-size:11.5px;color:var(--text)">拉黑后将立即断开其网络</span>
          <div style="display:flex;gap:5px;flex-shrink:0">
            <button type="button" class="btn btn-card" data-action="cancel-device-inline" style="padding:3px 8px;border-radius:5px;font-size:11.5px;font-weight:400">取消</button>
            <button
              type="button"
              class="btn btn-danger-solid"
              data-action="confirm-block-device"
              data-id="${escapeHtml(dev.id)}"
              style="padding:3px 8px;border-radius:5px;font-size:11.5px"
              ${locked ? "disabled" : ""}
            >${locked ? "处理中…" : "确认拉黑"}</button>
          </div>
        </div>
      `
      : "";

  return `
    <div class="magpie-card" style="padding:10px;display:flex;flex-direction:column;gap:6px">
      <div style="display:flex;align-items:center;justify-content:space-between;gap:8px">
        <div style="display:flex;align-items:center;gap:6px;min-width:0">
          <span style="font-size:12px;font-weight:600;color:var(--text);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${escapeHtml(dev.name)}</span>
          ${selfBadge}
        </div>
        <div style="display:flex;align-items:center;gap:5px;flex-shrink:0">
          <button
            type="button"
            class="btn btn-canvas"
            data-action="start-rename-device"
            data-id="${escapeHtml(dev.id)}"
            data-name="${escapeHtml(dev.name)}"
            style="padding:2.5px 8px;border-radius:6px;font-size:11.5px;font-weight:400"
            ${locked ? "disabled" : ""}
          >改名</button>
          ${blockBtnHtml}
        </div>
      </div>
      <div class="mono" style="display:flex;justify-content:space-between;font-size:11.5px;color:var(--muted)">
        <span>${escapeHtml(dev.ip || "—")}</span>
        <span>${escapeHtml(dev.displayMac)}</span>
      </div>
      ${editRowHtml}
      ${confirmBlockHtml}
    </div>
  `;
}

function renderBlockedCard(
  dev: BlockedDevice,
  state: AppViewStateDto,
  ui: DevicesUiState,
): string {
  const locked = state.isWriteBusy || state.aclMode === "1";
  const isConfirming = ui.confirmUnblockId === dev.id;

  const confirmUnblockHtml = isConfirming
    ? `<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px;margin-top:2px;border-radius:8px;background:var(--accent-soft);border:1px solid var(--accent-border)">
         <span style="font-size:11.5px;color:var(--text)">确认移出黑名单并允许重连？</span>
         <div style="display:flex;gap:5px;flex-shrink:0">
           <button type="button" class="btn btn-card" data-action="cancel-device-inline" style="padding:3px 8px;border-radius:5px;font-size:11.5px;font-weight:400">取消</button>
           <button
             type="button"
             class="btn btn-primary"
             data-action="confirm-unblock-device"
             data-id="${escapeHtml(dev.id)}"
             style="padding:3px 8px;border-radius:5px;font-size:11.5px"
             ${locked ? "disabled" : ""}
           >${state.isWriteBusy ? "处理中…" : "确认移出"}</button>
         </div>
       </div>`
    : "";

  return `
    <div class="magpie-card" style="padding:10px;display:flex;flex-direction:column;gap:6px">
      <div style="display:flex;align-items:center;justify-content:space-between;gap:8px">
        <span style="font-size:12px;font-weight:600;color:var(--text);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${escapeHtml(dev.name)}</span>
        <button
          type="button"
          class="btn btn-accent-soft"
          data-action="prompt-unblock-device"
          data-id="${escapeHtml(dev.id)}"
          style="padding:2.5px 8px;border-radius:6px;font-size:11.5px;flex-shrink:0"
          ${locked ? "disabled" : ""}
        >移出黑名单</button>
      </div>
      <div style="display:flex;justify-content:space-between;align-items:center;font-size:11.5px;color:var(--muted)">
        <span>已拦截（离线）</span>
        <span class="mono">${escapeHtml(dev.displayMac)}</span>
      </div>
      ${confirmUnblockHtml}
    </div>
  `;
}

export function renderDevicesView(
  state: AppViewStateDto,
  ui: DevicesUiState,
): string {
  const isWhitelist = state.aclMode === "1";
  const onlineActive = ui.filterMode === "online";

  let listHtml: string;
  if (onlineActive) {
    if (state.onlineDevices.length === 0) {
      listHtml = `<div style="text-align:center;color:var(--muted);padding:44px 0;font-size:12px">暂无已接入设备</div>`;
    } else {
      listHtml = state.onlineDevices
        .map((d) => renderOnlineCard(d, state, ui))
        .join("");
    }
  } else if (state.blockedDevices.length === 0) {
    listHtml = `<div style="text-align:center;color:var(--muted);padding:44px 0;font-size:12px">黑名单为空</div>`;
  } else {
    listHtml = state.blockedDevices
      .map((d) => renderBlockedCard(d, state, ui))
      .join("");
  }

  const stackHtml = `
    <div class="scroll-stack" style="gap:8px">
      ${listHtml}
    </div>
  `;

  return `
    <div style="display:flex;flex-direction:column;flex:1;min-height:0">
      <div style="display:flex;align-items:center;gap:6px;padding:0 16px 8px 16px;flex-shrink:0">
        <button
          type="button"
          class="btn tabular"
          data-action="set-device-filter"
          data-mode="online"
          style="padding:4px 10px;border-radius:8px;font-size:12px;background:${onlineActive ? "var(--accent-soft)" : "transparent"};color:${onlineActive ? "var(--accent)" : "var(--muted)"}"
        >已接入 (${state.onlineDevices.length})</button>
        <button
          type="button"
          class="btn tabular"
          data-action="set-device-filter"
          data-mode="blocked"
          style="padding:4px 10px;border-radius:8px;font-size:12px;background:${!onlineActive ? "var(--accent-soft)" : "transparent"};color:${!onlineActive ? "var(--accent)" : "var(--muted)"}"
        >黑名单 (${state.blockedDevices.length})</button>
      </div>

      ${
        isWhitelist
          ? `<div style="padding:0 16px 8px 16px;flex-shrink:0">
               <div class="inline-banner warn" style="border-radius:9px;padding:6px 10px">
                 <svg width="12" height="12" viewBox="0 0 16 16" fill="currentColor" style="color:var(--orange);flex-shrink:0" aria-hidden="true">
                   <path d="M7.13 2.3a1 1 0 0 1 1.74 0l5.4 9.5A1 1 0 0 1 13.4 13.3H2.6a1 1 0 0 1-.87-1.5l5.4-9.5ZM8 5.8a.65.65 0 0 0-.65.65v2.6a.65.65 0 0 0 1.3 0v-2.6A.65.65 0 0 0 8 5.8Zm0 5.6a.75.75 0 1 0 0-1.5.75.75 0 0 0 0 1.5Z"/>
                 </svg>
                 <span>路由器当前启用了白名单模式，为防断网已禁止修改黑名单</span>
               </div>
             </div>`
          : ""
      }

      ${renderMagpieScroll(`devices-${ui.filterMode}`, stackHtml)}
    </div>
  `;
}
