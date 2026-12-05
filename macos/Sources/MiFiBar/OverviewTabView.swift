import MiFiBarCore
import SwiftUI

struct OverviewTabView: View {
    @ObservedObject var viewModel: MiFiViewModel
    @Environment(\.magpieTheme) private var theme

    var body: some View {
        let snap = viewModel.snapshot
        let traffic = viewModel.trafficSummary(for: snap?.activeSim)

        MagpieScrollView {
            VStack(spacing: 10) {
                speedAndThermalCard(snap: snap)
                cellularSignalCard(snap: snap)
                trafficCard(traffic: traffic)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func speedAndThermalCard(snap: OverviewSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("实时速率与温度")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text)
                Spacer()
                if let pct = snap?.batteryPercent {
                    let isCharging = snap?.isBatteryCharging == true
                    let isLow = pct <= 20 && !isCharging
                    let badgeColor: Color = isCharging ? theme.green : (isLow ? theme.red : theme.muted)
                    HStack(spacing: 3) {
                        Image(systemName: isCharging ? "bolt.fill" : (pct <= 20 ? "battery.25" : "battery.100"))
                            .font(.system(size: 10, weight: .semibold))
                        Text("\(pct)%")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundColor(badgeColor)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill((isCharging || isLow) ? badgeColor.opacity(0.13) : theme.track)
                    )
                }
            }

            HStack(spacing: 8) {
                speedMetricTile(
                    label: "下行速率",
                    arrowSystemName: "arrow.down",
                    mbps: snap?.downloadMbps
                )
                speedMetricTile(
                    label: "上行速率",
                    arrowSystemName: "arrow.up",
                    mbps: snap?.uploadMbps
                )
                cpuThermalTile(
                    tempC: snap?.cpuTempC,
                    level: snap?.thermalLevel ?? .unknown
                )
            }
        }
        .padding(14)
        .magpieCard(cornerRadius: 12)
    }

    private func speedMetricTile(
        label: String,
        arrowSystemName: String,
        mbps: Double?
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundColor(theme.muted)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: arrowSystemName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.subtle)
            }

            if let mbps {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(formatSpeed(mbps))
                        .font(.system(size: 14, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(theme.text)
                    Text("Mb/s")
                        .font(.system(size: 11))
                        .foregroundColor(theme.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            } else {
                Text("—")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(theme.muted)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 1)
        )
    }

    private func cpuThermalTile(
        tempC: Int?,
        level: ThermalLevel
    ) -> some View {
        let col = theme.thermalColor(level)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text("CPU温度")
                    .font(.system(size: 11.5))
                    .foregroundColor(theme.muted)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            if let tempC {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(tempC)")
                        .font(.system(size: 14, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(col)
                    Text("°C")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(col)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            } else {
                Text("—")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(theme.muted)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func cellularSignalCard(snap: OverviewSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("蜂窝信号")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text)
                Spacer()
            }

            HStack(spacing: 8) {
                signalMetricTile(
                    label: "RSRP",
                    value: snap?.rsrp,
                    unit: "dBm",
                    grade: snap?.rsrpGrade
                )
                signalMetricTile(
                    label: "SINR",
                    value: snap?.sinr,
                    unit: "dB",
                    grade: snap?.sinrGrade
                )
                signalMetricTile(
                    label: "RSRQ",
                    value: snap?.rsrq,
                    unit: "dB",
                    grade: snap?.rsrqGrade
                )
            }

            HStack(spacing: 0) {
                Text(resolveBandAndQciFooterText(snap))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                Spacer(minLength: 8)
                Text(resolveDlUlQamFooterText(snap))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .font(.system(size: 11.5))
            .monospacedDigit()
            .foregroundColor(theme.muted)
        }
        .padding(14)
        .magpieCard(cornerRadius: 12)
    }

    private func resolveBandAndQciFooterText(_ snap: OverviewSnapshot?) -> String {
        guard let snap else { return "—" }
        var parts: [String] = []
        if !snap.bandSummary.isEmpty && snap.bandSummary != "—" {
            parts.append(snap.bandSummary)
        }
        if let qci = snap.qciLabel, !qci.isEmpty {
            parts.append(qci)
        } else {
            let legacyFirst = snap.qciSummary.components(separatedBy: " · ").first ?? ""
            if legacyFirst.hasPrefix("QCI ") {
                parts.append(legacyFirst)
            }
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func resolveDlUlQamFooterText(_ snap: OverviewSnapshot?) -> String {
        guard let snap else { return "—" }
        let raw = snap.modulationSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw != "调制 —" else {
            return "—"
        }
        // `modulationSummary` is formatted as `"调制 DL <dl> · UL <ul>"`
        if raw.hasPrefix("调制 ") {
            let body = String(raw.dropFirst(3))
            let converted = body
                .replacingOccurrences(of: "DL ", with: "下行 ")
                .replacingOccurrences(of: "UL ", with: "上行 ")
            return converted
        }
        return raw
    }

    private func signalMetricTile(
        label: String,
        value: Double?,
        unit: String,
        grade: SignalGrade?
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundColor(theme.muted)
                Spacer(minLength: 2)
                if let grade {
                    let col = theme.gradeColor(grade)
                    HStack(spacing: 3) {
                        Circle()
                            .fill(col)
                            .frame(width: 6, height: 6)
                        Text(grade.rawValue)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(col)
                            .lineLimit(1)
                    }
                }
            }

            if let value {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(formatMetricNumber(value))
                        .font(.system(size: 14, weight: .bold))
                        .monospacedDigit()
                        .foregroundColor(theme.text)
                    Text(unit)
                        .font(.system(size: 11))
                        .foregroundColor(theme.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            } else {
                Text("—")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func trafficCard(traffic: SimTrafficSummary) -> some View {
        let hasQuota = traffic.quotaGB > 0
        let todayTotalGB = viewModel.totalTodayTrafficUsedGB
        let todayTotalText = todayTotalGB >= 1000
            ? String(format: "%.1f GB", todayTotalGB)
            : String(format: "%.2f GB", todayTotalGB)
        let monthTotalGB = viewModel.totalTrafficUsedGB
        let monthTotalText = monthTotalGB >= 1000
            ? String(format: "%.1f GB", monthTotalGB)
            : String(format: "%.2f GB", monthTotalGB)

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("本卡流量")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.text)
                    Spacer(minLength: 4)
                    if hasQuota {
                        HStack(spacing: 2) {
                            Text(String(format: "%.2f GB", traffic.usedGB))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(traffic.isOverQuota ? theme.red : theme.text)
                            Text("/ \(formatQuotaNumber(traffic.quotaGB)) GB")
                                .font(.system(size: 12))
                                .foregroundColor(theme.muted)
                        }
                        .monospacedDigit()
                    } else {
                        HStack(spacing: 6) {
                            HStack(spacing: 3) {
                                Text("已用")
                                    .font(.system(size: 12))
                                    .foregroundColor(theme.muted)
                                Text(String(format: "%.2f GB", traffic.usedGB))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(theme.text)
                            }
                            .monospacedDigit()

                            Button {
                                viewModel.isSettingsOpen = true
                            } label: {
                                Text("设置套餐 ›")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(theme.accent)
                                    .padding(.vertical, 1)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if hasQuota {
                    GeometryReader { geo in
                        let pct = min(1.0, max(0.0, traffic.progressFraction))
                        let barColor: Color = {
                            if traffic.isOverQuota { return theme.red }
                            if traffic.progressFraction >= 0.85 { return theme.orange }
                            return theme.accent
                        }()
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(theme.track)
                            Capsule()
                                .fill(barColor)
                                .frame(width: max(pct > 0 ? 4 : 0, geo.size.width * pct))
                        }
                    }
                    .frame(height: 6)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 11)

            Rectangle()
                .fill(theme.hairline)
                .frame(height: 1)

            VStack(spacing: 6) {
                HStack {
                    Text(viewModel.supportsSimSwitching ? "今日合计" : "今日已用")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.muted)
                    Spacer(minLength: 6)
                    Text(todayTotalText)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(theme.text)
                }

                HStack {
                    Text(viewModel.supportsSimSwitching ? "本月合计" : "本月已用")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.muted)
                    Spacer(minLength: 6)
                    Text(monthTotalText)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(theme.text)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9.5)
        }
        .magpieCard(cornerRadius: 12)
    }

    private func formatSpeed(_ mbps: Double?) -> String {
        guard let mbps else { return "—" }
        if mbps >= 100 {
            return String(format: "%.0f", mbps)
        }
        return String(format: "%.1f", mbps)
    }

    private func formatMetricNumber(_ val: Double) -> String {
        if abs(val.rounded() - val) < 0.05 {
            return String(format: "%.0f", val)
        }
        return String(format: "%.1f", val)
    }

    private func formatQuotaNumber(_ gb: Double) -> String {
        if abs(gb.rounded() - gb) < 0.001 {
            return String(format: "%.0f", gb)
        }
        return String(format: "%.1f", gb)
    }
}
