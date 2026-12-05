import CryptoKit
import Foundation
import Testing
@testable import MiFiBarCore

@Suite("MiFiBarCore Protocol & Ledger Suite")
struct MiFiBarCoreTests {

    @MainActor
    private func waitUntil(
        timeoutNanoseconds: UInt64 = 3_000_000_000,
        pollNanoseconds: UInt64 = 2_000_000,
        _ predicate: @MainActor () -> Bool
    ) async throws {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while !predicate() {
            if DispatchTime.now().uptimeNanoseconds >= deadline {
                break
            }
            try await Task.sleep(nanoseconds: pollNanoseconds)
        }
    }

    // MARK: - 1. FlexibleScalar & Telemetry Parsing (Live B28 Payload + 4G/LTE-NSA/5G)

    @Test("Live F50ProV1.0.0B28 mixed number/string telemetry & SINR == 0 dB grading")
    func liveB28OverviewTelemetryParsing() throws {
        let liveJSON = """
        {
          "cpu_temperature": "38",
          "is_support_psim": "1",
          "model_name": "MU3356",
          "is_support_esim_ct": "1",
          "is_support_esim_cu": "1",
          "hardware_version": "F50ProHW1.0",
          "sim_iccid": "89860300000000000001",
          "cr_version": "MU3356V1.0.0B28",
          "wa_inner_version": "F50ProV1.0.0B28",
          "station_list": [
            {"mac_addr": "02:00:5e:10:00:01", "hostname": "Mac-1", "ip_addr": "192.168.8.16"},
            {"mac_addr": "02:00:5e:10:00:02", "hostname": "iPhone-1", "ip_addr": "192.168.8.63"}
          ],
          "flux_monthly_rx_bytes": 614552502,
          "flux_monthly_tx_bytes": 328232865,
          "flux_monthly_time": 71096,
          "flux_realtime_tx_thrpt": 400000,
          "flux_realtime_rx_thrpt": 2300000,
          "sms_unread_num": 2,
          "sim_slot": "12",
          "Nr_bands": "1",
          "Nr_band_widths": "40000",
          "Nr_pci": "100",
          "Nr_snr": "0",
          "nr_rsrp": "-92",
          "nr_rsrq": "-13",
          "ul_ambr": "100000",
          "dl_ambr": "1000000",
          "dl_qam_5g": "QPSK",
          "ul_qam_5g": "QAM64",
          "network_provider_fullname": "中国电信",
          "qci_5g": "9",
          "network_signalbar": 5,
          "ppp_status": "ipv4_ipv6_connected",
          "network_type": "5G",
          "mc_modem_main_state": "modem_init_complete",
          "dual_sim_smart_switch": "1",
          "user_ip_addr": ""
        }
        """.data(using: .utf8)!

        let parsed = try TelemetryParser.parseOverview(data: liveJSON)
        let snap = parsed.snapshot

        #expect(snap.modelName == "MU3356")
        #expect(snap.deviceTitle == "MiFiBar")
        #expect(snap.networkBadge == "5G SA")
        #expect(snap.primaryBand == "N1")
        #expect(snap.topPillText == "5G SA · N1")
        #expect(snap.isConnected == true)
        #expect(snap.pppStatusText == "IPv4 / IPv6 已连接")
        #expect(snap.activeSim == .sim2)
        #expect(snap.signalBars4 == 4)
        #expect(snap.bandSummary == "N1 · 40MHz")
        #expect(snap.rsrp == -92)
        #expect(snap.rsrpGrade == .good)
        // SINR == 0 dB MUST be valid and graded `.fair` (`一般`), NOT filtered out!
        #expect(snap.sinr == 0)
        #expect(snap.sinrGrade == .fair)
        #expect(snap.rsrq == -13)
        #expect(snap.rsrqGrade == .good)
        #expect(snap.modulationSummary == "调制 DL QPSK · UL QAM64")
        #expect(snap.compactModulationText == "QPSK / 64")
        #expect(snap.pciText == "PCI 100")
        #expect(snap.qciLabel == "QCI 9")
        #expect(snap.qciSummary == "QCI 9 · ↓1G ↑100M")
        #expect(snap.cpuTempC == 38)
        #expect(snap.thermalLevel == .normal)
        #expect(snap.unreadSmsCount == 2)
        #expect(abs((snap.downloadMbps ?? -1) - 18.4) < 0.01)
        #expect(abs((snap.uploadMbps ?? -1) - 3.2) < 0.01)
        #expect(snap.isDualSimSmartSwitchOn == true)
        #expect(snap.supportedCards == [.sim1, .sim2, .esimCT, .esimCU])
        #expect(snap.deviceRawUsedBytes == 614552502 + 328232865)

        // Verify random carrier batch with China Mobile + China Unicom built-in eSIMs (`sim_slot == "0"`)
        let cmBatchJSON = """
        {
          "model_name": "MU3356",
          "is_support_psim": "1",
          "is_support_esim_cm": "1",
          "is_support_esim_ct": "0",
          "is_support_esim_cu": "1",
          "sim_slot": "0",
          "network_type": "5G",
          "ppp_status": "ipv4_ipv6_connected",
          "network_provider_fullname": "中国移动"
        }
        """.data(using: .utf8)!
        let cmSnap = try TelemetryParser.parseOverview(data: cmBatchJSON).snapshot
        #expect(cmSnap.activeSim == .esimCM)
        #expect(cmSnap.activeSim?.shortTitle == "移动 eSIM")
        #expect(cmSnap.activeSim?.isBuiltInESIM == true)
        #expect(cmSnap.supportedCards == [.sim1, .sim2, .esimCM, .esimCU])

        // Verify non-slot (built-in eSIM only) MU3356 unit (`is_support_psim == "0"`) hides physical SIM1/SIM2 slots
        let esimOnlyJSON = """
        {
          "model_name": "MU3356",
          "wa_inner_version": "F50ProV1.0.0B22",
          "cr_version": "MU3356V1.0.0B22",
          "is_support_psim": "0",
          "is_support_esim_cm": "0",
          "is_support_esim_ct": "1",
          "is_support_esim_cu": "1",
          "sim_slot": "1",
          "network_type": "5G",
          "ppp_status": "ipv4_ipv6_connected",
          "network_provider_fullname": "中国电信"
        }
        """.data(using: .utf8)!
        let esimOnlySnap = try TelemetryParser.parseOverview(data: esimOnlyJSON).snapshot
        #expect(esimOnlySnap.activeSim == .esimCT)
        #expect(esimOnlySnap.supportedCards == [.esimCT, .esimCU])
    }

    @Test("LTE-NSA idle anchor & ENDC 5G NSA asymmetric key mapping")
    func lteNsaAndEndcMapping() throws {
        let lteNsaJSON = """
        {
          "model_name": "MU3356",
          "network_type": "LTE-NSA",
          "ppp_status": "ipv4_connected",
          "network_signalbar": "3",
          "Lte_bands": "3",
          "Lte_bands_widths": "20000",
          "lte_rsrp": "-84",
          "Lte_snr": "21",
          "lte_rsrq": "-9",
          "Lte_pci": "302",
          "qci_4g": "8",
          "dl_qam_4g": "256",
          "ul_qam_4g": "QAM16",
          "Nr_snr": "",
          "nr_rsrp": "0",
          "nr_rsrq": "0"
        }
        """.data(using: .utf8)!

        let snap = try TelemetryParser.parseOverview(data: lteNsaJSON).snapshot
        #expect(snap.networkBadge == "4G LTE")
        #expect(snap.bandSummary == "B3 · 20MHz")
        #expect(snap.rsrp == -84)
        #expect(snap.rsrpGrade == .excellent)
        #expect(snap.sinr == 21)
        #expect(snap.sinrGrade == .excellent)
        #expect(snap.rsrq == -9)
        #expect(snap.rsrqGrade == .excellent)
        #expect(snap.pciText == "PCI 302")
        #expect(snap.qciLabel == "QCI 8")
        #expect(snap.modulationSummary == "调制 DL QAM256 · UL QAM16")
        #expect(snap.compactModulationText == "256 / 16")
        #expect(TelemetryParser.parseRsrp("0") == nil)
        #expect(TelemetryParser.parseRsrq("0") == nil)

        let endcJSON = """
        {
          "model_name": "MU3356",
          "network_type": "ENDC",
          "ppp_status": "ipv4_ipv6_connected",
          "Lte_bands": "3",
          "Nr_bands": "78",
          "Nr_band_widths": "100000",
          "nr_rsrp": "-90",
          "Nr_snr": "15",
          "nr_rsrq": "-11",
          "Nr_pci": "512"
        }
        """.data(using: .utf8)!
        let endcSnap = try TelemetryParser.parseOverview(data: endcJSON).snapshot
        #expect(endcSnap.networkBadge == "5G NSA")
        #expect(endcSnap.primaryBand == "N78")
        #expect(endcSnap.topPillText == "5G NSA · N78")
        #expect(endcSnap.bandSummary == "B3+N78 · 100MHz")
    }

    @Test("5G SA RRC-Idle Nr_fcn band inference, Nr_signal_strength fallback, CA SCell gating & v1.0 cache decode")
    func rrcIdleBandInferenceAndCaGating() throws {
        // Real F50ProV1.0.0B28 RRC-Idle payload: Nr_bands/nr_rsrp/Nr_pci/Nr_snr empty while Nr_fcn & Nr_signal_strength remain populated
        let rrcIdleJSON = """
        {
          "model_name": "MU3356",
          "network_type": "5G",
          "ppp_status": "ipv4_ipv6_connected",
          "sim_slot": "12",
          "Nr_bands": "",
          "Nr_band_widths": "",
          "Nr_s_cell_bands": "78",
          "Nr_ca_status": "",
          "Nr_fcn": "428910",
          "Nr_pci": "",
          "Nr_cell_id": "1234567890",
          "Nr_signal_strength": "-92",
          "Nr_snr": "",
          "nr_rsrp": "",
          "nr_rsrq": ""
        }
        """.data(using: .utf8)!

        let idleParsed = try TelemetryParser.parseOverview(data: rrcIdleJSON)
        let idleSnap = idleParsed.snapshot
        #expect(idleSnap.primaryBand == "N1")
        #expect(idleSnap.topPillText == "5G SA · N1")
        // Stale `Nr_s_cell_bands: "78"` MUST NOT be appended when `Nr_ca_status` is inactive!
        #expect(idleSnap.bandSummary == "N1")
        #expect(idleSnap.rsrp == -92)
        #expect(idleSnap.rsrpGrade == .good)
        #expect(idleSnap.sinr == nil)
        #expect(idleSnap.rsrq == nil)
        #expect(idleParsed.radioCellIdentity == "12|5G SA|1234567890|428910")

        // Active NR CA (`Nr_ca_status == "on"`) appends SCell band to `bandSummary` while keeping `primaryBand` compact for top pill
        let caActiveJSON = """
        {
          "model_name": "MU3356",
          "network_type": "5G",
          "ppp_status": "ipv4_ipv6_connected",
          "Nr_bands": "NR5G BAND 1",
          "Nr_band_widths": "40000",
          "Nr_ca_status": "on",
          "Nr_s_cell_bands": "NR5G BAND 78, 255, 65535, -1",
          "nr_rsrp": "-88"
        }
        """.data(using: .utf8)!
        let caSnap = try TelemetryParser.parseOverview(data: caActiveJSON).snapshot
        #expect(caSnap.primaryBand == "N1")
        #expect(caSnap.topPillText == "5G SA · N1")
        #expect(caSnap.bandSummary == "N1+N78 · 40MHz")

        // ENDC with temporary empty NR SCG falls back to 4G LTE anchor band & live LTE signal metrics
        let endcAnchorOnlyJSON = """
        {
          "model_name": "MU3356",
          "network_type": "ENDC",
          "ppp_status": "ipv4_connected",
          "Lte_bands": "3",
          "Lte_bands_widths": "20000",
          "lte_rsrp": "-86",
          "lte_rsrq": "-10",
          "Lte_snr": "16",
          "Lte_pci": "204",
          "qci_4g": "9",
          "dl_qam_4g": "256",
          "ul_qam_4g": "64",
          "nr_rsrp": "0",
          "Nr_snr": "0",
          "qci_5g": "0"
        }
        """.data(using: .utf8)!
        let endcAnchorSnap = try TelemetryParser.parseOverview(data: endcAnchorOnlyJSON).snapshot
        #expect(endcAnchorSnap.topPillText == "5G NSA · B3")
        #expect(endcAnchorSnap.bandSummary == "B3 · 20MHz")
        #expect(endcAnchorSnap.rsrp == -86)
        #expect(endcAnchorSnap.rsrq == -10)
        #expect(endcAnchorSnap.sinr == 16)
        #expect(endcAnchorSnap.pciText == "PCI 204")
        #expect(endcAnchorSnap.qciLabel == "QCI 9")
        #expect(endcAnchorSnap.compactModulationText == "256 / 64")

        // Verify key China 5G NR-ARFCN & 4G EARFCN lookups + `0` sentinel rejection
        #expect(TelemetryParser.inferNrBandFromArfcn(158_000) == "N28")
        #expect(TelemetryParser.inferNrBandFromArfcn(504_990) == "N41")
        #expect(TelemetryParser.inferNrBandFromArfcn(627_264) == "N78")
        #expect(TelemetryParser.inferNrBandFromArfcn(700_000) == "N79")
        #expect(TelemetryParser.inferNrBandFromArfcn(0) == nil)
        #expect(TelemetryParser.inferLteBandFromEarfcn(0) == nil)
        #expect(TelemetryParser.inferLteBandFromEarfcn(1650) == "B3")

        // FlexibleScalar boundary safety for large floating-point numbers
        let hugeScalar = try JSONDecoder().decode(FlexibleScalar.self, from: Data("1e30".utf8))
        #expect(hugeScalar.uint64Value == nil)
        let boundaryScalar = FlexibleScalar("18446744073709551616.0")
        #expect(boundaryScalar.uint64Value == nil)

        // Legacy v1.0 `OverviewSnapshot` JSON without `primaryBand` still decodes cleanly
        let legacyCacheJSON = """
        {
          "deviceTitle":"F50 Pro","networkBadge":"5G SA","isConnected":true,"pppStatusText":"IPv4 已连接",
          "carrierName":"中国电信","activeSim":"12","signalBars4":4,"qciSummary":"—","thermalLevel":"normal",
          "bandSummary":"N1 · 40MHz","modulationSummary":"调制 —","pciText":"PCI 100","deviceRawUsedBytes":0,
          "unreadSmsCount":0,"firmwareVersion":"F50ProV1.0.0B28","crVersion":"MU3356V1.0.0B28",
          "hardwareVersion":"F50ProHW1.0","modelName":"MU3356","isDualSimSmartSwitchOn":false,
          "supportedCards":["11","12","1","2"]
        }
        """.data(using: .utf8)!
        let legacyDecoded = try JSONDecoder().decode(OverviewSnapshot.self, from: legacyCacheJSON)
        #expect(legacyDecoded.topPillText == "5G SA")
    }

    // MARK: - 2. Native Router Hostname, MAC Normalization & RFC1918 Gateway Validators

    @Test("Hostname validator & MAC normalizer reject malformed/zero placeholders and normalize valid octets")
    func deviceNameValidation() throws {
        #expect((try? DeviceNameValidator.validate("Alex's MacBook Pro (16-inch)").get()) == "Alex's MacBook Pro (16-inch)")
        #expect((try? DeviceNameValidator.validate("我的主力工作站 MacBook-Pro 2026").get()) == "我的主力工作站 MacBook-Pro 2026")
        #expect((try? DeviceNameValidator.validate("R&D, iPhone=1%").get()) == "R&D, iPhone=1%")
        let thirtyTwoChinese = String(repeating: "中", count: 32)
        #expect((try? DeviceNameValidator.validate("  \(thirtyTwoChinese)  ").get()) == thirtyTwoChinese)

        let thirtyThree = String(repeating: "中", count: 33)
        if case .success = DeviceNameValidator.validate(thirtyThree) { Issue.record("Expected >32 failure") }
        if case .success = DeviceNameValidator.validate("   ") { Issue.record("Expected empty failure") }
        for bad in ["bad;name", "bad+name", "bad\"name", "bad\\name", "bad\nname"] {
            if case .success = DeviceNameValidator.validate(bad) {
                Issue.record("Expected forbidden failure for \(bad)")
            }
        }

        #expect(MacAddressHelper.normalize("--") == nil)
        #expect(MacAddressHelper.normalize("00:00:00:00:00:00") == nil)
        #expect(MacAddressHelper.normalize("0:0:0:0:0:0") == nil)
        #expect(MacAddressHelper.normalize("aa:bb;cc") == nil)
        let normalizedMac = MacAddressHelper.normalize("02-00-5E-10-00-1")
        #expect(normalizedMac?.wireLower == "02:00:5e:10:00:01")
        #expect(normalizedMac?.displayUpper == "02:00:5E:10:00:01")
    }

    @Test("Strict RFC1918 dotted-decimal IPv4 validation")
    func gatewayIPValidation() {
        #expect(GatewayIPValidator.isValidRFC1918("192.168.8.1"))
        #expect(GatewayIPValidator.isValidRFC1918("10.0.0.1"))
        #expect(GatewayIPValidator.isValidRFC1918("172.16.0.1"))
        #expect(GatewayIPValidator.isValidRFC1918("172.31.255.1"))

        #expect(!GatewayIPValidator.isValidRFC1918("8.8.8.8"))
        #expect(!GatewayIPValidator.isValidRFC1918("172.32.0.1"))
        #expect(!GatewayIPValidator.isValidRFC1918("192.168.08.1"))
        #expect(!GatewayIPValidator.isValidRFC1918("192.168.8.1:80"))
        #expect(!GatewayIPValidator.isValidRFC1918("http://192.168.8.1"))
        #expect(!GatewayIPValidator.isValidRFC1918("169.254.1.1"))
    }

    // MARK: - 3. SMS UTF-16 Surrogate Pair Encoding, Draft Filtering, Dates & OTP Extraction

    @Test("SMS UTF-16BE surrogate pair hex, 5-part cap, date variants, draft filtering & OTP extraction")
    func smsProtocolAndOtp() {
        // "Hi😀" -> 'H'(0048) 'i'(0069) + U+1F600 surrogate pair (D83D DE00)
        #expect(SmsComposerHelper.encodeUnicodeHex("Hi😀") == "00480069D83DDE00")
        #expect(TelemetryParser.decodeSmsContent("00480069D83DDE00") == "Hi😀")

        let c0 = SmsComposerHelper.counterInfo(for: "")
        #expect(c0 == SmsCounterInfo(codeUnits: 0, currentCap: 70, parts: 1, maxParts: 5, isOverLimit: false))

        let c71 = SmsComposerHelper.counterInfo(for: String(repeating: "测", count: 71))
        #expect(c71.parts == 2)
        #expect(c71.currentCap == 134)

        let c336 = SmsComposerHelper.counterInfo(for: String(repeating: "a", count: 336))
        #expect(c336.isOverLimit == true)

        #expect(ZteDateFormatter.parseSmsDate("26,11,27,23,15,57,+0800") != nil)
        #expect(ZteDateFormatter.parseSmsDate("26;11;27;23;15;57;+8") != nil)

        #expect(OtpExtractor.extractCode(from: "【中国电信】尊敬的客户（尾号1234），您2026年登录验证码为 849206，详询10001。", tag: .unread) == "849206")
        #expect(OtpExtractor.extractCode(from: "391042 是你的 Apple 账户验证码。", tag: .read) == "391042")
        #expect(OtpExtractor.extractCode(from: "G-651209 is your Google verification code.", tag: .unread) == "651209")
        #expect(OtpExtractor.extractCode(from: "验证码 849206", tag: .sent) == nil)
        #expect(OtpExtractor.extractCode(from: "截至目前您本月已使用国内通用流量 4.82GB。", tag: .read) == nil)

        // Verify `tag=4` drafts and `received_all_concat_sms=0` incomplete fragments are filtered out
        let b64Valid = Data("验证码 123456".utf8).base64EncodedString()
        let smsListJSON = """
        {"messages":[
          {"id":"10","number":"10001","content":"\(b64Valid)","date":"26,11,27,23,15,57,+0800","tag":"1","received_all_concat_sms":"1"},
          {"id":"11","number":"10001","content":"\(b64Valid)","date":"26,11,27,23,16,00,+0800","tag":"4"},
          {"id":"12","number":"10001","content":"\(b64Valid)","date":"26,11,27,23,16,05,+0800","tag":"1","received_all_concat_sms":"0"}
        ]}
        """.data(using: .utf8)!
        let items = TelemetryParser.parseSmsList(data: smsListJSON)
        #expect(items.count == 1)
        #expect(items.first?.id == "10")
        #expect(items.first?.otpCode == "123456")
    }

    // MARK: - 4. Local Traffic Ledger Anti-Reset, SIM Switch & Glitch Filtering

    @Test("Traffic ledger SIM isolation, 2-poll reboot detection, 0-glitch filter & mid-month resetDay edit")
    func trafficLedgerRules() {
        let suiteName = "com.mifibar.tests.ledger.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 12))!

        let store = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal)
        let giB: UInt64 = 1_073_741_824

        // 1. First-ever card (SIM2) initializes `used = current` (2 GiB)
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 1 * giB, txBytes: 1 * giB, monthlyTimeSeconds: 1000, now: day1
        )
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 2.0) < 0.001)

        // 2. Normal growth +1 GiB -> 3 GiB
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 2 * giB, txBytes: 1 * giB, monthlyTimeSeconds: 1200, now: day1
        )
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 3.0) < 0.001)

        // 3. Transient `0` modem glitch while `flux_monthly_time` did NOT drop -> ignored!
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 0, txBytes: 0, monthlyTimeSeconds: 1205, now: day1
        )
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 2 * giB, txBytes: 1 * giB, monthlyTimeSeconds: 1210, now: day1
        )
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 3.0) < 0.001)

        // 4. Power-loss reboot: router counter drops to 0.5 GiB across 2 consecutive polls -> 3.5 GiB!
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 60, now: day1
        )
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 3.0) < 0.001)
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 63, now: day1
        )
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 3.5) < 0.001)

        // 5. Switch to built-in Telecom eSIM (`1`) where global router counter is still 0.5 GiB -> eSIM starts at 0.0 GiB!
        store.ingestReading(
            sim: .esimCT, iccid: "8986119999999999999", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 100, now: day1
        )
        #expect(abs(store.summary(for: .esimCT, now: day1).usedGB - 0.0) < 0.001)
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 3.5) < 0.001)

        // 6. Mid-month edit of `resetDay` on SIM2 from 1 to 15 preserves 3.5 GiB used
        store.saveQuota(for: .sim2, quotaGB: 60, resetDay: 15, now: day1)
        let sim2Sum = store.summary(for: .sim2, now: day1)
        #expect(abs(sim2Sum.usedGB - 3.5) < 0.001)
        #expect(sim2Sum.quotaGB == 60)
        #expect(sim2Sum.resetDay == 15)

        // 7. Physically moving the SAME SIM card (same ICCID) from SIM2 ("12") to SIM1 ("11") unbinds SIM2 so slots never duplicate!
        store.ingestReading(
            sim: .sim1, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 120, now: day1
        )
        #expect(abs(store.summary(for: .sim1, now: day1).usedGB - 3.5) < 0.001)
        #expect(store.summary(for: .sim1, now: day1).quotaGB == 60)
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 0.0) < 0.001)

        // 8. Offline quota edit on unbound SIM2 ("slot:12") followed by moving that known ICCID back to SIM2 updates quota WITHOUT wiping 3.5 GiB used!
        store.saveQuota(for: .sim2, quotaGB: 100, resetDay: 15, now: day1)
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 150, now: day1
        )
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 3.5) < 0.001)
        #expect(store.summary(for: .sim2, now: day1).quotaGB == 100)

        // 9. Offline usage calibration on unbound SIM1 ("slot:11") followed by moving that known ICCID back to SIM1 updates usage WITHOUT wiping 100 GB quota!
        store.calibrateUsage(for: .sim1, usedGB: 12.25, now: day1)
        store.ingestReading(
            sim: .sim1, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 180, now: day1
        )
        #expect(abs(store.summary(for: .sim1, now: day1).usedGB - 12.25) < 0.001)
        #expect(store.summary(for: .sim1, now: day1).quotaGB == 100)
        #expect(store.summary(for: .sim1, now: day1).resetDay == 15)

        // 10. Multi-card total sums active-cycle records across supported cards (including China Mobile eSIM `slot:0`)
        store.calibrateUsage(for: .esimCT, usedGB: 2.75, now: day1)
        #expect(abs(store.totalCurrentCycleUsedGB(supportedCards: [.sim1, .sim2, .esimCT, .esimCU], now: day1) - 15.0) < 0.001)
        store.calibrateUsage(for: .esimCM, usedGB: 4.5, now: day1)
        #expect(abs(store.totalCurrentCycleUsedGB(supportedCards: [.sim1, .sim2, .esimCM, .esimCU], now: day1) - 16.75) < 0.001)
    }

    @Test("Traffic ledger extreme/NaN/Infinity bounds, JSON persistence & online resetUsage clearing lastRawTime")
    func trafficLedgerExtremeBoundsAndOnlineReset() {
        let suiteName = "com.mifibar.tests.ledgerBounds.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 12))!
        let giB: UInt64 = 1_073_741_824

        let store = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal)

        // 1. Offline pre-configured quota before first-ever connection still preserves router's current byte count
        store.saveQuota(for: .sim2, quotaGB: 80, resetDay: 1, now: day1)
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 2 * giB, txBytes: 0, monthlyTimeSeconds: 5000, now: day1
        )
        #expect(abs(store.summary(for: .sim2, now: day1).usedGB - 2.0) < 0.001)
        #expect(store.summary(for: .sim2, now: day1).quotaGB == 80)

        // 2. Online `resetUsage` after router reboot clears `lastRawTime` so subsequent polls don't trigger false `timeDropped`
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 40, now: day1
        )
        store.resetUsage(for: .sim2, currentOnlineRawBytes: giB / 2, isCurrentlyActiveCard: true, now: day1)
        #expect(store.summary(for: .sim2, now: day1).usedBytes == 0)

        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 45, now: day1
        )
        store.ingestReading(
            sim: .sim2, iccid: "89860300000000000001", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 50, now: day1
        )
        #expect(store.summary(for: .sim2, now: day1).usedBytes == 0)

        // 3. Extreme `calibrateUsage` (`18_912_345_678` GB) clamps to 1 PiB (`1_048_576` GB) without crashing & persists JSON
        store.calibrateUsage(for: .sim2, usedGB: 18_912_345_678, now: day1)
        #expect(store.summary(for: .sim2, now: day1).usedGB == 1_048_576.0)
        #expect(defs.data(forKey: "ledger") != nil)
        let reloadedAfterHuge = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal)
        #expect(reloadedAfterHuge.summary(for: .sim2, now: day1).usedGB == 1_048_576.0)

        // 4. `.infinity` and `.nan` never crash and preserve valid `JSONEncoder` persistence (clamped to `0`)
        store.calibrateUsage(for: .sim2, usedGB: .infinity, now: day1)
        store.saveQuota(for: .sim2, quotaGB: .infinity, resetDay: 1, now: day1)
        let reloadedAfterInf = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal)
        #expect(reloadedAfterInf.summary(for: .sim2, now: day1).usedGB == 0)
        #expect(reloadedAfterInf.summary(for: .sim2, now: day1).quotaGB == 0)

        store.calibrateUsage(for: .sim2, usedGB: .nan, now: day1)
        store.saveQuota(for: .sim2, quotaGB: .nan, resetDay: 1, now: day1)
        let reloadedAfterNaN = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal)
        #expect(reloadedAfterNaN.summary(for: .sim2, now: day1).usedGB == 0)
        #expect(reloadedAfterNaN.summary(for: .sim2, now: day1).quotaGB == 0)
    }

    @Test("Traffic ledger partial NVRAM rollback re-anchors without doubling while confirmed zero-start reboot accumulates")
    func trafficLedgerPartialRollbackVsZeroStartReset() throws {
        let suiteName = "com.mifibar.tests.partialRollback.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let t0 = cal.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 12, minute: 0, second: 0))!
        let giB: UInt64 = 1_073_741_824
        let store = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal)
        let iccid = "89860300000000000099"

        // 1. Seed 100 GiB used (`monthlyTimeSeconds = 20_000`)
        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 80 * giB, txBytes: 20 * giB, monthlyTimeSeconds: 20_000, now: t0
        )
        #expect(abs(store.summary(for: .sim2, now: t0).usedGB - 100.0) < 0.001)

        // 2. Partial rollback to older NVRAM checkpoint (`95 GiB, 19_700s`) followed by `96 GiB, 19_703s` (+1 GiB observed):
        //    Must become `101 GiB` (NOT `196 GiB`!).
        let t1 = t0.addingTimeInterval(60)
        let t2 = t0.addingTimeInterval(63)
        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 76 * giB, txBytes: 19 * giB, monthlyTimeSeconds: 19_700, now: t1
        )
        #expect(abs(store.summary(for: .sim2, now: t1).usedGB - 100.0) < 0.001)

        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 77 * giB, txBytes: 19 * giB, monthlyTimeSeconds: 19_703, now: t2
        )
        #expect(abs(store.summary(for: .sim2, now: t2).usedGB - 101.0) < 0.001)

        // 3. Subsequent normal growth (`96 -> 97 GiB`) adds +1 GiB -> `102 GiB`
        let t3 = t0.addingTimeInterval(66)
        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 78 * giB, txBytes: 19 * giB, monthlyTimeSeconds: 19_706, now: t3
        )
        #expect(abs(store.summary(for: .sim2, now: t3).usedGB - 102.0) < 0.001)

        // 4. Stepped double-drop (`97 GiB -> 94 GiB -> 90 GiB -> 91 GiB` without `monthlyTimeSeconds`) re-seeds at `90 GiB` and credits only `+1 GiB` -> `103 GiB`
        let t4 = t0.addingTimeInterval(70)
        let t5 = t0.addingTimeInterval(73)
        let t6 = t0.addingTimeInterval(76)
        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 94 * giB, txBytes: 0, monthlyTimeSeconds: nil, now: t4
        )
        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 90 * giB, txBytes: 0, monthlyTimeSeconds: nil, now: t5
        )
        #expect(abs(store.summary(for: .sim2, now: t5).usedGB - 102.0) < 0.001)

        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 91 * giB, txBytes: 0, monthlyTimeSeconds: nil, now: t6
        )
        #expect(abs(store.summary(for: .sim2, now: t6).usedGB - 103.0) < 0.001)

        // 5. Genuine zero-start reboot after normal uptime (`91 GiB, 19_800s` -> unplug -> `0.5 GiB, 45s` -> `0.6 GiB, 48s` over 90s wall time)
        //    credits full `0.6 GiB` -> `103.6 GiB`
        let t7 = t0.addingTimeInterval(80)
        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 91 * giB, txBytes: 0, monthlyTimeSeconds: 19_800, now: t7
        )
        let t8 = t7.addingTimeInterval(90)
        let t9 = t7.addingTimeInterval(93)
        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 45, now: t8
        )
        store.ingestReading(
            sim: .sim2, iccid: iccid, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: UInt64(0.6 * Double(giB)), txBytes: 0, monthlyTimeSeconds: 48, now: t9
        )
        #expect(abs(store.summary(for: .sim2, now: t9).usedGB - 103.6) < 0.001)
    }

    // MARK: - 5. RouterClient Read-First, Lowercase MAC, AclMode="2", eSIM SMS Block, & Password Latch

    private final class MockTransport: RouterHTTPTransport, @unchecked Sendable {
        let lock = NSLock()
        var recordedRequests: [(method: String, url: String, body: String)] = []
        var handler: ((URLRequest) throws -> (Int, String))?

        func send(_ request: URLRequest, isWrite: Bool) async throws -> (Data, HTTPURLResponse) {
            let method = request.httpMethod ?? "GET"
            let urlStr = request.url?.absoluteString ?? ""
            let bodyStr = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let fn = lock.withLock { () -> ((URLRequest) throws -> (Int, String))? in
                recordedRequests.append((method, urlStr, bodyStr))
                return handler
            }

            let (code, json) = try fn?(request) ?? (200, "{}")
            let http = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (Data(json.utf8), http)
        }

        func resetCookies() {}
    }

    @Test("Unblock last device keeps AclMode=2, serializes lowercase MACs, blocks self-lockout & eSIM SMS")
    func aclLowercaseMacAndGuards() async throws {
        let transport = MockTransport()
        let creds = InMemoryCredentialStore(initial: ["192.168.8.1": "admin123"])
        var currentBlackMac = "02:00:5e:10:00:99;"
        var currentBlackName = "Stranger;"

        transport.handler = { req in
            let q = req.url?.query ?? ""
            if req.httpMethod == "GET" {
                if q.contains("queryDeviceAccessControlList") {
                    return (200, """
                    {"AclMode":"2","WhiteMacList":"","WhiteNameList":"","BlackMacList":"\(currentBlackMac)","BlackNameList":"\(currentBlackName)"}
                    """)
                }
                if q.contains("model_name") {
                    return (200, """
                    {"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","loginfo":"no","login_lock_time":"0","psw_fail_num_str":"5"}
                    """)
                }
                if q.contains("cmd=LD") { return (200, #"{"LD":"NONCE_LD_1"}"#) }
                if q.contains("cmd=RD") { return (200, #"{"RD":"NONCE_RD_1"}"#) }
                if q.contains("switch_sim_result") { return (200, #"{"switch_sim_result":"0"}"#) }
                if q.contains("mc_modem_main_state") { return (200, #"{"mc_modem_main_state":"modem_sim_undetected"}"#) }
            } else if req.httpMethod == "POST" {
                let body = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if body.contains("goformId=LOGIN") { return (200, #"{"result":"0"}"#) }
                if body.contains("goformId=setDeviceAccessControlList") {
                    currentBlackMac = ""
                    currentBlackName = ""
                    return (200, #"{"result":"success"}"#)
                }
                if body.contains("goformId=EDIT_HOSTNAME") || body.contains("goformId=SET_SIM_SLOT") {
                    return (200, #"{"result":"success"}"#)
                }
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds, pollSleepNs: 5_000_000)

        // 1. Rename with uppercase input MAC -> wire body MUST contain lowercase MAC
        try await client.renameDevice(ip: "192.168.8.1", wireMac: "02:00:5E:10:00:01", newName: "Alex's MacBook")
        let renamePost = transport.recordedRequests.last { $0.body.contains("EDIT_HOSTNAME") }
        #expect(renamePost?.body.contains("mac=02%3A00%3A5e%3A10%3A00%3A01") == true)

        // 2. Unblock ONLY blocked device -> MUST keep `AclMode=2` with empty lists (NOT `AclMode=0`)!
        try await client.unblockDevice(ip: "192.168.8.1", wireMac: "02:00:5E:10:00:99")
        let unblockPost = transport.recordedRequests.last { $0.body.contains("setDeviceAccessControlList") }
        #expect(unblockPost?.body.contains("AclMode=2") == true)
        #expect(unblockPost?.body.contains("BlackMacList=&") == true || unblockPost?.body.hasSuffix("BlackMacList=") == true)

        // 2b. If `station_list` briefly retains a newly blocked non-self MAC while `AclMode == "2"`, `fetchDevicesAndAcl` filters it out of `online` immediately (while preserving `isSelf`)
        currentBlackMac = "a0:ee:1a:e7:99:93;"
        currentBlackName = "iphone-11;"
        let staleStations: [RawStationEntry] = [
            RawStationEntry(mac_addr: FlexibleScalar("02:00:5e:10:00:01"), hostname: FlexibleScalar("MacBook"), ip_addr: FlexibleScalar("192.168.8.16")),
            RawStationEntry(mac_addr: FlexibleScalar("A0:EE:1A:E7:99:93"), hostname: FlexibleScalar("iphone-11"), ip_addr: FlexibleScalar("192.168.8.187"))
        ]
        let devAndAcl = try await client.fetchDevicesAndAcl(
            ip: "192.168.8.1",
            rawStations: staleStations,
            userIpAddr: "192.168.8.16",
            localIdentity: LocalNetworkIdentity(ipv4Addresses: ["192.168.8.16"], macAddressesLower: ["02:00:5e:10:00:01"])
        )
        #expect(devAndAcl.online.map(\.wireMac) == ["02:00:5e:10:00:01"])
        #expect(devAndAcl.blocked.map(\.wireMac) == ["a0:ee:1a:e7:99:93"])
        #expect(devAndAcl.blocked.first?.name == "iphone-11")
        currentBlackMac = ""
        currentBlackName = ""

        // 3. Self-device block rejected inside core service
        let selfDev = ConnectedDevice(
            id: "02:00:5e:10:00:01", displayMac: "02:00:5E:10:00:01", wireMac: "02:00:5e:10:00:01",
            name: "Mac", ip: "192.168.8.16", isSelf: false
        )
        await #expect(throws: RouterClientError.selfBlockForbidden) {
            try await client.blockDevice(
                ip: "192.168.8.1", device: selfDev, userIpAddr: "",
                localIdentity: LocalNetworkIdentity(ipv4Addresses: ["192.168.8.16"], macAddressesLower: ["02:00:5e:10:00:01"])
            )
        }

        // 4. Built-in eSIM (CT / CM / CU) blocks SEND_SMS before hitting network
        await #expect(throws: RouterClientError.esimSmsDisabled) {
            try await client.sendSms(ip: "192.168.8.1", recipient: "10001", body: "CXLL", activeSim: .esimCT, smsUsed: 10, smsTotal: 150)
        }
        await #expect(throws: RouterClientError.esimSmsDisabled) {
            try await client.sendSms(ip: "192.168.8.1", recipient: "10086", body: "CXLL", activeSim: .esimCM, smsUsed: 10, smsTotal: 150)
        }

        // 5. Empty physical SIM slot after `switch_sim_result == "0"` throws `.simSlotEmpty`
        await #expect(throws: RouterClientError.simSlotEmpty) {
            try await client.switchSim(ip: "192.168.8.1", target: .sim1, maxSeconds: 2)
        }
    }

    @Test("Wrong password latches single attempt preventing 5-strike 300s lockout")
    func badPasswordLatch() async {
        let transport = MockTransport()
        let creds = InMemoryCredentialStore(initial: ["192.168.8.1": "wrong_pass"])
        var loginPostCount = 0

        transport.handler = { req in
            let q = req.url?.query ?? ""
            if req.httpMethod == "GET" {
                if q.contains("model_name") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","loginfo":"no","login_lock_time":"0","psw_fail_num_str":"5"}"#)
                }
                if q.contains("psw_fail_num_str,login_lock_time") {
                    return (200, #"{"psw_fail_num_str":"4","login_lock_time":"0"}"#)
                }
                if q.contains("cmd=LD") { return (200, #"{"LD":"SALT123"}"#) }
            } else if req.httpMethod == "POST" {
                loginPostCount += 1
                return (200, #"{"result":"3"}"#)
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds)
        await #expect(throws: RouterClientError.badPassword(remainingAttempts: 4)) {
            try await client.markSmsRead(ip: "192.168.8.1", id: "10")
        }
        for _ in 0..<3 {
            await #expect(throws: RouterClientError.badPasswordRepeated) {
                try await client.markSmsRead(ip: "192.168.8.1", id: "10")
            }
        }
        #expect(loginPostCount == 1)
    }

    @Test("verifyGatewayAndOptionalAuth blocks repeated identical wrong password locally and allows new password")
    func explicitPasswordRepeatedBlockAndRemainingAttempts() async throws {
        let transport = MockTransport()
        let creds = InMemoryCredentialStore()
        var loginPostCount = 0
        let ld = "NONCE_LD_99"
        let expectedRightDigest = ZteCrypto.loginPasswordDigest(password: "right_pass", ld: ld)

        transport.handler = { req in
            let q = req.url?.query ?? ""
            if req.httpMethod == "GET" {
                if q.contains("model_name") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","loginfo":"no","login_lock_time":"0","psw_fail_num_str":"5"}"#)
                }
                if q.contains("psw_fail_num_str,login_lock_time") {
                    return (200, #"{"psw_fail_num_str":"4","login_lock_time":"0"}"#)
                }
                if q.contains("cmd=LD") {
                    return (200, #"{"LD":"\#(ld)"}"#)
                }
            } else if req.httpMethod == "POST" {
                let body = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if body.contains("goformId=LOGIN") {
                    loginPostCount += 1
                    if body.contains("password=\(expectedRightDigest)") {
                        return (200, #"{"result":"0"}"#)
                    }
                    return (200, #"{"result":"3"}"#)
                }
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds)

        // 1st wrong password sends LOGIN once and reports 4 remaining attempts
        await #expect(throws: RouterClientError.badPassword(remainingAttempts: 4)) {
            _ = try await client.verifyGatewayAndOptionalAuth(ip: "192.168.8.1", explicitPassword: "wrong_1")
        }
        #expect(loginPostCount == 1)
        #expect(RouterClientError.badPassword(remainingAttempts: 4).errorDescription == "后台管理密码错误（剩余 4 次尝试机会）")
        #expect(RouterClientError.badPassword(remainingAttempts: nil).errorDescription == "后台管理密码错误，请核对后重试")

        // 2nd & 3rd calls with SAME wrong password throw `.badPasswordRepeated` with 0 additional LOGIN POSTs
        await #expect(throws: RouterClientError.badPasswordRepeated) {
            _ = try await client.verifyGatewayAndOptionalAuth(ip: "192.168.8.1", explicitPassword: "wrong_1")
        }
        await #expect(throws: RouterClientError.badPasswordRepeated) {
            _ = try await client.verifyGatewayAndOptionalAuth(ip: "192.168.8.1", explicitPassword: "wrong_1")
        }
        #expect(loginPostCount == 1)

        // Changing password to a new value DOES send LOGIN and succeeds
        _ = try await client.verifyGatewayAndOptionalAuth(ip: "192.168.8.1", explicitPassword: "right_pass")
        #expect(loginPostCount == 2)
    }

    @Test("MiFiViewModel preserves password spaces, keeps Settings test errors out of toastText, and clears feedback")
    @MainActor
    func viewModelPasswordSpacesAndFeedbackIsolation() async throws {
        let suiteName = "com.mifibar.tests.vm.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let transport = MockTransport()
        let creds = InMemoryCredentialStore()
        let ld = "LD_SPACE_TEST"
        let spacedPassword = "  spaced pass  "
        let expectedSpacedDigest = ZteCrypto.loginPasswordDigest(password: spacedPassword, ld: ld)

        transport.handler = { req in
            let q = req.url?.query ?? ""
            if req.httpMethod == "GET" {
                if q.contains("model_name") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","loginfo":"no","login_lock_time":"0","psw_fail_num_str":"5"}"#)
                }
                if q.contains("psw_fail_num_str,login_lock_time") {
                    return (200, #"{"psw_fail_num_str":"4","login_lock_time":"0"}"#)
                }
                if q.contains("cmd=LD") {
                    return (200, #"{"LD":"\#(ld)"}"#)
                }
            } else if req.httpMethod == "POST" {
                let body = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if body.contains("goformId=LOGIN") {
                    if body.contains("password=\(expectedSpacedDigest)") {
                        return (200, #"{"result":"0"}"#)
                    }
                    return (200, #"{"result":"3"}"#)
                }
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")
        let monitor = GatewayRouteMonitor(routerIPsOverride: { [] }, reachableOverride: { _ in true })
        let vm = MiFiViewModel(defaults: defs, credentials: creds, routerClient: client, ledgerStore: ledger, routeMonitor: monitor)

        // 1. Failing `saveAndTestConnection` sets `connectionFeedbackText` (error) WITHOUT polluting `toastText`
        let failOk = await vm.saveAndTestConnection(gatewayIP: "192.168.8.1", password: "wrong_pwd")
        #expect(failOk == false)
        #expect(vm.connectionFeedbackIsError == true)
        #expect(vm.connectionFeedbackText == "后台管理密码错误（剩余 4 次尝试机会）")
        #expect(vm.toastText == nil)

        // 1b. Missing password on write triggers 3.0s bottom toast with `toastShowsOpenSettings == true`, and opening Settings auto-clears it
        let missingDelOk = await vm.deleteSms(SmsItem(id: "1", number: "10001", body: "hi", displayTime: "12:00", rawDate: "", tag: .read, otpCode: nil))
        #expect(missingDelOk == false)
        #expect(vm.toastText == "请先填写后台管理密码")
        #expect(vm.toastShowsOpenSettings == true)
        #expect(vm.lastToastDurationSeconds == 3.0)
        vm.isSettingsOpen = true
        #expect(vm.toastText == nil)
        #expect(vm.toastShowsOpenSettings == false)
        vm.isSettingsOpen = false
        vm.showToast("已删除短信")
        #expect(vm.lastToastDurationSeconds == 2.6)
        vm.toastText = nil

        // 2. Repeated wrong password in `saveAndTestConnection` shows repeated-block message, still no `toastText`
        let repeatOk = await vm.saveAndTestConnection(gatewayIP: "192.168.8.1", password: "wrong_pwd")
        #expect(repeatOk == false)
        #expect(vm.connectionFeedbackIsError == true)
        #expect(vm.connectionFeedbackText?.contains("已自动拦截") == true)
        #expect(vm.toastText == nil)

        // 3. Password with leading/trailing spaces (plus trailing newline) preserves spaces intact
        let passOk = await vm.saveAndTestConnection(gatewayIP: "192.168.8.1", password: spacedPassword + "\n")
        #expect(passOk == true)
        #expect(creds.readPassword(for: "192.168.8.1") == spacedPassword)
        #expect(vm.connectionFeedbackIsError == false)
        #expect(vm.connectionFeedbackText == "密码验证通过并已保存")

        // 4. `clearSavedPassword()` clears saved credential and `connectionFeedbackText` (and supports explicit `targetIP`)
        try creds.savePassword("other_pwd", for: "192.168.0.1")
        vm.clearSavedPassword(for: " 192.168.0.1 ")
        #expect(creds.readPassword(for: "192.168.0.1") == nil)
        #expect(creds.readPassword(for: "192.168.8.1") == spacedPassword)

        vm.clearSavedPassword()
        #expect(creds.readPassword(for: "192.168.8.1") == nil)
        #expect(vm.connectionFeedbackText == nil)
    }

    @Test("MiFiViewModel smooths same-cell 5G RRC-Idle drops, resets on cell change, and keeps steady footer empty")
    @MainActor
    func viewModelSameCellIdleCarryForwardAndFooter() async throws {
        let suiteName = "com.mifibar.tests.rrc.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let transport = MockTransport()
        let creds = InMemoryCredentialStore()
        var currentOverviewJSON = """
        {
          "model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28",
          "sim_slot":"12","network_type":"5G","ppp_status":"ipv4_ipv6_connected",
          "Nr_bands":"1","Nr_band_widths":"40000","Nr_ca_status":"on","Nr_s_cell_bands":"78",
          "Nr_fcn":"428910","Nr_cell_id":"1234567890",
          "Nr_pci":"100","nr_rsrp":"-92","Nr_snr":"8","nr_rsrq":"-12"
        }
        """

        transport.handler = { req in
            let q = req.url?.query ?? ""
            if q.contains("network_information") {
                return (200, currentOverviewJSON)
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")
        let monitor = GatewayRouteMonitor(routerIPsOverride: { [] }, reachableOverride: { _ in true })
        let vm = MiFiViewModel(defaults: defs, credentials: creds, routerClient: client, ledgerStore: ledger, routeMonitor: monitor)

        #expect(vm.footerStatusText == "未连接到设备")
        vm.isConnecting = true
        #expect(vm.footerStatusText == "正在同步…")

        // Poll 1: RRC Connected with active CA (`N1+N78 · 40MHz`) captures bandwidth, PCI, SINR, RSRQ
        await vm.refreshNow()
        #expect(vm.isOnline == true)
        #expect(vm.footerStatusText == "")
        #expect(vm.snapshot?.topPillText == "5G SA · N1")
        #expect(vm.snapshot?.bandSummary == "N1+N78 · 40MHz")
        #expect(vm.snapshot?.pciText == "PCI 100")
        #expect(vm.snapshot?.sinr == 8)
        #expect(vm.snapshot?.rsrq == -12)

        // Poll 2: Same cell drops into 5G RRC Idle (`Nr_ca_status == ""` strips deactivated `+N78`, while keeping `40MHz`, `PCI 100`, `SINR`, `RSRQ`)
        currentOverviewJSON = """
        {
          "model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28",
          "sim_slot":"12","network_type":"5G","ppp_status":"ipv4_ipv6_connected",
          "Nr_bands":"","Nr_band_widths":"","Nr_ca_status":"","Nr_s_cell_bands":"78",
          "Nr_fcn":"428910","Nr_cell_id":"1234567890",
          "Nr_pci":"","Nr_signal_strength":"-95","Nr_snr":"","nr_rsrp":"","nr_rsrq":""
        }
        """
        await vm.refreshNow()
        #expect(vm.snapshot?.topPillText == "5G SA · N1")
        #expect(vm.snapshot?.bandSummary == "N1 · 40MHz")
        #expect(vm.snapshot?.pciText == "PCI 100")
        #expect(vm.snapshot?.rsrp == -95)
        #expect(vm.snapshot?.sinr == 8)
        #expect(vm.snapshot?.rsrq == -12)

        // Poll 3: Reselection to a NEW N78 cell in RRC Idle -> MUST NOT leak old N1 cell's 40MHz, PCI 100, or SINR!
        currentOverviewJSON = """
        {
          "model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28",
          "sim_slot":"12","network_type":"5G","ppp_status":"ipv4_ipv6_connected",
          "Nr_bands":"","Nr_band_widths":"","Nr_fcn":"627264","Nr_cell_id":"9988776655",
          "Nr_pci":"","Nr_signal_strength":"-89","Nr_snr":"","nr_rsrp":"","nr_rsrq":""
        }
        """
        await vm.refreshNow()
        #expect(vm.snapshot?.topPillText == "5G SA · N78")
        #expect(vm.snapshot?.bandSummary == "N78")
        #expect(vm.snapshot?.pciText == "PCI —")
        #expect(vm.snapshot?.rsrp == -89)
        #expect(vm.snapshot?.sinr == nil)
        #expect(vm.snapshot?.rsrq == nil)
    }

    @Test("MiFiViewModel.switchSim immediately anchors new SIM in TrafficLedgerStore even when !isPopoverOpen")
    @MainActor
    func viewModelSwitchSimAnchorsLedgerWhenPopoverClosed() async throws {
        let suiteName = "com.mifibar.tests.switchAnchor.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let transport = MockTransport()
        let creds = InMemoryCredentialStore(initial: ["192.168.0.1": "admin123"])
        let giB: UInt64 = 1_073_741_824
        var activeSlot = "12"
        var activeIccid = "89860300000000000001"
        var currentRxBytes: UInt64 = 2 * giB
        var modemPollTicks = 0

        transport.handler = { req in
            let q = req.url?.query ?? ""
            if req.httpMethod == "GET" {
                if q.contains("network_information") {
                    return (200, """
                    {
                      "model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28",
                      "is_support_psim":"1","is_support_esim_ct":"1","is_support_esim_cu":"1",
                      "sim_slot":"\(activeSlot)","sim_iccid":"\(activeIccid)",
                      "mc_modem_main_state":"modem_init_complete",
                      "network_type":"5G","ppp_status":"ipv4_ipv6_connected",
                      "flux_monthly_rx_bytes":\(currentRxBytes),"flux_monthly_tx_bytes":0,"flux_monthly_time":1000
                    }
                    """)
                }
                if q.contains("model_name") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","loginfo":"no","login_lock_time":"0","psw_fail_num_str":"5"}"#)
                }
                if q.contains("cmd=LD") { return (200, #"{"LD":"LD_SW"}"#) }
                if q.contains("cmd=RD") { return (200, #"{"RD":"RD_SW"}"#) }
                if q.contains("switch_sim_result") { return (200, #"{"switch_sim_result":"0"}"#) }
                if q.contains("mc_modem_main_state,sim_slot") {
                    modemPollTicks += 1
                    if modemPollTicks == 1 {
                        // Transient stale slot/empty state on first tick right after mux must be tolerated
                        return (200, #"{"mc_modem_main_state":"modem_sim_undetected","sim_slot":"12"}"#)
                    }
                    return (200, #"{"mc_modem_main_state":"modem_init_complete","sim_slot":"\#(activeSlot)"}"#)
                }
            } else if req.httpMethod == "POST" {
                let body = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if body.contains("goformId=LOGIN") { return (200, #"{"result":"0"}"#) }
                if body.contains("goformId=SET_SIM_SLOT") {
                    if body.contains("sim_slot=2") {
                        activeSlot = "2"
                        activeIccid = "89860100000000000003"
                    } else {
                        activeSlot = "1"
                        activeIccid = "89861100000000000002"
                    }
                    return (200, #"{"result":"success"}"#)
                }
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds, pollSleepNs: 5_000_000)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")
        let monitor = GatewayRouteMonitor(routerIPsOverride: { ["192.168.0.1"] }, reachableOverride: { _ in true })
        let vm = MiFiViewModel(defaults: defs, credentials: creds, routerClient: client, ledgerStore: ledger, routeMonitor: monitor)

        // Initial poll while popover remains closed (`!vm.isPopoverOpen`)
        await vm.refreshNow()
        #expect(vm.isPopoverOpen == false)
        #expect(vm.snapshot?.activeSim == .sim2)
        #expect(vm.preferredQuotaSim == .sim2)
        #expect(abs(vm.trafficSummary(for: .sim2).usedGB - 2.0) < 0.001)

        // Switch to Telecom eSIM while `!isPopoverOpen` -> must clear `switchingTargetSim` BEFORE `refreshNow()` and anchor ledger!
        let switched = await vm.switchSim(to: .esimCT)
        #expect(switched == true)
        #expect(vm.isPopoverOpen == false)
        #expect(vm.switchingTargetSim == nil)
        #expect(vm.snapshot?.activeSim == .esimCT)
        #expect(vm.preferredQuotaSim == .esimCT)
        #expect(ledger.lastActiveSim == .esimCT)
        #expect(abs(vm.trafficSummary(for: .esimCT).usedGB - 0.0) < 0.001)

        // Subsequent +1 GiB traffic on `.esimCT` adds +1 GiB (proving `lastRawBytes` was anchored at 2 GiB during `switchSim`)
        currentRxBytes = 3 * giB
        await vm.refreshNow()
        #expect(abs(vm.trafficSummary(for: .esimCT).usedGB - 1.0) < 0.001)
        #expect(abs(vm.trafficSummary(for: .sim2).usedGB - 2.0) < 0.001)

        // Closing popover mid-`switchSim` (or during `refreshAfterWrite`) must NOT abort post-write overview & new-SIM ledger anchor!
        vm.popoverDidOpen()
        let openSwitchTask = Task { await vm.switchSim(to: .esimCU) }
        try await waitUntil { vm.switchingTargetSim == .esimCU }
        vm.popoverDidClose()
        let switchedWhileClosing = await openSwitchTask.value
        #expect(switchedWhileClosing == true)
        #expect(vm.snapshot?.activeSim == .esimCU)
        #expect(ledger.lastActiveSim == .esimCU)
        #expect(abs(vm.trafficSummary(for: .esimCU).usedGB - 0.0) < 0.001)
    }

    private final class RouterListBox: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String]
        init(_ items: [String]) { self.items = items }
        func get() -> [String] { lock.withLock { items } }
        func set(_ newItems: [String]) { lock.withLock { items = newItems } }
    }

    @Test("Factory default 192.168.0.1 gateway, zero-packet MU3356 auto-discovery, non-MU3356 rejection & manual pin")
    @MainActor
    func gatewayDefaultAndAutoDiscovery() async throws {
        let suiteName = "com.mifibar.tests.gw.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let transport = MockTransport()
        let creds = InMemoryCredentialStore()
        let routerBox = RouterListBox(["192.168.31.1"])

        transport.handler = { req in
            let host = req.url?.host ?? ""
            let q = req.url?.query ?? ""
            if host == "192.168.31.1" {
                // Home router (not MU3356)
                return (200, #"{"model_name":"AX3000"}"#)
            }
            if host == "192.168.8.1" {
                if req.httpMethod == "GET" {
                    if q.contains("cmd=LD") { return (200, #"{"LD":"LD1"}"#) }
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","loginfo":"no","login_lock_time":"0","psw_fail_num_str":"5","sim_slot":"12","network_type":"5G","ppp_status":"ipv4_ipv6_connected"}"#)
                } else {
                    return (200, #"{"result":"0"}"#)
                }
            }
            throw URLError(.cannotConnectToHost)
        }

        let monitor = GatewayRouteMonitor(
            routerIPsOverride: { routerBox.get() },
            reachableOverride: { ip in routerBox.get().contains(ip) }
        )
        let client = RouterClient(transport: transport, credentials: creds)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")
        let vm = MiFiViewModel(defaults: defs, credentials: creds, routerClient: client, ledgerStore: ledger, routeMonitor: monitor)
        vm.startMonitoring()

        // 1. Fresh install defaults to factory `192.168.0.1` and stays `isOnTargetNetwork == false` on home Wi-Fi (`192.168.31.1`)
        #expect(vm.gatewayIP == "192.168.0.1")
        #expect(vm.isOnTargetNetwork == false)

        // 2. Non-MU3356 active router (`192.168.31.1`) is rejected; `gatewayIP` remains `192.168.0.1`
        await vm.refreshNow()
        #expect(vm.isOnline == false)
        #expect(vm.gatewayIP == "192.168.0.1")

        // 3. Connecting to an F50 Pro on custom subnet `192.168.8.1` auto-discovers and persists `192.168.8.1`
        routerBox.set(["192.168.8.1"])
        await vm.refreshNow()
        #expect(vm.isOnline == true)
        #expect(vm.gatewayIP == "192.168.8.1")
        #expect(defs.string(forKey: "com.mifibar.pref.gatewayIP") == "192.168.8.1")

        // 4. Saving only password on the current IP does NOT disable future subnet auto-discovery
        let pwdOk = await vm.saveAndTestConnection(gatewayIP: "192.168.8.1", password: "admin")
        #expect(pwdOk == true)
        #expect(defs.bool(forKey: "com.mifibar.pref.gatewayManuallyPinned") == false)

        // 5. Explicit IP change in Settings clears stale old-gateway snapshot on failure and pins `gatewayManuallyPinned`
        let pinFail = await vm.saveAndTestConnection(gatewayIP: "192.168.0.1", password: nil)
        #expect(pinFail == false)
        #expect(vm.gatewayIP == "192.168.0.1")
        #expect(vm.isOnline == false)
        #expect(vm.snapshot == nil)
        #expect(defs.bool(forKey: "com.mifibar.pref.gatewayManuallyPinned") == true)
        await vm.refreshNow()
        #expect(vm.gatewayIP == "192.168.0.1")
    }

    @Test("Launch at Login and Auto-Hide toggles work independently across all 4 combinations")
    @MainActor
    func independentLaunchAtLoginAndAutoHideToggles() {
        let suiteName = "com.mifibar.tests.automode.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let transport = MockTransport()
        let creds = InMemoryCredentialStore()
        let monitor = GatewayRouteMonitor(routerIPsOverride: { ["192.168.0.1"] }, reachableOverride: { $0 == "192.168.0.1" })
        let loginItems = InMemoryLoginItemController(initialStatus: .enabled)
        let client = RouterClient(transport: transport, credentials: creds)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")

        // 1. `(ON, OFF)`: Launch at Login enabled alone does NOT turn on Auto-Hide
        let vmLoginOnly = MiFiViewModel(
            defaults: defs,
            credentials: creds,
            routerClient: client,
            ledgerStore: ledger,
            routeMonitor: monitor,
            loginItems: loginItems
        )
        #expect(vmLoginOnly.launchAtLogin == true)
        #expect(vmLoginOnly.autoHideWhenDisconnected == false)

        // 2. `(OFF, ON)`: Auto-Hide works standalone even when Launch at Login is OFF
        defs.set(true, forKey: "com.mifibar.pref.autoHide")
        loginItems.setStatus(.notRegistered)
        let vm = MiFiViewModel(
            defaults: defs,
            credentials: creds,
            routerClient: client,
            ledgerStore: ledger,
            routeMonitor: monitor,
            loginItems: loginItems
        )
        #expect(vm.launchAtLogin == false)
        #expect(vm.autoHideWhenDisconnected == true)

        // Turning Auto-Hide OFF and back ON does NOT force Launch at Login ON
        vm.setAutoHide(false)
        #expect(vm.autoHideWhenDisconnected == false)
        #expect(vm.launchAtLogin == false)

        vm.setAutoHide(true)
        #expect(vm.autoHideWhenDisconnected == true)
        #expect(vm.launchAtLogin == false)

        // 3. Read-only DMG / AppTranslocation & `.requiresApproval` only affect `launchAtLogin`, never breaking `autoHide`
        loginItems.simulatedTranslocated = true
        let rev0 = vm.launchAtLoginSyncRevision
        #expect(vm.setLaunchAtLogin(true) == false)
        #expect(vm.launchAtLogin == false)
        #expect(vm.autoHideWhenDisconnected == true)
        #expect(vm.launchAtLoginSyncRevision == rev0 + 1)
        loginItems.simulatedTranslocated = false

        loginItems.postRegisterStatus = .requiresApproval
        #expect(vm.setLaunchAtLogin(true) == false)
        #expect(vm.launchAtLogin == false)
        #expect(vm.needsLoginItemApproval == true)
        #expect(vm.autoHideWhenDisconnected == true)
        #expect(vm.launchAtLoginSyncRevision == rev0 + 2)

        // 4. `(ON, ON)` -> turning OFF `launchAtLogin` (or external System Settings removal) keeps `autoHide` intact
        loginItems.setStatus(.notRegistered)
        loginItems.postRegisterStatus = .enabled
        #expect(vm.setLaunchAtLogin(true) == true)
        #expect(vm.launchAtLogin == true)
        #expect(vm.autoHideWhenDisconnected == true)
        #expect(vm.needsLoginItemApproval == false)

        #expect(vm.setLaunchAtLogin(false) == true)
        #expect(vm.launchAtLogin == false)
        #expect(vm.autoHideWhenDisconnected == true)

        #expect(vm.setLaunchAtLogin(true) == true)
        loginItems.setStatus(.notRegistered)
        vm.syncLaunchAtLoginFromSystem()
        #expect(vm.launchAtLogin == false)
        #expect(vm.autoHideWhenDisconnected == true)
        #expect(defs.bool(forKey: "com.mifibar.pref.autoHide") == true)

        // 5. `dismissLoginItemApprovalBanner()` clears warning and unregisters `.requiresApproval` entry
        loginItems.postRegisterStatus = .requiresApproval
        #expect(vm.setLaunchAtLogin(true) == false)
        #expect(vm.needsLoginItemApproval == true)
        #expect(loginItems.status() == .requiresApproval)
        vm.dismissLoginItemApprovalBanner()
        #expect(vm.needsLoginItemApproval == false)
        #expect(loginItems.status() == .notRegistered)

        // 6. `kSMErrorAlreadyRegistered` (code 12) after ad-hoc update self-heals via `unregister()` + `register()`
        loginItems.setStatus(.notRegistered)
        loginItems.postRegisterStatus = .notRegistered
        loginItems.registerError = NSError(domain: "SMAppServiceErrorDomain", code: 12)
        loginItems.clearErrorOnUnregister = true
        #expect(vm.setLaunchAtLogin(true) == true)
        #expect(vm.launchAtLogin == true)
        #expect(loginItems.status() == .enabled)
    }

    @Test("shouldShowStatusItem grace period, single-shot warm bootstrap & spurious network-event filtering")
    @MainActor
    func statusItemVisibilityGraceAndSpuriousRouteFiltering() async throws {
        let suiteName = "com.mifibar.tests.visibility.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let transport = MockTransport()
        let creds = InMemoryCredentialStore()
        let routerBox = RouterListBox(["192.168.0.1"])
        var failOverview = false

        transport.handler = { req in
            if failOverview {
                throw URLError(.cannotConnectToHost)
            }
            let q = req.url?.query ?? ""
            if q.contains("network_information") {
                return (200, #"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","sim_slot":"12","network_type":"5G","ppp_status":"ipv4_ipv6_connected","Nr_bands":"78","Nr_band_widths":"100000","Nr_fcn":"627264","Nr_cell_id":"100","Nr_pci":"88","nr_rsrp":"-85","Nr_snr":"18"}"#)
            }
            return (200, "{}")
        }

        let monitor = GatewayRouteMonitor(
            routerIPsOverride: { routerBox.get() },
            reachableOverride: { ip in routerBox.get().contains(ip) }
        )
        let client = RouterClient(transport: transport, credentials: creds)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")
        let vm = MiFiViewModel(defaults: defs, credentials: creds, routerClient: client, ledgerStore: ledger, routeMonitor: monitor)
        vm.startMonitoring()

        // Connect once to populate snapshot and RRC-Idle cell cache
        await vm.refreshNow()
        #expect(vm.isOnline == true)
        #expect(vm.hasPollFailedInCurrentEpoch == false)

        // Spurious SCDynamicStore callback (e.g. awdl0/utun) with identical router list & reachability is ignored
        monitor.onNetworkChange?()
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(vm.isOnline == true)
        #expect(vm.isOnTargetNetwork == true)

        // Disconnecting (`routerBox = []`) while popover is open (between 2.5s poll ticks) + closing popover drops `isOnline` to false
        vm.popoverDidOpen()
        try await Task.sleep(nanoseconds: 15_000_000)
        #expect(vm.isOnline == true)
        routerBox.set([])
        monitor.onNetworkChange?()
        try await waitUntil { vm.isOnTargetNetwork == false }
        #expect(vm.isOnline == true)
        vm.popoverDidClose()
        #expect(vm.isOnline == false)

        routerBox.set(["192.168.0.1"])
        monitor.onNetworkChange?()
        try await waitUntil { vm.isOnTargetNetwork == true }
        await vm.refreshNow()
        #expect(vm.isOnline == true)

        // Enable Auto-Hide: visible while on target network; enters 10s grace period on disconnect; turning Auto-Hide OFF cancels grace
        vm.setAutoHide(true)
        #expect(vm.shouldShowStatusItem == true)

        routerBox.set(["192.168.31.1"])
        monitor.onNetworkChange?()
        try await waitUntil { vm.isOnTargetNetwork == false }
        #expect(vm.isOnTargetNetwork == false)
        #expect(vm.shouldShowStatusItem == true) // protected by 10s disconnect grace window

        vm.setAutoHide(false)
        vm.setAutoHide(true)
        #expect(vm.shouldShowStatusItem == false) // grace cancelled, disconnected -> hidden!

        // Reconnecting to `192.168.0.1` shows icon; if `192.168.0.1` fails poll (e.g. non-MU3356 home router),
        // `isInitialBootstrapPending` clears after 1st failed poll and never re-arms on subsequent retries!
        routerBox.set(["192.168.0.1"])
        monitor.onNetworkChange?()
        try await waitUntil { vm.isOnTargetNetwork == true }
        #expect(vm.isOnTargetNetwork == true)
        #expect(vm.shouldShowStatusItem == true)
        #expect(vm.hasPollFailedInCurrentEpoch == false)

        failOverview = true
        vm.popoverDidOpen()
        #expect(vm.isInitialBootstrapPending == true)
        try await waitUntil { vm.isInitialBootstrapPending == false && vm.hasPollFailedInCurrentEpoch == true }
        #expect(vm.isInitialBootstrapPending == false)
        #expect(vm.hasPollFailedInCurrentEpoch == true)

        await vm.refreshNow()
        #expect(vm.isInitialBootstrapPending == false)
        vm.popoverDidClose()
    }

    @Test("Non-B28 MU3356 firmware (e.g. B22 eSIM-only unit) works out of the box for reads and AD-signed writes without manual unlock")
    @MainActor
    func nonBaselineFirmwareWorksOutOfTheBox() async throws {
        let suiteName = "com.mifibar.tests.b22.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let transport = MockTransport()
        let creds = InMemoryCredentialStore(initial: ["192.168.0.1": "admin123"])
        let wa = "F50ProV1.0.0B22"
        let cr = "MU3356V1.0.0B22"
        let rd = "RD_B22_NONCE"
        let expectedAD = ZteCrypto.writeADSignature(waInnerVersion: wa, crVersion: cr, rd: rd)

        transport.handler = { req in
            let q = req.url?.query ?? ""
            if req.httpMethod == "GET" {
                if q.contains("network_information") {
                    return (200, """
                    {
                      "model_name":"MU3356","wa_inner_version":"\(wa)","cr_version":"\(cr)",
                      "is_support_psim":"0","is_support_esim_ct":"1","is_support_esim_cu":"1",
                      "sim_slot":"1","network_type":"5G","ppp_status":"ipv4_ipv6_connected"
                    }
                    """)
                }
                if q.contains("model_name") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"\#(wa)","cr_version":"\#(cr)","loginfo":"ok","login_lock_time":"0","psw_fail_num_str":"5"}"#)
                }
                if q.contains("cmd=RD") {
                    return (200, #"{"RD":"\#(rd)"}"#)
                }
            } else if req.httpMethod == "POST" {
                let body = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if body.contains("goformId=EDIT_HOSTNAME") && body.contains("AD=\(expectedAD)") {
                    return (200, #"{"result":"success"}"#)
                }
                return (200, #"{"result":"failure"}"#)
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")
        let monitor = GatewayRouteMonitor(routerIPsOverride: { ["192.168.0.1"] }, reachableOverride: { _ in true })
        let vm = MiFiViewModel(defaults: defs, credentials: creds, routerClient: client, ledgerStore: ledger, routeMonitor: monitor)

        // Fresh install before any local ledger record exists hides `lastOfflineTrafficHint` instead of showing bogus SIM2 0.00 GB
        #expect(vm.lastOfflineTrafficHint == "")

        // Unactivated modem poll (`modem_init_complete` not reached yet) still resolves eSIM-only slots without leaking `.sim2`
        await vm.refreshNow()
        #expect(vm.isOnline == true)
        #expect(vm.isWriteLocked == false)
        #expect(vm.supportedCards == [.esimCT, .esimCU])
        #expect(vm.preferredQuotaSim == .esimCT)
        #expect(vm.trafficSummary(for: nil).cardLabel == "电信 eSIM")
        #expect(vm.lastOfflineTrafficHint == "")

        // Once user calibrates or records usage on a supported eSIM, offline hint reflects that exact card
        vm.calibrateLocalUsage(for: .esimCU, usedGB: 3.25)
        #expect(vm.trafficSummary(for: .esimCU).cycleUsedLabel == "本月已用")
        #expect(vm.toastText == "已将 联通 eSIM 本月已用校准为 3.25 GB")
        #expect(vm.lastOfflineTrafficHint == "上次本地记录：本月已用 3.25 GB（联通 eSIM）")

        // When `resetDay != 1`, cycle wording automatically switches to `本账期已用` to avoid confusion with natural-month totals
        vm.saveLocalQuota(for: .esimCU, quotaGB: 100, resetDay: 15)
        vm.calibrateLocalUsage(for: .esimCU, usedGB: 5.50)
        #expect(vm.trafficSummary(for: .esimCU).cycleUsedLabel == "本账期已用")
        #expect(vm.toastText == "已将 联通 eSIM 本账期已用校准为 5.50 GB")
        #expect(vm.lastOfflineTrafficHint == "上次本地记录：本账期已用 5.50 GB（联通 eSIM）")

        let dev = ConnectedDevice(
            id: "02:00:5e:10:00:08",
            displayMac: "02:00:5E:10:00:08",
            wireMac: "02:00:5e:10:00:08",
            name: "iPad",
            ip: "192.168.0.22",
            isSelf: false
        )
        let renamed = await vm.renameDevice(dev, to: "My iPad")
        #expect(renamed == true)
        #expect(vm.toastText == "已重命名为「My iPad」")
    }

    @Test("Closing popover mid-poll cancels URLSession cleanly without poisoning isOnline or hasPollFailedInCurrentEpoch")
    @MainActor
    func closingPopoverMidPollPreservesOnlineStatusItemState() async throws {
        let suiteName = "com.mifibar.tests.cancelpoll.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        final class SlowOnSecondOverviewTransport: RouterHTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var overviewCalls = 0
            private var secondOverviewCancelled = false

            func readOverviewCalls() -> Int {
                lock.withLock { overviewCalls }
            }

            func didCancelSecondOverview() -> Bool {
                lock.withLock { secondOverviewCancelled }
            }

            func send(_ request: URLRequest, isWrite: Bool) async throws -> (Data, HTTPURLResponse) {
                let q = request.url?.query ?? ""
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                if q.contains("model_name") && q.contains("multi_data=1") {
                    let callNum: Int = {
                        lock.lock(); defer { lock.unlock() }
                        overviewCalls += 1
                        return overviewCalls
                    }()
                    if callNum >= 2 {
                        do {
                            try await Task.sleep(nanoseconds: 5_000_000_000)
                        } catch {
                            lock.withLock { secondOverviewCancelled = true }
                            throw URLError(.cancelled)
                        }
                    }
                    let json = #"{"model_name":"MU3356","network_type":"5G","ppp_status":"ipv4_connected","network_signalbar":"4","Nr_bands":"1","mc_modem_main_state":"modem_init_complete"}"#
                    return (Data(json.utf8), resp)
                }
                return (Data("{}".utf8), resp)
            }

            func resetCookies() {}
        }

        let transport = SlowOnSecondOverviewTransport()
        let creds = InMemoryCredentialStore()
        let client = RouterClient(transport: transport, credentials: creds)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")
        let monitor = GatewayRouteMonitor(routerIPsOverride: { ["192.168.8.1"] }, reachableOverride: { $0 == "192.168.8.1" })
        defs.set("192.168.8.1", forKey: "com.mifibar.pref.gatewayIP")
        let vm = MiFiViewModel(defaults: defs, credentials: creds, routerClient: client, ledgerStore: ledger, routeMonitor: monitor)
        vm.startMonitoring()

        // First poll establishes online state (`4` signal bars)
        await vm.refreshNow()
        #expect(vm.isOnline == true)
        #expect(vm.hasPollFailedInCurrentEpoch == false)

        // Opening popover starts background poll #2 (which hangs in flight); closing popover cancels it via URLError(.cancelled)
        vm.popoverDidOpen()
        try await waitUntil { transport.readOverviewCalls() >= 2 }
        vm.popoverDidClose()
        try await waitUntil { transport.didCancelSecondOverview() }
        await Task.yield()

        // Menu bar icon must remain online (never poisoned to offline gray by panel-close cancellation!)
        #expect(vm.isOnline == true)
        #expect(vm.hasPollFailedInCurrentEpoch == false)
        #expect(vm.isOnTargetNetwork == true)
    }

    @Test("Batch SMS cleanup selects oldest 20 non-unread messages, skips unread, and posts single semicolon-joined DELETE_SMS")
    @MainActor
    func batchSmsCleanupOldest20AndAllRead() async throws {
        let suiteName = "com.mifibar.tests.batchsms.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }
        defs.set("192.168.8.1", forKey: "com.mifibar.pref.gatewayIP")

        let creds = InMemoryCredentialStore(initial: ["192.168.8.1": "admin"])
        let wa = "F50ProV1.0.0B28"
        let cr = "MU3356V1.0.0B28"
        let rd = "a1b2c3d4"
        let expectedAD = ZteCrypto.writeADSignature(waInnerVersion: wa, crVersion: cr, rd: rd)

        final class DeletedMsgIdCapture: @unchecked Sendable {
            private let lock = NSLock()
            private var lastMsgId: String = ""
            private var lastMarkedReadMsgId: String = ""
            private var deletedSet: Set<String> = []
            private var markedReadSet: Set<String> = []

            func record(_ rawMsgId: String) {
                lock.lock(); defer { lock.unlock() }
                lastMsgId = rawMsgId
                let ids = rawMsgId.split(separator: ";").map(String.init)
                deletedSet.formUnion(ids)
            }
            func recordMarkedRead(_ rawMsgId: String) {
                lock.lock(); defer { lock.unlock() }
                lastMarkedReadMsgId = rawMsgId
                let ids = rawMsgId.split(separator: ";").map(String.init)
                markedReadSet.formUnion(ids)
            }
            func getLastMsgId() -> String {
                lock.lock(); defer { lock.unlock() }
                return lastMsgId
            }
            func getLastMarkedReadMsgId() -> String {
                lock.lock(); defer { lock.unlock() }
                return lastMarkedReadMsgId
            }
            func isDeleted(_ id: String) -> Bool {
                lock.lock(); defer { lock.unlock() }
                return deletedSet.contains(id)
            }
            func isMarkedRead(_ id: String) -> Bool {
                lock.lock(); defer { lock.unlock() }
                return markedReadSet.contains(id)
            }
            func deletedCount() -> Int {
                lock.lock(); defer { lock.unlock() }
                return deletedSet.count
            }
        }
        let capture = DeletedMsgIdCapture()

        let transport = MockTransport()
        transport.handler = { req in
            let q = req.url?.query ?? ""
            if req.httpMethod == "GET" {
                if q.contains("loginfo") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"\#(wa)","cr_version":"\#(cr)","loginfo":"ok","login_lock_time":"0","psw_fail_num_str":"5"}"#)
                }
                if q.contains("model_name") && q.contains("multi_data=1") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"\#(wa)","cr_version":"\#(cr)","network_type":"5G","ppp_status":"ipv4_connected","sms_unread_num":2,"mc_modem_main_state":"modem_init_complete"}"#)
                }
                if q.contains("cmd=sms_data_total") {
                    // 25 read/sent messages (IDs 1..25) + 2 unread messages (IDs 26, 27, plus an old unread ID 3!)
                    var entries: [String] = []
                    for id in 1...27 {
                        if capture.isDeleted("\(id)") { continue }
                        let isInitiallyUnread = (id == 3 || id == 27)
                        let tag = (isInitiallyUnread && !capture.isMarkedRead("\(id)")) ? 1 : (id % 5 == 0 ? 2 : 0)
                        let hexBody = SmsComposerHelper.encodeUnicodeHex("Msg-\(id)")
                        entries.append(#"{"id":"\#(id)","number":"10001","content":"\#(hexBody)","date":"26,12,01,12,00,00,+32","tag":"\#(tag)"}"#)
                    }
                    return (200, #"{"messages":[\#(entries.joined(separator: ","))]}"#)
                }
                if q.contains("cmd=sms_capacity_info") {
                    let rem = 27 - capture.deletedCount()
                    return (200, #"{"sms_nv_total":150,"sms_nv_rev_total":\#(rem),"sms_nv_send_total":0,"sms_nv_draftbox_total":0}"#)
                }
                if q.contains("cmd=RD") {
                    return (200, #"{"RD":"\#(rd)"}"#)
                }
                if q.contains("cmd=sms_cmd_status_info") {
                    return (200, #"{"sms_cmd_status_result":"3"}"#)
                }
            } else if req.httpMethod == "POST" {
                let body = req.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if body.contains("goformId=DELETE_SMS") && body.contains("AD=\(expectedAD)") {
                    if let comp = URLComponents(string: "http://localhost?\(body)"),
                       let msgId = comp.queryItems?.first(where: { $0.name == "msg_id" })?.value {
                        capture.record(msgId)
                        return (200, #"{"result":"success"}"#)
                    }
                }
                if body.contains("goformId=SET_MSG_READ") && body.contains("AD=\(expectedAD)") && body.contains("tag=0") {
                    if let comp = URLComponents(string: "http://localhost?\(body)"),
                       let msgId = comp.queryItems?.first(where: { $0.name == "msg_id" })?.value {
                        capture.recordMarkedRead(msgId)
                        return (200, #"{"result":"success"}"#)
                    }
                }
                return (200, #"{"result":"failure"}"#)
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds, pollSleepNs: 1_000_000)
        let ledger = TrafficLedgerStore(defaults: defs, storageKey: "ledger")
        let monitor = GatewayRouteMonitor(routerIPsOverride: { ["192.168.8.1"] }, reachableOverride: { _ in true })
        let vm = MiFiViewModel(defaults: defs, credentials: creds, routerClient: client, ledgerStore: ledger, routeMonitor: monitor)

        await vm.refreshNow()
        #expect(vm.smsItems.count == 27)
        #expect(vm.smsUsedCount == 27)
        #expect(vm.smsTotalCapacity == 150)
        #expect(vm.nonUnreadSmsItems.count == 25)

        // Oldest 20 non-unread must skip unread ID 3 and pick the 20 oldest read/sent IDs (1,2,4..21)!
        let oldest20 = vm.oldestNonUnreadSmsItems(limit: 20)
        #expect(oldest20.count == 20)
        #expect(!oldest20.contains(where: { $0.id == "3" || $0.id == "27" }))
        #expect(oldest20.contains(where: { $0.id == "1" }))
        #expect(oldest20.contains(where: { $0.id == "21" }))
        #expect(!oldest20.contains(where: { $0.id == "22" }))

        let ok = await vm.deleteSmsBatch(oldest20)
        #expect(ok == true)
        #expect(capture.getLastMsgId().hasSuffix(";"))
        #expect(vm.smsItems.count == 7)
        #expect(vm.smsUsedCount == 7)
        // Both unread messages (ID 3 and ID 27) + newest 5 read messages (22..26) remain intact
        let remainingUnreadIds = vm.smsItems.filter { $0.tag == SmsTag.unread }.map { $0.id }.sorted()
        #expect(remainingUnreadIds == ["27", "3"])

        // Direct guard inside `deleteSmsBatch`: passing unread items directly must also skip unread messages
        let unreadOnly = vm.smsItems.filter { $0.tag == SmsTag.unread }
        #expect(unreadOnly.count == 2)
        let skippedUnreadOk = await vm.deleteSmsBatch(unreadOnly)
        #expect(skippedUnreadOk == true)
        #expect(vm.smsItems.count == 7)

        // Batch mark-all-read marks both remaining unread messages as read in a single SET_MSG_READ request
        let markedOk = await vm.markAllSmsRead()
        #expect(markedOk == true)
        #expect(capture.getLastMarkedReadMsgId() == "27;3;")
        #expect(vm.unreadSmsItems.isEmpty)
        #expect(vm.snapshot?.unreadSmsCount == 0)

        // Uninitialized empty-string / zero SMS capacity payloads fall back safely without 0/1 false full alerts
        #expect(TelemetryParser.parseSmsCapacity(data: Data(#"{}"#.utf8)) == nil)
        #expect(TelemetryParser.parseSmsCapacity(data: Data(#"{"sms_nv_total":"","sms_nv_rev_total":""}"#.utf8)) == nil)
        let zeroTotalCap = TelemetryParser.parseSmsCapacity(data: Data(#"{"sms_nv_total":"0","sms_nv_rev_total":"0","sms_nv_send_total":"0"}"#.utf8))
        #expect(zeroTotalCap?.used == 0)
        #expect(zeroTotalCap?.total == 150)

        // Local quota rounds to 0.1 GB so stored value always matches 1-decimal display
        vm.saveLocalQuota(for: .sim1, quotaGB: 12.25, resetDay: 1)
        #expect(abs(vm.trafficSummary(for: .sim1).quotaGB - 12.3) < 0.0001)
    }

    // MARK: - 14. In-App Self-Updater (SemVer, Multi-Source Failover, SHA-256 Gate & Write-Lock Guard)

    @Test("SemanticVersion normalizes v-prefix and trailing zeros while rejecting prereleases")
    func semanticVersionComparisonAndPrereleaseRejection() {
        #expect(SemanticVersion("v1.0.1") == SemanticVersion("1.0.1"))
        #expect(SemanticVersion("1.1") == SemanticVersion("1.1.0"))
        #expect(SemanticVersion("1.0.2")! > SemanticVersion("1.0.1")!)
        #expect(SemanticVersion("1.1.0")! > SemanticVersion("1.0.9")!)
        #expect(SemanticVersion("2.0.0")! > SemanticVersion("1.99.99")!)
        #expect(SemanticVersion("v1.1.0-beta.1") == nil)
        #expect(SemanticVersion("1.0.0+build2") == nil)
        #expect(SemanticVersion("") == nil)
        #expect(SemanticVersion("1..0") == nil)
    }

    @Test("AppUpdater handles multi-source fallback, SHA-256 mismatch rejection, read-only fallback, and write-lock guard")
    @MainActor
    func appUpdaterFallbackChecksumAndWriteLock() async throws {
        final class MockUpdaterTransport: UpdaterHTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            var getHandler: ((URL) throws -> (Int, Data))?
            var downloadHandler: ((URL, URL) throws -> Int)?

            func getData(from url: URL, accept: String?) async throws -> (Data, HTTPURLResponse) {
                let handler = lock.withLock { getHandler }
                guard let handler else { throw AppUpdateError.networkFailed("unconfigured") }
                let (code, data) = try handler(url)
                let resp = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (data, resp)
            }

            func downloadFile(
                from url: URL,
                to destinationURL: URL,
                onProgress: @escaping @Sendable (Double) -> Void
            ) async throws -> HTTPURLResponse {
                let handler = lock.withLock { downloadHandler }
                guard let handler else { throw AppUpdateError.networkFailed("unconfigured") }
                onProgress(0.5)
                let code = try handler(url, destinationURL)
                onProgress(1.0)
                return HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
            }
        }

        final class MockUpdateEnvironment: UpdateEnvironmentProviding, @unchecked Sendable {
            let currentVersion: String
            let currentBundleID: String = "com.mifibar.app"
            let currentBundleURL: URL = URL(fileURLWithPath: "/Applications/MiFiBar.app")
            var writable: Bool = true
            private(set) var launchedStagingDirs: [URL] = []
            private(set) var terminateCalledCount: Int = 0

            init(currentVersion: String = "1.0.1") {
                self.currentVersion = currentVersion
            }

            var canUpdateInPlace: Bool { writable }

            @MainActor
            func terminateCurrentApp() {
                terminateCalledCount += 1
            }

            func launchDetachedSwapAndRelaunch(stagedAppURL: URL, targetAppURL: URL, stagingDirectory: URL) throws {
                launchedStagingDirs.append(stagingDirectory)
                // Clean up staging directory immediately in test since no shell process runs
                try? FileManager.default.removeItem(at: stagingDirectory)
            }
        }

        struct MockPackageVerifier: BundlePackageVerifying {
            func unpackAndVerify(
                zipURL: URL,
                stagingDirectory: URL,
                expectedBundleID: String,
                expectedVersion: String
            ) throws -> URL {
                let appDir = stagingDirectory.appendingPathComponent("unpacked/MiFiBar.app", isDirectory: true)
                try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
                return appDir
            }
        }

        let validZipBytes = Data("MIFIBAR-FAKE-UNIVERSAL-ZIP-BINARY-V102".utf8)
        let validShaHex = SHA256.hash(data: validZipBytes).map { String(format: "%02x", $0) }.joined()
        let wrongShaHex = String(repeating: "a", count: 64)

        let updTransport = MockUpdaterTransport()
        let env = MockUpdateEnvironment(currentVersion: "1.0.1")
        let primaryGitHub = GitHubReleaseSource(owner: "xxooioo", repo: "MiFiBar")
        let backupMirror = StaticManifestUpdateSource(
            name: "BackupMirror",
            manifestURL: URL(string: "https://mirror.example.com/mifibar/latest.json")!
        )

        // 1. Same version returns `.upToDate("1.0.1")`
        updTransport.getHandler = { url in
            if url.host == "api.github.com" {
                let json = """
                {
                  "tag_name": "v1.0.1",
                  "html_url": "https://github.com/xxooioo/MiFiBar/releases/tag/v1.0.1",
                  "body": "Notes",
                  "assets": [{
                    "name": "MiFiBar-v1.0.1-macOS-universal.zip",
                    "size": \(validZipBytes.count),
                    "digest": "sha256:\(validShaHex)",
                    "browser_download_url": "https://github.com/xxooioo/MiFiBar/releases/download/v1.0.1/MiFiBar.zip"
                  }]
                }
                """
                return (200, Data(json.utf8))
            }
            throw AppUpdateError.networkFailed("unreachable")
        }

        let suiteName = "com.mifibar.tests.updater.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let updater = AppUpdater(
            sources: [primaryGitHub, backupMirror],
            transport: updTransport,
            verifier: MockPackageVerifier(),
            environment: env
        )
        let vm = MiFiViewModel(
            defaults: defs,
            credentials: InMemoryCredentialStore(),
            routerClient: RouterClient(transport: MockTransport(), credentials: InMemoryCredentialStore()),
            ledgerStore: TrafficLedgerStore(defaults: defs, storageKey: "ledger"),
            routeMonitor: GatewayRouteMonitor(routerIPsOverride: { [] }, reachableOverride: { _ in false }),
            appUpdater: updater
        )

        await vm.checkForUpdates()
        #expect(vm.updateState == .upToDate(checkedVersion: "1.0.1"))

        // 2. Primary GitHub check fails -> automatically falls back to `BackupMirror` and finds v1.0.2
        updTransport.getHandler = { url in
            if url.host == "api.github.com" {
                throw AppUpdateError.networkFailed("GitHub timeout")
            }
            let manifest = """
            {
              "tag_name": "v1.0.2",
              "release_notes": "1. 新增应用内一键更新\\nFull Changelog: https://example.com",
              "html_url": "https://github.com/xxooioo/MiFiBar/releases/tag/v1.0.2",
              "zip_url": "https://mirror.example.com/mifibar/MiFiBar-v1.0.2.zip",
              "sha256": "\(wrongShaHex)",
              "size": \(validZipBytes.count)
            }
            """
            return (200, Data(manifest.utf8))
        }

        await vm.checkForUpdates()
        guard case .available(let badHashRelease) = vm.updateState else {
            Issue.record("Expected .available(v1.0.2), got \(vm.updateState)")
            return
        }
        #expect(badHashRelease.version == "1.0.2")
        #expect(!badHashRelease.releaseNotes.contains("Full Changelog"))

        // 3. `isWriteLocked` blocks installation without losing `.available` state
        vm.isWriteBusy = true
        await vm.installAvailableUpdate()
        #expect(vm.updateState == .available(badHashRelease))
        #expect(vm.toastText?.contains("正在执行") == true)
        vm.isWriteBusy = false

        // 4. Read-only bundle location (`canUpdateInPlace == false`) degrades cleanly with `fallbackRelease` intact
        env.writable = false
        await vm.installAvailableUpdate()
        if case .failed(_, let fallback) = vm.updateState {
            #expect(fallback?.version == "1.0.2")
        } else {
            Issue.record("Expected .failed on non-writable bundle")
        }
        env.writable = true

        // 5. SHA-256 mismatch strictly aborts before swap/terminate
        updTransport.downloadHandler = { _, dest in
            try validZipBytes.write(to: dest)
            return 200
        }
        await vm.installAvailableUpdate()
        if case .failed(let errMsg, let fallback) = vm.updateState {
            #expect(errMsg.contains("SHA-256"))
            #expect(fallback?.version == "1.0.2")
        } else {
            Issue.record("Expected SHA-256 mismatch failure")
        }
        #expect(env.launchedStagingDirs.isEmpty)
        #expect(env.terminateCalledCount == 0)

        // 6. Primary GitHub check succeeds, primary `.zip` download fails -> lazily falls back to `BackupMirror` `.zip`, passes SHA-256 & installs!
        updTransport.getHandler = { url in
            if url.host == "api.github.com" {
                let json = """
                {
                  "tag_name": "v1.0.2",
                  "html_url": "https://github.com/xxooioo/MiFiBar/releases/tag/v1.0.2",
                  "body": "Update notes",
                  "assets": [
                    {
                      "name": "MiFiBar-v1.0.2-macOS-universal.dmg",
                      "size": 2400000,
                      "browser_download_url": "https://objects.githubusercontent.com/MiFiBar-v1.0.2.dmg"
                    },
                    {
                      "name": "MiFiBar-v1.0.2-macOS-universal.zip",
                      "size": \(validZipBytes.count),
                      "digest": "sha256:\(validShaHex)",
                      "browser_download_url": "https://objects.githubusercontent.com/MiFiBar-v1.0.2.zip"
                    },
                    {
                      "name": "MiFiBar-v1.0.2-macOS-universal.zip.sha256",
                      "size": 102,
                      "browser_download_url": "https://objects.githubusercontent.com/MiFiBar-v1.0.2.zip.sha256"
                    }
                  ]
                }
                """
                return (200, Data(json.utf8))
            }
            let manifest = """
            {
              "tag_name": "v1.0.2",
              "release_notes": "Update notes",
              "html_url": "https://github.com/xxooioo/MiFiBar/releases/tag/v1.0.2",
              "zip_url": "https://mirror.example.com/mifibar/MiFiBar-v1.0.2.zip",
              "sha256": "\(validShaHex)",
              "size": \(validZipBytes.count)
            }
            """
            return (200, Data(manifest.utf8))
        }
        updTransport.downloadHandler = { url, dest in
            if url.host == "objects.githubusercontent.com" {
                throw AppUpdateError.networkFailed("CDN blocked")
            }
            try validZipBytes.write(to: dest)
            return 200
        }

        await vm.checkForUpdates()
        await vm.installAvailableUpdate()
        #expect(env.launchedStagingDirs.count == 1)
        #expect(env.terminateCalledCount == 1)
    }

    @Test("Auto-check updates defaults to OFF, checks once per app launch + every 24 hours, ignores offline errors, and lights gear badge")
    @MainActor
    func autoCheckUpdatesLaunchAnd24HourThrottleSilentFailureAndBadgePromotion() async throws {
        final class CountingFeedTransport: UpdaterHTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private(set) var requestCount: Int = 0
            var mode: Mode = .offline

            enum Mode {
                case offline
                case upToDate
                case available(tag: String)
            }

            func getData(from url: URL, accept: String?) async throws -> (Data, HTTPURLResponse) {
                let currentMode: Mode = lock.withLock {
                    requestCount += 1
                    return mode
                }
                switch currentMode {
                case .offline:
                    throw AppUpdateError.networkFailed("offline")
                case .upToDate:
                    let json = """
                    {
                      "tag_name": "v1.0.3",
                      "release_notes": "",
                      "html_url": "https://cnb.cool/xxooioo/MiFiBar/-/releases/tag/v1.0.3",
                      "zip_url": "https://cnb.cool/xxooioo/MiFiBar/-/git/raw/releases/MiFiBar-macOS-universal.zip",
                      "sha256": "\(String(repeating: "b", count: 64))",
                      "size": 100
                    }
                    """
                    let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                    return (Data(json.utf8), resp)
                case .available(let tag):
                    let json = """
                    {
                      "tag_name": "\(tag)",
                      "release_notes": "New release",
                      "html_url": "https://cnb.cool/xxooioo/MiFiBar/-/releases/tag/\(tag)",
                      "zip_url": "https://cnb.cool/xxooioo/MiFiBar/-/git/raw/releases/MiFiBar-macOS-universal.zip",
                      "sha256": "\(String(repeating: "b", count: 64))",
                      "size": 100
                    }
                    """
                    let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                    return (Data(json.utf8), resp)
                }
            }

            func downloadFile(
                from url: URL,
                to destinationURL: URL,
                onProgress: @escaping @Sendable (Double) -> Void
            ) async throws -> HTTPURLResponse {
                throw AppUpdateError.networkFailed("unused")
            }
        }

        struct FixedEnv: UpdateEnvironmentProviding {
            let currentVersion: String = "1.0.3"
            let currentBundleID: String = "com.mifibar.app"
            let currentBundleURL: URL = URL(fileURLWithPath: "/Volumes/MiFiBar/MiFiBar.app")
            let canUpdateInPlace: Bool = false
            @MainActor func terminateCurrentApp() {}
            func launchDetachedSwapAndRelaunch(stagedAppURL: URL, targetAppURL: URL, stagingDirectory: URL) throws {}
        }

        final class ClockBox: @unchecked Sendable {
            private let lock = NSLock()
            private var now: Date
            init(_ start: Date) { self.now = start }
            func get() -> Date { lock.withLock { now } }
            func advance(_ sec: TimeInterval) { lock.withLock { now = now.addingTimeInterval(sec) } }
        }

        let suiteName = "com.mifibar.tests.autoupdate.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        let clock = ClockBox(Date(timeIntervalSince1970: 1_800_000_000))
        let feedTransport = CountingFeedTransport()
        let source = StaticManifestUpdateSource(
            name: "CNB",
            manifestURL: URL(string: "https://cnb.cool/xxooioo/MiFiBar/-/git/raw/releases/latest.json")!
        )
        let updater = AppUpdater(sources: [source], transport: feedTransport, environment: FixedEnv())

        let vm = MiFiViewModel(
            defaults: defs,
            credentials: InMemoryCredentialStore(),
            routerClient: RouterClient(transport: MockTransport(), credentials: InMemoryCredentialStore()),
            ledgerStore: TrafficLedgerStore(defaults: defs, storageKey: "ledger"),
            routeMonitor: GatewayRouteMonitor(routerIPsOverride: { [] }, reachableOverride: { _ in false }),
            appUpdater: updater,
            nowProvider: { clock.get() }
        )

        // 1. Default OFF: opening popover triggers 0 update checks
        #expect(vm.autoCheckUpdates == false)
        #expect(vm.hasAvailableUpdateBadge == false)
        vm.popoverDidOpen()
        try await Task.sleep(nanoseconds: 25_000_000)
        vm.popoverDidClose()
        #expect(feedTransport.requestCount == 0)

        // 2. Flipping ON while offline fails silently (stays `.idle`, never shows error state or toast)
        feedTransport.mode = .offline
        vm.setAutoCheckUpdates(true)
        #expect(vm.autoCheckUpdates == true)
        #expect(defs.bool(forKey: "com.mifibar.pref.autoCheckUpdates") == true)
        try await waitUntil { feedTransport.requestCount == 1 && !vm.isAutoUpdateCheckInFlight }
        #expect(feedTransport.requestCount == 1)
        #expect(vm.updateState == .idle)
        #expect(vm.toastText == nil)

        // 3. Coming online (> 60s after silent failure) and opening popover records 24h timestamp while staying `.idle` when up-to-date
        clock.advance(65)
        feedTransport.mode = .upToDate
        vm.popoverDidOpen()
        try await waitUntil { feedTransport.requestCount == 2 && !vm.isAutoUpdateCheckInFlight }
        vm.popoverDidClose()
        #expect(feedTransport.requestCount == 2)
        #expect(vm.updateState == .idle)
        #expect(vm.hasAvailableUpdateBadge == false)

        // 4. Within 24h window in the SAME app process (12h and 23h 59m later): opening popover makes 0 network requests
        clock.advance(12 * 3600)
        feedTransport.mode = .available(tag: "v1.0.4")
        vm.popoverDidOpen()
        try await Task.sleep(nanoseconds: 25_000_000)
        vm.popoverDidClose()
        #expect(feedTransport.requestCount == 2)
        #expect(vm.hasAvailableUpdateBadge == false)

        clock.advance(12 * 3600 - 60)
        vm.popoverDidOpen()
        try await Task.sleep(nanoseconds: 25_000_000)
        vm.popoverDidClose()
        #expect(feedTransport.requestCount == 2)
        #expect(vm.hasAvailableUpdateBadge == false)

        // 5. Once >= 24h has elapsed in the same process: silent check discovers v1.0.4 and lights gear badge
        clock.advance(120)
        vm.popoverDidOpen()
        try await waitUntil { feedTransport.requestCount == 3 && !vm.isAutoUpdateCheckInFlight && vm.hasAvailableUpdateBadge }
        vm.popoverDidClose()
        #expect(feedTransport.requestCount == 3)
        #expect(vm.hasAvailableUpdateBadge == true)

        // 5b. Launching a NEW app process (`vmRelaunch.startMonitoring()`) only 30 minutes later (< 24h!) still checks once on launch,
        //     and subsequent `popoverDidOpen()` in that new process stays throttled for 24h.
        clock.advance(30 * 60)
        feedTransport.mode = .upToDate
        let vmRelaunch = MiFiViewModel(
            defaults: defs,
            credentials: InMemoryCredentialStore(),
            routerClient: RouterClient(transport: MockTransport(), credentials: InMemoryCredentialStore()),
            ledgerStore: TrafficLedgerStore(defaults: defs, storageKey: "ledger"),
            routeMonitor: GatewayRouteMonitor(routerIPsOverride: { [] }, reachableOverride: { _ in false }),
            appUpdater: AppUpdater(sources: [source], transport: feedTransport, environment: FixedEnv()),
            nowProvider: { clock.get() }
        )
        #expect(vmRelaunch.autoCheckUpdates == true)
        vmRelaunch.startMonitoring()
        try await waitUntil { feedTransport.requestCount == 4 && !vmRelaunch.isAutoUpdateCheckInFlight }
        #expect(feedTransport.requestCount == 4)
        clock.advance(3600)
        vmRelaunch.popoverDidOpen()
        try await Task.sleep(nanoseconds: 25_000_000)
        vmRelaunch.popoverDidClose()
        #expect(feedTransport.requestCount == 4)
        vmRelaunch.setAutoCheckUpdates(false)

        // 6. Failed install on a discovered update keeps `hasAvailableUpdateBadge == true`
        await vm.installAvailableUpdate()
        #expect(vm.hasAvailableUpdateBadge == true)

        vm.setAutoCheckUpdates(false)
        #expect(vm.autoCheckUpdates == false)

        // 7. GitHubReleaseSource prefers `macOS` `.zip` asset in multi-platform releases
        struct MultiPlatformGitHubTransport: UpdaterHTTPTransport {
            func getData(from url: URL, accept: String?) async throws -> (Data, HTTPURLResponse) {
                let json = """
                {
                  "tag_name": "v1.1.0",
                  "body": "Dual platform release",
                  "html_url": "https://github.com/xxooioo/MiFiBar/releases/tag/v1.1.0",
                  "draft": false,
                  "prerelease": false,
                  "assets": [
                    {"name": "MiFiBar-Windows-x64.zip", "size": 3000000, "digest": "sha256:\(String(repeating: "1", count: 64))", "browser_download_url": "https://example.com/win.zip"},
                    {"name": "MiFiBar-macOS-universal.zip", "size": 2000000, "digest": "sha256:\(String(repeating: "2", count: 64))", "browser_download_url": "https://example.com/mac.zip"}
                  ]
                }
                """
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (Data(json.utf8), resp)
            }
            func downloadFile(from url: URL, to destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) async throws -> HTTPURLResponse {
                throw AppUpdateError.networkFailed("unused")
            }
        }
        let multiRel = try await GitHubReleaseSource().fetchLatestRelease(using: MultiPlatformGitHubTransport())
        #expect(multiRel.zipDownloadURLs == [URL(string: "https://example.com/mac.zip")!])
        #expect(multiRel.inlineSHA256Hex == String(repeating: "2", count: 64))
    }

    // MARK: - 9. Regression Tests for Ledger Edge Cases, Strict ACL, Single-Flight Poll & Write-Lock

    @Test("Ledger cross-month quota edit on inactive card, missing-bytes reset reanchor, and pre-configured eSIM first connect")
    @MainActor
    func ledgerEdgeCasesRegression() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let giB: UInt64 = 1_073_741_824

        // Case 1: Inactive card used 8 GiB last month; editing quota in new month must stay 0 GiB (never resurrect 8 GiB)
        do {
            let suite = "com.mifibar.tests.crossMonthQuota.\(UUID().uuidString)"
            let defs = UserDefaults(suiteName: suite)!
            defer { defs.removePersistentDomain(forName: suite) }

            let nov15 = cal.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 10))!
            let dec2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!
            let store = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal)

            store.ingestReading(
                sim: .sim1, iccid: "89860100000000000111", modemMainState: "modem_init_complete",
                isSwitchingSim: false, rxBytes: 8 * giB, txBytes: 0, monthlyTimeSeconds: 1000, now: nov15
            )
            #expect(abs(store.summary(for: .sim1, now: dec2).usedGB - 0.0) < 0.001)

            store.saveQuota(for: .sim1, quotaGB: 100, resetDay: 1, now: dec2)
            #expect(abs(store.summary(for: .sim1, now: dec2).usedGB - 0.0) < 0.001)
            #expect(store.summary(for: .sim1, now: dec2).quotaGB == 100)
        }

        // Case 2: Pre-configuring quota on built-in eSIM before first-ever connection imports router's initial 8 GiB (matching physical SIM)
        do {
            let suite = "com.mifibar.tests.preconfigEsim.\(UUID().uuidString)"
            let defs = UserDefaults(suiteName: suite)!
            defer { defs.removePersistentDomain(forName: suite) }

            let dec2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!
            let store = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal)

            store.saveQuota(for: .esimCT, quotaGB: 200, resetDay: 1, now: dec2)
            store.ingestReading(
                sim: .esimCT, iccid: "", modemMainState: "modem_init_complete",
                isSwitchingSim: false, rxBytes: 8 * giB, txBytes: 0, monthlyTimeSeconds: 500, now: dec2
            )
            #expect(abs(store.summary(for: .esimCT, now: dec2).usedGB - 8.0) < 0.001)
            #expect(store.summary(for: .esimCT, now: dec2).quotaGB == 200)
        }

        // Case 3: Online active card temporarily missing `flux_monthly_rx_bytes` during `resetLocalUsage` reanchors on next valid poll
        do {
            let suite = "com.mifibar.tests.missingRxReset.\(UUID().uuidString)"
            let defs = UserDefaults(suiteName: suite)!
            defer { defs.removePersistentDomain(forName: suite) }

            final class MutableJSONBox: @unchecked Sendable {
                private let lock = NSLock()
                private var json: String
                init(_ json: String) { self.json = json }
                func get() -> String { lock.withLock { json } }
                func set(_ newVal: String) { lock.withLock { json = newVal } }
            }

            let box = MutableJSONBox("""
            {"model_name":"MU3356","sim_slot":"1","mc_modem_main_state":"modem_init_complete","flux_monthly_rx_bytes":\(10 * giB),"flux_monthly_tx_bytes":0,"flux_monthly_time":2000}
            """)
            let transport = MockTransport()
            transport.handler = { _ in (200, box.get()) }
            let vm = MiFiViewModel(
                defaults: defs,
                credentials: InMemoryCredentialStore(),
                routerClient: RouterClient(transport: transport, credentials: InMemoryCredentialStore()),
                ledgerStore: TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal),
                routeMonitor: GatewayRouteMonitor(routerIPsOverride: { ["192.168.0.1"] }, reachableOverride: { _ in true })
            )

            await vm.refreshNow()
            #expect(abs(vm.trafficSummary(for: .esimCT).usedGB - 10.0) < 0.001)

            // Transient poll omits `flux_monthly_rx_bytes` -> `hasValidDeviceRawBytes == false`
            box.set(#"{"model_name":"MU3356","sim_slot":"1","mc_modem_main_state":"modem_init_complete","flux_monthly_tx_bytes":0,"flux_monthly_time":2003}"#)
            await vm.refreshNow()
            #expect(vm.snapshot?.hasValidDeviceRawBytes == false)

            // User clicks Reset to 0 while rx is missing; next poll restores 10 GiB -> must stay 0.0 GiB!
            vm.resetLocalUsage(for: .esimCT)
            #expect(abs(vm.trafficSummary(for: .esimCT).usedGB - 0.0) < 0.001)

            box.set("""
            {"model_name":"MU3356","sim_slot":"1","mc_modem_main_state":"modem_init_complete","flux_monthly_rx_bytes":\(10 * giB),"flux_monthly_tx_bytes":0,"flux_monthly_time":2006}
            """)
            await vm.refreshNow()
            #expect(abs(vm.trafficSummary(for: .esimCT).usedGB - 0.0) < 0.001)
        }
    }

    @Test("Incomplete ACL payload aborts block/unblock, unknown SMS tags resist bulk deletion, and sendSms preserves newly edited draft")
    @MainActor
    func strictAclSmsUnknownTagAndDraftPreservation() async throws {
        // 1. Unknown or missing SMS tags decode to `.unknown` and are excluded from bulk deletion
        let b64 = Data("系统通知".utf8).base64EncodedString()
        let smsJSON = """
        {"messages":[
          {"id":"1","number":"10001","content":"\(b64)","date":"26,12,01,10,00,00,+0800","tag":"0"},
          {"id":"2","number":"10001","content":"\(b64)","date":"26,12,01,10,01,00,+0800","tag":"9"},
          {"id":"3","number":"10001","content":"\(b64)","date":"26,12,01,10,02,00,+0800"}
        ]}
        """.data(using: .utf8)!
        let parsedSms = TelemetryParser.parseSmsList(data: smsJSON)
        #expect(parsedSms.count == 3)
        #expect(parsedSms.first(where: { $0.id == "2" })?.tag == .unknown)
        #expect(parsedSms.first(where: { $0.id == "3" })?.tag == .unknown)
        #expect(parsedSms.filter { $0.tag.isBatchDeletable }.map(\.id) == ["1"])

        // 2. Incomplete `{}` HTTP 200 on `queryDeviceAccessControlList` aborts `blockDevice` & `unblockDevice` without POSTing `setDeviceAccessControlList`
        let suite = "com.mifibar.tests.strictAcl.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suite)!
        defer { defs.removePersistentDomain(forName: suite) }

        let statusPollLock = NSLock()
        var smsStatusPollCount = 0
        let transport = MockTransport()
        let creds = InMemoryCredentialStore(initial: ["192.168.0.1": "admin123"])
        transport.handler = { req in
            let q = req.url?.query ?? ""
            if req.httpMethod == "GET" {
                if q.contains("queryDeviceAccessControlList") {
                    return (200, "{}")
                }
                if q.contains("network_information") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","sim_slot":"12","mc_modem_main_state":"modem_init_complete"}"#)
                }
                if q.contains("model_name") {
                    return (200, #"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","loginfo":"ok","login_lock_time":"0","psw_fail_num_str":"5"}"#)
                }
                if q.contains("cmd=RD") { return (200, #"{"RD":"RD_1"}"#) }
                if q.contains("sms_cmd_status_info") {
                    let count = statusPollLock.withLock { () -> Int in
                        smsStatusPollCount += 1
                        return smsStatusPollCount
                    }
                    // Hold in-progress (`"1"`) until at least 2 status polls so test can deterministically edit draft mid-send
                    let code = count < 2 ? "1" : "3"
                    return (200, #"{"sms_cmd_status_result":"\#(code)"}"#)
                }
            } else if req.httpMethod == "POST" {
                return (200, #"{"result":"success"}"#)
            }
            return (200, "{}")
        }

        let client = RouterClient(transport: transport, credentials: creds, pollSleepNs: 20_000_000)
        let targetDev = ConnectedDevice(
            id: "02:00:5e:10:00:55", displayMac: "02:00:5E:10:00:55", wireMac: "02:00:5e:10:00:55",
            name: "Guest", ip: "192.168.0.55", isSelf: false
        )
        await #expect(throws: RouterClientError.self) {
            try await client.blockDevice(
                ip: "192.168.0.1", device: targetDev, userIpAddr: "192.168.0.10",
                localIdentity: LocalNetworkIdentity(ipv4Addresses: ["192.168.0.10"], macAddressesLower: ["02:00:5e:10:00:01"])
            )
        }
        await #expect(throws: RouterClientError.self) {
            try await client.unblockDevice(ip: "192.168.0.1", wireMac: "02:00:5e:10:00:55")
        }
        #expect(!transport.recordedRequests.contains(where: { $0.body.contains("setDeviceAccessControlList") }))

        // 3. `sendSms` preserves any new draft typed while waiting for send confirmation
        let vm = MiFiViewModel(
            defaults: defs,
            credentials: creds,
            routerClient: client,
            ledgerStore: TrafficLedgerStore(defaults: defs, storageKey: "ledger"),
            routeMonitor: GatewayRouteMonitor(routerIPsOverride: { ["192.168.0.1"] }, reachableOverride: { _ in true })
        )
        await vm.refreshNow()
        vm.smsDraftRecipient = "10001"
        vm.smsDraftBody = "CXLL"

        let sendTask = Task {
            await vm.sendSms(to: "10001", body: "CXLL")
        }
        try await waitUntil { vm.isWriteLocked }
        vm.smsDraftBody = "新编辑的第二条草稿"
        let sentOk = await sendTask.value
        #expect(sentOk == true)
        #expect(vm.smsDraftRecipient == "")
        #expect(vm.smsDraftBody == "新编辑的第二条草稿")
    }

    @Test("Concurrent refreshes coalesce cleanly, closing popover dispatches zero trailing detail GETs, and saveAndTestConnection holds write lock")
    @MainActor
    func singleFlightRefreshCloseZeroTrailingGetsAndCredentialWriteLock() async throws {
        let suite = "com.mifibar.tests.singleFlightClose.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suite)!
        defer { defs.removePersistentDomain(forName: suite) }

        final class ControlledTransport: RouterHTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var overviewCount = 0
            private var detailGetCountAfterClose = 0
            private var isClosedFlag = false
            private var allowOverviewFinish = false
            private var enteredSaveGet = false
            private var allowSaveFinish = false

            func readOverviewCount() -> Int {
                lock.withLock { overviewCount }
            }

            func readDetailGetCountAfterClose() -> Int {
                lock.withLock { detailGetCountAfterClose }
            }

            func hasEnteredSaveGet() -> Bool {
                lock.withLock { enteredSaveGet }
            }

            func markClosed() {
                lock.withLock {
                    isClosedFlag = true
                    allowOverviewFinish = true
                }
            }

            func releaseSaveGate() {
                lock.withLock { allowSaveFinish = true }
            }

            func send(_ request: URLRequest, isWrite: Bool) async throws -> (Data, HTTPURLResponse) {
                let q = request.url?.query ?? ""
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!

                if q.contains("network_information") {
                    lock.withLock { overviewCount += 1 }
                    while !lock.withLock({ allowOverviewFinish }) {
                        try await Task.sleep(nanoseconds: 2_000_000)
                    }
                    let giB: UInt64 = 1_073_741_824
                    return (Data("""
                    {"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","sim_slot":"12","sim_iccid":"89860300000000000088","mc_modem_main_state":"modem_init_complete","flux_monthly_rx_bytes":\(10 * giB),"flux_monthly_tx_bytes":0,"flux_monthly_time":1000,"sms_unread_num":"1"}
                    """.utf8), resp)
                }

                if q.contains("hostNameList") || q.contains("queryDeviceAccessControlList") || q.contains("sms_data_total") || q.contains("sms_capacity_info") {
                    lock.withLock {
                        if isClosedFlag {
                            detailGetCountAfterClose += 1
                        }
                    }
                    return (Data("{}".utf8), resp)
                }

                if q.contains("model_name") {
                    lock.withLock { enteredSaveGet = true }
                    while !lock.withLock({ allowSaveFinish }) {
                        try await Task.sleep(nanoseconds: 2_000_000)
                    }
                    return (Data(#"{"model_name":"MU3356","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28","loginfo":"no","login_lock_time":"0","psw_fail_num_str":"5"}"#.utf8), resp)
                }
                if q.contains("cmd=LD") {
                    return (Data(#"{"LD":"LD_LOCK_TEST"}"#.utf8), resp)
                }
                if request.httpMethod == "POST" {
                    return (Data(#"{"result":"0"}"#.utf8), resp)
                }
                return (Data("{}".utf8), resp)
            }

            func resetCookies() {}
        }

        let transport = ControlledTransport()
        let creds = InMemoryCredentialStore(initial: ["192.168.0.1": "admin123"])
        let vm = MiFiViewModel(
            defaults: defs,
            credentials: creds,
            routerClient: RouterClient(transport: transport, credentials: creds),
            ledgerStore: TrafficLedgerStore(defaults: defs, storageKey: "ledger"),
            routeMonitor: GatewayRouteMonitor(routerIPsOverride: { ["192.168.0.1"] }, reachableOverride: { _ in true })
        )

        // 1. Open popover + trigger manual refresh concurrently, then close mid-flight -> 0 trailing detail GETs after close!
        vm.popoverDidOpen()
        let manualTask = Task { await vm.refreshNow() }
        try await waitUntil { transport.readOverviewCount() >= 1 }
        // Give `manualTask` a scheduler turn to enter `performPollCycle` and coalesce onto the active poll
        try await Task.sleep(nanoseconds: 10_000_000)
        #expect(transport.readOverviewCount() == 1)
        transport.markClosed()
        vm.popoverDidClose()
        await manualTask.value
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(transport.readDetailGetCountAfterClose() == 0)

        // 2. While `saveAndTestConnection` is running, `isWriteLocked` is true so `clearSavedPassword` cannot race
        let testConnTask = Task {
            await vm.saveAndTestConnection(gatewayIP: "192.168.0.1", password: "new_password")
        }
        try await waitUntil { vm.isWriteLocked && transport.hasEnteredSaveGet() }
        #expect(vm.isWriteLocked == true)
        vm.clearSavedPassword(for: "192.168.0.1")
        transport.releaseSaveGate()
        // Clear was rejected while write-locked; once `saveAndTestConnection` finishes, `new_password` is cleanly saved
        let saveOk = await testConnTask.value
        #expect(saveOk == true)
        #expect(vm.isWriteLocked == false)
        #expect(creds.readPassword(for: "192.168.0.1") == "new_password")
    }

    @Test("Orthogonal cycle/month/day ledger, custom resetDay=15 decoupling, NVRAM trap guard, timezone & legacy v1.0.6 decode")
    func orthogonalCycleMonthDayLedgerAndRedTeamBoundaries() throws {
        let suiteName = "com.mifibar.tests.orthogonalLedger.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        var calUTC8 = Calendar(identifier: .gregorian)
        calUTC8.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let giB: UInt64 = 1_073_741_824
        let iccid1 = "89860300000000000101"
        let iccid2 = "89860100000000000202"
        let cards: [SimCardOption] = [.sim1, .sim2, .esimCT, .esimCU]

        let nov20 = calUTC8.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12, minute: 0, second: 0))!
        let nov30PreMidnight = calUTC8.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 59, second: 55))!
        let dec1PostMidnight = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 0, minute: 0, second: 2))!
        let dec5Morning = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 9, minute: 0, second: 0))!
        let dec5Afternoon = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 16, minute: 0, second: 0))!
        let dec5Night = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 21, minute: 0, second: 0))!
        let dec6Morning = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 9, minute: 0, second: 30))!
        let dec6MorningPoll2 = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 9, minute: 0, second: 33))!
        let dec6NoonPoll1 = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 12, minute: 5, second: 0))!
        let dec6NoonPoll2 = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 12, minute: 5, second: 3))!
        let dec14PreMidnight = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 23, minute: 59, second: 55))!
        let dec15PostMidnight = calUTC8.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 0, minute: 0, second: 2))!

        let store = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: calUTC8)

        // 1. SIM2 has custom `resetDay = 15`: accumulates 20 GiB in Nov (Nov 20..30)
        store.saveQuota(for: .sim2, quotaGB: 100, resetDay: 15, now: nov20)
        store.ingestReading(
            sim: .sim2, iccid: iccid2, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 20 * giB, txBytes: 0, monthlyTimeSeconds: 10_000, now: nov20
        )
        store.ingestReading(
            sim: .sim2, iccid: iccid2, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 25 * giB, txBytes: 0, monthlyTimeSeconds: 50_000, now: nov30PreMidnight
        )
        #expect(abs(store.summary(for: .sim2, now: nov30PreMidnight).usedGB - 25.0) < 0.001)
        #expect(abs(store.totalCurrentMonthUsedGB(supportedCards: cards, now: nov30PreMidnight) - 25.0) < 0.001)

        // 2. Cross Dec 1 00:00 (`23:59:55 -> 00:00:02`, `+0.25 GiB`):
        //    - SIM2 `本卡流量` (`resetDay = 15`) continues its Nov 15..Dec 14 cycle (`25.25 GiB`)!
        //    - `本月合计` (`1st 00:00`) & `今日合计` (`00:00`) cleanly reset to `0.25 GiB` (zero Nov carryover!).
        store.ingestReading(
            sim: .sim2, iccid: iccid2, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 25 * giB + (giB / 4), txBytes: 0, monthlyTimeSeconds: 50_007, now: dec1PostMidnight
        )
        #expect(abs(store.summary(for: .sim2, now: dec1PostMidnight).usedGB - 25.25) < 0.001)
        #expect(abs(store.totalCurrentMonthUsedGB(supportedCards: cards, now: dec1PostMidnight) - 0.25) < 0.001)
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec1PostMidnight) - 0.25) < 0.001)

        // 3. Multi-card `今日合计` & `本月合计` on Dec 5 across SIM1 (`+0.75 GiB`) + Telecom eSIM (`+0.50 GiB`) = `1.25 GiB` today
        store.ingestReading(
            sim: .sim1, iccid: iccid1, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 26 * giB, txBytes: 0, monthlyTimeSeconds: 60_000, now: dec5Morning
        )
        store.ingestReading(
            sim: .sim1, iccid: iccid1, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 26 * giB + 3 * (giB / 4), txBytes: 0, monthlyTimeSeconds: 70_000, now: dec5Afternoon
        )
        store.ingestReading(
            sim: .esimCT, iccid: "", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 26 * giB + 3 * (giB / 4), txBytes: 0, monthlyTimeSeconds: 70_100, now: dec5Afternoon
        )
        store.ingestReading(
            sim: .esimCT, iccid: "", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 27 * giB + (giB / 4), txBytes: 0, monthlyTimeSeconds: 72_000, now: dec5Night
        )
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec5Night) - 1.25) < 0.001)
        #expect(abs(store.totalCurrentMonthUsedGB(supportedCards: cards, now: dec5Night) - 1.50) < 0.001)

        // 4. Red-team Counterexample 1C: uncheckpointed reset + 0.5 GiB at Dec 5 23:00 (`330s` NVRAM time) observed on Dec 6 09:00
        //    must NOT falsely credit Dec 5's `0.5 GiB` into Dec 6's `今日合计`, whereas a same-day reboot on Dec 6 noon DOES credit!
        store.ingestReading(
            sim: .esimCT, iccid: "", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 330, now: dec6Morning
        )
        store.ingestReading(
            sim: .esimCT, iccid: "", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 333, now: dec6MorningPoll2
        )
        #expect(abs(store.totalCurrentMonthUsedGB(supportedCards: cards, now: dec6MorningPoll2) - 2.00) < 0.001)
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec6MorningPoll2) - 0.00) < 0.001)

        // Same-day zero-start reboot on Dec 6 (`prevSampleAt == dec6MorningPoll2 >= Dec 6 00:00`, `+0.50 GiB` in `60s`) -> credited to Dec 6!
        store.ingestReading(
            sim: .esimCT, iccid: "", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 60, now: dec6NoonPoll1
        )
        store.ingestReading(
            sim: .esimCT, iccid: "", modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: giB / 2, txBytes: 0, monthlyTimeSeconds: 63, now: dec6NoonPoll2
        )
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec6NoonPoll2) - 0.50) < 0.001)
        #expect(abs(store.totalCurrentMonthUsedGB(supportedCards: cards, now: dec6NoonPoll2) - 2.50) < 0.001)

        // 5. Calibration vs Reset: calibrating monthly usage (`1.00 -> 5.20` AND `5.20 -> 4.80`) keeps today's `0.50 GiB` untouched!
        store.calibrateUsage(for: .esimCT, usedGB: 5.20, currentOnlineRawBytes: giB / 2, isCurrentlyActiveCard: true, now: dec6NoonPoll2)
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec6NoonPoll2) - 0.50) < 0.001)
        store.calibrateUsage(for: .esimCT, usedGB: 4.80, currentOnlineRawBytes: giB / 2, isCurrentlyActiveCard: true, now: dec6NoonPoll2)
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec6NoonPoll2) - 0.50) < 0.001)
        store.calibrateUsage(for: .esimCT, usedGB: 0.20, currentOnlineRawBytes: giB / 2, isCurrentlyActiveCard: true, now: dec6NoonPoll2)
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec6NoonPoll2) - 0.20) < 0.001)
        store.resetUsage(for: .esimCT, currentOnlineRawBytes: giB / 2, isCurrentlyActiveCard: true, now: dec6NoonPoll2)
        #expect(store.summary(for: .esimCT, now: dec6NoonPoll2).usedBytes == 0)
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec6NoonPoll2) - 0.00) < 0.001)

        // 6. Cross Dec 15 00:00 (`SIM2` `resetDay = 15`): SIM2 `本卡流量` resets to `0.25 GiB`, while `本月合计` retains Dec 1..14 usage!
        store.ingestReading(
            sim: .sim2, iccid: iccid2, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 10 * giB, txBytes: 0, monthlyTimeSeconds: 1000, now: dec14PreMidnight
        )
        let monthBefore15 = store.totalCurrentMonthUsedGB(supportedCards: cards, now: dec14PreMidnight)
        store.ingestReading(
            sim: .sim2, iccid: iccid2, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 10 * giB + (giB / 4), txBytes: 0, monthlyTimeSeconds: 1007, now: dec15PostMidnight
        )
        #expect(abs(store.summary(for: .sim2, now: dec15PostMidnight).usedGB - 0.25) < 0.001)
        #expect(abs(store.totalTodayUsedGB(supportedCards: cards, now: dec15PostMidnight) - 0.25) < 0.001)
        #expect(abs(store.totalCurrentMonthUsedGB(supportedCards: cards, now: dec15PostMidnight) - (monthBefore15 + 0.25)) < 0.001)

        // 7. Westbound timezone travel (`UTC+8 -> UTC+7` on Dec 15 morning) preserves `0.25 GiB` without false rollover wipe!
        var calUTC7 = Calendar(identifier: .gregorian)
        calUTC7.timeZone = TimeZone(secondsFromGMT: 7 * 3600)!
        let dec15MorningUTC7 = calUTC7.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 0, second: 0))!
        let storeUTC7 = TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: calUTC7)
        #expect(abs(storeUTC7.summary(for: .sim2, now: dec15MorningUTC7).usedGB - 0.25) < 0.001)
        #expect(abs(storeUTC7.totalTodayUsedGB(supportedCards: cards, now: dec15MorningUTC7) - 0.25) < 0.001)

        // 8. Legacy v1.0.6 JSON without `monthlyUsedBytes` / `storedCycleKey` / `storedDayKey` decodes & preserves monthly total
        let cardKey = TrafficLedgerStore.canonicalCardKey(sim: .sim1, iccid: iccid1)!
        let cycleStart = store.billingCycleStart(for: dec5Morning, resetDay: 1)
        let legacyJSON = """
        {
          "lastObservedCardKey": "\(cardKey)",
          "lastActiveSimRaw": "11",
          "slotToCardKey": {"11": "\(cardKey)"},
          "records": {
            "\(cardKey)": {
              "cardKey": "\(cardKey)",
              "simOptionRaw": "11",
              "usedBytes": \(12 * giB),
              "lastRawBytes": \(12 * giB),
              "lastRawTime": 50000,
              "lastSampleAt": \(dec5Morning.timeIntervalSinceReferenceDate),
              "quotaGB": 130,
              "resetDay": 1,
              "storedCycleStart": \(cycleStart.timeIntervalSinceReferenceDate),
              "pendingDropCount": 0,
              "needsReanchor": false
            }
          }
        }
        """.data(using: .utf8)!
        defs.set(legacyJSON, forKey: "legacyLedger")
        let upgradedStore = TrafficLedgerStore(defaults: defs, storageKey: "legacyLedger", calendar: calUTC8)
        #expect(abs(upgradedStore.totalCurrentMonthUsedGB(supportedCards: cards, now: dec5Afternoon) - 12.0) < 0.001)
        #expect(abs(upgradedStore.totalTodayUsedGB(supportedCards: cards, now: dec5Afternoon) - 0.0) < 0.001)

        upgradedStore.ingestReading(
            sim: .sim1, iccid: iccid1, modemMainState: "modem_init_complete",
            isSwitchingSim: false, rxBytes: 12 * giB + (giB / 2), txBytes: 0, monthlyTimeSeconds: 51_000, now: dec5Afternoon
        )
        #expect(abs(upgradedStore.totalCurrentMonthUsedGB(supportedCards: cards, now: dec5Afternoon) - 12.5) < 0.001)
        #expect(abs(upgradedStore.totalTodayUsedGB(supportedCards: cards, now: dec5Afternoon) - 0.5) < 0.001)
    }

    @Test("Background overview sampling: 23:59:55/00:00:02 boundary pair, 2-poll reboot confirm, 0 detail GETs & foreign 192.168.0.1 latch")
    @MainActor
    func backgroundSamplingMidnightPairRebootConfirmAndForeignRouterLatch() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let giB: UInt64 = 1_073_741_824

        // 1. Verify exact `23:59:55` -> `00:00:02` -> next `23:59:55` boundary date progression
        let afternoon = cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 16, minute: 30, second: 0))!
        let b1 = MiFiViewModel.nextMidnightBoundarySampleDate(after: afternoon, calendar: cal)
        #expect(cal.dateComponents([.day, .hour, .minute, .second], from: b1) == DateComponents(day: 5, hour: 23, minute: 59, second: 55))
        let b2 = MiFiViewModel.nextMidnightBoundarySampleDate(after: b1.addingTimeInterval(0.5), calendar: cal)
        #expect(cal.dateComponents([.day, .hour, .minute, .second], from: b2) == DateComponents(day: 6, hour: 0, minute: 0, second: 2))
        let b3 = MiFiViewModel.nextMidnightBoundarySampleDate(after: b2.addingTimeInterval(0.5), calendar: cal)
        #expect(cal.dateComponents([.day, .hour, .minute, .second], from: b3) == DateComponents(day: 6, hour: 23, minute: 59, second: 55))

        let suiteName = "com.mifibar.tests.bgSampling.\(UUID().uuidString)"
        let defs = UserDefaults(suiteName: suiteName)!
        defer { defs.removePersistentDomain(forName: suiteName) }

        final class BgStateBox: @unchecked Sendable {
            private let lock = NSLock()
            var now: Date
            var rxBytes: UInt64
            var monthlyTime: UInt64
            var modelName: String = "MU3356"
            var reachable: Bool = true
            var overviewHits: Int = 0
            var detailHits: Int = 0

            init(now: Date, rxBytes: UInt64, monthlyTime: UInt64) {
                self.now = now
                self.rxBytes = rxBytes
                self.monthlyTime = monthlyTime
            }

            func withState<T>(_ body: (BgStateBox) -> T) -> T {
                lock.withLock { body(self) }
            }
        }

        // Use a past calendar year (`2024 < Date()`) to ensure `armMidnightBoundaryTimer` computes deadline relative to `nowProvider()`
        // rather than real system wall clock (which would otherwise clamp `secondsFromWallNow` to a 50ms spin/race loop).
        let startAt = cal.date(from: DateComponents(year: 2024, month: 12, day: 5, hour: 10, minute: 0, second: 0))!
        #expect(startAt < Date())
        let state = BgStateBox(now: startAt, rxBytes: 10 * giB, monthlyTime: 20_000)

        let transport = MockTransport()
        transport.handler = { req in
            let q = req.url?.query ?? ""
            if q.contains("network_information") {
                return state.withState { s in
                    s.overviewHits += 1
                    return (200, """
                    {
                      "model_name":"\(s.modelName)","wa_inner_version":"F50ProV1.0.0B28","cr_version":"MU3356V1.0.0B28",
                      "sim_slot":"11","sim_iccid":"89860300000000000999","mc_modem_main_state":"modem_init_complete",
                      "network_type":"5G","ppp_status":"ipv4_connected","network_signalbar":"4",
                      "flux_realtime_rx_thrpt":5000000,"flux_realtime_tx_thrpt":1000000,
                      "flux_monthly_rx_bytes":\(s.rxBytes),"flux_monthly_tx_bytes":0,"flux_monthly_time":\(s.monthlyTime)
                    }
                    """)
                }
            }
            if q.contains("hostNameList") || q.contains("queryDeviceAccessControlList") || q.contains("sms_data_total") {
                state.withState { $0.detailHits += 1 }
            }
            return (200, "{}")
        }

        let creds = InMemoryCredentialStore()
        let monitor = GatewayRouteMonitor(
            routerIPsOverride: { state.withState { $0.reachable ? ["192.168.0.1"] : ["192.168.31.1"] } },
            reachableOverride: { ip in state.withState { $0.reachable && ip == "192.168.0.1" } }
        )
        let vm = MiFiViewModel(
            defaults: defs,
            credentials: creds,
            routerClient: RouterClient(transport: transport, credentials: creds),
            ledgerStore: TrafficLedgerStore(defaults: defs, storageKey: "ledger", calendar: cal),
            routeMonitor: monitor,
            backgroundSampling: BackgroundSamplingConfig(
                isEnabled: true,
                periodicInterval: 60.0,
                periodicLeewaySeconds: 1,
                settleDelayNanoseconds: 35_000_000,
                dropConfirmDelayNanoseconds: 15_000_000
            ),
            nowProvider: { state.withState { $0.now } }
        )
        vm.startMonitoring()

        // 2. Unconfigured fresh install sends 0 background packets before first user interaction
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(state.withState { $0.overviewHits } == 0)

        // 3. First foreground refresh establishes history (`10 GiB`); background sampling then runs with 0 detail GETs & cleared speeds
        await vm.refreshNow()
        let hitsAfterInit = state.withState { $0.overviewHits }
        let detailsAfterInit = state.withState { $0.detailHits }

        // Simulate `23:59:55` (+1.5 GiB) -> `00:00:02` (+0.25 GiB) background midnight pair while popover stays closed!
        // First verify that advancing `nowProvider()` to past `targetDate` (`2024-12-05 23:59:55 < Date()`) and posting
        // `.NSCalendarDayChanged` does NOT trigger any 50ms race sample before the ~14h deadline elapses.
        let preMidnight = cal.date(from: DateComponents(year: 2024, month: 12, day: 5, hour: 23, minute: 59, second: 55))!
        #expect(preMidnight < Date())
        state.withState {
            $0.now = preMidnight
            $0.rxBytes = 11 * giB + (giB / 2)
            $0.monthlyTime = 30_000
        }
        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(state.withState { $0.overviewHits } == hitsAfterInit)

        await vm.performBackgroundTrafficSample()
        #expect(vm.snapshot?.downloadMbps == nil)
        #expect(vm.snapshot?.uploadMbps == nil)
        #expect(state.withState { $0.detailHits } == detailsAfterInit)
        #expect(abs(vm.totalTodayTrafficUsedGB - 1.50) < 0.001)
        #expect(abs(vm.totalTrafficUsedGB - 11.50) < 0.001)

        let postMidnight = cal.date(from: DateComponents(year: 2024, month: 12, day: 6, hour: 0, minute: 0, second: 2))!
        state.withState {
            $0.now = postMidnight
            $0.rxBytes = 11 * giB + 3 * (giB / 4)
            $0.monthlyTime = 30_007
        }
        await vm.performBackgroundTrafficSample()
        #expect(abs(vm.totalTodayTrafficUsedGB - 0.25) < 0.001)
        #expect(abs(vm.totalTrafficUsedGB - 11.75) < 0.001)

        // 4. Router power-loss reboot while closed (`0.50 GiB`, `120s`) automatically triggers 2nd confirmation sample!
        let morningReboot = cal.date(from: DateComponents(year: 2024, month: 12, day: 6, hour: 9, minute: 0, second: 0))!
        state.withState {
            $0.now = morningReboot
            $0.rxBytes = giB / 2
            $0.monthlyTime = 120
        }
        await vm.performBackgroundTrafficSample()
        state.withState {
            $0.now = morningReboot.addingTimeInterval(3)
            $0.monthlyTime = 123
        }
        try await waitUntil { abs(vm.totalTodayTrafficUsedGB - 0.75) < 0.001 }
        #expect(abs(vm.totalTodayTrafficUsedGB - 0.75) < 0.001)
        #expect(abs(vm.totalTrafficUsedGB - 12.25) < 0.001)
        #expect(state.withState { $0.overviewHits } > hitsAfterInit)

        // 5. Foreign `192.168.0.1` home router (`model_name != MU3356`) latches after 1 probe and stops further background polls!
        state.withState { $0.reachable = false }
        monitor.onNetworkChange?()
        try await waitUntil { vm.isOnTargetNetwork == false }

        state.withState {
            $0.modelName = "TP-LINK"
            $0.reachable = true
        }
        let hitsBeforeForeign = state.withState { $0.overviewHits }
        monitor.onNetworkChange?()
        try await waitUntil { vm.hasPollFailedInCurrentEpoch == true }
        let hitsAfterLatch = state.withState { $0.overviewHits }
        #expect(hitsAfterLatch == hitsBeforeForeign + 1)

        // Subsequent background sample calls are silenced while on the same foreign gateway epoch
        await vm.performBackgroundTrafficSample()
        #expect(state.withState { $0.overviewHits } == hitsAfterLatch)

        // 6. Opening and closing popover within settle window on a foreign gateway also sets `isForeignGatewayInCurrentEpoch`
        //    so closing the popover dispatches 0 extra background probes!
        state.withState { $0.reachable = false }
        monitor.onNetworkChange?()
        try await waitUntil { vm.isOnTargetNetwork == false }

        state.withState {
            $0.modelName = "TP-LINK"
            $0.reachable = true
        }
        let hitsBeforeFgForeign = state.withState { $0.overviewHits }
        monitor.onNetworkChange?()
        try await waitUntil { vm.isOnTargetNetwork == true }
        vm.popoverDidOpen()
        try await waitUntil { vm.hasPollFailedInCurrentEpoch == true }
        vm.popoverDidClose()
        try await Task.sleep(nanoseconds: 50_000_000)
        await vm.performBackgroundTrafficSample()
        #expect(state.withState { $0.overviewHits } == hitsBeforeFgForeign + 1)
    }
}
