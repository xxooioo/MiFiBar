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
                VStack(spacing: 8) {
                    if filterMode == .online {
                        if viewModel.onlineDevices.isEmpty {
                            emptyPlaceholder("暂无已接入设备")
                        } else {
                            ForEach(viewModel.onlineDevices) { dev in
                                OnlineDeviceCardView(
                                    dev: dev,
                                    theme: theme,
                                    locked: locked,
                                    aclBlocked: isWhitelistMode,
                                    isWriteBusy: viewModel.isWriteBusy,
                                    isEditing: editingDeviceID == dev.id,
                                    isConfirmingBlock: confirmBlockID == dev.id,
                                    renameDraft: $renameDraft,
                                    renameError: renameError,
                                    isRenameFieldFocused: $isRenameFieldFocused,
                                    onStartRename: {
                                        confirmBlockID = nil
                                        renameError = nil
                                        renameDraft = dev.name
                                        editingDeviceID = dev.id
                                        isRenameFieldFocused = true
                                    },
                                    onStartBlock: {
                                        editingDeviceID = nil
                                        renameError = nil
                                        confirmBlockID = dev.id
                                    },
                                    onSubmitRename: {
                                        submitRename(for: dev)
                                    },
                                    onCancelInline: {
                                        clearInlineState()
                                    },
                                    onConfirmBlock: {
                                        Task {
                                            let ok = await viewModel.blockDevice(dev)
                                            if ok { clearInlineState() }
                                        }
                                    }
                                )
                                .equatable()
                                .id("online:\(dev.id)")
                            }
                        }
                    } else {
                        if viewModel.blockedDevices.isEmpty {
                            emptyPlaceholder("黑名单为空")
                        } else {
                            ForEach(viewModel.blockedDevices) { dev in
                                BlockedDeviceCardView(
                                    dev: dev,
                                    theme: theme,
                                    locked: locked || isWhitelistMode,
                                    isWriteBusy: viewModel.isWriteBusy,
                                    isConfirmingUnblock: confirmUnblockID == dev.id,
                                    onToggleConfirmUnblock: {
                                        confirmUnblockID = (confirmUnblockID == dev.id) ? nil : dev.id
                                    },
                                    onCancelUnblock: {
                                        confirmUnblockID = nil
                                    },
                                    onConfirmUnblock: {
                                        Task {
                                            let ok = await viewModel.unblockDevice(dev)
                                            if ok { confirmUnblockID = nil }
                                        }
                                    }
                                )
                                .equatable()
                                .id("blocked:\(dev.id)")
                            }
                        }
                    }
                }
                .id(filterMode)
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
        .buttonStyle(MagpieButtonStyle(pressScale: 0.98))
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

private struct OnlineDeviceCardView: View, Equatable {
    let dev: ConnectedDevice
    let theme: MagpieTheme
    let locked: Bool
    let aclBlocked: Bool
    let isWriteBusy: Bool
    let isEditing: Bool
    let isConfirmingBlock: Bool
    let renameDraft: Binding<String>
    let renameError: String?
    let isRenameFieldFocused: FocusState<Bool>.Binding
    let onStartRename: () -> Void
    let onStartBlock: () -> Void
    let onSubmitRename: () -> Void
    let onCancelInline: () -> Void
    let onConfirmBlock: () -> Void

    static func == (lhs: OnlineDeviceCardView, rhs: OnlineDeviceCardView) -> Bool {
        if lhs.isEditing || rhs.isEditing {
            return false
        }
        return lhs.dev == rhs.dev
            && lhs.theme == rhs.theme
            && lhs.locked == rhs.locked
            && lhs.aclBlocked == rhs.aclBlocked
            && lhs.isWriteBusy == rhs.isWriteBusy
            && lhs.isConfirmingBlock == rhs.isConfirmingBlock
    }

    var body: some View {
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
                    MagpieHoverFillButton(kind: .canvas(cornerRadius: 6)) {
                        onStartRename()
                    } label: { _ in
                        Text("改名")
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.text)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                    }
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
                        MagpieHoverFillButton(kind: .dangerSoft(cornerRadius: 6)) {
                            onStartBlock()
                        } label: { _ in
                            Text("拉黑")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.red)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                        }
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
                        MagpieInputBox(cornerRadius: 6, isFocused: isRenameFieldFocused.wrappedValue) {
                            TextField("输入设备备注名（1~32 字符）", text: renameDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundColor(theme.text)
                                .focused(isRenameFieldFocused)
                                .onSubmit {
                                    if !locked {
                                        onSubmitRename()
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            isRenameFieldFocused.wrappedValue = true
                                        }
                                )
                        }

                        MagpieHoverFillButton(kind: .primary(cornerRadius: 6)) {
                            onSubmitRename()
                        } label: { _ in
                            Text(isWriteBusy ? "保存中…" : "保存")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(theme.onAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                        }
                        .disabled(locked)
                        .opacity(locked ? 0.5 : 1.0)

                        MagpieHoverFillButton(kind: .card(cornerRadius: 6)) {
                            onCancelInline()
                        } label: { _ in
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                        }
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
                        MagpieHoverFillButton(kind: .card(cornerRadius: 5)) {
                            onCancelInline()
                        } label: { _ in
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                        }

                        MagpieHoverFillButton(kind: .dangerSolid(cornerRadius: 5)) {
                            onConfirmBlock()
                        } label: { _ in
                            Text(isWriteBusy ? "处理中…" : "确认拉黑")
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
                .padding(.top, 2)
            }
        }
        .padding(10)
        .magpieCard(cornerRadius: 12)
    }
}

private struct BlockedDeviceCardView: View, Equatable {
    let dev: BlockedDevice
    let theme: MagpieTheme
    let locked: Bool
    let isWriteBusy: Bool
    let isConfirmingUnblock: Bool
    let onToggleConfirmUnblock: () -> Void
    let onCancelUnblock: () -> Void
    let onConfirmUnblock: () -> Void

    static func == (lhs: BlockedDeviceCardView, rhs: BlockedDeviceCardView) -> Bool {
        lhs.dev == rhs.dev
            && lhs.theme == rhs.theme
            && lhs.locked == rhs.locked
            && lhs.isWriteBusy == rhs.isWriteBusy
            && lhs.isConfirmingUnblock == rhs.isConfirmingUnblock
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(dev.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                MagpieHoverFillButton(kind: .accentSoft(cornerRadius: 6)) {
                    onToggleConfirmUnblock()
                } label: { _ in
                    Text("移出黑名单")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                }
                .disabled(locked)
                .opacity(locked ? 0.45 : 1.0)
            }

            HStack {
                Text("已拦截（离线）")
                    .font(.system(size: 11.5))
                Spacer()
                Text(dev.displayMac)
                    .font(.system(size: 11.5, design: .monospaced))
            }
            .foregroundColor(theme.muted)

            if isConfirmingUnblock {
                HStack(spacing: 8) {
                    Text("确认移出黑名单并允许重连？")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        MagpieHoverFillButton(kind: .card(cornerRadius: 5)) {
                            onCancelUnblock()
                        } label: { _ in
                            Text("取消")
                                .font(.system(size: 11.5))
                                .foregroundColor(theme.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                        }

                        MagpieHoverFillButton(kind: .primary(cornerRadius: 5)) {
                            onConfirmUnblock()
                        } label: { _ in
                            Text(isWriteBusy ? "处理中…" : "确认移出")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(theme.onAccent)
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
}
