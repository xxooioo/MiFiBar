import CryptoKit
import Darwin
import Foundation

// MARK: - Validators

public enum DeviceNameValidator {
    public enum ValidationError: LocalizedError, Equatable, Sendable {
        case empty
        case tooLong(max: Int)
        case forbiddenCharacters
        case controlCharacters

        public var errorDescription: String? {
            switch self {
            case .empty:
                return "设备名称不能为空"
            case .tooLong(let max):
                return "设备名称不能超过 \(max) 个字符"
            case .forbiddenCharacters:
                return "设备名称不能包含 + ; \" \\ 字符"
            case .controlCharacters:
                return "设备名称不能包含控制字符或换行"
            }
        }
    }

    private static let forbiddenSet: Set<Character> = ["+", ";", "\"", "\\"]

    /// Matches native F50 Pro `station_info.html` (`maxlength="32"`) + `device_name_check` (`/[\+;"\\]/`, trimmed).
    public static func validate(_ raw: String) -> Result<String, Error> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(ValidationError.empty)
        }
        guard trimmed.count <= 32 else {
            return .failure(ValidationError.tooLong(max: 32))
        }
        for scalar in trimmed.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F || scalar.properties.generalCategory == .control {
                return .failure(ValidationError.controlCharacters)
            }
        }
        for ch in trimmed {
            if forbiddenSet.contains(ch) {
                return .failure(ValidationError.forbiddenCharacters)
            }
        }
        return .success(trimmed)
    }

    /// Sanitizes an existing hostname before inserting into `;`-delimited `BlackNameList`.
    public static func sanitizeForBlacklist(_ raw: String) -> String {
        let cleanedScalars = raw.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && scalar.properties.generalCategory != .control
        }
        let cleaned = String(String.UnicodeScalarView(cleanedScalars))
            .replacingOccurrences(of: ";", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            return "Unknown"
        }
        return String(cleaned.prefix(32))
    }
}

public enum GatewayIPValidator {
    /// Strict 4 dotted-decimal octets, no leading zeros (prevents octal ambiguity), no port/scheme, RFC1918 only.
    public static func isValidRFC1918(_ raw: String) -> Bool {
        guard !raw.isEmpty else { return false }
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }

        var octets: [UInt8] = []
        octets.reserveCapacity(4)

        for part in parts {
            guard (1...3).contains(part.count) else { return false }
            guard part.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return false }
            if part.count > 1 && part.first == "0" {
                return false
            }
            guard let val = UInt16(part), val <= 255 else { return false }
            octets.append(UInt8(val))
        }

        var addr = in_addr()
        guard raw.withCString({ inet_pton(AF_INET, $0, &addr) }) == 1 else {
            return false
        }

        let o0 = octets[0]
        let o1 = octets[1]
        if o0 == 10 {
            return true
        }
        if o0 == 172 && (16...31).contains(o1) {
            return true
        }
        if o0 == 192 && o1 == 168 {
            return true
        }
        return false
    }
}

public enum SmsComposerHelper {
    public static let singlePartLimit = 70
    public static let concatPartSize = 67
    public static let maxParts = 5
    public static let maxCodeUnits = 335 // 5 * 67

    public static func counterInfo(for text: String) -> SmsCounterInfo {
        let units = text.utf16.count
        if units <= singlePartLimit {
            return SmsCounterInfo(
                codeUnits: units,
                currentCap: singlePartLimit,
                parts: 1,
                maxParts: maxParts,
                isOverLimit: false
            )
        }
        let parts = (units + concatPartSize - 1) / concatPartSize
        let over = units > maxCodeUnits
        let cap = over ? maxCodeUnits : parts * concatPartSize
        return SmsCounterInfo(
            codeUnits: units,
            currentCap: cap,
            parts: parts,
            maxParts: maxParts,
            isOverLimit: over
        )
    }

    public static func isValidRecipient(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...20).contains(trimmed.count) else { return false }
        let allowed = CharacterSet(charactersIn: "+*#0123456789")
        let hasDigit = trimmed.unicodeScalars.contains { ("0"..."9").contains(String($0)) }
        return hasDigit && trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Encodes SMS body directly from Swift `String.utf16` code units into 4-digit uppercase hex (fixes ZTE's 5-hex surrogate bug).
    public static func encodeUnicodeHex(_ text: String) -> String {
        var out = String()
        out.reserveCapacity(text.utf16.count * 4)
        for unit in text.utf16 {
            out += String(format: "%04X", unit)
        }
        return out
    }
}

// MARK: - OTP Extractor

public enum OtpExtractor {
    private static let keywordPattern = "(?:验证码|校验码|动态码|动态密码|确认码|安全码|取件码|提货码|激活码|登录码|随机码|verification\\s*code|security\\s*code|auth(?:entication)?\\s*code|passcode|\\botp\\b)"
    private static let keywordRegex = try! NSRegularExpression(pattern: keywordPattern, options: [.caseInsensitive])
    private static let gCodeRegex = try! NSRegularExpression(pattern: "\\bG-(\\d{6})\\b", options: [.caseInsensitive])
    private static let digitRegex = try! NSRegularExpression(pattern: "(?<![0-9A-Za-z])(\\d{4,8})(?![0-9A-Za-z])", options: [])

    private static let excludedHotlines: Set<String> = [
        "10000", "10001", "10010", "10086", "10099", "12306", "12345",
        "95588", "95533", "95599", "95566", "95555", "95559", "95568", "95577", "95508"
    ]
    private static let trailingUnitRegex = try! NSRegularExpression(
        pattern: "^\\s*(?:年|月|日|号|时|分|秒|分钟|小时|天|元|块|角|GB|MB|KB|TB|M|G|%|折)",
        options: [.caseInsensitive]
    )
    private static let leadingNoiseRegex = try! NSRegularExpression(
        pattern: "(?:尾号|末四位|后四位|卡号|订单|单号|编号|客服|致电|拨打|热线|电话|¥|￥|\\$)\\s*[:：为是]?\\s*$",
        options: [.caseInsensitive]
    )

    public static func extractCode(from body: String, tag: SmsTag) -> String? {
        guard tag == .read || tag == .unread else { return nil }
        let nsBody = body as NSString
        let fullRange = NSRange(location: 0, length: nsBody.length)

        // Check Google-style G-123456
        if let gMatch = gCodeRegex.firstMatch(in: body, options: [], range: fullRange),
           gMatch.numberOfRanges > 1 {
            return nsBody.substring(with: gMatch.range(at: 1))
        }

        let kwMatches = keywordRegex.matches(in: body, options: [], range: fullRange)
        guard !kwMatches.isEmpty else { return nil }

        let digitMatches = digitRegex.matches(in: body, options: [], range: fullRange)
        guard !digitMatches.isEmpty else { return nil }

        struct Candidate {
            let code: String
            let distance: Int
            let preferredLenScore: Int
        }

        var candidates: [Candidate] = []
        for dm in digitMatches {
            let r = dm.range(at: 1)
            let token = nsBody.substring(with: r)
            if excludedHotlines.contains(token) { continue }
            if token.count == 4, let yr = Int(token), (2020...2035).contains(yr) {
                // Reject standalone current-era year tokens unless right next to keyword with no date suffix
                let afterLoc = r.location + r.length
                let afterLen = min(6, nsBody.length - afterLoc)
                if afterLen > 0 {
                    let afterStr = nsBody.substring(with: NSRange(location: afterLoc, length: afterLen))
                    if afterStr.hasPrefix("-") || afterStr.hasPrefix("/") || afterStr.hasPrefix(".") {
                        continue
                    }
                }
            }

            // Check trailing units (date/currency/traffic)
            let afterLoc = r.location + r.length
            let afterLen = min(8, nsBody.length - afterLoc)
            if afterLen > 0 {
                let afterSlice = nsBody.substring(with: NSRange(location: afterLoc, length: afterLen))
                let sliceRange = NSRange(location: 0, length: (afterSlice as NSString).length)
                if trailingUnitRegex.firstMatch(in: afterSlice, options: [], range: sliceRange) != nil {
                    continue
                }
            }

            // Check leading noise (tail digits / hotline / currency)
            let beforeStart = max(0, r.location - 10)
            let beforeLen = r.location - beforeStart
            if beforeLen > 0 {
                let beforeSlice = nsBody.substring(with: NSRange(location: beforeStart, length: beforeLen))
                let sliceRange = NSRange(location: 0, length: (beforeSlice as NSString).length)
                if leadingNoiseRegex.firstMatch(in: beforeSlice, options: [], range: sliceRange) != nil {
                    continue
                }
            }

            let minDist = kwMatches.map { km -> Int in
                let kr = km.range
                if r.location >= kr.location + kr.length {
                    return r.location - (kr.location + kr.length)
                } else if kr.location >= r.location + r.length {
                    return kr.location - (r.location + r.length)
                }
                return 0
            }.min() ?? Int.max

            let lenScore = token.count == 6 ? 0 : (token.count == 4 ? 1 : 2)
            candidates.append(Candidate(code: token, distance: minDist, preferredLenScore: lenScore))
        }

        candidates.sort { a, b in
            if a.distance != b.distance { return a.distance < b.distance }
            return a.preferredLenScore < b.preferredLenScore
        }
        return candidates.first?.code
    }
}

// MARK: - ZTE Crypto & Date Helpers

public enum ZteCrypto {
    public static func sha256UpperHex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02X", $0) }.joined()
    }

    public static func loginPasswordDigest(password: String, ld: String) -> String {
        let inner = sha256UpperHex(password)
        return sha256UpperHex(inner + ld)
    }

    public static func writeADSignature(waInnerVersion: String, crVersion: String, rd: String) -> String {
        let inner = sha256UpperHex(waInnerVersion + crVersion)
        return sha256UpperHex(inner + rd)
    }

    public static func shortCardHash(_ iccid: String) -> String {
        let full = SHA256.hash(data: Data(iccid.utf8)).map { String(format: "%02x", $0) }.joined()
        return String(full.prefix(16))
    }
}

public enum ZteDateFormatter {
    /// Parses `"26,11,27,23,15,57,+0800"` or `"26;11;27;23;15;57;+8"` into `Date`.
    public static func parseSmsDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let sep: Character = trimmed.contains(";") ? ";" : ","
        let parts = trimmed.split(separator: sep, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 6 else { return nil }

        guard var year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              let hour = Int(parts[3]),
              let minute = Int(parts[4]),
              let second = Int(parts[5]) else {
            return nil
        }
        if year < 100 {
            year += 2000
        }

        var tzSeconds = TimeZone.current.secondsFromGMT()
        if parts.count >= 7 {
            let tzRaw = parts[6].trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = parseTimezoneOffsetSeconds(tzRaw) {
                tzSeconds = parsed
            }
        }

        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: tzSeconds)
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return comps.date
    }

    private static func parseTimezoneOffsetSeconds(_ raw: String) -> Int? {
        guard !raw.isEmpty else { return nil }
        var sign = 1
        var digits = raw
        if digits.hasPrefix("+") {
            digits.removeFirst()
        } else if digits.hasPrefix("-") {
            sign = -1
            digits.removeFirst()
        }
        guard !digits.isEmpty else { return nil }
        if digits.count >= 3, let val = Int(digits) {
            let hh = val / 100
            let mm = val % 100
            if hh <= 14 && mm < 60 {
                return sign * (hh * 3600 + mm * 60)
            }
        }
        if let hours = Int(digits), abs(hours) <= 14 {
            return sign * hours * 3600
        }
        return nil
    }

    public static func formatDisplayTime(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date = parseSmsDate(raw) else {
            return raw
        }
        let hmFormatter = DateFormatter()
        hmFormatter.locale = Locale(identifier: "en_US_POSIX")
        hmFormatter.timeZone = calendar.timeZone
        hmFormatter.dateFormat = "HH:mm"
        let hm = hmFormatter.string(from: date)

        if calendar.isDate(date, inSameDayAs: now) {
            return hm
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(hm)"
        }
        let yearNow = calendar.component(.year, from: now)
        let yearDate = calendar.component(.year, from: date)
        let mdFormatter = DateFormatter()
        mdFormatter.locale = Locale(identifier: "en_US_POSIX")
        mdFormatter.timeZone = calendar.timeZone
        mdFormatter.dateFormat = (yearDate == yearNow) ? "MM/dd HH:mm" : "yy/MM/dd HH:mm"
        return mdFormatter.string(from: date)
    }

    /// Formats current local time as `"YY;MM;DD;HH;mm;ss;+8"` matching ZTE `getCurrentTimeString()`.
    public static func makeSendSmsTimeString(date: Date = Date(), timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let yy = (c.year ?? 2026) % 100
        let mm = c.month ?? 1
        let dd = c.day ?? 1
        let hh = c.hour ?? 0
        let mi = c.minute ?? 0
        let ss = c.second ?? 0
        let offsetHours = timeZone.secondsFromGMT(for: date) / 3600
        let tzPart = offsetHours >= 0 ? "+\(offsetHours)" : "\(offsetHours)"
        return String(format: "%02d;%02d;%02d;%02d;%02d;%02d;%@", yy, mm, dd, hh, mi, ss, tzPart)
    }
}
