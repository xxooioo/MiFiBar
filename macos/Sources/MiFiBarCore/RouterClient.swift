import Foundation

// MARK: - HTTP Transport Protocol & Ephemeral No-Redirect Session

public protocol RouterHTTPTransport: Sendable {
    func send(_ request: URLRequest, isWrite: Bool) async throws -> (Data, HTTPURLResponse)
    func resetCookies()
}

private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Strictly block HTTP 30x redirects (captive portal / spoofed gateway defense)
        completionHandler(nil)
    }
}

public final class EphemeralRouterHTTPTransport: RouterHTTPTransport, @unchecked Sendable {
    private let cookieStorage: HTTPCookieStorage
    private let delegate = NoRedirectSessionDelegate()
    private let readSession: URLSession
    private let writeSession: URLSession

    public init() {
        let baseEphemeral = URLSessionConfiguration.ephemeral
        let sharedCookies = baseEphemeral.httpCookieStorage ?? HTTPCookieStorage()
        self.cookieStorage = sharedCookies

        let readCfg = URLSessionConfiguration.ephemeral
        readCfg.connectionProxyDictionary = [:]
        readCfg.httpShouldSetCookies = true
        readCfg.httpCookieAcceptPolicy = .always
        readCfg.httpCookieStorage = sharedCookies
        readCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        readCfg.urlCache = nil
        readCfg.timeoutIntervalForRequest = 4.0
        readCfg.timeoutIntervalForResource = 6.0

        let writeCfg = URLSessionConfiguration.ephemeral
        writeCfg.connectionProxyDictionary = [:]
        writeCfg.httpShouldSetCookies = true
        writeCfg.httpCookieAcceptPolicy = .always
        writeCfg.httpCookieStorage = sharedCookies
        writeCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        writeCfg.urlCache = nil
        writeCfg.timeoutIntervalForRequest = 15.0
        writeCfg.timeoutIntervalForResource = 25.0

        self.readSession = URLSession(configuration: readCfg, delegate: delegate, delegateQueue: nil)
        self.writeSession = URLSession(configuration: writeCfg, delegate: delegate, delegateQueue: nil)
    }

    public func send(_ request: URLRequest, isWrite: Bool) async throws -> (Data, HTTPURLResponse) {
        let session = isWrite ? writeSession : readSession
        let (data, resp) = try await session.data(for: request)
        guard let http = resp as? HTTPURLResponse else {
            throw RouterClientError.networkFailure("无效的 HTTP 响应")
        }
        if (300..<400).contains(http.statusCode) {
            throw RouterClientError.redirectBlocked
        }
        guard (200..<300).contains(http.statusCode) else {
            throw RouterClientError.httpStatus(http.statusCode)
        }
        return (data, http)
    }

    public func resetCookies() {
        if let cookies = cookieStorage.cookies {
            for cookie in cookies {
                cookieStorage.deleteCookie(cookie)
            }
        }
    }
}

// MARK: - Router Errors

public enum RouterClientError: LocalizedError, Equatable, Sendable {
    case invalidGatewayIP
    case redirectBlocked
    case httpStatus(Int)
    case networkFailure(String)
    case notF50Pro(found: String)
    case missingPassword
    case badPassword(remainingAttempts: Int?)
    case badPasswordRepeated
    case lockedOut(seconds: Int)
    case duplicateUser
    case lcdBusy
    case loginFailed
    case missingNonce
    case whitelistModeActive
    case blacklistFull
    case selfBlockForbidden
    case esimSmsDisabled
    case smsCapacityFull
    case invalidRecipient
    case smsBodyInvalid(String)
    case simSlotEmpty
    case simPinRequired
    case writeRejected(String)
    case operationTimedOut

    public var errorDescription: String? {
        switch self {
        case .invalidGatewayIP:
            return "网关地址必须是合法的局域网私有 IPv4 地址"
        case .redirectBlocked:
            return "检测到异常 HTTP 重定向，已安全拦截"
        case .httpStatus(let code):
            return "网关返回 HTTP \(code)"
        case .networkFailure(let msg):
            return msg
        case .notF50Pro(let found):
            return found.isEmpty ? "未能识别到 F50 Pro (MU3356)" : "目标设备型号不匹配 (\(found))"
        case .missingPassword:
            return "请先在设置页填写后台管理密码"
        case .badPassword(let rem):
            if let rem {
                return "后台管理密码错误（剩余 \(rem) 次尝试机会）"
            }
            return "后台管理密码错误，请核对后重试"
        case .badPasswordRepeated:
            return "该密码刚才验证未通过，请修改后再试（已自动拦截以防锁定后台）"
        case .lockedOut(let sec):
            return "后台登录已进入保护冷却（约 \(max(1, sec)) 秒后再试）"
        case .duplicateUser:
            return "网页后台正在登录占用中，请先退出网页后台或稍后再试"
        case .lcdBusy:
            return "设备忙，请稍后再试"
        case .loginFailed:
            return "后台登录失败，请稍后重试"
        case .missingNonce:
            return "未能获取安全签名参数"
        case .whitelistModeActive:
            return "路由器当前处于白名单模式，已拦截修改以防误断网"
        case .blacklistFull:
            return "黑名单已达 32 台设备上限"
        case .selfBlockForbidden:
            return "禁止拉黑当前本机，防止断开管理连接"
        case .esimSmsDisabled:
            return "当前内置 eSIM 为纯流量通道，不支持发送短信"
        case .smsCapacityFull:
            return "设备短信存储已满，请先清理旧短信"
        case .invalidRecipient:
            return "请输入合法的收件人号码"
        case .smsBodyInvalid(let msg):
            return msg
        case .simSlotEmpty:
            return "目标卡槽未检测到 SIM 卡，可点选其他卡切回"
        case .simPinRequired:
            return "目标 SIM 卡需解锁 PIN/PUK，请在网页后台处理或切回原卡"
        case .writeRejected(let msg):
            return msg
        case .operationTimedOut:
            return "等待设备响应超时，请刷新确认状态"
        }
    }
}

// MARK: - RFC 3986 Form Encoding

public enum RFC3986FormEncoder {
    private static let unreserved: CharacterSet = {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._~")
        return cs
    }()

    public static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    public static func encodePairs(_ pairs: [(String, String)]) -> Data {
        let body = pairs
            .map { "\(encode($0.0))=\(encode($0.1))" }
            .joined(separator: "&")
        return Data(body.utf8)
    }
}

// MARK: - Single-Flight Router Client & Write Coordinator
//
// Verified ZTE F50 Pro (`MU3356` / `F50ProV1.0.0B28`) write protocol invariants:
// - Unauthenticated GETs when idle; lazy single-flight `LOGIN` (`result`: "0"/"4" ok, "3" wrong password -> latch digest,
//   "2" web UI occupied, "5" LCD busy) + `RD -> AD -> POST` (`AD = SHA256_UPPER(SHA256_UPPER(wa_inner_version + cr_version) + RD)`).
// - Never auto-retry non-idempotent POSTs; send lowercase MACs on wire; block `AclMode == "1"` whitelist; keep `AclMode = "2"`
//   with `""` when removing the last blocked device so `hostapd` does not reload and drop Wi-Fi.
// - SMS writes: `SET_MSG_READ` / `DELETE_SMS` require trailing `;` on `msg_id`; `SEND_SMS` uses UTF-16 4-digit uppercase hex
//   (`encode_type=UNICODE`, `ID=-1`, `sim_slot`, `;`-delimited `YY;MM;DD;HH;mm;ss;+8`) + `sms_cmd_status_info` polling (`4` send / `6` delete).

public actor RouterClient {
    private let transport: RouterHTTPTransport
    private let credentials: CredentialStoring
    private var rejectedPasswordDigestByIP: [String: String] = [:]
    private let pollSleepNs: UInt64

    public init(
        transport: RouterHTTPTransport = EphemeralRouterHTTPTransport(),
        credentials: CredentialStoring = ClassicKeychainStore(),
        pollSleepNs: UInt64 = 1_000_000_000
    ) {
        self.transport = transport
        self.credentials = credentials
        self.pollSleepNs = pollSleepNs
    }

    public func clearRejectedLatch(for ip: String) {
        rejectedPasswordDigestByIP.removeValue(forKey: ip)
    }

    public func resetSession() {
        transport.resetCookies()
    }

    // MARK: - URL Construction

    private func makeGetRequest(ip: String, query: String) throws -> URLRequest {
        guard GatewayIPValidator.isValidRFC1918(ip) else {
            throw RouterClientError.invalidGatewayIP
        }
        guard let url = URL(string: "http://\(ip)/goform/goform_get_cmd_process?\(query)") else {
            throw RouterClientError.invalidGatewayIP
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("http://\(ip)/index.html", forHTTPHeaderField: "Referer")
        req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        return req
    }

    private func makePostRequest(ip: String, pairs: [(String, String)]) throws -> URLRequest {
        guard GatewayIPValidator.isValidRFC1918(ip) else {
            throw RouterClientError.invalidGatewayIP
        }
        guard let url = URL(string: "http://\(ip)/goform/goform_set_cmd_process") else {
            throw RouterClientError.invalidGatewayIP
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("http://\(ip)/index.html", forHTTPHeaderField: "Referer")
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        req.httpBody = RFC3986FormEncoder.encodePairs(pairs)
        return req
    }

    private func sendGet(ip: String, query: String, isWriteContext: Bool = false) async throws -> Data {
        let req = try makeGetRequest(ip: ip, query: query)
        do {
            let (data, _) = try await transport.send(req, isWrite: isWriteContext)
            return data
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
        } catch let e as RouterClientError {
            throw e
        } catch let urlErr as URLError {
            if urlErr.code == .notConnectedToInternet || urlErr.code == .networkConnectionLost || urlErr.code == .cannotConnectToHost {
                throw RouterClientError.networkFailure("无法连接 \(ip)（请检查网络连接或本地网络权限）")
            }
            throw RouterClientError.networkFailure(urlErr.localizedDescription)
        } catch {
            throw RouterClientError.networkFailure(error.localizedDescription)
        }
    }

    // MARK: - Unauthenticated Read-First Queries (NEVER calls LOGIN!)

    public nonisolated func fetchOverview(ip: String) async throws -> ParsedOverviewResult {
        let query = "isTest=false&cmd=\(TelemetryParser.overviewCmdList)&multi_data=1"
        let data = try await sendGet(ip: ip, query: query)
        do {
            return try TelemetryParser.parseOverview(data: data)
        } catch TelemetryParser.ParseError.modelMismatch(let found) {
            throw RouterClientError.notF50Pro(found: found)
        } catch {
            throw RouterClientError.networkFailure(error.localizedDescription)
        }
    }

    public nonisolated func fetchDevicesAndAcl(
        ip: String,
        rawStations: [RawStationEntry],
        userIpAddr: String,
        localIdentity: LocalNetworkIdentity
    ) async throws -> (online: [ConnectedDevice], blocked: [BlockedDevice], acl: TelemetryParser.AclWireResponse) {
        async let hostData = sendGet(ip: ip, query: "isTest=false&cmd=hostNameList")
        async let aclData = sendGet(ip: ip, query: "isTest=false&cmd=queryDeviceAccessControlList")

        let (hData, aData) = try await (hostData, aclData)
        let hostMap = TelemetryParser.parseHostNameMap(data: hData)
        let acl = (try? JSONDecoder().decode(TelemetryParser.AclWireResponse.self, from: aData)) ?? TelemetryParser.AclWireResponse()
        let blocked = TelemetryParser.parseBlacklistEntries(acl: acl, hostNameOverrides: hostMap)
        let activeBlockedMacs = acl.aclMode == "2" ? Set(blocked.map(\.wireMac)) : Set<String>()
        let online = TelemetryParser.parseConnectedDevices(
            stations: rawStations,
            hostNameOverrides: hostMap,
            userIpAddr: userIpAddr,
            localIPv4s: localIdentity.ipv4Addresses,
            localMacsLower: localIdentity.macAddressesLower
        ).filter { $0.isSelf || !activeBlockedMacs.contains($0.wireMac) }
        return (online, blocked, acl)
    }

    public nonisolated func fetchSmsAndCapacity(ip: String, now: Date = Date()) async throws -> (items: [SmsItem], used: Int, total: Int) {
        let smsQuery = "isTest=false&cmd=sms_data_total&page=0&data_per_page=500&mem_store=1&tags=10&order_by=order%20by%20id%20desc"
        async let listData = sendGet(ip: ip, query: smsQuery)
        async let capData = sendGet(ip: ip, query: "isTest=false&cmd=sms_capacity_info")

        let (lData, cData) = try await (listData, capData)
        let items = TelemetryParser.parseSmsList(data: lData, now: now)
        let cap = TelemetryParser.parseSmsCapacity(data: cData) ?? (used: items.count, total: 150)
        return (items, max(cap.used, items.count), cap.total)
    }

    // MARK: - Single-Flight Pre-Write Auth & AD Signing

    private struct PreAuthCheckResponse: Decodable {
        var model_name: FlexibleScalar?
        var wa_inner_version: FlexibleScalar?
        var cr_version: FlexibleScalar?
        var loginfo: FlexibleScalar?
        var login_lock_time: FlexibleScalar?
        var psw_fail_num_str: FlexibleScalar?
    }

    private struct NonceResponse: Decodable {
        var LD: FlexibleScalar?
        var RD: FlexibleScalar?
        var result: FlexibleScalar?
    }

    /// Verifies `MU3356` BEFORE touching credentials; optionally tests/authenticates when password is provided or write needs auth.
    public func verifyGatewayAndOptionalAuth(ip: String, explicitPassword: String?) async throws -> ParsedOverviewResult {
        let overview = try await fetchOverview(ip: ip)
        if let pwd = explicitPassword, !pwd.isEmpty {
            _ = try await ensureAuthenticated(ip: ip, overridePassword: pwd)
        }
        return overview
    }

    private func ensureAuthenticated(
        ip: String,
        overridePassword: String? = nil
    ) async throws -> (waVersion: String, crVersion: String) {
        let preData = try await sendGet(
            ip: ip,
            query: "isTest=false&cmd=model_name,wa_inner_version,cr_version,loginfo,login_lock_time,psw_fail_num_str&multi_data=1",
            isWriteContext: true
        )
        guard let pre = try? JSONDecoder().decode(PreAuthCheckResponse.self, from: preData) else {
            throw RouterClientError.networkFailure("无法解析鉴权状态")
        }

        let model = pre.model_name?.trimmed ?? ""
        guard model == "MU3356" else {
            throw RouterClientError.notF50Pro(found: model)
        }

        let wa = pre.wa_inner_version?.trimmed ?? ""
        let cr = pre.cr_version?.trimmed ?? ""

        // If already logged in on this session cookie and no explicit password test was requested, reuse session!
        if overridePassword == nil, pre.loginfo?.trimmed.lowercased() == "ok" {
            return (wa, cr)
        }

        guard let password = overridePassword ?? credentials.readPassword(for: ip), !password.isEmpty else {
            throw RouterClientError.missingPassword
        }

        let pwdDigest = ZteCrypto.sha256UpperHex(password)
        if rejectedPasswordDigestByIP[ip] == pwdDigest {
            throw RouterClientError.badPasswordRepeated
        }

        let lockSec = pre.login_lock_time?.intValue ?? 0
        let remAttempts = pre.psw_fail_num_str?.trimmed ?? "5"
        if lockSec > 0 || remAttempts == "0" {
            throw RouterClientError.lockedOut(seconds: max(lockSec, 60))
        }

        let ldData = try await sendGet(ip: ip, query: "isTest=false&cmd=LD", isWriteContext: true)
        guard let ldResp = try? JSONDecoder().decode(NonceResponse.self, from: ldData),
              let ld = ldResp.LD?.trimmed, !ld.isEmpty else {
            throw RouterClientError.missingNonce
        }

        let digest = ZteCrypto.loginPasswordDigest(password: password, ld: ld)
        let loginReq = try makePostRequest(ip: ip, pairs: [
            ("isTest", "false"),
            ("goformId", "LOGIN"),
            ("password", digest)
        ])
        let (loginData, _) = try await transport.send(loginReq, isWrite: true)
        let loginResp = try? JSONDecoder().decode(NonceResponse.self, from: loginData)
        let res = loginResp?.result?.trimmed ?? ""

        switch res {
        case "0", "4":
            rejectedPasswordDigestByIP.removeValue(forKey: ip)
            return (wa, cr)
        case "3":
            rejectedPasswordDigestByIP[ip] = pwdDigest
            if let postFailData = try? await sendGet(
                ip: ip,
                query: "isTest=false&cmd=psw_fail_num_str,login_lock_time&multi_data=1",
                isWriteContext: true
            ),
            let postFail = try? JSONDecoder().decode(PreAuthCheckResponse.self, from: postFailData) {
                let updatedLockSec = postFail.login_lock_time?.intValue ?? 0
                let rem = postFail.psw_fail_num_str?.trimmed ?? ""
                if updatedLockSec > 0 || rem == "0" {
                    throw RouterClientError.lockedOut(seconds: max(updatedLockSec, 60))
                }
                throw RouterClientError.badPassword(remainingAttempts: Int(rem))
            }
            throw RouterClientError.badPassword(remainingAttempts: nil)
        case "2":
            throw RouterClientError.duplicateUser
        case "5":
            throw RouterClientError.lcdBusy
        default:
            throw RouterClientError.loginFailed
        }
    }

    private func executeSignedWrite(
        ip: String,
        pairs: [(String, String)],
        tolerateDisconnectReset: Bool = false
    ) async throws {
        let (wa, cr) = try await ensureAuthenticated(ip: ip)
        guard !wa.isEmpty else {
            throw RouterClientError.missingNonce
        }
        let rdData = try await sendGet(ip: ip, query: "isTest=false&cmd=RD", isWriteContext: true)
        guard let rdResp = try? JSONDecoder().decode(NonceResponse.self, from: rdData),
              let rd = rdResp.RD?.trimmed, !rd.isEmpty else {
            throw RouterClientError.missingNonce
        }

        let ad = ZteCrypto.writeADSignature(waInnerVersion: wa, crVersion: cr, rd: rd)
        var signedPairs = pairs
        signedPairs.append(("AD", ad))

        let postReq = try makePostRequest(ip: ip, pairs: signedPairs)
        do {
            // Never auto-retry non-idempotent POSTs
            let (respData, _) = try await transport.send(postReq, isWrite: true)
            let parsed = try? JSONDecoder().decode(NonceResponse.self, from: respData)
            let result = parsed?.result?.trimmed.lowercased() ?? ""
            if result != "success" && result != "0" && result != "true" {
                throw RouterClientError.writeRejected("设备拒绝了该操作 (\(result.isEmpty ? "unknown" : result))")
            }
        } catch let urlErr as URLError where tolerateDisconnectReset && (urlErr.code == .networkConnectionLost || urlErr.code == .timedOut) {
            // First-time `AclMode: "0" -> "2"` reloads hostapd and briefly resets the Wi-Fi TCP socket
            return
        }
    }

    // MARK: - Write Operations

    public func renameDevice(ip: String, wireMac: String, newName: String) async throws {
        let validatedName: String
        switch DeviceNameValidator.validate(newName) {
        case .success(let v): validatedName = v
        case .failure(let err): throw RouterClientError.writeRejected(err.localizedDescription)
        }
        guard let norm = MacAddressHelper.normalize(wireMac) else {
            throw RouterClientError.writeRejected("无效的设备 MAC 地址")
        }
        try await executeSignedWrite(ip: ip, pairs: [
            ("isTest", "false"),
            ("goformId", "EDIT_HOSTNAME"),
            ("mac", norm.wireLower),
            ("hostname", validatedName)
        ])
    }

    public func blockDevice(
        ip: String,
        device: ConnectedDevice,
        userIpAddr: String,
        localIdentity: LocalNetworkIdentity
    ) async throws {
        guard let norm = MacAddressHelper.normalize(device.wireMac) else {
            throw RouterClientError.writeRejected("无效的设备 MAC 地址")
        }
        // Defense-in-depth self-lockout check inside core service
        if device.isSelf
            || localIdentity.macAddressesLower.contains(norm.wireLower)
            || (!device.ip.isEmpty && localIdentity.ipv4Addresses.contains(device.ip))
            || (!userIpAddr.isEmpty && device.ip == userIpAddr) {
            throw RouterClientError.selfBlockForbidden
        }

        // Pre-fetch fresh ACL right before write inside serial actor; abort if response omitted fields or mode is unrecognized
        let aclData = try await sendGet(ip: ip, query: "isTest=false&cmd=queryDeviceAccessControlList", isWriteContext: true)
        guard let acl = try? JSONDecoder().decode(TelemetryParser.AclWireResponse.self, from: aclData),
              acl.hasCompleteFields,
              ["0", "1", "2"].contains(acl.aclMode) else {
            throw RouterClientError.networkFailure("无法读取完整的访问控制列表，已中止修改")
        }
        if acl.aclMode == "1" {
            throw RouterClientError.whitelistModeActive
        }

        var pairs = parsePairedAcl(macList: acl.blackMacList, nameList: acl.blackNameList)
        let safeName = DeviceNameValidator.sanitizeForBlacklist(device.name)

        if let existingIdx = pairs.firstIndex(where: { $0.mac.lowercased() == norm.wireLower }) {
            pairs[existingIdx] = (norm.wireLower, safeName)
        } else {
            if pairs.count >= 32 {
                throw RouterClientError.blacklistFull
            }
            pairs.append((norm.wireLower, safeName))
        }

        let newMacStr = pairs.isEmpty ? "" : pairs.map { $0.mac.lowercased() }.joined(separator: ";") + ";"
        let newNameStr = pairs.isEmpty ? "" : pairs.map { $0.name }.joined(separator: ";") + ";"
        let switchingFromOff = (acl.aclMode == "0")

        try await executeSignedWrite(
            ip: ip,
            pairs: [
                ("isTest", "false"),
                ("goformId", "setDeviceAccessControlList"),
                ("AclMode", "2"),
                ("WhiteMacList", acl.whiteMacList),
                ("WhiteNameList", acl.whiteNameList),
                ("BlackMacList", newMacStr),
                ("BlackNameList", newNameStr)
            ],
            tolerateDisconnectReset: switchingFromOff
        )
    }

    public func unblockDevice(ip: String, wireMac: String) async throws {
        guard let norm = MacAddressHelper.normalize(wireMac) else {
            throw RouterClientError.writeRejected("无效的设备 MAC 地址")
        }
        let aclData = try await sendGet(ip: ip, query: "isTest=false&cmd=queryDeviceAccessControlList", isWriteContext: true)
        guard let acl = try? JSONDecoder().decode(TelemetryParser.AclWireResponse.self, from: aclData),
              acl.hasCompleteFields,
              ["0", "1", "2"].contains(acl.aclMode) else {
            throw RouterClientError.networkFailure("无法读取完整的访问控制列表，已中止修改")
        }
        if acl.aclMode == "1" {
            throw RouterClientError.whitelistModeActive
        }

        var pairs = parsePairedAcl(macList: acl.blackMacList, nameList: acl.blackNameList)
        pairs.removeAll { $0.mac.lowercased() == norm.wireLower }

        // CRITICAL: Keep `AclMode = "2"` even when emptying the last blocked device so hostapd never reloads!
        let newMacStr = pairs.isEmpty ? "" : pairs.map { $0.mac.lowercased() }.joined(separator: ";") + ";"
        let newNameStr = pairs.isEmpty ? "" : pairs.map { $0.name }.joined(separator: ";") + ";"

        try await executeSignedWrite(ip: ip, pairs: [
            ("isTest", "false"),
            ("goformId", "setDeviceAccessControlList"),
            ("AclMode", "2"),
            ("WhiteMacList", acl.whiteMacList),
            ("WhiteNameList", acl.whiteNameList),
            ("BlackMacList", newMacStr),
            ("BlackNameList", newNameStr)
        ])
    }

    private func parsePairedAcl(macList: String, nameList: String) -> [(mac: String, name: String)] {
        guard !macList.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var macs = macList.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        if macs.last?.isEmpty == true { macs.removeLast() }
        let names = nameList.split(separator: ";", omittingEmptySubsequences: false).map(String.init)

        var out: [(String, String)] = []
        for (i, m) in macs.enumerated() {
            let cleanMac = MacAddressHelper.normalize(m)?.wireLower ?? m.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !cleanMac.isEmpty else { continue }
            let rawName = i < names.count ? names[i] : ""
            out.append((cleanMac, DeviceNameValidator.sanitizeForBlacklist(rawName)))
        }
        return out
    }

    public func markSmsRead(ip: String, id: String) async throws {
        try await markSmsReadBatch(ip: ip, ids: [id])
    }

    public func markSmsReadBatch(ip: String, ids: [String]) async throws {
        var seen = Set<String>()
        var cleanIds: [String] = []
        cleanIds.reserveCapacity(ids.count)
        for raw in ids {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "; \t\r\n"))
            if !cleaned.isEmpty, !seen.contains(cleaned) {
                seen.insert(cleaned)
                cleanIds.append(cleaned)
            }
        }
        guard !cleanIds.isEmpty else { return }
        try await executeSignedWrite(ip: ip, pairs: [
            ("isTest", "false"),
            ("goformId", "SET_MSG_READ"),
            ("msg_id", cleanIds.joined(separator: ";") + ";"),
            ("tag", "0")
        ])
    }

    public func deleteSms(ip: String, id: String) async throws {
        try await deleteSmsBatch(ip: ip, ids: [id])
    }

    public func deleteSmsBatch(ip: String, ids: [String]) async throws {
        var seen = Set<String>()
        var cleanIds: [String] = []
        cleanIds.reserveCapacity(ids.count)
        for raw in ids {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "; \t\r\n"))
            if !cleaned.isEmpty, !seen.contains(cleaned) {
                seen.insert(cleaned)
                cleanIds.append(cleaned)
            }
        }
        guard !cleanIds.isEmpty else { return }
        try await executeSignedWrite(ip: ip, pairs: [
            ("isTest", "false"),
            ("goformId", "DELETE_SMS"),
            ("msg_id", cleanIds.joined(separator: ";") + ";"),
            ("notCallback", "true")
        ])
        let timeoutSec: TimeInterval = cleanIds.count > 20 ? 30 : 15
        try await pollSmsCommandStatus(ip: ip, smsCmd: 6, maxSeconds: timeoutSec)
    }

    public func sendSms(
        ip: String,
        recipient: String,
        body: String,
        activeSim: SimCardOption?,
        smsUsed: Int,
        smsTotal: Int,
        now: Date = Date()
    ) async throws {
        guard let sim = activeSim, !sim.isBuiltInESIM else {
            throw RouterClientError.esimSmsDisabled
        }
        let cleanTo = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SmsComposerHelper.isValidRecipient(cleanTo) else {
            throw RouterClientError.invalidRecipient
        }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RouterClientError.smsBodyInvalid("短信内容不能为空")
        }
        let counter = SmsComposerHelper.counterInfo(for: body)
        guard !counter.isOverLimit else {
            throw RouterClientError.smsBodyInvalid("短信内容超出 5 条长短信上限（最多 335 字符）")
        }
        if smsTotal > 0 && smsUsed >= smsTotal {
            throw RouterClientError.smsCapacityFull
        }

        let hexBody = SmsComposerHelper.encodeUnicodeHex(body)
        let smsTime = ZteDateFormatter.makeSendSmsTimeString(date: now)

        try await executeSignedWrite(ip: ip, pairs: [
            ("isTest", "false"),
            ("goformId", "SEND_SMS"),
            ("notCallback", "true"),
            ("Number", cleanTo),
            ("sms_time", smsTime),
            ("MessageBody", hexBody),
            ("ID", "-1"),
            ("encode_type", "UNICODE"),
            ("sim_slot", sim.rawValue)
        ])
        try await pollSmsCommandStatus(ip: ip, smsCmd: 4, maxSeconds: 35)
    }

    private struct SmsCmdStatusWire: Decodable {
        var sms_cmd_status_result: FlexibleScalar?
    }

    private func pollSmsCommandStatus(ip: String, smsCmd: Int, maxSeconds: TimeInterval) async throws {
        let deadline = Date().addingTimeInterval(maxSeconds)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: pollSleepNs)
            if let data = try? await sendGet(ip: ip, query: "isTest=false&cmd=sms_cmd_status_info&sms_cmd=\(smsCmd)", isWriteContext: true),
               let parsed = try? JSONDecoder().decode(SmsCmdStatusWire.self, from: data) {
                let status = parsed.sms_cmd_status_result?.trimmed ?? ""
                if status == "3" {
                    return
                }
                if status == "2" {
                    throw RouterClientError.writeRejected(smsCmd == 4 ? "短信发送失败" : "短信删除失败")
                }
            }
        }
        throw RouterClientError.operationTimedOut
    }

    private struct SimSwitchPollWire: Decodable {
        var switch_sim_result: FlexibleScalar?
        var mc_modem_main_state: FlexibleScalar?
        var sim_slot: FlexibleScalar?
    }

    public func switchSim(ip: String, target: SimCardOption, maxSeconds: TimeInterval = 45) async throws {
        try await executeSignedWrite(ip: ip, pairs: [
            ("isTest", "false"),
            ("goformId", "SET_SIM_SLOT"),
            ("sim_slot", target.rawValue),
            ("notCallback", "true")
        ])

        let switchDeadline = Date().addingTimeInterval(maxSeconds)
        var muxSucceeded = false

        while Date() < switchDeadline {
            try await Task.sleep(nanoseconds: pollSleepNs)
            // Tolerate transient socket drops while modem switches
            guard let data = try? await sendGet(ip: ip, query: "isTest=false&cmd=switch_sim_result", isWriteContext: true),
                  let wire = try? JSONDecoder().decode(SimSwitchPollWire.self, from: data) else {
                continue
            }
            let res = wire.switch_sim_result?.trimmed ?? ""
            if res == "0" {
                muxSucceeded = true
                break
            } else if res == "2" {
                throw RouterClientError.writeRejected("切卡指令执行失败")
            }
        }

        guard muxSucceeded else {
            throw RouterClientError.operationTimedOut
        }

        // Verify post-mux modem state (empty SIM or PIN-locked SIM still returns `switch_sim_result == "0"`)
        let modemDeadline = Date().addingTimeInterval(min(20, maxSeconds))
        let emptyStates: Set<String> = ["modem_sim_undetected", "modem_undetected", "modem_sim_destroy"]
        let lockedStates: Set<String> = ["modem_waitpin", "modem_waitpuk", "modem_imsi_waitnck"]
        var consecutiveEmptyHits = 0

        while Date() < modemDeadline {
            try await Task.sleep(nanoseconds: pollSleepNs)
            guard let data = try? await sendGet(ip: ip, query: "isTest=false&cmd=mc_modem_main_state,sim_slot&multi_data=1", isWriteContext: true),
                  let wire = try? JSONDecoder().decode(SimSwitchPollWire.self, from: data) else {
                consecutiveEmptyHits = 0
                continue
            }
            if let slot = wire.sim_slot?.trimmed, !slot.isEmpty, slot != target.rawValue {
                consecutiveEmptyHits = 0
                continue
            }
            let st = wire.mc_modem_main_state?.trimmed.lowercased() ?? ""
            if st == "modem_init_complete" {
                return
            }
            if emptyStates.contains(st) {
                consecutiveEmptyHits += 1
                if consecutiveEmptyHits >= 2 {
                    throw RouterClientError.simSlotEmpty
                }
                continue
            }
            consecutiveEmptyHits = 0
            if lockedStates.contains(st) {
                throw RouterClientError.simPinRequired
            }
        }
        throw RouterClientError.operationTimedOut
    }
}
