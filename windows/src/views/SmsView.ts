import { escapeHtml } from "../components/chrome";
import { renderMagpieScroll } from "../components/scrollbar";
import { computeSmsCounterLocal } from "../components/smsCounter";
import type { AppViewStateDto, SmsCounterInfo, SmsItem } from "../types";

export { computeSmsCounterLocal };

export interface SmsUiState {
  isComposeOpen: boolean;
  isConfirmingSend: boolean;
  isCleanupOpen: boolean;
  pendingCleanupMode: "oldest20" | "allRead" | null;
  confirmDeleteId: string | null;
  copiedSmsId: string | null;
  draftRecipient: string;
  draftBody: string;
  isDraftDirty: boolean;
}

export function normalizeSmsRecipient(raw: string): string {
  return raw.trim().replace(/[\s-]/g, "");
}

export function resolveEffectiveSmsDraft(
  state: AppViewStateDto,
  ui: SmsUiState,
): { recipient: string; body: string; counter: SmsCounterInfo } {
  if (ui.isDraftDirty) {
    return {
      recipient: ui.draftRecipient,
      body: ui.draftBody,
      counter: computeSmsCounterLocal(ui.draftBody),
    };
  }
  return {
    recipient: state.smsDraftRecipient,
    body: state.smsDraftBody,
    counter: state.smsCounter,
  };
}

function renderSmsStatusBadge(tag: number): string {
  if (tag === 2) {
    return `<span class="badge-sms-muted">已发送</span>`;
  }
  if (tag === 3) {
    return `<span class="badge-sms-danger">发送失败</span>`;
  }
  if (tag === 4) {
    return `<span class="badge-sms-muted">草稿</span>`;
  }
  return "";
}

function renderSmsCard(
  item: SmsItem,
  locked: boolean,
  confirmDeleteId: string | null,
  copiedSmsId: string | null,
): string {
  const isUnread = item.tag === 1;
  const isSentOrFailed = item.tag === 2 || item.tag === 3;
  const isConfirmingDelete = confirmDeleteId === item.id;
  const isJustCopied = copiedSmsId === item.id;
  const safeId = escapeHtml(item.id);
  const safeRawDate = escapeHtml(item.rawDate);

  const headerNumber = item.number
    ? isSentOrFailed
      ? `发往 ${item.number}`
      : item.number
    : "未知号码";
  const unreadDotHtml = isUnread
    ? `<span class="status-dot" data-key="unread-dot" style="color:var(--accent)"></span>`
    : "";
  const statusBadgeHtml = renderSmsStatusBadge(item.tag);

  // Strip only leading/trailing empty newlines while preserving internal multi-line structure;
  // render strictly flush with zero template indentation inside `.sms-body-text` (`white-space: pre-wrap`).
  const cleanBody = item.body.replace(/^\r?\n+|\r?\n+$/g, "");

  const otpBtnHtml = item.otpCode
    ? `<button type="button" class="btn btn-accent-soft tabular" data-action="copy-otp" data-id="${safeId}" data-code="${escapeHtml(item.otpCode)}" style="padding:3px 9px;border-radius:6px;font-size:11.5px;font-weight:600">${isJustCopied ? `✓ 已复制 ${escapeHtml(item.otpCode)}` : `复制验证码 ${escapeHtml(item.otpCode)}`}</button>`
    : "";

  const markReadBtnHtml = isUnread
    ? `<button type="button" class="btn btn-canvas btn-chip" data-action="mark-sms-read" data-id="${safeId}" ${locked ? "disabled" : ""}>标为已读</button>`
    : "";

  const confirmDeleteHtml = isConfirmingDelete
    ? `<div class="confirm-box confirm-box-danger" data-key="sms-confirm-del">
        <span class="confirm-text">确认永久删除此短信？</span>
        <div class="row-actions-sm">
          <button type="button" class="btn btn-card btn-confirm-sms" data-action="cancel-sms-delete" style="font-weight:400">取消</button>
          <button type="button" class="btn btn-danger-solid btn-confirm-sms" data-action="confirm-delete-sms" data-id="${safeId}" ${locked ? "disabled" : ""}>${locked ? "删除中…" : "删除"}</button>
        </div>
      </div>`
    : "";

  return `
    <article class="magpie-card list-card" data-key="sms:${safeId}:${safeRawDate}">
      <div class="row-between">
        <div class="row-inline">
          ${unreadDotHtml}
          <span class="tabular item-title">${escapeHtml(headerNumber)}</span>
          ${statusBadgeHtml}
        </div>
        <span class="tabular" style="font-size:11.5px;color:var(--muted);flex-shrink:0;white-space:nowrap">${escapeHtml(item.displayTime)}</span>
      </div>
      <div class="sms-body-text">${escapeHtml(cleanBody)}</div>
      <div style="display:flex;align-items:center;justify-content:space-between;gap:6px;padding-top:1px">
        <div style="display:flex;align-items:center;gap:6px">${otpBtnHtml}</div>
        <div class="row-actions-sm" style="margin-left:auto">
          ${markReadBtnHtml}
          <button type="button" class="btn btn-sms-delete ${isConfirmingDelete ? "active" : ""}" data-action="prompt-delete-sms" data-id="${safeId}" ${locked ? "disabled" : ""}>删除</button>
        </div>
      </div>
      ${confirmDeleteHtml}
    </article>
  `;
}

// Region-level memo cache for the SMS card list (skips rebuilding up to 100 cards on 2s polls).
interface SmsListCache {
  items: SmsItem[];
  locked: boolean;
  confirmDeleteId: string | null;
  copiedSmsId: string | null;
  html: string;
}

let smsListCache: SmsListCache | null = null;

function areSmsItemsEqual(a: SmsItem[], b: SmsItem[]): boolean {
  if (a === b) return true;
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    const x = a[i];
    const y = b[i];
    if (
      x.id !== y.id ||
      x.tag !== y.tag ||
      x.rawDate !== y.rawDate ||
      x.displayTime !== y.displayTime ||
      x.number !== y.number ||
      x.otpCode !== y.otpCode ||
      x.body !== y.body
    ) {
      return false;
    }
  }
  return true;
}

function renderSmsListMemoized(
  items: SmsItem[],
  locked: boolean,
  confirmDeleteId: string | null,
  copiedSmsId: string | null,
): string {
  if (
    smsListCache &&
    smsListCache.locked === locked &&
    smsListCache.confirmDeleteId === confirmDeleteId &&
    smsListCache.copiedSmsId === copiedSmsId &&
    areSmsItemsEqual(smsListCache.items, items)
  ) {
    return smsListCache.html;
  }
  const html = `
    <div class="scroll-stack" style="gap:8px">
      ${
        items.length === 0
          ? `<div class="empty-state" data-key="empty-sms">暂无短信记录</div>`
          : items
              .map((it) => renderSmsCard(it, locked, confirmDeleteId, copiedSmsId))
              .join("")
      }
    </div>
  `;
  smsListCache = { items, locked, confirmDeleteId, copiedSmsId, html };
  return html;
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
      ? `<div class="toolbar-pad" data-key="sms-alert">
           <div class="inline-banner ${isFull ? "error" : "warn"}" style="justify-content:space-between;border-radius:9px;padding:6px 10px">
             <span class="tabular sms-capacity-text" style="color:${isFull ? "var(--red)" : "var(--text)"}">${isFull ? `短信存储已满（${used}/${total}），无法收发新短信` : `短信空间仅剩 ${remaining} 条（${used}/${total}），建议及时清理`}</span>
             ${
               !ui.isCleanupOpen && hasAnySms
                 ? `<button type="button" class="link-btn" data-action="open-sms-cleanup" style="font-size:11px;font-weight:600;color:${alertColor}">立即清理 ›</button>`
                 : ""
             }
           </div>
         </div>`
      : "";

  const esimNoticeHtml = isBuiltInEsim
    ? `<div class="toolbar-pad" data-key="sms-esim">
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
      <div class="toolbar-pad" data-key="sms-cleanup">
        <div class="magpie-card list-card-lg">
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
              ? `<div class="confirm-box confirm-box-danger" data-key="sms-cleanup-confirm">
                   <span class="tabular confirm-text">${escapeHtml(confirmTitle)}</span>
                   <div class="row-actions-sm">
                     <button type="button" class="btn btn-card btn-confirm-xs" data-action="cancel-sms-cleanup-confirm" style="font-weight:400">取消</button>
                     <button
                       type="button"
                       class="btn btn-danger-solid btn-confirm-xs"
                       data-action="confirm-sms-cleanup"
                       data-mode="${ui.pendingCleanupMode}"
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
    const draft = resolveEffectiveSmsDraft(state, ui);
    const cnt = draft.counter;
    const cleanRecipient = normalizeSmsRecipient(draft.recipient);
    const simLabel = activeSlot?.shortTitle || "当前 SIM";
    // Preserve leading `\n` across HTML5 `<textarea>` innerHTML parsing.
    const safeTextareaBody = draft.body.startsWith("\n")
      ? `\n${draft.body}`
      : draft.body;

    composeHtml = `
      <div class="toolbar-pad" data-key="sms-compose">
        <div class="magpie-card list-card-lg">
          <div class="input-box">
            <input
              id="sms-recipient-input"
              type="text"
              class="magpie-input"
              style="padding:6px 10px"
              data-ascii="true"
              data-field="sms-recipient"
              autocomplete="off"
              spellcheck="false"
              placeholder="收件人号码（如 10001）"
              value="${escapeHtml(draft.recipient)}"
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
          <div class="row-between">
            <span id="sms-counter-label" class="tabular" style="font-size:11.5px;color:${cnt.isOverLimit ? "var(--red)" : "var(--muted)"}">${cnt.codeUnits} / ${cnt.currentCap} 字符 (${cnt.parts} 条)</span>
            <button
              id="sms-send-btn"
              type="button"
              class="btn btn-primary"
              data-action="prompt-send-sms"
              style="padding:4px 12px;border-radius:8px;font-size:12px"
              ${locked || cnt.isOverLimit ? "disabled" : ""}
            >发送</button>
          </div>
          ${
            ui.isConfirmingSend
              ? `<div class="confirm-box-warn" data-key="sms-confirm-send">
                   <div class="confirm-text">确认经 ${escapeHtml(simLabel)} 发往 ${escapeHtml(cleanRecipient)}（${cnt.parts} 条）？</div>
                   <div style="display:flex;justify-content:flex-end;gap:6px">
                     <button type="button" class="btn btn-card btn-confirm-xs" data-action="cancel-send-sms" style="font-weight:400">取消</button>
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

  const listInnerHtml = renderSmsListMemoized(
    state.smsItems,
    locked,
    ui.confirmDeleteId,
    ui.copiedSmsId,
  );

  return `
    <div class="view-col" data-key="view:sms">
      <div class="toolbar-pad" data-key="sms-toolbar" style="display:flex;align-items:center;justify-content:space-between;gap:6px">
        <span class="tabular text-ellipsis" style="font-size:12px;color:${countColor}">已存 ${used} / ${total} 条 · ${escapeHtml(simSuffix)}</span>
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
