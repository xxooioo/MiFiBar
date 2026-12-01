import Foundation

public struct ParsedOverviewResult: Equatable, Sendable {
    public var snapshot: OverviewSnapshot
    public var modemMainState: String
    public var simIccid: String
    public var rxBytes: UInt64?
    public var txBytes: UInt64?
    public var monthlyTimeSeconds: UInt64?
    public var userIpAddr: String
    public var rawStations: [RawStationEntry]
    public var radioCellIdentity: String?
}

public struct RawStationEntry: Decodable, Equatable, Sendable {
    public var mac_addr: FlexibleScalar?
    public var hostname: FlexibleScalar?
    public var ip_addr: FlexibleScalar?
}

/// Parses unauthenticated GET payloads from ZTE F50 Pro (`MU3356` / `F50ProV1.0.0B28`).
///
/// Hardware telemetry quirks verified on device:
/// - Router JSON mixes numbers and strings across fields; always decode scalars via `FlexibleScalar`.
/// - `flux_realtime_rx_bytes` / `flux_realtime_tx_bytes` stay permanently `0` due to hardware fast-path offloading;
///   always use `flux_monthly_rx_bytes` + `flux_monthly_tx_bytes` for byte accounting (`flux_realtime_*_thrpt` works for live speed).
/// - Poll unread SMS count strictly via `sms_unread_num` (never pass `sms_received_flag_flag=0`).
public enum TelemetryParser {
    public static let overviewCmdList: String = [
        "network_information",
        "Lte_ca_status",
        "Nr_ca_status",
        "qci_4g",
        "qci_5g",
        "ul_qam_4g",
        "dl_qam_4g",
        "ul_qam_5g",
        "dl_qam_5g",
        "network_type",
        "ppp_status",
        "network_signalbar",
        "network_provider_fullname",
        "flux_realtime_rx_thrpt",
        "flux_realtime_tx_thrpt",
        "sim_slot",
        "sim_iccid",
        "mc_modem_main_state",
        "sms_unread_num",
        "cpu_temperature",
        "dl_ambr",
        "ul_ambr",
        "flux_monthly_rx_bytes",
        "flux_monthly_tx_bytes",
        "flux_monthly_time",
        "wa_inner_version",
        "cr_version",
        "hardware_version",
        "model_name",
        "dual_sim_smart_switch",
        "dual_sim_support",
        "is_support_psim",
        "is_support_esim_cm",
        "is_support_esim_ct",
        "is_support_esim_cu",
        "user_ip_addr",
        "station_list"
    ].joined(separator: ",")

    private struct OverviewWirePayload: Decodable {
        var station_list: [RawStationEntry]?
        var network_information: [String: FlexibleScalar]?
        var scalars: [String: FlexibleScalar]

        struct DynamicKey: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)
            var map: [String: FlexibleScalar] = [:]
            var stations: [RawStationEntry]? = nil
            var nestedNet: [String: FlexibleScalar]? = nil

            for key in container.allKeys {
                if key.stringValue == "station_list" {
                    stations = try? container.decode([RawStationEntry].self, forKey: key)
                } else if key.stringValue == "network_information",
                          let sub = try? container.decode([String: FlexibleScalar].self, forKey: key) {
                    nestedNet = sub
                } else if let val = try? container.decode(FlexibleScalar.self, forKey: key) {
                    map[key.stringValue] = val
                }
            }
            self.station_list = stations
            self.network_information = nestedNet
            self.scalars = map
        }

        func scalar(_ key: String) -> FlexibleScalar? {
            if let v = scalars[key], !v.trimmed.isEmpty {
                return v
            }
            return network_information?[key] ?? scalars[key]
        }

        func string(_ key: String) -> String {
            scalar(key)?.trimmed ?? ""
        }
    }

    public enum ParseError: LocalizedError, Equatable, Sendable {
        case invalidJSON
        case modelMismatch(found: String)

        public var errorDescription: String? {
            switch self {
            case .invalidJSON:
                return "无法解析设备响应数据"
            case .modelMismatch(let found):
                return found.isEmpty ? "未识别到中兴 F50 Pro (MU3356)" : "目标网关型号不匹配 (\(found))"
            }
        }
    }

    public static func parseOverview(data: Data) throws -> ParsedOverviewResult {
        guard let wire = try? JSONDecoder().decode(OverviewWirePayload.self, from: data) else {
            throw ParseError.invalidJSON
        }

        let modelName = wire.string("model_name")
        guard modelName == "MU3356" else {
            throw ParseError.modelMismatch(found: modelName)
        }

        let firmwareVersion = wire.string("wa_inner_version")
        let crVersion = wire.string("cr_version")
        let hardwareVersion = wire.string("hardware_version")
        let simSlotRaw = wire.string("sim_slot")
        let activeSim = SimCardOption(rawValue: simSlotRaw)
        let carrierRaw = wire.string("network_provider_fullname")
        let carrierName = carrierRaw.isEmpty ? "未注册运营商" : carrierRaw

        let pppRaw = wire.string("ppp_status").lowercased()
        let (isConnected, pppText) = formatPppStatus(pppRaw)

        let rawBars = wire.scalar("network_signalbar")?.intValue ?? 0
        let signalBars4 = mapSignalBarsTo4(rawBars)

        let rxThrpt = wire.scalar("flux_realtime_rx_thrpt")?.doubleValue ?? 0
        let txThrpt = wire.scalar("flux_realtime_tx_thrpt")?.doubleValue ?? 0
        let dlMbps = max(0, rxThrpt * 8.0 / 1_000_000.0)
        let ulMbps = max(0, txThrpt * 8.0 / 1_000_000.0)

        let cpuTemp = parseValidTemperature(wire.string("cpu_temperature"))
        let thermalLevel = classifyThermal(cpuTemp)

        let radio = parseRadioMetrics(wire: wire)

        let rxMonthly = wire.scalar("flux_monthly_rx_bytes")?.uint64Value
        let txMonthly = wire.scalar("flux_monthly_tx_bytes")?.uint64Value
        let hasValidRawBytes: Bool
        let rawTotalBytes: UInt64
        if let rx = rxMonthly, let tx = txMonthly {
            hasValidRawBytes = true
            rawTotalBytes = rx &+ tx
        } else {
            hasValidRawBytes = false
            rawTotalBytes = 0
        }

        let unreadSms = max(0, wire.scalar("sms_unread_num")?.intValue ?? 0)
        let isSmartSwitchOn = wire.string("dual_sim_smart_switch") == "1"

        var cards: [SimCardOption] = []
        let psimFlag = wire.string("is_support_psim")
        if psimFlag.isEmpty || psimFlag == "1" {
            cards.append(.sim1)
            cards.append(.sim2)
        }
        let cmFlag = wire.string("is_support_esim_cm")
        let ctFlag = wire.string("is_support_esim_ct")
        let cuFlag = wire.string("is_support_esim_cu")
        let hasExplicitEsimFlags = !cmFlag.isEmpty || !ctFlag.isEmpty || !cuFlag.isEmpty
        if hasExplicitEsimFlags {
            if cmFlag == "1" { cards.append(.esimCM) }
            if ctFlag == "1" { cards.append(.esimCT) }
            if cuFlag == "1" { cards.append(.esimCU) }
        } else {
            cards.append(.esimCT)
            cards.append(.esimCU)
        }
        if let activeSim, !cards.contains(activeSim) {
            cards.append(activeSim)
        }
        if cards.isEmpty {
            cards = SimCardOption.defaultSupportedCards
        }

        let snapshot = OverviewSnapshot(
            deviceTitle: "MiFiBar",
            networkBadge: radio.badge,
            primaryBand: radio.primaryBand,
            isConnected: isConnected,
            pppStatusText: pppText,
            carrierName: carrierName,
            activeSim: activeSim,
            signalBars4: radio.isNoService ? 0 : signalBars4,
            downloadMbps: dlMbps,
            uploadMbps: ulMbps,
            qciSummary: radio.qciSummary,
            cpuTempC: cpuTemp,
            thermalLevel: thermalLevel,
            bandSummary: radio.bandSummary,
            qciLabel: radio.qciLabel,
            compactModulationText: radio.compactModulationText,
            rsrp: radio.rsrp,
            rsrpGrade: radio.rsrpGrade,
            sinr: radio.sinr,
            sinrGrade: radio.sinrGrade,
            rsrq: radio.rsrq,
            rsrqGrade: radio.rsrqGrade,
            modulationSummary: radio.modulationSummary,
            pciText: radio.pciText,
            deviceRawUsedBytes: rawTotalBytes,
            hasValidDeviceRawBytes: hasValidRawBytes,
            unreadSmsCount: unreadSms,
            firmwareVersion: firmwareVersion,
            crVersion: crVersion,
            hardwareVersion: hardwareVersion,
            modelName: modelName,
            isDualSimSmartSwitchOn: isSmartSwitchOn,
            supportedCards: cards
        )

        let cellIdentity: String? = radio.cellIdentity.map {
            "\(simSlotRaw)|\(radio.badge)|\($0)"
        }

        return ParsedOverviewResult(
            snapshot: snapshot,
            modemMainState: wire.string("mc_modem_main_state"),
            simIccid: wire.string("sim_iccid"),
            rxBytes: rxMonthly,
            txBytes: txMonthly,
            monthlyTimeSeconds: wire.scalar("flux_monthly_time")?.uint64Value,
            userIpAddr: wire.string("user_ip_addr"),
            rawStations: wire.station_list ?? [],
            radioCellIdentity: cellIdentity
        )
    }

    // MARK: - Radio & Signal Classification

    private struct RadioMetrics {
        var badge: String
        var primaryBand: String?
        var cellIdentity: String?
        var isNoService: Bool
        var bandSummary: String
        var qciLabel: String?
        var compactModulationText: String?
        var rsrp: Double?
        var rsrpGrade: SignalGrade?
        var sinr: Double?
        var sinrGrade: SignalGrade?
        var rsrq: Double?
        var rsrqGrade: SignalGrade?
        var modulationSummary: String
        var pciText: String
        var qciSummary: String
    }

    private static let noServiceSet: Set<String> = [
        "", "no_service", "no service", "limited_service", "limited service", "limited_service_sa", "noservice"
    ]
    private static let saSet: Set<String> = ["5G", "SA", "NR5G-SA", "NR5G", "NR"]
    private static let nsaSet: Set<String> = ["ENDC", "NR5G-NSA", "5G-NSA", "NSA"]
    // Note: ZTE `network_info.js` places "LTE-NSA" in 4G array (`Nr_*` are empty when idle on LTE anchor!)
    private static let lteSet: Set<String> = ["LTE", "LTE_CA", "LTE_A", "LTE-NSA", "EHRPD", "4G", "FDD-LTE", "TDD-LTE", "LTE+"]

    private static func parseRadioMetrics(wire: OverviewWirePayload) -> RadioMetrics {
        let rawType = wire.string("network_type")
        let lowerType = rawType.lowercased()
        let upperType = rawType.uppercased()

        if noServiceSet.contains(lowerType) {
            return RadioMetrics(
                badge: "无服务",
                primaryBand: nil,
                cellIdentity: nil,
                isNoService: true,
                bandSummary: "—",
                qciLabel: nil,
                compactModulationText: nil,
                rsrp: nil, rsrpGrade: nil,
                sinr: nil, sinrGrade: nil,
                rsrq: nil, rsrqGrade: nil,
                modulationSummary: "调制 —",
                pciText: "PCI —",
                qciSummary: "—"
            )
        }

        let dlAmbrKbps = wire.scalar("dl_ambr")?.uint64Value ?? 0
        let ulAmbrKbps = wire.scalar("ul_ambr")?.uint64Value ?? 0

        if saSet.contains(upperType) || nsaSet.contains(upperType) {
            let isNSA = nsaSet.contains(upperType)
            let badge = isNSA ? "5G NSA" : "5G SA"

            let rawNrBand = cleanMetricToken(wire.string("Nr_bands"))
            let nrFcn = cleanArfcnToken(wire.string("Nr_fcn"))
            let nrCellId = cleanCellIdToken(wire.string("Nr_cell_id"))
            let primaryNrBand: String = {
                if let explicit = normalizeBandToken(rawNrBand, prefix: "N") {
                    return explicit
                }
                if let fcnInt = Int(nrFcn), let inferred = inferNrBandFromArfcn(fcnInt) {
                    return inferred
                }
                return ""
            }()

            let rawLteBand = cleanMetricToken(wire.string("Lte_bands"))
            let lteFcn = cleanArfcnToken(wire.string("Lte_fcn"))
            let lteCellId = cleanCellIdToken(wire.string("Lte_cell_id"))
            let primaryLteBand: String = {
                if let explicit = normalizeBandToken(rawLteBand, prefix: "B") {
                    return explicit
                }
                if isNSA, let earfcnInt = Int(lteFcn), let inferred = inferLteBandFromEarfcn(earfcnInt) {
                    return inferred
                }
                return ""
            }()

            let nrScells = parseSecondaryCaBands(
                rawBands: wire.string("Nr_s_cell_bands"),
                caStatus: wire.string("Nr_ca_status"),
                prefix: "N"
            )
            let lteScells = isNSA ? parseSecondaryCaBands(
                rawBands: wire.string("Lte_s_cell_bands"),
                caStatus: wire.string("Lte_ca_status"),
                prefix: "B"
            ) : []

            let nrBwKhz = wire.scalar("Nr_band_widths")?.doubleValue
            let lteBwKhz = wire.scalar("Lte_bands_widths")?.doubleValue ?? wire.scalar("Lte_band_widths")?.doubleValue
            let bandLabel: String
            if isNSA, !primaryLteBand.isEmpty, !primaryNrBand.isEmpty {
                let combo = ([primaryLteBand] + lteScells + [primaryNrBand] + nrScells).joined(separator: "+")
                bandLabel = formatBandAndBw(band: combo, bwKhz: nrBwKhz)
            } else if !primaryNrBand.isEmpty {
                let combo = ([primaryNrBand] + nrScells).joined(separator: "+")
                bandLabel = formatBandAndBw(band: combo, bwKhz: nrBwKhz)
            } else if isNSA, !primaryLteBand.isEmpty {
                let combo = ([primaryLteBand] + lteScells).joined(separator: "+")
                bandLabel = formatBandAndBw(band: combo, bwKhz: lteBwKhz)
            } else {
                bandLabel = "—"
            }

            let primaryForPill: String? = {
                if !primaryNrBand.isEmpty { return primaryNrBand }
                if isNSA && !primaryLteBand.isEmpty { return primaryLteBand }
                return nil
            }()

            let hasValidNrCell = !primaryNrBand.isEmpty || !nrCellId.isEmpty
            let useLteAnchorFallback = isNSA && !hasValidNrCell && !primaryLteBand.isEmpty

            // In 5G RRC Idle on F50 Pro, `nr_rsrp` empties to `""` while `Nr_signal_strength` retains live SSB-RSRP.
            // In ENDC with an inactive NR SCG, fall back to live 4G LTE anchor signal fields.
            let nrRsrp: Double? = {
                if let direct = parseRsrp(wire.string("nr_rsrp")) {
                    return direct
                }
                guard hasValidNrCell else { return nil }
                return parseRsrp(wire.string("Nr_signal_strength")) ?? parseRsrp(wire.string("nr_signal_strength"))
            }()
            let rsrp: Double? = nrRsrp ?? (useLteAnchorFallback ? parseRsrp(wire.string("lte_rsrp")) : nil)
            let rsrq: Double? = parseRsrq(wire.string("nr_rsrq"))
                ?? (useLteAnchorFallback ? parseRsrq(wire.string("lte_rsrq")) : nil)
            let nrSinr = parseSinr(wire.string("Nr_snr"), hasValidCarrier: nrRsrp != nil || hasValidNrCell)
            let sinr: Double? = nrSinr ?? {
                guard useLteAnchorFallback else { return nil }
                let lteSnrStr = !wire.string("Lte_snr").isEmpty ? wire.string("Lte_snr") : wire.string("lte_snr")
                return parseSinr(lteSnrStr, hasValidCarrier: rsrp != nil || !primaryLteBand.isEmpty)
            }()

            let nrPci = cleanMetricToken(wire.string("Nr_pci"))
            let pci: String = {
                if hasValidNrCell || (!useLteAnchorFallback && !nrPci.isEmpty) {
                    return nrPci
                }
                if !nrPci.isEmpty && nrPci != "0" && nrPci != "-1" && nrPci != "65535" {
                    return nrPci
                }
                guard useLteAnchorFallback else { return nrPci }
                let ltePciRaw = !wire.string("Lte_pci").isEmpty ? wire.string("Lte_pci") : wire.string("lte_pci")
                return cleanMetricToken(ltePciRaw)
            }()
            let nrDlQam = cleanMetricToken(wire.string("dl_qam_5g"))
            let dlQam = (!nrDlQam.isEmpty || !useLteAnchorFallback) ? nrDlQam : cleanMetricToken(wire.string("dl_qam_4g"))
            let nrUlQam = cleanMetricToken(wire.string("ul_qam_5g"))
            let ulQam = (!nrUlQam.isEmpty || !useLteAnchorFallback) ? nrUlQam : cleanMetricToken(wire.string("ul_qam_4g"))
            let nrQci = cleanMetricToken(wire.string("qci_5g"))
            let qci = ((!nrQci.isEmpty && nrQci != "0") || !useLteAnchorFallback) ? nrQci : cleanMetricToken(wire.string("qci_4g"))

            let cellIdKey: String? = {
                if isNSA {
                    let hasAny = !nrCellId.isEmpty || !nrFcn.isEmpty || !lteCellId.isEmpty || !lteFcn.isEmpty || !primaryLteBand.isEmpty
                    guard hasAny else { return nil }
                    return "\(primaryLteBand)|\(lteCellId)|\(lteFcn)|\(nrCellId)|\(nrFcn)"
                }
                guard !nrCellId.isEmpty || !nrFcn.isEmpty else { return nil }
                return "\(nrCellId)|\(nrFcn)"
            }()

            return RadioMetrics(
                badge: badge,
                primaryBand: primaryForPill,
                cellIdentity: cellIdKey,
                isNoService: false,
                bandSummary: bandLabel,
                qciLabel: formatQciLabel(qci),
                compactModulationText: formatCompactModulation(dl: dlQam, ul: ulQam),
                rsrp: rsrp, rsrpGrade: rsrp.map(gradeRsrp),
                sinr: sinr, sinrGrade: sinr.map(gradeSinr),
                rsrq: rsrq, rsrqGrade: rsrq.map(gradeRsrq),
                modulationSummary: formatModulation(dl: dlQam, ul: ulQam),
                pciText: pci.isEmpty ? "PCI —" : "PCI \(pci)",
                qciSummary: formatQciAndAmbr(qci: qci, dlKbps: dlAmbrKbps, ulKbps: ulAmbrKbps)
            )
        }

        if lteSet.contains(upperType) {
            let rawLteBand = cleanMetricToken(wire.string("Lte_bands"))
            let lteFcn = cleanArfcnToken(wire.string("Lte_fcn"))
            let lteCellId = cleanCellIdToken(wire.string("Lte_cell_id"))
            let primaryLteBand: String = {
                if let explicit = normalizeBandToken(rawLteBand, prefix: "B") {
                    return explicit
                }
                if let earfcnInt = Int(lteFcn), let inferred = inferLteBandFromEarfcn(earfcnInt) {
                    return inferred
                }
                return ""
            }()

            let lteScells = parseSecondaryCaBands(
                rawBands: wire.string("Lte_s_cell_bands"),
                caStatus: wire.string("Lte_ca_status"),
                prefix: "B"
            )
            let bwRaw = wire.scalar("Lte_bands_widths")?.doubleValue ?? wire.scalar("Lte_band_widths")?.doubleValue
            let bandLabel: String
            if !primaryLteBand.isEmpty {
                let combo = ([primaryLteBand] + lteScells).joined(separator: "+")
                bandLabel = formatBandAndBw(band: combo, bwKhz: bwRaw)
            } else {
                bandLabel = "—"
            }

            let rsrp = parseRsrp(wire.string("lte_rsrp"))
            let rsrq = parseRsrq(wire.string("lte_rsrq"))
            let snrStr = !wire.string("Lte_snr").isEmpty ? wire.string("Lte_snr") : wire.string("lte_snr")
            let sinr = parseSinr(snrStr, hasValidCarrier: rsrp != nil || !primaryLteBand.isEmpty)

            let pciRaw = !wire.string("Lte_pci").isEmpty ? wire.string("Lte_pci") : wire.string("lte_pci")
            let pci = cleanMetricToken(pciRaw)
            let dlQam = cleanMetricToken(wire.string("dl_qam_4g"))
            let ulQam = cleanMetricToken(wire.string("ul_qam_4g"))
            let qci = cleanMetricToken(wire.string("qci_4g"))

            let cellIdKey: String? = (!lteCellId.isEmpty || !lteFcn.isEmpty) ? "\(lteCellId)|\(lteFcn)" : nil

            return RadioMetrics(
                badge: "4G LTE",
                primaryBand: primaryLteBand.isEmpty ? nil : primaryLteBand,
                cellIdentity: cellIdKey,
                isNoService: false,
                bandSummary: bandLabel,
                qciLabel: formatQciLabel(qci),
                compactModulationText: formatCompactModulation(dl: dlQam, ul: ulQam),
                rsrp: rsrp, rsrpGrade: rsrp.map(gradeRsrp),
                sinr: sinr, sinrGrade: sinr.map(gradeSinr),
                rsrq: rsrq, rsrqGrade: rsrq.map(gradeRsrq),
                modulationSummary: formatModulation(dl: dlQam, ul: ulQam),
                pciText: pci.isEmpty ? "PCI —" : "PCI \(pci)",
                qciSummary: formatQciAndAmbr(qci: qci, dlKbps: dlAmbrKbps, ulKbps: ulAmbrKbps)
            )
        }

        // 3G / 2G fallback
        return RadioMetrics(
            badge: "3G",
            primaryBand: nil,
            cellIdentity: nil,
            isNoService: false,
            bandSummary: "—",
            qciLabel: nil,
            compactModulationText: nil,
            rsrp: nil, rsrpGrade: nil,
            sinr: nil, sinrGrade: nil,
            rsrq: nil, rsrqGrade: nil,
            modulationSummary: "调制 —",
            pciText: "PCI —",
            qciSummary: formatQciAndAmbr(qci: "", dlKbps: dlAmbrKbps, ulKbps: ulAmbrKbps)
        )
    }

    /// Maps Downlink / TDD 5G NR-ARFCN (`Nr_fcn`) to 3GPP NR band (`N1`, `N78`, etc.) when F50 Pro blanks `Nr_bands` during RRC Idle.
    /// Matches strictly DL/TDD ranges (never FDD UL) and prioritizes F50 Pro / mainland carrier bands (`N41` over `N38`, `N78` before `N77` upper slice).
    public static func inferNrBandFromArfcn(_ arfcn: Int) -> String? {
        guard arfcn > 0 else { return nil }
        switch arfcn {
        case 151_600...160_600: return "N28"
        case 173_800...178_800: return "N5"
        case 185_000...192_000: return "N8"
        case 361_000...376_000: return "N3"
        case 376_001...384_000: return "N39"
        case 402_000...405_000: return "N34"
        case 422_000...434_000: return "N1"
        case 460_000...480_000: return "N40"
        case 499_200...538_000: return "N41"
        case 620_000...653_333: return "N78"
        case 653_334...680_000: return "N77"
        case 693_334...733_333: return "N79"
        default: return nil
        }
    }

    /// Maps Downlink 4G EARFCN (`Lte_fcn`) to LTE band (`B1`, `B3`, etc.). Rejects `<= 0` (`"0"` is ZTE's uninitialized sentinel).
    public static func inferLteBandFromEarfcn(_ earfcn: Int) -> String? {
        guard earfcn > 0 else { return nil }
        switch earfcn {
        case 1...599: return "B1"
        case 1200...1949: return "B3"
        case 2400...2649: return "B5"
        case 2750...3449: return "B7"
        case 3450...3799: return "B8"
        case 9210...9659: return "B28"
        case 36200...36349: return "B34"
        case 37750...38249: return "B38"
        case 38250...38649: return "B39"
        case 38650...39649: return "B40"
        case 39650...41589: return "B41"
        default: return nil
        }
    }

    private static func normalizeBandToken(_ raw: String, prefix: String) -> String? {
        guard let firstSub = raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "+" }).first else {
            return nil
        }
        var s = cleanMetricToken(String(firstSub)).uppercased()
        guard !s.isEmpty else { return nil }

        let upperPrefix = prefix.uppercased()
        let prefixesToStrip = [
            "FDD-LTE", "TDD-LTE", "FDD_LTE", "TDD_LTE",
            "NR5G-NSA", "NR5G-SA", "NR5G",
            "LTE-NSA", "LTE_CA", "LTE_A", "LTE",
            "5G-NSA", "5G-SA", "5G", "4G",
            "NR", "BAND", upperPrefix
        ]
        var madeProgress = true
        while madeProgress {
            madeProgress = false
            s = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "_:")))
            for p in prefixesToStrip where !p.isEmpty && s.hasPrefix(p) {
                s = String(s.dropFirst(p.count))
                madeProgress = true
                break
            }
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("-") else { return nil }

        if let firstWord = s.split(whereSeparator: { $0.isWhitespace || $0 == "(" || $0 == "/" }).first {
            s = String(firstWord)
        }
        guard !s.isEmpty,
              s.allSatisfy({ $0.isASCII && $0.isNumber }),
              let bandNum = Int(s),
              (1...299).contains(bandNum),
              bandNum != 255 else {
            return nil
        }
        return "\(upperPrefix)\(bandNum)"
    }

    private static func parseSecondaryCaBands(rawBands: String, caStatus: String, prefix: String) -> [String] {
        let status = cleanMetricToken(caStatus).lowercased()
        let isCaActive = (status == "on" || status == "1" || status == "ca_activated" || status == "activated")
        guard isCaActive else { return [] }
        let parts = rawBands.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "+" })
        return parts.compactMap { normalizeBandToken(String($0), prefix: prefix) }
    }

    private static func cleanCellIdToken(_ raw: String) -> String {
        let c = cleanMetricToken(raw)
        let lower = c.lowercased()
        if c.isEmpty || c == "0" || c == "-1" || lower == "ffffffff" || lower == "0xffffffff" {
            return ""
        }
        return c
    }

    private static func cleanArfcnToken(_ raw: String) -> String {
        let c = cleanMetricToken(raw)
        if c.isEmpty || c == "0" || c == "-1" {
            return ""
        }
        return c
    }

    public static func parseRsrp(_ raw: String) -> Double? {
        guard let v = Double(cleanMetricToken(raw)), v >= -150.0, v < 0.0 else { return nil }
        return v
    }

    public static func parseRsrq(_ raw: String) -> Double? {
        guard let v = Double(cleanMetricToken(raw)), v >= -40.0, v < 0.0 else { return nil }
        return v
    }

    /// Note: `0 dB` is a completely valid SINR value (rated `.fair` `一般`). Only reject when empty/non-numeric, out of `-30...60`, or `0` with no valid cell carrier.
    public static func parseSinr(_ raw: String, hasValidCarrier: Bool = true) -> Double? {
        let cleaned = cleanMetricToken(raw)
        guard let v = Double(cleaned), v >= -30.0, v <= 60.0 else { return nil }
        if v == 0.0 && !hasValidCarrier {
            return nil
        }
        return v
    }

    public static func gradeRsrp(_ v: Double) -> SignalGrade {
        if v >= -85.0 { return .excellent }
        if v >= -95.0 { return .good }
        if v >= -105.0 { return .fair }
        return .poor
    }

    public static func gradeSinr(_ v: Double) -> SignalGrade {
        if v >= 20.0 { return .excellent }
        if v >= 10.0 { return .good }
        if v >= 0.0 { return .fair }
        return .poor
    }

    public static func gradeRsrq(_ v: Double) -> SignalGrade {
        if v >= -10.0 { return .excellent }
        if v >= -14.0 { return .good }
        if v >= -18.0 { return .fair }
        return .poor
    }

    public static func mapSignalBarsTo4(_ bars0To5: Int) -> Int {
        switch bars0To5 {
        case ..<1: return 0
        case 1: return 1
        case 2: return 2
        case 3, 4: return 3
        default: return 4
        }
    }

    public static func classifyThermal(_ tempC: Int?) -> ThermalLevel {
        guard let t = tempC else { return .unknown }
        if t < 60 { return .normal }
        if t < 75 { return .warm }
        return .hot
    }

    private static func parseValidTemperature(_ raw: String) -> Int? {
        let cleaned = cleanMetricToken(raw)
        guard let t = Int(cleaned), t > -30, t < 130 else { return nil }
        return t
    }

    private static func cleanMetricToken(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == "--" || t == "—" || t == "— —" || t == "- -" || t.lowercased() == "none" || t.lowercased() == "null" {
            return ""
        }
        return t
    }

    private static func formatBandAndBw(band: String, bwKhz: Double?) -> String {
        guard let khz = bwKhz, khz > 0 else { return band }
        let mhz = khz / 1000.0
        let mhzStr: String
        if mhz.rounded() == mhz {
            mhzStr = "\(Int(mhz))MHz"
        } else {
            mhzStr = String(format: "%.1fMHz", mhz)
        }
        return "\(band) · \(mhzStr)"
    }

    private static func formatModulation(dl: String, ul: String) -> String {
        if dl.isEmpty && ul.isEmpty {
            return "调制 —"
        }
        let dlPart = dl.isEmpty ? "—" : normalizeQamToken(dl)
        let ulPart = ul.isEmpty ? "—" : normalizeQamToken(ul)
        return "调制 DL \(dlPart) · UL \(ulPart)"
    }

    private static func formatCompactModulation(dl: String, ul: String) -> String? {
        if dl.isEmpty && ul.isEmpty {
            return nil
        }
        let dlShort = dl.isEmpty ? "—" : compactModulationOrder(dl)
        let ulShort = ul.isEmpty ? "—" : compactModulationOrder(ul)
        return "\(dlShort) / \(ulShort)"
    }

    private static func compactModulationOrder(_ token: String) -> String {
        var cleaned = token.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("QAM") {
            let suffix = String(cleaned.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            if !suffix.isEmpty, suffix.allSatisfy(\.isNumber) {
                return suffix
            }
        }
        if cleaned.hasSuffix("QAM") {
            let prefix = String(cleaned.dropLast(3)).trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty, prefix.allSatisfy(\.isNumber) {
                return prefix
            }
        }
        if cleaned == "64" || cleaned == "16" || cleaned == "256" || cleaned == "1024" {
            return cleaned
        }
        cleaned = cleaned.replacingOccurrences(of: " ", with: "")
        return cleaned
    }

    private static func formatQciLabel(_ qci: String) -> String? {
        guard !qci.isEmpty, qci != "0" else { return nil }
        return "QCI \(qci)"
    }

    private static func normalizeQamToken(_ token: String) -> String {
        let upper = token.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let n = Int(upper), n > 0 {
            return "QAM\(n)"
        }
        if upper.hasSuffix("QAM") {
            let num = String(upper.dropLast(3)).trimmingCharacters(in: .whitespaces)
            if !num.isEmpty, num.allSatisfy(\.isNumber) {
                return "QAM\(num)"
            }
        }
        return upper
    }

    public static func formatAmbrKbps(_ kbps: UInt64) -> String? {
        guard kbps > 0 else { return nil }
        if kbps >= 1_000_000 {
            let g = Double(kbps) / 1_000_000.0
            return g.rounded() == g ? "\(Int(g))G" : String(format: "%.1fG", g)
        }
        if kbps >= 1_000 {
            let m = Double(kbps) / 1_000.0
            return m.rounded() == m ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        return "\(kbps)K"
    }

    private static func formatQciAndAmbr(qci: String, dlKbps: UInt64, ulKbps: UInt64) -> String {
        var parts: [String] = []
        if !qci.isEmpty && qci != "0" {
            parts.append("QCI \(qci)")
        }
        let dlStr = formatAmbrKbps(dlKbps)
        let ulStr = formatAmbrKbps(ulKbps)
        if dlStr != nil || ulStr != nil {
            let rate = "↓\(dlStr ?? "—") ↑\(ulStr ?? "—")"
            parts.append(rate)
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private static func formatPppStatus(_ raw: String) -> (Bool, String) {
        switch raw {
        case "ipv4_ipv6_connected":
            return (true, "IPv4 / IPv6 已连接")
        case "ppp_connected", "ipv4_connected":
            return (true, "IPv4 已连接")
        case "ipv6_connected":
            return (true, "IPv6 已连接")
        case "ppp_connecting":
            return (false, "正在拨号…")
        default:
            return (false, "未连接")
        }
    }

    // MARK: - Devices & ACL Parsing

    public struct HostNameWireResponse: Decodable {
        public struct Entry: Decodable {
            var hostname: FlexibleScalar?
            var mac: FlexibleScalar?
        }
        var devices: [Entry]?
    }

    public struct AclWireResponse: Decodable, Equatable, Sendable {
        public var aclMode: String
        public var whiteMacList: String
        public var whiteNameList: String
        public var blackMacList: String
        public var blackNameList: String
        public var hasCompleteFields: Bool

        enum CodingKeys: String, CodingKey {
            case AclMode, WhiteMacList, WhiteNameList, BlackMacList, BlackNameList
        }

        public init(
            aclMode: String = "2",
            whiteMacList: String = "",
            whiteNameList: String = "",
            blackMacList: String = "",
            blackNameList: String = "",
            hasCompleteFields: Bool = true
        ) {
            self.aclMode = aclMode
            self.whiteMacList = whiteMacList
            self.whiteNameList = whiteNameList
            self.blackMacList = blackMacList
            self.blackNameList = blackNameList
            self.hasCompleteFields = hasCompleteFields
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let modeScalar = try? c.decode(FlexibleScalar.self, forKey: .AclMode)
            let whiteMacScalar = try? c.decode(FlexibleScalar.self, forKey: .WhiteMacList)
            let whiteNameScalar = try? c.decode(FlexibleScalar.self, forKey: .WhiteNameList)
            let blackMacScalar = try? c.decode(FlexibleScalar.self, forKey: .BlackMacList)
            let blackNameScalar = try? c.decode(FlexibleScalar.self, forKey: .BlackNameList)

            self.aclMode = modeScalar?.trimmed ?? ""
            self.whiteMacList = whiteMacScalar?.stringValue ?? ""
            self.whiteNameList = whiteNameScalar?.stringValue ?? ""
            self.blackMacList = blackMacScalar?.stringValue ?? ""
            self.blackNameList = blackNameScalar?.stringValue ?? ""
            self.hasCompleteFields = [modeScalar, whiteMacScalar, whiteNameScalar, blackMacScalar, blackNameScalar]
                .allSatisfy { $0 != nil && $0?.isNull == false }
        }
    }

    public static func parseHostNameMap(data: Data) -> [String: String] {
        guard let decoded = try? JSONDecoder().decode(HostNameWireResponse.self, from: data),
              let entries = decoded.devices else {
            return [:]
        }
        var map: [String: String] = [:]
        for entry in entries {
            guard let macRaw = entry.mac?.trimmed,
                  let norm = MacAddressHelper.normalize(macRaw) else { continue }
            let name = entry.hostname?.trimmed ?? ""
            if !name.isEmpty {
                map[norm.wireLower] = name
            }
        }
        return map
    }

    public static func parseConnectedDevices(
        stations: [RawStationEntry],
        hostNameOverrides: [String: String],
        userIpAddr: String,
        localIPv4s: Set<String>,
        localMacsLower: Set<String>
    ) -> [ConnectedDevice] {
        var result: [ConnectedDevice] = []
        var seen = Set<String>()

        for st in stations {
            let macRaw = st.mac_addr?.trimmed ?? ""
            guard let norm = MacAddressHelper.normalize(macRaw), !seen.contains(norm.wireLower) else {
                continue
            }
            seen.insert(norm.wireLower)

            let ip = st.ip_addr?.trimmed ?? ""
            let overrideName = hostNameOverrides[norm.wireLower]
            let stationName = st.hostname?.trimmed ?? ""
            let resolvedName = (overrideName?.isEmpty == false ? overrideName! : (stationName.isEmpty ? norm.displayUpper : stationName))

            let isSelf = localMacsLower.contains(norm.wireLower)
                || (!ip.isEmpty && localIPv4s.contains(ip))
                || (!userIpAddr.isEmpty && ip == userIpAddr)

            result.append(ConnectedDevice(
                id: norm.wireLower,
                displayMac: norm.displayUpper,
                wireMac: norm.wireLower,
                name: resolvedName,
                ip: ip.isEmpty ? "—" : ip,
                isSelf: isSelf
            ))
        }

        // Put self device at top for instant clarity
        result.sort { a, b in
            if a.isSelf != b.isSelf { return a.isSelf }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return result
    }

    public static func parseBlacklistEntries(
        acl: AclWireResponse,
        hostNameOverrides: [String: String]
    ) -> [BlockedDevice] {
        guard !acl.blackMacList.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        var macParts = acl.blackMacList.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        if macParts.last?.isEmpty == true {
            macParts.removeLast()
        }
        let nameParts = acl.blackNameList.split(separator: ";", omittingEmptySubsequences: false).map(String.init)

        var list: [BlockedDevice] = []
        var seen = Set<String>()
        for (idx, rawMac) in macParts.enumerated() {
            let trimmed = rawMac.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let norm = MacAddressHelper.normalize(trimmed), !seen.contains(norm.wireLower) else {
                continue
            }
            seen.insert(norm.wireLower)
            let rawName = idx < nameParts.count ? nameParts[idx].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let finalName = hostNameOverrides[norm.wireLower] ?? (rawName.isEmpty ? norm.displayUpper : rawName)
            list.append(BlockedDevice(
                id: norm.wireLower,
                displayMac: norm.displayUpper,
                wireMac: norm.wireLower,
                name: finalName
            ))
        }
        return list
    }

    // MARK: - SMS Parsing

    private struct SmsListWireResponse: Decodable {
        struct WireMsg: Decodable {
            var id: FlexibleScalar?
            var number: FlexibleScalar?
            var content: FlexibleScalar?
            var date: FlexibleScalar?
            var tag: FlexibleScalar?
            var received_all_concat_sms: FlexibleScalar?
        }
        var messages: [WireMsg]?
    }

    private struct SmsCapacityWireResponse: Decodable {
        var sms_nv_total: FlexibleScalar?
        var sms_nv_rev_total: FlexibleScalar?
        var sms_nv_send_total: FlexibleScalar?
        var sms_nv_draftbox_total: FlexibleScalar?
    }

    public static func parseSmsCapacity(data: Data) -> (used: Int, total: Int)? {
        guard let wire = try? JSONDecoder().decode(SmsCapacityWireResponse.self, from: data) else {
            return nil
        }
        let rawTotal = wire.sms_nv_total?.intValue
        let rawRev = wire.sms_nv_rev_total?.intValue
        let rawSent = wire.sms_nv_send_total?.intValue
        let rawDraft = wire.sms_nv_draftbox_total?.intValue
        guard rawTotal != nil || rawRev != nil || rawSent != nil else {
            return nil
        }
        let total = (rawTotal ?? 0) > 0 ? rawTotal! : 150
        let used = max(0, (rawRev ?? 0) + (rawSent ?? 0) + (rawDraft ?? 0))
        return (used, total)
    }

    public static func parseSmsList(data: Data, now: Date = Date()) -> [SmsItem] {
        guard let wire = try? JSONDecoder().decode(SmsListWireResponse.self, from: data),
              let rawMsgs = wire.messages else {
            return []
        }
        var items: [SmsItem] = []
        var seenIds = Set<String>()

        for m in rawMsgs {
            // Skip incomplete concatenated SMS fragments
            if m.received_all_concat_sms?.trimmed == "0" {
                continue
            }
            let id = m.id?.trimmed ?? ""
            guard !id.isEmpty, !seenIds.contains(id) else { continue }

            let tag: SmsTag
            if let tagInt = m.tag?.intValue {
                // Filter out router Web UI drafts (`tag == 4`) so they aren't confused with incoming/sent SMS
                if tagInt == SmsTag.draft.rawValue {
                    continue
                }
                tag = SmsTag(rawValue: tagInt) ?? .unknown
            } else {
                tag = .unknown
            }
            seenIds.insert(id)

            let b64 = m.content?.stringValue ?? ""
            let body = decodeSmsContent(b64)
            let rawDate = m.date?.trimmed ?? ""
            let displayTime = ZteDateFormatter.formatDisplayTime(rawDate, now: now)
            let number = m.number?.trimmed ?? "未知号码"
            let otp = OtpExtractor.extractCode(from: body, tag: tag)

            items.append(SmsItem(
                id: id,
                number: number.isEmpty ? "未知号码" : number,
                body: body,
                displayTime: displayTime,
                rawDate: rawDate,
                tag: tag,
                otpCode: otp
            ))
        }

        // Sort newest ID descending
        items.sort { a, b in
            if let ia = Int(a.id), let ib = Int(b.id), ia != ib {
                return ia > ib
            }
            return a.id > b.id
        }
        return items
    }

    public static func decodeSmsContent(_ rawBase64: String) -> String {
        let cleaned = rawBase64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        if let data = Data(base64Encoded: cleaned, options: [.ignoreUnknownCharacters]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        // Padded base64 fallback
        let rem = cleaned.count % 4
        if rem != 0 {
            let padded = cleaned + String(repeating: "=", count: 4 - rem)
            if let data = Data(base64Encoded: padded, options: [.ignoreUnknownCharacters]),
               let str = String(data: data, encoding: .utf8) {
                return str
            }
        }
        if cleaned.count >= 4 && cleaned.count.isMultiple(of: 4) && cleaned.allSatisfy(\.isHexDigit) {
            var units: [UInt16] = []
            units.reserveCapacity(cleaned.count / 4)
            var idx = cleaned.startIndex
            while idx < cleaned.endIndex {
                let next = cleaned.index(idx, offsetBy: 4)
                guard let unit = UInt16(cleaned[idx..<next], radix: 16) else {
                    return rawBase64
                }
                units.append(unit)
                idx = next
            }
            return String(decoding: units, as: UTF16.self)
        }
        return rawBase64
    }
}
