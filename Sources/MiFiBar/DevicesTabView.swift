import MiFiBarCore
import SwiftUI

struct DevicesTabView: View {
    private enum FilterMode {
        case online
        case blocked
    }

    @ObservedObject var viewModel: MiFiViewModel
    @Environment(\.magpieTheme) private var theme

    @State private var filterMode: FilterMode = .online
    @State private var editingDeviceID: String?
    @State private var renameDraft: String = ""
    @State private var renameError: String?
    @State private var confirmBlockID: String?
    @State private var confirmUnblockID: String?
    @FocusState private var isRenameFieldFocused: Bool

    var body: some View {
        let locked = viewModel.isWriteLocked
        let isWhitelistMode = viewModel.aclMode == "1"

        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 6) {
                    filterButton(
                        title: "已接入 (\(viewModel.onlineDevices.count))",
                        isActive: filterMode == .online
                    ) {
                        filterMode = .online
                        clearInlineState()
                    }

                    filterButton(
                        title: "黑名单 (\(viewModel.blockedDevices.count))",
                        isActive: filterMode == .blocked
                    ) {
                        filterMode = .blocked
                        clearInlineState()
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            if isWhitelistMode {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(theme.orange)
                    Text("路由器当前启用了白名单模式，为防断网已禁止修改黑名单")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.text)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.orange.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(theme.orange.opacity(0.35), lineWidth: 1)
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            MagpieScrollView {
                LazyVStack(spacing: 8) {
                    if filterMode == .online {
                        if viewModel.onlineDevices.isEmpty {
                            emptyPlaceholder("暂无已接入设备")
                        } else {
                            ForEach(viewModel.onlineDevices) { dev in
                                onlineDeviceCard(
                                    dev: dev,
                                    locked: locked,
                                    aclBlocked: isWhitelistMode
                                )
                            }
                        }
                    } else {
                        if viewModel.blockedDevices.isEmpty {
                            emptyPlaceholder("黑名单为空")
                        } else {
                            ForEach(viewModel.blockedDevices) { dev in
                                blockedDeviceCard(
                                    dev: dev,
                                    locked: locked || isWhitelistMode
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func filterButton(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundColor(isActive ? theme.accent : theme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isActive ? theme.accentSoft : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func onlineDeviceCard(dev: ConnectedDevice, locked: Bool, aclBlocked: Bool) -> some View {
        let isEditing = editingDeviceID == dev.id
        let isConfirmingBlock = confirmBlockID == dev.id

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text(dev.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.text)
                        .lineLimit(1)
                    if dev.isSelf {
                        Text("本机")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(theme.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(theme.green.opacity(0.14))
                            )
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    Button {
                        confirmBlockID = nil
                        renameError = nil
                        renameDraft = dev.name
                        editingDeviceID = dev.id
                        isRenameFieldFocused = true
                    } label: {
                        Text("改名")
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(theme.canvas)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(locked)
                    .opacity(locked ? 0.45 : 1.0)

                    if dev.isSelf {
                        Text("拉黑")
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.muted)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(theme.canvas)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(theme.border, lineWidth: 1)
                            )
                            .opacity(0.45)
                            .help("禁止拉黑当前本机，防止断开管理连接")
                    } else {
                        let disableBlock = locked || aclBlocked
                        Button {
                            editingDeviceID = nil
                            renameError = nil
                            confirmBlockID = dev.id
                        } label: {
                            Text("拉黑")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.red)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(theme.red.opacity(0.11))
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(disableBlock)
                        .opacity(disableBlock ? 0.45 : 1.0)
                    }
                }
            }

            HStack {
                Text(dev.ip.isEmpty ? "—" : dev.ip)
                Spacer()
                Text(dev.displayMac)
            }
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundColor(theme.muted)

            if isEditing {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        MagpieInputBox(cornerRadius: 6) {
                            TextField("输入设备备注名（1~32 字符）", text: $renameDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundColor(theme.text)
                                .focused($isRenameFieldFocused)
                                .onSubmit {
                                    if !locked {
                                        submitRename(for: dev)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            isRenameFieldFocused = true
                                        }
                                )
                        }

                        Button {
                            submitRename(for: dev)
                        } label: {
                            Text(viewModel.isWriteBusy ? "保存中…" : "保存")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(theme.onAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(theme.accent)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(locked)
                        .opacity(locked ? 0.5 : 1.0)

                        Button {
                            clearInlineState()
                        } label: {
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .magpieCard(cornerRadius: 6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if let renameError {
                        Text(renameError)
                            .font(.system(size: 11))
                            .foregroundColor(theme.red)
                    }
                }
                .padding(.top, 2)
            }

            if isConfirmingBlock && !dev.isSelf {
                HStack(spacing: 8) {
                    Text("拉黑后将立即断开其网络")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Button {
                            clearInlineState()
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
                            Task {
                                let ok = await viewModel.blockDevice(dev)
                                if ok { clearInlineState() }
                            }
                        } label: {
                            Text(viewModel.isWriteBusy ? "处理中…" : "确认拉黑")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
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
                .padding(.top, 2)
            }
        }
        .padding(10)
        .magpieCard(cornerRadius: 12)
    }

    @ViewBuilder
    private func blockedDeviceCard(dev: BlockedDevice, locked: Bool) -> some View {
        let isConfirmingUnblock = confirmUnblockID == dev.id

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(dev.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    confirmUnblockID = isConfirmingUnblock ? nil : dev.id
                } label: {
                    Text("移出黑名单")
                        .font(.system(size: 11.5, weight: .medium))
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
                .disabled(locked)
                .opacity(locked ? 0.45 : 1.0)
            }

            HStack {
                Text("已拦截（离线）")
                Spacer()
                Text(dev.displayMac)
            }
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundColor(theme.muted)

            if isConfirmingUnblock {
                HStack(spacing: 8) {
                    Text("确认移出黑名单并允许重连？")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Button {
                            confirmUnblockID = nil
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
                            Task {
                                let ok = await viewModel.unblockDevice(dev)
                                if ok { confirmUnblockID = nil }
                            }
                        } label: {
                            Text(viewModel.isWriteBusy ? "处理中…" : "确认移出")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(theme.onAccent)
                                .padding(.horizontal, 8)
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
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.accentSoft)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.accentBorder, lineWidth: 1)
                )
                .padding(.top, 2)
            }
        }
        .padding(10)
        .magpieCard(cornerRadius: 12)
    }

    private func emptyPlaceholder(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundColor(theme.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
    }

    private func submitRename(for dev: ConnectedDevice) {
        switch DeviceNameValidator.validate(renameDraft) {
        case .failure(let error):
            renameError = error.localizedDescription.isEmpty
                ? "名称需为 1~32 个字符，且不能包含 + ; \" \\"
                : error.localizedDescription
        case .success(let sanitized):
            renameError = nil
            Task {
                let ok = await viewModel.renameDevice(dev, to: sanitized)
                if ok {
                    clearInlineState()
                }
            }
        }
    }

    private func clearInlineState() {
        editingDeviceID = nil
        renameError = nil
        confirmBlockID = nil
        confirmUnblockID = nil
    }
}
