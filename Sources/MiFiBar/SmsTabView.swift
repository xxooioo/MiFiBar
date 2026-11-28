import AppKit
import MiFiBarCore
import SwiftUI

struct SmsTabView: View {
    @ObservedObject var viewModel: MiFiViewModel
    @Environment(\.magpieTheme) private var theme

    @State private var isComposeOpen: Bool = false
    @State private var isConfirmingSend: Bool = false
    @State private var confirmDeleteID: String?

    var body: some View {
        let locked = viewModel.isWriteLocked
        let activeSim = viewModel.snapshot?.activeSim
        let isBuiltInESIM = activeSim?.isBuiltInESIM == true
        let isStorageFull = viewModel.smsTotalCapacity > 0 && viewModel.smsUsedCount >= viewModel.smsTotalCapacity
        let canCompose = !locked && !isBuiltInESIM && !isStorageFull
        let composeHelpText: String = {
            if isComposeOpen { return "收起写短信面板" }
            if isBuiltInESIM { return "当前内置流量 eSIM 不支持发送短信" }
            if isStorageFull {
                return "设备短信存储已满（\(viewModel.smsUsedCount)/\(viewModel.smsTotalCapacity)），请先删除旧短信"
            }
            if locked { return "正在执行操作，请稍候" }
            return "撰写并发送新短信"
        }()

        VStack(spacing: 0) {
            // Top Capacity + Compose Button Bar
            HStack {
                let simSuffix = activeSim?.shortTitle ?? "设备存储"
                Text("已存 \(viewModel.smsUsedCount) / \(viewModel.smsTotalCapacity) 条 · \(simSuffix)")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundColor(isStorageFull ? theme.red : theme.muted)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Button {
                    isConfirmingSend = false
                    isComposeOpen.toggle()
                } label: {
                    Text(isComposeOpen ? "收起" : "写短信")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.onAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(theme.accent)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canCompose && !isComposeOpen)
                .opacity((!canCompose && !isComposeOpen) ? 0.45 : 1.0)
                .help(composeHelpText)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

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

            // Collapsible Compose Card
            if isComposeOpen && !isBuiltInESIM {
                composeCard(activeSim: activeSim, locked: locked)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            // Overlay thin ScrollView for SMS list (0 layout width shift)
            MagpieScrollView {
                LazyVStack(spacing: 8) {
                    if viewModel.smsItems.isEmpty {
                        Text("暂无短信记录")
                            .font(.system(size: 12))
                            .foregroundColor(theme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
                    } else {
                        ForEach(viewModel.smsItems) { item in
                            smsCard(item: item, locked: locked)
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

                Button {
                    validateAndAskSend(counter: counter)
                } label: {
                    Text("发送…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(theme.accent)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(locked || counter.isOverLimit)
                .opacity((locked || counter.isOverLimit) ? 0.45 : 1.0)
            }

            if isConfirmingSend {
                let cleanRecipient = normalizedRecipient(viewModel.smsDraftRecipient)
                let simLabel = activeSim?.shortTitle ?? "当前 SIM"
                VStack(alignment: .leading, spacing: 8) {
                    Text("确认经 \(simLabel) 发往 \(cleanRecipient)（\(counter.parts) 条）？")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.text)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        Button {
                            isConfirmingSend = false
                        } label: {
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .magpieCard(cornerRadius: 5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            let bodyToSend = viewModel.smsDraftBody
                            Task {
                                let ok = await viewModel.sendSms(to: cleanRecipient, body: bodyToSend)
                                if ok {
                                    isConfirmingSend = false
                                    isComposeOpen = false
                                }
                            }
                        } label: {
                            Text(viewModel.isWriteBusy ? "发送中…" : "确认发送")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(theme.onAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(theme.accent)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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

    @ViewBuilder
    private func smsCard(item: SmsItem, locked: Bool) -> some View {
        let isConfirmingDelete = confirmDeleteID == item.id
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

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    Text(item.displayTime)
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundColor(theme.muted)
                    Button {
                        confirmDeleteID = isConfirmingDelete ? nil : item.id
                    } label: {
                        Text("删除")
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.muted)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(locked)
                    .opacity(locked ? 0.45 : 1.0)
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }

            Text(item.body)
                .font(.system(size: 12))
                .foregroundColor(theme.text)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if item.otpCode != nil || item.tag == .unread {
                HStack(spacing: 6) {
                    Spacer()
                    if item.tag == .unread {
                        Button {
                            Task { await viewModel.markSmsRead(item) }
                        } label: {
                            Text("标已读")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .magpieCard(cornerRadius: 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(locked)
                        .opacity(locked ? 0.45 : 1.0)
                    }

                    if let code = item.otpCode {
                        Button {
                            Task { await viewModel.copyOtp(item, code: code) }
                        } label: {
                            Text("复制 \(code)")
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundColor(theme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(theme.accentSoft)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if isConfirmingDelete {
                HStack(spacing: 8) {
                    Text("确认永久删除此短信？")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.text)
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Button {
                            confirmDeleteID = nil
                        } label: {
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .magpieCard(cornerRadius: 5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task {
                                let ok = await viewModel.deleteSms(item)
                                if ok { confirmDeleteID = nil }
                            }
                        } label: {
                            Text(viewModel.isWriteBusy ? "删除中…" : "删除")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(theme.red)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
        let validChars = CharacterSet(charactersIn: "+*#0123456789")
        guard to.count <= 20, to.unicodeScalars.allSatisfy({ validChars.contains($0) }) else {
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
