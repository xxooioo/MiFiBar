import AppKit
import MiFiBarCore
import SwiftUI

struct PopoverRootView: View {
    @ObservedObject var viewModel: MiFiViewModel
    @Environment(\.colorScheme) private var systemColorScheme

    private var theme: MagpieTheme {
        MagpieTheme.resolve(
            appearance: viewModel.appearance,
            systemScheme: systemColorScheme,
            preset: viewModel.presetAccent,
            customHex: viewModel.customAccentHex
        )
    }

    var body: some View {
        ZStack {
            theme.canvas

            if viewModel.isSettingsOpen {
                SettingsView(viewModel: viewModel)
            } else {
                mainShell
            }
        }
        .frame(width: 380, height: 512)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        )
        .foregroundColor(theme.text)
        .environment(\.magpieTheme, theme)
    }

    // MARK: - Main Shell

    private var isWarmTargetBootstrapping: Bool {
        viewModel.isInitialBootstrapPending && viewModel.snapshot != nil
    }

    private var mainShell: some View {
        let showOfflineGate = !viewModel.isOnline
            && viewModel.switchingTargetSim == nil
            && !isWarmTargetBootstrapping

        return VStack(spacing: 0) {
            topHeaderBar

            stateBannerIfNeeded

            if showOfflineGate {
                offlineGateView
            } else {
                authenticatedTabsShell
            }

            bottomStatusBar
        }
    }

    // MARK: - Header Bar

    private var topHeaderBar: some View {
        let snap = viewModel.snapshot
        let displayAsOnline = viewModel.isOnline || isWarmTargetBootstrapping

        return HStack(spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(theme.accentSoft)
                        .frame(width: 32, height: 32)

                    SteppedSignalBarsIcon(
                        activeBars: displayAsOnline ? (snap?.signalBars4 ?? 4) : 0,
                        isOffline: !displayAsOnline,
                        color: displayAsOnline ? theme.accent : theme.muted
                    )
                    .frame(width: 15, height: 13)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text("MiFiBar")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(theme.text)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        networkStatusPill(snap: snap)
                    }

                    Text(headerSubtitle(snap: snap))
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.muted)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                MagpieRefreshButton(
                    isConnecting: viewModel.isConnecting,
                    isPopoverOpen: viewModel.isPopoverOpen
                ) {
                    await viewModel.refreshNow()
                }

                HeaderIconButton(
                    systemName: "arrow.up.right.square",
                    tooltip: "打开网页后台 (\(viewModel.gatewayIP))",
                    isPopoverOpen: viewModel.isPopoverOpen
                ) {
                    viewModel.openWebAdmin()
                }

                HeaderIconButton(
                    systemName: "gearshape",
                    tooltip: "设置（外观 / 强调色 / 套餐 / 连接）",
                    isPopoverOpen: viewModel.isPopoverOpen
                ) {
                    viewModel.isSettingsOpen = true
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private func networkStatusPill(snap: OverviewSnapshot?) -> some View {
        let displayAsOnline = viewModel.isOnline || isWarmTargetBootstrapping
        if !displayAsOnline {
            let label = viewModel.isConnecting ? "连接中…" : "未连接"
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.muted)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(theme.track)
                )
        } else if let snap {
            let hasSignal = snap.isConnected && snap.networkBadge != "无服务"
            let pillColor = hasSignal ? theme.green : theme.orange
            HStack(spacing: 4) {
                Circle()
                    .fill(pillColor)
                    .frame(width: 6, height: 6)
                Text(snap.networkBadge)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(pillColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(pillColor.opacity(0.14))
            )
        }
    }

    private func headerSubtitle(snap: OverviewSnapshot?) -> String {
        let displayAsOnline = viewModel.isOnline || isWarmTargetBootstrapping
        guard displayAsOnline, let snap else {
            return "网关 \(viewModel.gatewayIP)"
        }
        let carrier = snap.carrierName.trimmingCharacters(in: .whitespacesAndNewlines)
        let simName = snap.activeSim?.shortTitle ?? ""
        if !carrier.isEmpty && !simName.isEmpty {
            return "\(carrier) · \(simName)"
        } else if !carrier.isEmpty {
            return carrier
        } else if !simName.isEmpty {
            return simName
        }
        return viewModel.gatewayIP
    }

    // MARK: - State Banner

    @ViewBuilder
    private var stateBannerIfNeeded: some View {
        if let banner = viewModel.bannerText, !banner.isEmpty {
            let showOpenSettings = banner.contains("密码")
                || banner.contains("设置")
                || banner.contains("白名单")
                || banner.contains("网关")

            HStack(spacing: 6) {
                Text(banner)
                    .font(.system(size: 11.5))
                    .foregroundColor(theme.text)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if showOpenSettings {
                    Button {
                        viewModel.isSettingsOpen = true
                    } label: {
                        Text("打开设置")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(theme.text)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .magpieCard(cornerRadius: 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    viewModel.dismissBanner()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(theme.muted)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.card.opacity(0.65))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("关闭提示")
                .accessibilityLabel("关闭提示")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(theme.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(theme.orange.opacity(0.12))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(theme.orange.opacity(0.38), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Offline Gate View

    private var offlineGateView: some View {
        VStack(spacing: 12) {
            Spacer()

            ZStack {
                SteppedSignalBarsIcon(activeBars: 2, isOffline: true, color: theme.muted)
                    .frame(width: 20, height: 16)
            }
            .frame(width: 44, height: 44)
            .magpieCard(cornerRadius: 14)
            .opacity(0.75)

            VStack(spacing: 5) {
                Text("未检测到 F50 Pro")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.text)

                Text("未能从 \(viewModel.gatewayIP) 识别到 MU3356 设备。离线时仍可进入设置调整外观或本地套餐。")
                    .font(.system(size: 12))
                    .foregroundColor(theme.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2.5)
                    .padding(.horizontal, 8)
            }

            HStack(spacing: 8) {
                Button {
                    Task { await viewModel.refreshNow() }
                } label: {
                    Text(viewModel.isConnecting ? "连接中…" : "重试连接")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(theme.accent)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isConnecting)
                .opacity(viewModel.isConnecting ? 0.6 : 1.0)

                Button {
                    viewModel.isSettingsOpen = true
                } label: {
                    Text("打开设置")
                        .font(.system(size: 12))
                        .foregroundColor(theme.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .magpieCard(cornerRadius: 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if !viewModel.lastOfflineTrafficHint.isEmpty {
                Text(viewModel.lastOfflineTrafficHint)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundColor(theme.muted)
                    .padding(.top, 4)
            }

            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Tabs Shell

    private var authenticatedTabsShell: some View {
        let activeToast: String? = {
            guard let toast = viewModel.toastText,
                  !toast.isEmpty,
                  toast != viewModel.bannerText else {
                return nil
            }
            return toast
        }()

        return VStack(spacing: 0) {
            segmentedTabBar
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            Group {
                switch viewModel.selectedTab {
                case .overview:
                    OverviewTabView(viewModel: viewModel)
                case .devices:
                    DevicesTabView(viewModel: viewModel)
                case .sms:
                    SmsTabView(viewModel: viewModel)
                case .sim:
                    SimSwitchTabView(viewModel: viewModel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if let toast = activeToast {
                    HStack(spacing: 8) {
                        Text(toast)
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.text)
                            .lineLimit(2)

                        Spacer(minLength: 0)

                        if viewModel.toastShowsOpenSettings {
                            Button {
                                viewModel.isSettingsOpen = true
                            } label: {
                                Text("打开设置 ›")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(theme.accent)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.vertical, 2)
                                    .padding(.leading, 4)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(theme.card)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(theme.accentSoft)
                            )
                            .shadow(color: theme.pillShadow, radius: 6, x: 0, y: 2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(theme.accentBorder, lineWidth: 1)
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .allowsHitTesting(viewModel.toastShowsOpenSettings)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.16), value: activeToast)
        }
    }

    private var segmentedTabBar: some View {
        let unreadCount: Int = {
            if let snapUnread = viewModel.snapshot?.unreadSmsCount, snapUnread > 0 {
                return snapUnread
            }
            return viewModel.smsItems.filter { $0.tag == .unread }.count
        }()

        return HStack(spacing: 2) {
            tabPill(tab: .overview, title: "概览")
            tabPill(
                tab: .devices,
                title: "设备",
                secondaryCount: viewModel.onlineDevices.isEmpty ? nil : "\(viewModel.onlineDevices.count)"
            )
            tabPill(
                tab: .sms,
                title: "短信",
                unreadBadge: unreadCount > 0 ? (unreadCount > 99 ? "99+" : "\(unreadCount)") : nil
            )
            tabPill(tab: .sim, title: "切卡")
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.track)
        )
    }

    private func tabPill(
        tab: MainTab,
        title: String,
        secondaryCount: String? = nil,
        unreadBadge: String? = nil
    ) -> some View {
        let isActive = viewModel.selectedTab == tab
        return Button {
            viewModel.selectedTab = tab
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .foregroundColor(isActive ? theme.text : theme.muted)

                if let secondaryCount {
                    Text(secondaryCount)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundColor(theme.muted)
                }

                if let unreadBadge {
                    Text(unreadBadge)
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(theme.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 0.5)
                        .background(
                            Capsule()
                                .fill(theme.accentSoft)
                        )
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isActive ? theme.card : Color.clear)
                    .shadow(color: isActive ? theme.pillShadow : .clear, radius: 1.5, x: 0, y: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Bottom Bar

    private var bottomStatusBar: some View {
        HStack {
            Text(viewModel.footerStatusText)
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundColor(theme.muted)
                .lineLimit(1)

            Spacer()

            QuitFooterButton(isPopoverOpen: viewModel.isPopoverOpen)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(theme.border)
                .frame(height: 1)
        }
    }
}

struct QuitFooterButton: View {
    @Environment(\.magpieTheme) private var theme
    let isPopoverOpen: Bool
    @State private var isHovered: Bool = false

    var body: some View {
        Button {
            NSApp.terminate(nil)
        } label: {
            Text("退出")
                .font(.system(size: 11.5))
                .foregroundColor(isHovered ? theme.text : theme.muted)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .onChange(of: isPopoverOpen) { isOpen in
            if !isOpen {
                isHovered = false
            }
        }
        .help("退出 MiFiBar (⌘Q)")
    }
}

/// Magpie-inspired refresh icon whose arc center sits strictly at `(0.5, 0.5)` of the `16×16` canvas
/// (`M13.5 8a5.5 5.5 0 1 1-1.6-3.9 M13.5 2.5v3h-3`), eliminating SF Symbol eccentric wobble during rotation.
private struct MagpieRefreshIconShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 16.0
        let ox = rect.midX - 8.0 * scale
        let oy = rect.midY - 8.0 * scale

        var p = Path()
        p.addArc(
            center: CGPoint(x: ox + 8.0 * scale, y: oy + 8.0 * scale),
            radius: 5.5 * scale,
            startAngle: .degrees(0),
            endAngle: .degrees(315),
            clockwise: false
        )
        p.move(to: CGPoint(x: ox + 13.5 * scale, y: oy + 2.5 * scale))
        p.addLine(to: CGPoint(x: ox + 13.5 * scale, y: oy + 5.5 * scale))
        p.addLine(to: CGPoint(x: ox + 10.5 * scale, y: oy + 5.5 * scale))
        return p
    }
}

/// Smooth `0.68s` linear refresh button that always completes its current full `360°` turn cleanly.
private struct MagpieRefreshButton: View {
    @Environment(\.magpieTheme) private var theme
    let isConnecting: Bool
    let isPopoverOpen: Bool
    let refreshAction: () async -> Void

    private let turnDuration: Double = 0.68

    @State private var isHovered: Bool = false
    @State private var spinTurns: Int = 0
    @State private var isSpinLoopActive: Bool = false

    var body: some View {
        Button {
            triggerSpinAndRefresh(runAction: true)
        } label: {
            MagpieRefreshIconShape()
                .stroke(
                    isHovered ? theme.text : theme.muted,
                    style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 14, height: 14)
                .rotationEffect(.degrees(Double(spinTurns) * 360.0))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered ? theme.hover : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .onChange(of: isConnecting) { connecting in
            if connecting {
                triggerSpinAndRefresh(runAction: false)
            }
        }
        .onChange(of: isPopoverOpen) { isOpen in
            if !isOpen {
                isHovered = false
            }
        }
        .help("立即刷新")
        .accessibilityLabel("立即刷新")
    }

    private func triggerSpinAndRefresh(runAction: Bool) {
        guard !isSpinLoopActive else { return }
        isSpinLoopActive = true

        Task { @MainActor in
            var actionFinished = !runAction
            if runAction {
                Task { @MainActor in
                    await refreshAction()
                    actionFinished = true
                }
            }

            let stepNs = UInt64(turnDuration * 1_000_000_000)
            repeat {
                withAnimation(.linear(duration: turnDuration)) {
                    spinTurns += 1
                }
                try? await Task.sleep(nanoseconds: stepNs)
            } while (!actionFinished || isConnecting) && isPopoverOpen

            isSpinLoopActive = false
        }
    }
}

private struct HeaderIconButton: View {
    @Environment(\.magpieTheme) private var theme
    let systemName: String
    let tooltip: String
    var isPopoverOpen: Bool = true
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(isHovered ? theme.text : theme.muted)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered ? theme.hover : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .onChange(of: isPopoverOpen) { isOpen in
            if !isOpen {
                isHovered = false
            }
        }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}
