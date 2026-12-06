import AppKit
import MiFiBarCore
import SwiftUI

struct SmsTabView: View {
    private enum CleanupMode {
        case oldest20
        case allRead
    }

    @ObservedObject var viewModel: MiFiViewModel
    @Environment(\.magpieTheme) private var theme

    @State private var isComposeOpen: Bool = false
    @State private var isConfirmingSend: Bool = false
    @State private var isCleanupOpen: Bool = false
    @State private var pendingCleanupMode: CleanupMode?
    @State private var confirmDeleteID: String?
    @State private var copiedSmsID: String?
    @State private var copyFeedbackGeneration: UInt64 = 0

    var body: some View {
        let locked = viewModel.isWriteLocked
        let scheme = viewModel.currentSimSlotScheme
        let activeSim = viewModel.snapshot?.activeSim
        let isBuiltInESIM = activeSim?.isBuiltInESIM(for: scheme) == true
        let totalCap = viewModel.smsTotalCapacity
        let usedCount = viewModel.smsUsedCount
        let isStorageFull = totalCap > 0 && usedCount >= totalCap
        let remainingSlots = max(0, totalCap - usedCount)
        let isNearFull = totalCap > 0 && !isStorageFull && remainingSlots <= 10
        let hasAnySms = !viewModel.smsItems.isEmpty
        let hasNonUnread = viewModel.smsItems.contains { $0.tag.isBatchDeletable }
        let canOpenCleanup = hasAnySms && !locked
        let cleanupHelpText: String = {
            if isCleanupOpen { return "收起批量清理面板" }
            if !hasAnySms { return "当前暂无短信记录" }
            if locked { return "正在执行操作，请稍候" }
            return "批量标为已读或清理历史短信"
        }()
        let canCompose = !locked && !isBuiltInESIM && !isStorageFull
        let composeHelpText: String = {
            if isComposeOpen { return "收起写短信面板" }
            if isBuiltInESIM { return "当前内置流量 eSIM 不支持发送短信" }
            if isStorageFull {
                return "设备短信存储已满（\(usedCount)/\(totalCap)），请先清理旧短信"
            }
            if locked { return "正在执行操作，请稍候" }
            return "撰写并发送新短信"
        }()

        VStack(spacing: 0) {
            // Top Capacity + Cleanup + Compose Button Bar
            HStack(spacing: 6) {
                let simSuffix = activeSim?.shortTitle(for: scheme) ?? "设备存储"
                let countColor: Color = {
                    if isStorageFull { return theme.red }
                    if isNearFull { return theme.orange }
                    return theme.muted
                }()
                Text("已存 \(usedCount) / \(totalCap) 条 · \(simSuffix)")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundColor(countColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)

                Spacer(minLength: 4)

                MagpieHoverFillButton(
                    kind: isCleanupOpen ? .accentSoft(cornerRadius: 8) : .card(cornerRadius: 8)
                ) {
                    isComposeOpen = false
                    isConfirmingSend = false
                    pendingCleanupMode = nil
                    confirmDeleteID = nil
                    isCleanupOpen.toggle()
                } label: { _ in
                    Text(isCleanupOpen ? "收起清理" : "清理")
                        .font(.system(size: 12, weight: isCleanupOpen ? .medium : .regular))
                        .foregroundColor(isCleanupOpen ? theme.accent : theme.text)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                }
                .disabled(!canOpenCleanup && !isCleanupOpen)
                .opacity((!canOpenCleanup && !isCleanupOpen) ? 0.45 : 1.0)
                .help(cleanupHelpText)

                MagpieHoverFillButton(kind: .primary(cornerRadius: 8)) {
                    isCleanupOpen = false
                    pendingCleanupMode = nil
                    confirmDeleteID = nil
                    isConfirmingSend = false
                    isComposeOpen.toggle()
                } label: { _ in
                    Text(isComposeOpen ? "收起" : "写短信")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.onAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                }
                .disabled(!canCompose && !isComposeOpen)
                .opacity((!canCompose && !isComposeOpen) ? 0.45 : 1.0)
                .help(composeHelpText)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            // Capacity Full / Near-Full Inline Alert Banner (directly below capacity row)
            if isStorageFull || isNearFull {
                let alertColor = isStorageFull ? theme.red : theme.orange
                let alertText = isStorageFull
                    ? "短信存储已满（\(usedCount)/\(totalCap)），无法收发新短信"
                    : "短信空间仅剩 \(remainingSlots) 条（\(usedCount)/\(totalCap)），建议及时清理"

                HStack(spacing: 6) {
                    Text(alertText)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundColor(isStorageFull ? alertColor : theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                    Spacer(minLength: 4)
                    if !isCleanupOpen && hasAnySms {
                        MagpieHoverFillButton(kind: .ghost(cornerRadius: 6)) {
                            isComposeOpen = false
                            isConfirmingSend = false
                            pendingCleanupMode = nil
                            isCleanupOpen = true
                        } label: { _ in
                            Text("立即清理 ›")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(alertColor)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(alertColor.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(alertColor.opacity(0.32), lineWidth: 1)
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            // Built-in eSIM SMS hard-disable notice
            if isBuiltInESIM {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundColor(theme.orange)
                    Text("当前为内置流量 eSIM，固件不支持发送普通短信（历史短信仍可查看、复制或删除）")
                        .font(.system(size: 11))
                        .foregroundColor(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.orange.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(theme.orange.opacity(0.30), lineWidth: 1)
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            // Collapsible Batch Cleanup Card
            if isCleanupOpen && hasAnySms {
                let unread = viewModel.unreadSmsItems
                let nonUnread = viewModel.nonUnreadSmsItems
                cleanupCard(unread: unread, nonUnread: nonUnread, locked: locked)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            // Collapsible Compose Card
            if isComposeOpen && !isBuiltInESIM {
                composeCard(activeSim: activeSim, locked: locked)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            // Overlay thin ScrollView for SMS list (0 layout width shift)
            MagpieScrollView {
                VStack(spacing: 8) {
                    if viewModel.smsItems.isEmpty {
                        Text("暂无短信记录")
                            .font(.system(size: 12))
                            .foregroundColor(theme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
                    } else {
                        ForEach(viewModel.smsItems) { item in
                            SmsCardView(
                                item: item,
                                theme: theme,
                                locked: locked,
                                isWriteBusy: viewModel.isWriteBusy,
                                isConfirmingDelete: confirmDeleteID == item.id,
                                isJustCopied: copiedSmsID == item.id,
                                onCopyOtp: { code in
                                    triggerCopyOtp(item: item, code: code)
                                },
                                onMarkRead: {
                                    Task { await viewModel.markSmsRead(item) }
                                },
                                onToggleConfirmDelete: {
                                    confirmDeleteID = (confirmDeleteID == item.id) ? nil : item.id
                                },
                                onCancelDelete: {
                                    confirmDeleteID = nil
                                },
                                onConfirmDelete: {
                                    Task {
                                        let ok = await viewModel.deleteSms(item)
                                        if ok { confirmDeleteID = nil }
                                    }
                                }
                            )
                            .equatable()
                            .id("sms:\(item.id):\(item.rawDate)")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: isBuiltInESIM) { newValue in
            if newValue {
                isComposeOpen = false
                isConfirmingSend = false
            }
        }
        .onChange(of: hasAnySms) { hasItems in
            if !hasItems {
                isCleanupOpen = false
                pendingCleanupMode = nil
            }
        }
        .onChange(of: hasNonUnread) { hasDeletable in
            if !hasDeletable {
                pendingCleanupMode = nil
            }
        }
    }

    @ViewBuilder
    private func cleanupCard(unread: [SmsItem], nonUnread: [SmsItem], locked: Bool) -> some View {
        let oldest20 = Array(nonUnread.suffix(20))
        let hasUnread = !unread.isEmpty
        let hasNonUnread = !nonUnread.isEmpty
        let clearReadTitle = hasNonUnread ? "清空已读 (\(nonUnread.count))" : "清空已读"

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("删除操作将自动保留未读短信")
                    .font(.system(size: 11.5))
                    .foregroundColor(theme.muted)
                Spacer()
                if hasUnread {
                    Text("未读 \(unread.count) 条")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundColor(theme.accent)
                }
            }

            HStack(spacing: 6) {
                MagpieHoverFillButton(kind: .accentSoft(cornerRadius: 7)) {
                    pendingCleanupMode = nil
                    Task {
                        _ = await viewModel.markAllSmsRead()
                    }
                } label: { _ in
                    Text("全部标为已读")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(theme.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .disabled(locked || !hasUnread)
                .opacity((locked || !hasUnread) ? 0.45 : 1.0)

                MagpieHoverFillButton(
                    kind: pendingCleanupMode == .oldest20 ? .accentSoft(cornerRadius: 7) : .canvas(cornerRadius: 7)
                ) {
                    pendingCleanupMode = (pendingCleanupMode == .oldest20) ? nil : .oldest20
                } label: { _ in
                    Text("删最早 20 条")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(pendingCleanupMode == .oldest20 ? theme.accent : theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .disabled(locked || !hasNonUnread)
                .opacity((locked || !hasNonUnread) ? 0.45 : 1.0)

                MagpieHoverFillButton(kind: .dangerSoft(cornerRadius: 7)) {
                    pendingCleanupMode = (pendingCleanupMode == .allRead) ? nil : .allRead
                } label: { _ in
                    Text(clearReadTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(theme.red)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .disabled(locked || !hasNonUnread)
                .opacity((locked || !hasNonUnread) ? 0.45 : 1.0)
            }

            if let mode = pendingCleanupMode {
                let targets = (mode == .oldest20) ? oldest20 : nonUnread
                let confirmTitle: String = {
                    switch mode {
                    case .oldest20:
                        return nonUnread.count > 20
                            ? "确认删除最早的 \(targets.count) 条已读/已发短信？"
                            : "当前共 \(targets.count) 条已读/已发短信，确认全部删除？"
                    case .allRead:
                        return "确认清空全部 \(targets.count) 条已读/已发短信？"
                    }
                }()

                HStack(spacing: 8) {
                    Text(confirmTitle)
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundColor(theme.text)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    HStack(spacing: 5) {
                        MagpieHoverFillButton(kind: .card(cornerRadius: 5)) {
                            pendingCleanupMode = nil
                        } label: { _ in
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                        }

                        MagpieHoverFillButton(kind: .dangerSolid(cornerRadius: 5)) {
                            let batch = targets
                            Task {
                                let ok = await viewModel.deleteSmsBatch(batch)
                                if ok {
                                    pendingCleanupMode = nil
                                    confirmDeleteID = nil
                                    isCleanupOpen = false
                                }
                            }
                        } label: { _ in
                            Text(viewModel.isWriteBusy ? "清理中…" : "确认删除")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                        }
                        .disabled(locked)
                        .opacity(locked ? 0.5 : 1.0)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.red.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.red.opacity(0.30), lineWidth: 1)
                )
            }
        }
        .padding(10)
        .magpieCard(cornerRadius: 12)
    }

    @ViewBuilder
    private func composeCard(activeSim: SimCardOption?, locked: Bool) -> some View {
        let counter = SmsComposerHelper.counterInfo(for: viewModel.smsDraftBody)

        VStack(alignment: .leading, spacing: 8) {
            MagpieInputBox(cornerRadius: 8) {
                AsciiInputField(
                    text: $viewModel.smsDraftRecipient,
                    placeholder: "收件人号码（如 10001）",
                    isSecure: false,
                    isMonospaced: false,
                    horizontalInset: 10,
                    verticalInset: 6
                )
            }

            MagpieInputBox(cornerRadius: 8) {
                PinyinSafeSmsEditor(
                    text: $viewModel.smsDraftBody,
                    placeholder: "输入短信内容（Enter 仅换行，防误发）",
                    isDark: theme.isDark,
                    textColor: NSColor(theme.text),
                    placeholderColor: NSColor(theme.subtle)
                )
                .frame(height: 52)
            }

            HStack {
                Text("\(counter.codeUnits) / \(counter.currentCap) 字符 (\(counter.parts) 条)")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundColor(counter.isOverLimit ? theme.red : theme.muted)

                Spacer()

                MagpieHoverFillButton(kind: .primary(cornerRadius: 8)) {
                    validateAndAskSend(counter: counter)
                } label: { _ in
                    Text("发送")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                .disabled(locked || counter.isOverLimit)
                .opacity((locked || counter.isOverLimit) ? 0.45 : 1.0)
            }

            if isConfirmingSend {
                let cleanRecipient = normalizedRecipient(viewModel.smsDraftRecipient)
                let simLabel = activeSim?.shortTitle(for: viewModel.currentSimSlotScheme) ?? "当前 SIM"
                VStack(alignment: .leading, spacing: 8) {
                    Text("确认经 \(simLabel) 发往 \(cleanRecipient)（\(counter.parts) 条）？")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.text)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        MagpieHoverFillButton(kind: .card(cornerRadius: 5)) {
                            isConfirmingSend = false
                        } label: { _ in
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                        }

                        MagpieHoverFillButton(kind: .primary(cornerRadius: 5)) {
                            let bodyToSend = viewModel.smsDraftBody
                            Task {
                                let ok = await viewModel.sendSms(to: cleanRecipient, body: bodyToSend)
                                if ok {
                                    isConfirmingSend = false
                                    if viewModel.smsDraftRecipient.isEmpty && viewModel.smsDraftBody.isEmpty {
                                        isComposeOpen = false
                                    }
                                }
                            }
                        } label: { _ in
                            Text(viewModel.isWriteBusy ? "发送中…" : "确认发送")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(theme.onAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                        }
                        .disabled(locked)
                        .opacity(locked ? 0.5 : 1.0)
                    }
                }
                .padding(9)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.orange.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.orange.opacity(0.35), lineWidth: 1)
                )
            }
        }
        .padding(10)
        .magpieCard(cornerRadius: 12)
    }

    private func triggerCopyOtp(item: SmsItem, code: String) {
        copyFeedbackGeneration &+= 1
        let gen = copyFeedbackGeneration
        copiedSmsID = item.id
        Task { @MainActor in
            await viewModel.copyOtp(item, code: code)
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if copyFeedbackGeneration == gen, copiedSmsID == item.id {
                copiedSmsID = nil
            }
        }
    }

    private func normalizedRecipient(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
    }

    private func validateAndAskSend(counter: SmsCounterInfo) {
        let to = normalizedRecipient(viewModel.smsDraftRecipient)
        let bodyTrimmed = viewModel.smsDraftBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !to.isEmpty, !bodyTrimmed.isEmpty else {
            viewModel.showToast("请先填写收件人号码和短信内容")
            return
        }
        guard SmsComposerHelper.isValidRecipient(to) else {
            viewModel.showToast("收件人号码格式不正确（1~20 位数字或 + 号）")
            return
        }
        guard !counter.isOverLimit else {
            viewModel.showToast("短信长度超出上限（最多 5 条 / 335 字符）")
            return
        }
        isConfirmingSend = true
    }
}

private struct SmsCardView: View, Equatable {
    let item: SmsItem
    let theme: MagpieTheme
    let locked: Bool
    let isWriteBusy: Bool
    let isConfirmingDelete: Bool
    let isJustCopied: Bool
    let onCopyOtp: (String) -> Void
    let onMarkRead: () -> Void
    let onToggleConfirmDelete: () -> Void
    let onCancelDelete: () -> Void
    let onConfirmDelete: () -> Void

    static func == (lhs: SmsCardView, rhs: SmsCardView) -> Bool {
        lhs.item == rhs.item
            && lhs.theme == rhs.theme
            && lhs.locked == rhs.locked
            && lhs.isWriteBusy == rhs.isWriteBusy
            && lhs.isConfirmingDelete == rhs.isConfirmingDelete
            && lhs.isJustCopied == rhs.isJustCopied
    }

    var body: some View {
        let headerNumber = (item.tag == .sent || item.tag == .failed) ? "发往 \(item.number)" : item.number

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    if item.tag == .unread {
                        Circle()
                            .fill(theme.accent)
                            .frame(width: 6, height: 6)
                    }
                    Text(headerNumber.isEmpty ? "未知号码" : headerNumber)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(theme.text)
                        .lineLimit(1)

                    if item.tag == .sent {
                        smsTagBadge(text: "已发送", textColor: theme.muted, bgColor: theme.canvas, hasBorder: true)
                    } else if item.tag == .failed {
                        smsTagBadge(text: "发送失败", textColor: theme.red, bgColor: theme.red.opacity(0.12), hasBorder: false)
                    } else if item.tag == .draft {
                        smsTagBadge(text: "草稿", textColor: theme.muted, bgColor: theme.canvas, hasBorder: true)
                    }
                }

                Spacer(minLength: 6)

                Text(item.displayTime)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundColor(theme.muted)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Text(item.body)
                .font(.system(size: 12))
                .foregroundColor(theme.text)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            HStack(spacing: 6) {
                if let code = item.otpCode {
                    MagpieHoverFillButton(kind: .accentSoft(cornerRadius: 6)) {
                        onCopyOtp(code)
                    } label: { _ in
                        Text(isJustCopied ? "✓ 已复制 \(code)" : "复制验证码 \(code)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(theme.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    if item.tag == .unread {
                        MagpieHoverFillButton(kind: .canvas(cornerRadius: 6)) {
                            onMarkRead()
                        } label: { _ in
                            Text("标为已读")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                        }
                        .disabled(locked)
                        .opacity(locked ? 0.45 : 1.0)
                    }

                    MagpieHoverFillButton(kind: .ghostDanger(cornerRadius: 6)) {
                        onToggleConfirmDelete()
                    } label: { isHovered in
                        Text("删除")
                            .font(.system(size: 11.5))
                            .foregroundColor((isHovered || isConfirmingDelete) ? theme.red : theme.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                    }
                    .disabled(locked)
                    .opacity(locked ? 0.45 : 1.0)
                }
            }
            .padding(.top, 1)

            if isConfirmingDelete {
                HStack(spacing: 8) {
                    Text("确认永久删除此短信？")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.text)
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        MagpieHoverFillButton(kind: .card(cornerRadius: 5)) {
                            onCancelDelete()
                        } label: { _ in
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                        }

                        MagpieHoverFillButton(kind: .dangerSolid(cornerRadius: 5)) {
                            onConfirmDelete()
                        } label: { _ in
                            Text(isWriteBusy ? "删除中…" : "删除")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                        }
                        .disabled(locked)
                        .opacity(locked ? 0.5 : 1.0)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.red.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.red.opacity(0.30), lineWidth: 1)
                )
            }
        }
        .padding(10)
        .magpieCard(cornerRadius: 12)
    }

    private func smsTagBadge(text: String, textColor: Color, bgColor: Color, hasBorder: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundColor(textColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(bgColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(hasBorder ? theme.border : Color.clear, lineWidth: 1)
            )
    }
}
