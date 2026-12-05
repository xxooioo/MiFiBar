import MiFiBarCore
import SwiftUI

struct SimSwitchTabView: View {
    @ObservedObject var viewModel: MiFiViewModel
    @Environment(\.magpieTheme) private var theme

    @State private var pendingCard: SimCardOption?

    var body: some View {
        let snap = viewModel.snapshot
        let scheme = viewModel.currentSimSlotScheme
        let activeSim = snap?.activeSim
        let supported = Set(viewModel.supportedCards)
        let physicalCards = [SimCardOption.sim1, .sim2].filter { supported.contains($0) }
        let esimCards: [SimCardOption] = (scheme == .dualSlot01 || scheme == .singlePhysical)
            ? []
            : [SimCardOption.esimCM, .esimCT, .esimCU].filter { supported.contains($0) }
        let primaryGroupTitle: String = {
            switch scheme {
            case .dualSlot01: return "可用卡槽"
            case .v50SinglePhysicalAndEsim: return "外置 SIM 卡槽"
            case .f50ProDualPhysicalAndEsim, .singlePhysical: return "实体 SIM 卡槽"
            }
        }()

        MagpieScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !physicalCards.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(primaryGroupTitle)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(theme.muted)

                        HStack(spacing: 8) {
                            ForEach(physicalCards) { card in
                                simCardButton(card: card, scheme: scheme, activeSim: activeSim, snap: snap)
                            }
                        }
                    }
                }

                if !esimCards.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(esimCards.count >= 3 ? "内置官方三网 eSIM" : "内置官方流量 eSIM")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(theme.muted)

                        HStack(spacing: 8) {
                            ForEach(esimCards) { card in
                                simCardButton(card: card, scheme: scheme, activeSim: activeSim, snap: snap, isCompact: esimCards.count >= 3)
                            }
                        }
                    }
                }

                if snap?.isDualSimSmartSwitchOn == true && activeSim?.isBuiltInESIM(for: scheme) == true {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11))
                            .foregroundColor(theme.accent)
                        Text("网页后台已开启「智能切卡」，无信号或未激活时可能自动切回另一张卡")
                            .font(.system(size: 11))
                            .foregroundColor(theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(theme.accentSoft)
                    )
                }

                if let switchingTarget = viewModel.switchingTargetSim {
                    switchingProgressBox(target: switchingTarget, scheme: scheme)
                } else if let target = pendingCard {
                    confirmSwitchBox(target: target, scheme: scheme)
                } else {
                    idleConnectionBox(snap: snap)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: viewModel.switchingTargetSim) { newVal in
            if newVal != nil {
                pendingCard = nil
            }
        }
        .onChange(of: activeSim) { newActive in
            if let newActive, pendingCard == newActive {
                pendingCard = nil
            }
        }
    }

    private func simCardButton(
        card: SimCardOption,
        scheme: SimSlotScheme,
        activeSim: SimCardOption?,
        snap: OverviewSnapshot?,
        isCompact: Bool = false
    ) -> some View {
        let isCurrent = (card == activeSim)
        let isPending = (card == pendingCard) && !isCurrent
        let traffic = viewModel.trafficSummary(for: card)

        let subtitle: String = {
            if isCurrent, let snap {
                let carrier = snap.carrierName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !carrier.isEmpty {
                    return "\(carrier) · \(snap.networkBadge)"
                }
                return snap.networkBadge
            }
            return card.isBuiltInESIM(for: scheme) ? "纯流量通道" : "支持收发短信"
        }()

        let usageColor: Color = traffic.isOverQuota ? theme.red : theme.muted

        let borderColor: Color = {
            if isCurrent { return theme.accent }
            if isPending { return theme.orange.opacity(0.65) }
            return theme.border
        }()

        return Button {
            handleSelect(card: card, activeSim: activeSim)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: isCompact ? 2 : 4) {
                    Text(card.shortTitle(for: scheme))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isCurrent ? theme.accent : theme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(isCompact ? 0.8 : 0.85)
                    Spacer(minLength: 2)
                    if isCurrent {
                        Text("当前")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(theme.onAccent)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, isCompact ? 4.5 : 6)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(theme.accent)
                            )
                    }
                }
                .frame(minHeight: 18)

                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(isCompact ? 0.8 : 0.85)

                Text(formatCardTraffic(traffic, isCompact: isCompact))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundColor(usageColor)
                    .lineLimit(1)
                    .minimumScaleFactor(isCompact ? 0.72 : 0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, isCompact ? 8 : 10)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isCurrent ? theme.accentSoft : theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(MagpieButtonStyle(pressScale: 0.985))
    }

    private func formatCardTraffic(_ traffic: SimTrafficSummary, isCompact: Bool = false) -> String {
        let usedText = traffic.usedGB >= 1000
            ? String(format: "%.1f", traffic.usedGB)
            : String(format: "%.2f", traffic.usedGB)
        if traffic.quotaGB > 0 {
            let quotaText = abs(traffic.quotaGB.rounded() - traffic.quotaGB) < 0.001
                ? String(format: "%.0f", traffic.quotaGB)
                : String(format: "%.1f", traffic.quotaGB)
            return isCompact ? "已用 \(usedText)/\(quotaText) GB" : "已用 \(usedText) / \(quotaText) GB"
        }
        return "\(traffic.cycleUsedLabel) \(usedText) GB"
    }

    private func switchingProgressBox(target: SimCardOption, scheme: SimSlotScheme) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .tint(theme.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text("正在切换至 \(target.shortTitle(for: scheme))…")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text)
                Text("预计 15～30 秒，收起面板也会持续跟踪进度，请勿断电。")
                    .font(.system(size: 11.5))
                    .foregroundColor(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.accentSoft)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.accentBorder, lineWidth: 1)
        )
    }

    private func confirmSwitchBox(target: SimCardOption, scheme: SimSlotScheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("确认切换至 \(target.fullTitle(for: scheme))？")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.text)

            Text("切换将中断当前网络连接约 15～30 秒，完成后自动重连。")
                .font(.system(size: 11.5))
                .foregroundColor(theme.muted)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                MagpieHoverFillButton(kind: .card(cornerRadius: 8)) {
                    pendingCard = nil
                } label: { _ in
                    Text("取消")
                        .font(.system(size: 12))
                        .foregroundColor(theme.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                }

                MagpieHoverFillButton(kind: .primary(cornerRadius: 8)) {
                    let chosen = target
                    pendingCard = nil
                    Task {
                        _ = await viewModel.switchSim(to: chosen)
                    }
                } label: { _ in
                    Text(viewModel.isWriteBusy ? "切换中…" : "确认切卡")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                .disabled(viewModel.isWriteLocked)
                .opacity(viewModel.isWriteLocked ? 0.5 : 1.0)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(theme.orange.opacity(0.10))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.orange.opacity(0.35), lineWidth: 1)
        )
    }

    private func idleConnectionBox(snap: OverviewSnapshot?) -> some View {
        let status = snap?.pppStatusText ?? "未连接"
        let connected = snap?.isConnected == true

        return HStack {
            Text("当前联网状态")
                .font(.system(size: 12))
                .foregroundColor(theme.muted)
            Spacer()
            Text(status)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(connected ? theme.green : theme.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .magpieCard(cornerRadius: 12)
    }

    private func handleSelect(card: SimCardOption, activeSim: SimCardOption?) {
        if viewModel.isWriteLocked {
            viewModel.showToast("正在执行操作，请稍候")
            return
        }
        // Clicking the currently active SIM silently dismisses any pending confirm box.
        if card == activeSim {
            pendingCard = nil
            return
        }
        pendingCard = card
    }
}
