import MiFiBarCore
import SwiftUI

struct OverviewTabView: View {
    @ObservedObject var viewModel: MiFiViewModel
    @Environment(\.magpieTheme) private var theme

    var body: some View {
        let snap = viewModel.snapshot
        let traffic = viewModel.trafficSummary(for: snap?.activeSim)
        let todayTotalGB = viewModel.totalTodayTrafficUsedGB
        let monthTotalGB = viewModel.totalTrafficUsedGB
        let supportsSimSwitching = viewModel.supportsSimSwitching

        MagpieScrollView {
            VStack(spacing: 10) {
                SpeedAndThermalCardView(
                    theme: theme,
                    downloadMbps: snap?.downloadMbps,
                    uploadMbps: snap?.uploadMbps,
                    cpuTempC: snap?.cpuTempC,
                    thermalLevel: snap?.thermalLevel ?? .unknown,
                    batteryPercent: snap?.batteryPercent,
                    isBatteryCharging: snap?.isBatteryCharging == true
                )
                .equatable()

                CellularSignalCardView(
                    theme: theme,
                    rsrp: snap?.rsrp,
                    rsrpGrade: snap?.rsrpGrade,
                    sinr: snap?.sinr,
                    sinrGrade: snap?.sinrGrade,
                    rsrq: snap?.rsrq,
                    rsrqGrade: snap?.rsrqGrade,
                    bandAndQciText: Self.resolveBandAndQciFooterText(snap),
                    dlUlQamText: Self.resolveDlUlQamFooterText(snap)
                )
                .equatable()

                TrafficSummaryCardView(
                    theme: theme,
                    traffic: traffic,
                    todayTotalGB: todayTotalGB,
                    monthTotalGB: monthTotalGB,
                    supportsSimSwitching: supportsSimSwitching,
                    referenceNow: viewModel.currentNow,
                    onOpenSettings: {
                        viewModel.isSettingsOpen = true
                    },
                    onOpenCalibrate: {
                        viewModel.openSettingsForCalibration(card: snap?.activeSim)
                    },
                    onDismissGap: {
                        viewModel.dismissTrafficGapWarning(for: snap?.activeSim)
                    }
                )
                .equatable()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static func resolveBandAndQciFooterText(_ snap: OverviewSnapshot?) -> String {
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

    private static func resolveDlUlQamFooterText(_ snap: OverviewSnapshot?) -> String {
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
}

private struct SpeedAndThermalCardView: View, Equatable {
    let theme: MagpieTheme
    let downloadMbps: Double?
    let uploadMbps: Double?
    let cpuTempC: Int?
    let thermalLevel: ThermalLevel
    let batteryPercent: Int?
    let isBatteryCharging: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("实时速率与温度")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text)
                Spacer()
                if let pct = batteryPercent {
                    let isLow = pct <= 20 && !isBatteryCharging
                    let badgeColor: Color = isBatteryCharging ? theme.green : (isLow ? theme.red : theme.muted)
                    HStack(spacing: 3) {
                        Image(systemName: isBatteryCharging ? "bolt.fill" : (pct <= 20 ? "battery.25" : "battery.100"))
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
                            .fill((isBatteryCharging || isLow) ? badgeColor.opacity(0.13) : theme.track)
                    )
                }
            }

            HStack(spacing: 8) {
                speedMetricTile(
                    label: "下行速率",
                    arrowSystemName: "arrow.down",
                    mbps: downloadMbps
                )
                speedMetricTile(
                    label: "上行速率",
                    arrowSystemName: "arrow.up",
                    mbps: uploadMbps
                )
                cpuThermalTile(
                    tempC: cpuTempC,
                    level: thermalLevel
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

    private func formatSpeed(_ mbps: Double?) -> String {
        guard let mbps else { return "—" }
        if mbps >= 100 {
            return String(format: "%.0f", mbps)
        }
        return String(format: "%.1f", mbps)
    }
}

private struct CellularSignalCardView: View, Equatable {
    let theme: MagpieTheme
    let rsrp: Double?
    let rsrpGrade: SignalGrade?
    let sinr: Double?
    let sinrGrade: SignalGrade?
    let rsrq: Double?
    let rsrqGrade: SignalGrade?
    let bandAndQciText: String
    let dlUlQamText: String

    var body: some View {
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
                    value: rsrp,
                    unit: "dBm",
                    grade: rsrpGrade
                )
                signalMetricTile(
                    label: "SINR",
                    value: sinr,
                    unit: "dB",
                    grade: sinrGrade
                )
                signalMetricTile(
                    label: "RSRQ",
                    value: rsrq,
                    unit: "dB",
                    grade: rsrqGrade
                )
            }

            HStack(spacing: 0) {
                Text(bandAndQciText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                Spacer(minLength: 8)
                Text(dlUlQamText)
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

    private func formatMetricNumber(_ val: Double) -> String {
        if abs(val.rounded() - val) < 0.05 {
            return String(format: "%.0f", val)
        }
        return String(format: "%.1f", val)
    }
}

private struct TrafficSummaryCardView: View, Equatable {
    let theme: MagpieTheme
    let traffic: SimTrafficSummary
    let todayTotalGB: Double
    let monthTotalGB: Double
    let supportsSimSwitching: Bool
    let referenceNow: Date
    let onOpenSettings: () -> Void
    let onOpenCalibrate: () -> Void
    let onDismissGap: () -> Void

    static func == (lhs: TrafficSummaryCardView, rhs: TrafficSummaryCardView) -> Bool {
        lhs.theme == rhs.theme
            && lhs.traffic == rhs.traffic
            && lhs.todayTotalGB == rhs.todayTotalGB
            && lhs.monthTotalGB == rhs.monthTotalGB
            && lhs.supportsSimSwitching == rhs.supportsSimSwitching
    }

    var body: some View {
        let hasQuota = traffic.quotaGB > 0
        let todayTotalText = todayTotalGB >= 1000
            ? String(format: "%.1f GB", todayTotalGB)
            : String(format: "%.2f GB", todayTotalGB)
        let monthTotalText = monthTotalGB >= 1000
            ? String(format: "%.1f GB", monthTotalGB)
            : String(format: "%.2f GB", monthTotalGB)

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 6) {
                    Text("本卡流量")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.text)
                        .fixedSize(horizontal: true, vertical: false)

                    if traffic.hasPossibleGap {
                        HStack(spacing: 0) {
                            Button {
                                onOpenCalibrate()
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(theme.orange)
                                        .frame(width: 5, height: 5)
                                    Text("可能漏记 ›")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundColor(theme.orange)
                                        .lineLimit(1)
                                }
                                .padding(.leading, 6)
                                .padding(.trailing, 4)
                                .padding(.vertical, 0.5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(MagpieButtonStyle(pressScale: 0.97))
                            .help(traffic.gapTooltipText(now: referenceNow))

                            Rectangle()
                                .fill(theme.orange.opacity(theme.isDark ? 0.32 : 0.26))
                                .frame(width: 1, height: 9)

                            Button {
                                onDismissGap()
                            } label: {
                                Text("×")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(theme.orange)
                                    .frame(width: 15, height: 15)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(MagpieButtonStyle(pressScale: 0.94))
                            .help("忽略本次漏记提示")
                        }
                        .background(
                            Capsule()
                                .fill(theme.orange.opacity(theme.isDark ? 0.13 : 0.09))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(theme.orange.opacity(theme.isDark ? 0.32 : 0.26), lineWidth: 1)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }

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
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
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
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)

                            Button {
                                onOpenSettings()
                            } label: {
                                Text("设置套餐 ›")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(theme.accent)
                                    .padding(.vertical, 1)
                                    .fixedSize(horizontal: true, vertical: false)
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
                    Text(supportsSimSwitching ? "今日合计" : "今日已用")
                        .font(.system(size: 11.5))
                        .foregroundColor(theme.muted)
                    Spacer(minLength: 6)
                    Text(todayTotalText)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(theme.text)
                }

                HStack {
                    Text(supportsSimSwitching ? "本月合计" : "本月已用")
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

    private func formatQuotaNumber(_ gb: Double) -> String {
        if abs(gb.rounded() - gb) < 0.001 {
            return String(format: "%.0f", gb)
        }
        return String(format: "%.1f", gb)
    }
}
