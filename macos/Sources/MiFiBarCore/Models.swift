import Foundation

// MARK: - Appearance & Accent

public enum AppAppearance: String, CaseIterable, Codable, Sendable {
    case system
    case light
    case dark

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

public enum PresetAccent: String, CaseIterable, Codable, Sendable {
    case indigo
    case blue
    case teal
    case green
    case orange
    case pink
    case slate

    public var title: String {
        switch self {
        case .indigo: return "靛蓝紫"
        case .blue: return "科技蓝"
        case .teal: return "青绿"
        case .green: return "翡翠绿"
        case .orange: return "暖橙"
        case .pink: return "玫红"
        case .slate: return "石墨灰"
        }
    }

    public var lightHex: String {
        switch self {
        case .indigo: return "#4F46E5"
        case .blue: return "#2563EB"
        case .teal: return "#0D9488"
        case .green: return "#16A34A"
        case .orange: return "#EA580C"
        case .pink: return "#DB2777"
        case .slate: return "#4B5563"
        }
    }

    public var darkHex: String {
        switch self {
        case .indigo: return "#6366F1"
        case .blue: return "#3B82F6"
        case .teal: return "#14B8A6"
        case .green: return "#22C55E"
        case .orange: return "#F97316"
        case .pink: return "#EC4899"
        case .slate: return "#9CA3AF"
        }
    }
}

public enum MainTab: String, CaseIterable, Sendable {
    case overview
    case devices
    case sms
    case sim

    public var title: String {
        switch self {
        case .overview: return "概览"
        case .devices: return "设备"
        case .sms: return "短信"
        case .sim: return "切卡"
        }
    }
}

// MARK: - Domain Enums & Structs

public enum SignalGrade: String, Codable, Equatable, Sendable {
    case excellent = "优秀"
    case good = "良好"
    case fair = "一般"
    case poor = "较差"
}

public enum ThermalLevel: String, Codable, Equatable, Sendable {
    case normal
    case warm
    case hot
    case unknown
}

public enum SimCardOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case sim1 = "11"
    case sim2 = "12"
    case esimCM = "0"
    case esimCT = "1"
    case esimCU = "2"

    /// Default 4-slot layout before the first live capability sync from an F50 Pro unit.
    public static let defaultSupportedCards: [SimCardOption] = [.sim1, .sim2, .esimCT, .esimCU]

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .sim1: return "实体 SIM1"
        case .sim2: return "实体 SIM2"
        case .esimCM: return "移动 eSIM"
        case .esimCT: return "电信 eSIM"
        case .esimCU: return "联通 eSIM"
        }
    }

    public var fullTitle: String {
        switch self {
        case .sim1: return "实体 SIM1"
        case .sim2: return "实体 SIM2"
        case .esimCM: return "内置移动 eSIM"
        case .esimCT: return "内置电信 eSIM"
        case .esimCU: return "内置联通 eSIM"
        }
    }

    public var isBuiltInESIM: Bool {
        switch self {
        case .sim1, .sim2: return false
        case .esimCM, .esimCT, .esimCU: return true
        }
    }
}

public struct OverviewSnapshot: Codable, Equatable, Sendable {
    public var deviceTitle: String
    public var networkBadge: String
    public var primaryBand: String?
    public var isConnected: Bool
    public var pppStatusText: String
    public var carrierName: String
    public var activeSim: SimCardOption?
    public var signalBars4: Int
    public var downloadMbps: Double?
    public var uploadMbps: Double?
    public var qciSummary: String
    public var cpuTempC: Int?
    public var thermalLevel: ThermalLevel
    public var bandSummary: String
    public var qciLabel: String?
    public var compactModulationText: String?
    public var rsrp: Double?
    public var rsrpGrade: SignalGrade?
    public var sinr: Double?
    public var sinrGrade: SignalGrade?
    public var rsrq: Double?
    public var rsrqGrade: SignalGrade?
    public var modulationSummary: String
    public var pciText: String
    public var deviceRawUsedBytes: UInt64
    public var hasValidDeviceRawBytes: Bool?
    public var unreadSmsCount: Int
    public var firmwareVersion: String
    public var crVersion: String
    public var hardwareVersion: String
    public var modelName: String
    public var isDualSimSmartSwitchOn: Bool
    public var supportedCards: [SimCardOption]

    public var topPillText: String {
        guard networkBadge != "无服务",
              let band = primaryBand?.trimmingCharacters(in: .whitespacesAndNewlines),
              !band.isEmpty else {
            return networkBadge
        }
        return "\(networkBadge) · \(band)"
    }

    public init(
        deviceTitle: String = "MiFiBar",
        networkBadge: String = "无服务",
        primaryBand: String? = nil,
        isConnected: Bool = false,
        pppStatusText: String = "未连接",
        carrierName: String = "未知运营商",
        activeSim: SimCardOption? = nil,
        signalBars4: Int = 0,
        downloadMbps: Double? = nil,
        uploadMbps: Double? = nil,
        qciSummary: String = "—",
        cpuTempC: Int? = nil,
        thermalLevel: ThermalLevel = .unknown,
        bandSummary: String = "—",
        qciLabel: String? = nil,
        compactModulationText: String? = nil,
        rsrp: Double? = nil,
        rsrpGrade: SignalGrade? = nil,
        sinr: Double? = nil,
        sinrGrade: SignalGrade? = nil,
        rsrq: Double? = nil,
        rsrqGrade: SignalGrade? = nil,
        modulationSummary: String = "调制 —",
        pciText: String = "PCI —",
        deviceRawUsedBytes: UInt64 = 0,
        hasValidDeviceRawBytes: Bool? = nil,
        unreadSmsCount: Int = 0,
        firmwareVersion: String = "",
        crVersion: String = "",
        hardwareVersion: String = "",
        modelName: String = "",
        isDualSimSmartSwitchOn: Bool = false,
        supportedCards: [SimCardOption] = SimCardOption.defaultSupportedCards
    ) {
        self.deviceTitle = deviceTitle
        self.networkBadge = networkBadge
        self.primaryBand = primaryBand
        self.isConnected = isConnected
        self.pppStatusText = pppStatusText
        self.carrierName = carrierName
        self.activeSim = activeSim
        self.signalBars4 = signalBars4
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.qciSummary = qciSummary
        self.cpuTempC = cpuTempC
        self.thermalLevel = thermalLevel
        self.bandSummary = bandSummary
        self.qciLabel = qciLabel
        self.compactModulationText = compactModulationText
        self.rsrp = rsrp
        self.rsrpGrade = rsrpGrade
        self.sinr = sinr
        self.sinrGrade = sinrGrade
        self.rsrq = rsrq
        self.rsrqGrade = rsrqGrade
        self.modulationSummary = modulationSummary
        self.pciText = pciText
        self.deviceRawUsedBytes = deviceRawUsedBytes
        self.hasValidDeviceRawBytes = hasValidDeviceRawBytes
        self.unreadSmsCount = unreadSmsCount
        self.firmwareVersion = firmwareVersion
        self.crVersion = crVersion
        self.hardwareVersion = hardwareVersion
        self.modelName = modelName
        self.isDualSimSmartSwitchOn = isDualSimSmartSwitchOn
        self.supportedCards = supportedCards
    }
}

public struct ConnectedDevice: Identifiable, Equatable, Sendable {
    public var id: String
    public var displayMac: String
    public var wireMac: String
    public var name: String
    public var ip: String
    public var isSelf: Bool

    public init(
        id: String,
        displayMac: String,
        wireMac: String,
        name: String,
        ip: String,
        isSelf: Bool
    ) {
        self.id = id
        self.displayMac = displayMac
        self.wireMac = wireMac
        self.name = name
        self.ip = ip
        self.isSelf = isSelf
    }
}

public struct BlockedDevice: Identifiable, Equatable, Sendable {
    public var id: String
    public var displayMac: String
    public var wireMac: String
    public var name: String

    public init(id: String, displayMac: String, wireMac: String, name: String) {
        self.id = id
        self.displayMac = displayMac
        self.wireMac = wireMac
        self.name = name
    }
}

public enum SmsTag: Int, Codable, Equatable, Sendable {
    case unknown = -1
    case read = 0
    case unread = 1
    case sent = 2
    case failed = 3
    case draft = 4

    /// Strictly limits bulk cleanup (`清空已读` / `删最早 20 条`) to explicitly recognized non-unread states.
    public var isBatchDeletable: Bool {
        self == .read || self == .sent || self == .failed
    }
}

public struct SmsItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var number: String
    public var body: String
    public var displayTime: String
    public var rawDate: String
    public var tag: SmsTag
    public var otpCode: String?

    public init(
        id: String,
        number: String,
        body: String,
        displayTime: String,
        rawDate: String,
        tag: SmsTag,
        otpCode: String?
    ) {
        self.id = id
        self.number = number
        self.body = body
        self.displayTime = displayTime
        self.rawDate = rawDate
        self.tag = tag
        self.otpCode = otpCode
    }
}

public struct SimTrafficSummary: Equatable, Sendable {
    public var cardLabel: String
    public var usedBytes: UInt64
    public var dailyUsedBytes: UInt64
    public var deviceCounterBytes: UInt64
    public var quotaGB: Double
    public var resetDay: Int
    public var usedGB: Double
    public var dailyUsedGB: Double
    public var deviceCounterGB: Double
    public var remainingGB: Double
    public var progressFraction: Double
    public var isOverQuota: Bool

    public static let bytesPerGiB: Double = 1_073_741_824.0 // 1024^3 bytes

    /// Returns `"本月已用"` when billing cycle aligns with the 1st of the month (`resetDay == 1`),
    /// or `"本账期已用"` for custom billing cycles (`resetDay` `2...28`).
    public var cycleUsedLabel: String {
        resetDay == 1 ? "本月已用" : "本账期已用"
    }

    public init(
        cardLabel: String,
        usedBytes: UInt64,
        dailyUsedBytes: UInt64 = 0,
        deviceCounterBytes: UInt64,
        quotaGB: Double,
        resetDay: Int
    ) {
        self.cardLabel = cardLabel
        self.usedBytes = usedBytes
        self.dailyUsedBytes = dailyUsedBytes
        self.deviceCounterBytes = deviceCounterBytes
        self.quotaGB = quotaGB.isFinite ? min(1_048_576.0, max(0, quotaGB)) : 0
        self.resetDay = min(28, max(1, resetDay))

        let used = Double(usedBytes) / Self.bytesPerGiB
        let dailyUsed = Double(dailyUsedBytes) / Self.bytesPerGiB
        let devUsed = Double(deviceCounterBytes) / Self.bytesPerGiB
        self.usedGB = used
        self.dailyUsedGB = dailyUsed
        self.deviceCounterGB = devUsed

        if self.quotaGB > 0 {
            self.remainingGB = max(0, self.quotaGB - used)
            self.progressFraction = min(1.0, max(0.0, used / self.quotaGB))
            self.isOverQuota = used > self.quotaGB
        } else {
            self.remainingGB = 0
            self.progressFraction = 0
            self.isOverQuota = false
        }
    }
}

public struct SmsCounterInfo: Equatable, Sendable {
    public var codeUnits: Int
    public var currentCap: Int
    public var parts: Int
    public var maxParts: Int
    public var isOverLimit: Bool

    public init(codeUnits: Int, currentCap: Int, parts: Int, maxParts: Int, isOverLimit: Bool) {
        self.codeUnits = codeUnits
        self.currentCap = currentCap
        self.parts = parts
        self.maxParts = maxParts
        self.isOverLimit = isOverLimit
    }
}

// MARK: - FlexibleScalar & MAC Normalization

public struct FlexibleScalar: Decodable, Equatable, Sendable {
    public let stringValue: String
    public let isNull: Bool

    public init(_ stringValue: String = "", isNull: Bool = false) {
        self.stringValue = stringValue
        self.isNull = isNull
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self.stringValue = ""
            self.isNull = true
        } else if let str = try? container.decode(String.self) {
            self.stringValue = str
            self.isNull = false
        } else if let i64 = try? container.decode(Int64.self) {
            self.stringValue = String(i64)
            self.isNull = false
        } else if let u64 = try? container.decode(UInt64.self) {
            self.stringValue = String(u64)
            self.isNull = false
        } else if let dbl = try? container.decode(Double.self) {
            if let exactI64 = Int64(exactly: dbl) {
                self.stringValue = String(exactI64)
            } else if let exactU64 = UInt64(exactly: dbl) {
                self.stringValue = String(exactU64)
            } else {
                self.stringValue = String(dbl)
            }
            self.isNull = false
        } else if let flag = try? container.decode(Bool.self) {
            self.stringValue = flag ? "1" : "0"
            self.isNull = false
        } else {
            self.stringValue = ""
            self.isNull = true
        }
    }

    public var trimmed: String {
        stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var intValue: Int? {
        Int(trimmed)
    }

    public var uint64Value: UInt64? {
        let t = trimmed
        guard !t.isEmpty else { return nil }
        if let u = UInt64(t) { return u }
        if let d = Double(t), d >= 0, d.isFinite, d < 18_446_744_073_709_551_616.0 {
            return UInt64(d)
        }
        return nil
    }

    public var doubleValue: Double? {
        let t = trimmed
        guard !t.isEmpty else { return nil }
        return Double(t)
    }
}

public enum MacAddressHelper {
    /// Normalizes a colon- or hyphen-separated MAC into zero-padded lowercase ("02:00:5e:10:00:01") and uppercase ("02:00:5E:10:00:01").
    public static func normalize(_ raw: String) -> (wireLower: String, displayUpper: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let sep: Character = trimmed.contains("-") ? "-" : ":"
        let parts = trimmed.split(separator: sep, omittingEmptySubsequences: false)
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(6)
        for part in parts {
            guard (1...2).contains(part.count), let b = UInt8(part, radix: 16) else {
                return nil
            }
            bytes.append(b)
        }
        guard !bytes.allSatisfy({ $0 == 0 }) else { return nil }
        let lower = bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
        let upper = bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
        return (lower, upper)
    }
}
