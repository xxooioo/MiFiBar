import { escapeHtml } from "../components/chrome";
import { renderMagpieScroll } from "../components/scrollbar";
import type { AppViewStateDto, SmsItem } from "../types";

export interface SmsUiState {
  isComposeOpen: boolean;
  isConfirmingSend: boolean;
  isCleanupOpen: boolean;
  pendingCleanupMode: "oldest20" | "allRead" | null;
  confirmDeleteId: string | null;
  copiedSmsId: string | null;
}

export function normalizeSmsRecipient(raw: string): string {
  return raw.trim().replace(/[\s-]/g, "");
}

function renderSmsStatusBadge(tag: number): string {
  if (tag === 2) {
    return `<span style="font-size:10.5px;color:var(--muted);background:var(--canvas);border:1px solid var(--border);border-radius:4px;padding:1px 5px;white-space:nowrap;flex-shrink:0">已发送</span>`;
  }
  if (tag === 3) {
    return `<span style="font-size:10.5px;color:var(--red);background:var(--red-soft);border-radius:4px;padding:1px 5px;white-space:nowrap;flex-shrink:0">发送失败</span>`;
  }
  if (tag === 4) {
    return `<span style="font-size:10.5px;color:var(--muted);background:var(--canvas);border:1px solid var(--border);border-radius:4px;padding:1px 5px;white-space:nowrap;flex-shrink:0">草稿</span>`;
  }
  return "";
}

function renderSmsCard(
  item: SmsItem,
  state: AppViewStateDto,
  ui: SmsUiState,
): string {
  const locked = state.isWriteBusy;
  const isUnread = item.tag === 1;
  const isSentOrFailed = item.tag === 2 || item.tag === 3;
  const isConfirmingDelete = ui.confirmDeleteId === item.id;
  const isJustCopied = ui.copiedSmsId === item.id;

  const headerNumber = item.number
    ? isSentOrFailed
      ? `发往 ${item.number}`
      : item.number
    : "未知号码";
  const unreadDotHtml = isUnread
    ? `<span class="status-dot" style="color:var(--accent)"></span>`
    : "";
  const statusBadgeHtml = renderSmsStatusBadge(item.tag);

  // Strip only leading/trailing empty newlines while preserving internal multi-line structure;
  // render strictly flush with zero template indentation inside `.sms-body-text` (`white-space: pre-wrap`).
  const cleanBody = item.body.replace(/^\r?\n+|\r?\n+$/g, "");

  const otpBtnHtml = item.otpCode
    ? `<button type="button" class="btn btn-accent-soft tabular" data-action="copy-otp" data-id="${escapeHtml(item.id)}" data-code="${escapeHtml(item.otpCode)}" style="padding:3px 9px;border-radius:6px;font-size:11.5px;font-weight:600">${isJustCopied ? `✓ 已复制 ${escapeHtml(item.otpCode)}` : `复制验证码 ${escapeHtml(item.otpCode)}`}</button>`
    : "";

  const markReadBtnHtml = isUnread
    ? `<button type="button" class="btn btn-canvas" data-action="mark-sms-read" data-id="${escapeHtml(item.id)}" style="padding:2.5px 8px;border-radius:6px;font-size:11.5px;font-weight:400" ${locked ? "disabled" : ""}>标为已读</button>`
    : "";

  const confirmDeleteHtml = isConfirmingDelete
    ? `<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px;border-radius:8px;background:var(--red-soft);border:1px solid var(--red-border)">
        <span style="font-size:11.5px;color:var(--text)">确认永久删除此短信？</span>
        <div style="display:flex;gap:5px;flex-shrink:0">
          <button type="button" class="btn btn-card" data-action="cancel-sms-delete" style="padding:2.5px 8px;border-radius:5px;font-size:11.5px;font-weight:400">取消</button>
          <button type="button" class="btn btn-danger-solid" data-action="confirm-delete-sms" data-id="${escapeHtml(item.id)}" style="padding:2.5px 8px;border-radius:5px;font-size:11.5px" ${locked ? "disabled" : ""}>${locked ? "删除中…" : "删除"}</button>
        </div>
      </div>`
    : "";

  return `
    <article class="magpie-card" style="padding:10px;display:flex;flex-direction:column;gap:6px">
      <div style="display:flex;align-items:center;justify-content:space-between;gap:8px">
        <div style="display:flex;align-items:center;gap:6px;min-width:0">
          ${unreadDotHtml}
          <span class="tabular" style="font-size:12px;font-weight:600;color:var(--text);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${escapeHtml(headerNumber)}</span>
          ${statusBadgeHtml}
        </div>
        <span class="tabular" style="font-size:11.5px;color:var(--muted);flex-shrink:0;white-space:nowrap">${escapeHtml(item.displayTime)}</span>
      </div>
      <div class="sms-body-text">${escapeHtml(cleanBody)}</div>
      <div style="display:flex;align-items:center;justify-content:space-between;gap:6px;padding-top:1px">
        <div style="display:flex;align-items:center;gap:6px">${otpBtnHtml}</div>
        <div style="display:flex;align-items:center;gap:5px;margin-left:auto">
          ${markReadBtnHtml}
          <button type="button" class="btn btn-sms-delete ${isConfirmingDelete ? "active" : ""}" data-action="prompt-delete-sms" data-id="${escapeHtml(item.id)}" ${locked ? "disabled" : ""}>删除</button>
        </div>
      </div>
      ${confirmDeleteHtml}
    </article>
  `;
}

export function renderSmsView(
  state: AppViewStateDto,
  ui: SmsUiState,
): string {
  const locked = state.isWriteBusy;
  const activeSlot = state.cardDetails.find(
    (c) => c.rawValue === state.snapshot?.activeSim,
  );
  const isBuiltInEsim = Boolean(activeSlot?.isBuiltInESIM);
  const used = state.smsUsedCount;
  const total = state.smsTotalCapacity;
  const isFull = total > 0 && used >= total;
  const remaining = Math.max(0, total - used);
  const isNearFull = total > 0 && !isFull && remaining <= 10;
  const hasAnySms = state.smsItems.length > 0;
  const canOpenCleanup = hasAnySms && !locked;
  const canCompose = !locked && !isBuiltInEsim && !isFull;

  const cleanupTooltip = ui.isCleanupOpen
    ? "收起批量清理面板"
    : !hasAnySms
      ? "当前暂无短信记录"
      : locked
        ? "正在执行操作，请稍候"
        : "批量标为已读或清理历史短信";

  const composeTooltip = ui.isComposeOpen
    ? "收起写短信面板"
    : isBuiltInEsim
      ? "当前内置流量 eSIM 不支持发送短信"
      : isFull
        ? `设备短信存储已满（${used}/${total}），请先清理旧短信`
        : locked
          ? "正在执行操作，请稍候"
          : "撰写并发送新短信";

  const countColor = isFull
    ? "var(--red)"
    : isNearFull
      ? "var(--orange)"
      : "var(--muted)";
  const simSuffix = activeSlot?.shortTitle || "设备存储";

  const alertColor = isFull ? "var(--red)" : "var(--orange)";
  const alertHtml =
    isFull || isNearFull
      ? `<div style="padding:0 16px 8px 16px;flex-shrink:0">
           <div class="inline-banner ${isFull ? "error" : "warn"}" style="justify-content:space-between;border-radius:9px;padding:6px 10px">
             <span class="tabular" style="font-size:11px;color:${isFull ? "var(--red)" : "var(--text)"}">${isFull ? `短信存储已满（${used}/${total}），无法收发新短信` : `短信空间仅剩 ${remaining} 条（${used}/${total}），建议及时清理`}</span>
             ${
               !ui.isCleanupOpen && hasAnySms
                 ? `<button type="button" class="link-btn" data-action="open-sms-cleanup" style="font-size:11px;font-weight:600;color:${alertColor}">立即清理 ›</button>`
                 : ""
             }
           </div>
         </div>`
      : "";

  const esimNoticeHtml = isBuiltInEsim
    ? `<div style="padding:0 16px 8px 16px;flex-shrink:0">
         <div class="inline-banner warn" style="border-radius:9px;padding:6px 10px;font-size:11px;color:var(--muted);align-items:flex-start">
           <svg width="12" height="12" viewBox="0 0 16 16" fill="none" style="color:var(--orange);flex-shrink:0;margin-top:1.5px" aria-hidden="true">
             <circle cx="8" cy="8" r="6.4" stroke="currentColor" stroke-width="1.35"/>
             <path d="M8 7.2V11.2M8 5.1H8.01" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/>
           </svg>
           <span>当前为内置流量 eSIM，固件不支持发送普通短信（历史短信仍可查看、复制或删除）</span>
         </div>
       </div>`
    : "";

  let cleanupHtml = "";
  if (ui.isCleanupOpen && hasAnySms) {
    const hasUnread = state.unreadSmsListCount > 0;
    const hasDeletable = state.deletableSmsCount > 0;
    const clearTitle = hasDeletable
      ? `清空已读 (${state.deletableSmsCount})`
      : "清空已读";
    let confirmTitle = "";
    if (ui.pendingCleanupMode === "oldest20") {
      confirmTitle =
        state.deletableSmsCount > 20
          ? `确认删除最早的 ${state.oldest20DeletableCount} 条已读/已发短信？`
          : `当前共 ${state.oldest20DeletableCount} 条已读/已发短信，确认全部删除？`;
    } else if (ui.pendingCleanupMode === "allRead") {
      confirmTitle = `确认清空全部 ${state.deletableSmsCount} 条已读/已发短信？`;
    }

    cleanupHtml = `
      <div style="padding:0 16px 8px 16px;flex-shrink:0">
        <div class="magpie-card" style="padding:10px;display:flex;flex-direction:column;gap:8px">
          <div style="display:flex;justify-content:space-between;font-size:11.5px;color:var(--muted)">
            <span>删除操作将自动保留未读短信</span>
            ${hasUnread ? `<span class="tabular" style="font-size:11px;color:var(--accent)">未读 ${state.unreadSmsListCount} 条</span>` : ""}
          </div>
          <div style="display:flex;gap:6px">
            <button
              type="button"
              class="btn btn-accent-soft"
              data-action="mark-all-sms-read"
              style="flex:1;padding:5px 4px;border-radius:7px;font-size:11.5px"
              ${locked || !hasUnread ? "disabled" : ""}
            >全部标为已读</button>
            <button
              type="button"
              class="btn ${ui.pendingCleanupMode === "oldest20" ? "btn-accent-soft" : "btn-canvas"}"
              data-action="prompt-sms-cleanup"
              data-mode="oldest20"
              style="flex:1;padding:5px 4px;border-radius:7px;font-size:11.5px"
              ${locked || !hasDeletable ? "disabled" : ""}
            >删最早 20 条</button>
            <button
              type="button"
              class="btn btn-danger-soft tabular"
              data-action="prompt-sms-cleanup"
              data-mode="allRead"
              style="flex:1;padding:5px 4px;border-radius:7px;font-size:11.5px"
              ${locked || !hasDeletable ? "disabled" : ""}
            >${clearTitle}</button>
          </div>
          ${
            ui.pendingCleanupMode
              ? `<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:8px;border-radius:8px;background:var(--red-soft);border:1px solid var(--red-border)">
                   <span class="tabular" style="font-size:11.5px;color:var(--text)">${escapeHtml(confirmTitle)}</span>
                   <div style="display:flex;gap:5px;flex-shrink:0">
                     <button type="button" class="btn btn-card" data-action="cancel-sms-cleanup-confirm" style="padding:3px 8px;border-radius:5px;font-size:11.5px;font-weight:400">取消</button>
                     <button
                       type="button"
                       class="btn btn-danger-solid"
                       data-action="confirm-sms-cleanup"
                       data-mode="${ui.pendingCleanupMode}"
                       style="padding:3px 8px;border-radius:5px;font-size:11.5px"
                       ${locked ? "disabled" : ""}
                     >${locked ? "清理中…" : "确认删除"}</button>
                   </div>
                 </div>`
              : ""
          }
        </div>
      </div>
    `;
  }

  let composeHtml = "";
  if (ui.isComposeOpen && !isBuiltInEsim) {
    const cnt = state.smsCounter;
    const cleanRecipient = normalizeSmsRecipient(state.smsDraftRecipient);
    const simLabel = activeSlot?.shortTitle || "当前 SIM";
    // Preserve leading `\n` across HTML5 `<textarea>` innerHTML parsing.
    const safeTextareaBody = state.smsDraftBody.startsWith("\n")
      ? `\n${state.smsDraftBody}`
      : state.smsDraftBody;

    composeHtml = `
      <div style="padding:0 16px 8px 16px;flex-shrink:0">
        <div class="magpie-card" style="padding:10px;display:flex;flex-direction:column;gap:8px">
          <div class="input-box">
            <input
              id="sms-recipient-input"
              type="text"
              class="magpie-input"
              style="padding:6px 10px"
              data-ascii="true"
              data-field="sms-recipient"
              placeholder="收件人号码（如 10001）"
              value="${escapeHtml(state.smsDraftRecipient)}"
            />
          </div>
          <div class="input-box">
            <textarea
              id="sms-body-textarea"
              class="magpie-textarea"
              data-pinyin-safe="true"
              data-field="sms-body"
              placeholder="输入短信内容（Enter 仅换行，防误发）"
            >${escapeHtml(safeTextareaBody)}</textarea>
          </div>
          <div style="display:flex;align-items:center;justify-content:space-between;gap:8px">
            <span id="sms-counter-label" class="tabular" style="font-size:11.5px;color:${cnt.isOverLimit ? "var(--red)" : "var(--muted)"}">${cnt.codeUnits} / ${cnt.currentCap} 字符 (${cnt.parts} 条)</span>
            <button
              type="button"
              class="btn btn-primary"
              data-action="prompt-send-sms"
              style="padding:4px 12px;border-radius:8px;font-size:12px"
              ${locked || cnt.isOverLimit ? "disabled" : ""}
            >发送</button>
          </div>
          ${
            ui.isConfirmingSend
              ? `<div style="display:flex;flex-direction:column;gap:8px;padding:9px;border-radius:8px;background:var(--orange-soft);border:1px solid var(--orange-border)">
                   <div style="font-size:11.5px;color:var(--text)">确认经 ${escapeHtml(simLabel)} 发往 ${escapeHtml(cleanRecipient)}（${cnt.parts} 条）？</div>
                   <div style="display:flex;justify-content:flex-end;gap:6px">
                     <button type="button" class="btn btn-card" data-action="cancel-send-sms" style="padding:3px 8px;border-radius:5px;font-size:11.5px;font-weight:400">取消</button>
                     <button
                       type="button"
                       class="btn btn-primary"
                       data-action="confirm-send-sms"
                       style="padding:3px 9px;border-radius:5px;font-size:11.5px"
                       ${locked ? "disabled" : ""}
                     >${locked ? "发送中…" : "确认发送"}</button>
                   </div>
                 </div>`
              : ""
          }
        </div>
      </div>
    `;
  }

  const listInnerHtml = `
    <div class="scroll-stack" style="gap:8px">
      ${
        state.smsItems.length === 0
          ? `<div style="text-align:center;color:var(--muted);padding:44px 0;font-size:12px">暂无短信记录</div>`
          : state.smsItems.map((it) => renderSmsCard(it, state, ui)).join("")
      }
    </div>
  `;

  return `
    <div style="display:flex;flex-direction:column;flex:1;min-height:0">
      <div style="display:flex;align-items:center;justify-content:space-between;gap:6px;padding:0 16px 8px 16px;flex-shrink:0">
        <span class="tabular" style="font-size:12px;color:${countColor};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">已存 ${used} / ${total} 条 · ${escapeHtml(simSuffix)}</span>
        <div style="display:flex;gap:6px;flex-shrink:0">
          <button
            type="button"
            class="btn ${ui.isCleanupOpen ? "btn-accent-soft" : "btn-card"}"
            data-action="toggle-sms-cleanup"
            title="${escapeHtml(cleanupTooltip)}"
            style="padding:4px 9px;border-radius:8px;font-size:12px;font-weight:${ui.isCleanupOpen ? "500" : "400"}"
            ${!canOpenCleanup && !ui.isCleanupOpen ? "disabled" : ""}
          >${ui.isCleanupOpen ? "收起清理" : "清理"}</button>
          <button
            type="button"
            class="btn btn-primary"
            data-action="toggle-sms-compose"
            title="${escapeHtml(composeTooltip)}"
            style="padding:4px 10px;border-radius:8px;font-size:12px"
            ${!canCompose && !ui.isComposeOpen ? "disabled" : ""}
          >${ui.isComposeOpen ? "收起" : "写短信"}</button>
        </div>
      </div>

      ${alertHtml}
      ${esimNoticeHtml}
      ${cleanupHtml}
      ${composeHtml}
      ${renderMagpieScroll("sms", listInnerHtml)}
    </div>
  `;
}
