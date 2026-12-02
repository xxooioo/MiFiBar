import Foundation

/// Local anti-reset per-SIM traffic ledger (`1 GB = 1024^3` bytes).
/// Persists strictly in local storage and never writes to the router's Web UI traffic settings.
public final class TrafficLedgerStore {
    public struct CardRecord: Codable, Equatable, Sendable {
        public var cardKey: String
        public var simOptionRaw: String
        public var usedBytes: UInt64
        public var lastRawBytes: UInt64
        public var lastRawTime: UInt64?
        public var lastSampleAt: Date?
        public var quotaGB: Double
        public var resetDay: Int
        public var storedCycleStart: Date
        public var pendingDropCount: Int
        public var pendingDropBytes: UInt64?
        public var pendingDropTime: UInt64?
        public var needsReanchor: Bool
        public var hasPendingQuotaEdit: Bool?
        public var hasPendingUsageEdit: Bool?

        public init(
            cardKey: String,
            simOptionRaw: String,
            usedBytes: UInt64 = 0,
            lastRawBytes: UInt64 = 0,
            lastRawTime: UInt64? = nil,
            lastSampleAt: Date? = nil,
            quotaGB: Double = 0,
            resetDay: Int = 1,
            storedCycleStart: Date,
            pendingDropCount: Int = 0,
            pendingDropBytes: UInt64? = nil,
            pendingDropTime: UInt64? = nil,
            needsReanchor: Bool = false,
            hasPendingQuotaEdit: Bool? = nil,
            hasPendingUsageEdit: Bool? = nil
        ) {
            self.cardKey = cardKey
            self.simOptionRaw = simOptionRaw
            self.usedBytes = usedBytes
            self.lastRawBytes = lastRawBytes
            self.lastRawTime = lastRawTime
            self.lastSampleAt = lastSampleAt
            self.quotaGB = TrafficLedgerStore.sanitizeGB(quotaGB)
            self.resetDay = min(28, max(1, resetDay))
            self.storedCycleStart = storedCycleStart
            self.pendingDropCount = pendingDropCount
            self.pendingDropBytes = pendingDropBytes
            self.pendingDropTime = pendingDropTime
            self.needsReanchor = needsReanchor
            self.hasPendingQuotaEdit = hasPendingQuotaEdit
            self.hasPendingUsageEdit = hasPendingUsageEdit
        }
    }

    public static let maxSupportedGB: Double = 1_048_576.0 // 1 PiB
    private static let maxFreshResetUptimeSeconds: UInt64 = 600 // 10 minutes
    private static let maxZeroStartBytesPerSecond: UInt64 = 134_217_728 // 128 MiB/s (~1.07 Gbps)
    private static let zeroStartBurstAllowanceBytes: UInt64 = 67_108_864 // 64 MiB

    private static func saturatingAdd(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? UInt64.max : sum
    }

    private static func saturatingMultiply(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let (prod, overflow) = a.multipliedReportingOverflow(by: b)
        return overflow ? UInt64.max : prod
    }

    /// Returns `true` only when a confirmed counter drop provably restarted from `0` in a fresh boot/reset window,
    /// preventing partial NVRAM checkpoint rollbacks (e.g. `100 GiB -> 95 GiB -> 96 GiB`) from doubling `usedBytes`.
    private static func isConfirmedZeroStartReset(
        previousRawBytes: UInt64,
        previousRawTime: UInt64?,
        previousSampleAt: Date?,
        firstDropBytes: UInt64,
        firstDropTime: UInt64?,
        confirmedBytes: UInt64,
        confirmedTime: UInt64?,
        now: Date
    ) -> Bool {
        guard let prevTime = previousRawTime,
              let dropTime = firstDropTime,
              let curTime = confirmedTime,
              curTime >= dropTime,
              confirmedBytes >= firstDropBytes else {
            return false
        }

        if let prevAt = previousSampleAt {
            let wallElapsed = now.timeIntervalSince(prevAt)
            if wallElapsed > 0 {
                if Double(curTime) > wallElapsed + 15.0 {
                    return false
                }
            } else if curTime >= prevTime {
                return false
            }
        } else if curTime >= prevTime {
            return false
        }

        guard dropTime <= maxFreshResetUptimeSeconds,
              saturatingMultiply(dropTime, 2) <= prevTime else {
            return false
        }

        let maxPlausibleFromZero = saturatingAdd(
            saturatingMultiply(dropTime, maxZeroStartBytesPerSecond),
            zeroStartBurstAllowanceBytes
        )
        guard firstDropBytes <= maxPlausibleFromZero else {
            return false
        }
        if firstDropBytes >= 1_073_741_824 && saturatingMultiply(firstDropBytes, 2) > previousRawBytes {
            return false
        }

        return true
    }

    private static func sanitizeGB(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(maxSupportedGB, max(0, value))
    }

    private struct PersistedState: Codable {
        var lastObservedCardKey: String?
        var lastActiveSimRaw: String?
        var slotToCardKey: [String: String]
        var records: [String: CardRecord]
    }

    private let defaults: UserDefaults
    private let storageKey: String
    private var calendar: Calendar
    private var state: PersistedState

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.mifibar.trafficLedger.v1",
        calendar: Calendar = .current
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.calendar = calendar
        if let data = defaults.data(forKey: storageKey),
           let loaded = try? JSONDecoder().decode(PersistedState.self, from: data) {
            self.state = loaded
        } else {
            self.state = PersistedState(
                lastObservedCardKey: nil,
                lastActiveSimRaw: nil,
                slotToCardKey: [:],
                records: [:]
            )
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: storageKey)
        }
    }

    // MARK: - Card Key Resolution

    /// Resolves canonical ledger key:
    /// - Built-in eSIM (`0` / `1` / `2`): stable slot key (`slot:0` / `slot:1` / `slot:2`) so profile refresh never orphans quota.
    /// - Physical SIM (`11` / `12`): `iccid:<sha256_prefix16>` when valid ICCID is ready; returns `nil` during transient empty ICCID on init.
    public static func canonicalCardKey(sim: SimCardOption, iccid: String) -> String? {
        switch sim {
        case .esimCM:
            return "slot:0"
        case .esimCT:
            return "slot:1"
        case .esimCU:
            return "slot:2"
        case .sim1, .sim2:
            let trimmed = iccid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 10 else { return nil }
            return "iccid:\(ZteCrypto.shortCardHash(trimmed))"
        }
    }

    private func storageKeyForOption(_ option: SimCardOption) -> String {
        if option.isBuiltInESIM {
            return "slot:\(option.rawValue)"
        }
        if let bound = state.slotToCardKey[option.rawValue] {
            return bound
        }
        return "slot:\(option.rawValue)"
    }

    public func billingCycleStart(for date: Date, resetDay: Int) -> Date {
        let clampedDay = min(28, max(1, resetDay))
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = comps.year, let month = comps.month, let day = comps.day else {
            return date
        }

        var targetComps = DateComponents()
        targetComps.year = year
        targetComps.month = month
        targetComps.day = clampedDay
        targetComps.hour = 0
        targetComps.minute = 0
        targetComps.second = 0

        guard let thisMonthReset = calendar.date(from: targetComps) else {
            return date
        }
        if day >= clampedDay {
            return thisMonthReset
        } else {
            return calendar.date(byAdding: .month, value: -1, to: thisMonthReset) ?? thisMonthReset
        }
    }

    // MARK: - Live Telemetry Ingestion

    public func ingestReading(
        sim: SimCardOption?,
        iccid: String,
        modemMainState: String,
        isSwitchingSim: Bool,
        rxBytes: UInt64?,
        txBytes: UInt64?,
        monthlyTimeSeconds: UInt64?,
        now: Date = Date()
    ) {
        // Gate strictly on ready modem, idle switch state, and valid rx+tx UInt64 values
        guard !isSwitchingSim,
              modemMainState == "modem_init_complete",
              let sim = sim,
              let rx = rxBytes,
              let tx = txBytes,
              let cardKey = Self.canonicalCardKey(sim: sim, iccid: iccid) else {
            return
        }

        let current = rx &+ tx
        let isFirstEverCard = (state.lastObservedCardKey == nil)
        let previousCardKey = state.lastObservedCardKey
        let fallbackSlotKey = "slot:\(sim.rawValue)"

        // Migrate or merge any offline pre-configured quota/calibration on `slot:11` / `slot:12` once real ICCID arrives
        if fallbackSlotKey != cardKey, let preconfig = state.records.removeValue(forKey: fallbackSlotKey) {
            if var existing = state.records[cardKey] {
                if billingCycleStart(for: now, resetDay: existing.resetDay) > existing.storedCycleStart {
                    existing.usedBytes = 0
                }
                if preconfig.hasPendingQuotaEdit == true {
                    existing.quotaGB = preconfig.quotaGB
                    existing.resetDay = preconfig.resetDay
                }
                existing.storedCycleStart = billingCycleStart(for: now, resetDay: existing.resetDay)
                if preconfig.hasPendingUsageEdit == true {
                    if billingCycleStart(for: now, resetDay: preconfig.resetDay) <= preconfig.storedCycleStart {
                        existing.usedBytes = preconfig.usedBytes
                    } else {
                        existing.usedBytes = 0
                    }
                    existing.needsReanchor = true
                }
                existing.hasPendingQuotaEdit = nil
                existing.hasPendingUsageEdit = nil
                state.records[cardKey] = existing
            } else {
                var migrated = preconfig
                migrated.cardKey = cardKey
                let expectedCycle = billingCycleStart(for: now, resetDay: migrated.resetDay)
                if expectedCycle > migrated.storedCycleStart {
                    migrated.usedBytes = 0
                    migrated.storedCycleStart = expectedCycle
                } else if isFirstEverCard && preconfig.hasPendingUsageEdit != true {
                    migrated.usedBytes = current
                }
                migrated.lastRawBytes = current
                migrated.lastRawTime = monthlyTimeSeconds
                migrated.lastSampleAt = now
                migrated.needsReanchor = false
                migrated.pendingDropCount = 0
                migrated.pendingDropBytes = nil
                migrated.pendingDropTime = nil
                migrated.hasPendingQuotaEdit = nil
                migrated.hasPendingUsageEdit = nil
                state.records[cardKey] = migrated
            }
        }

        // If a physical SIM was moved from one physical tray to the other, unbind the old tray slot first
        for (slotRaw, boundKey) in state.slotToCardKey where boundKey == cardKey && slotRaw != sim.rawValue {
            state.slotToCardKey.removeValue(forKey: slotRaw)
        }
        state.slotToCardKey[sim.rawValue] = cardKey
        state.lastActiveSimRaw = sim.rawValue

        guard var record = state.records[cardKey] else {
            let cycleStart = billingCycleStart(for: now, resetDay: 1)
            let initialUsed: UInt64 = isFirstEverCard ? current : 0
            let created = CardRecord(
                cardKey: cardKey,
                simOptionRaw: sim.rawValue,
                usedBytes: initialUsed,
                lastRawBytes: current,
                lastRawTime: monthlyTimeSeconds,
                lastSampleAt: now,
                quotaGB: 0,
                resetDay: 1,
                storedCycleStart: cycleStart,
                pendingDropCount: 0,
                needsReanchor: false
            )
            state.records[cardKey] = created
            state.lastObservedCardKey = cardKey
            persist()
            return
        }

        record.simOptionRaw = sim.rawValue

        // Check forward billing cycle rollover
        let expectedCycle = billingCycleStart(for: now, resetDay: record.resetDay)
        if expectedCycle > record.storedCycleStart {
            record.usedBytes = 0
            record.storedCycleStart = expectedCycle
            record.lastRawBytes = current
            record.lastRawTime = monthlyTimeSeconds
            record.lastSampleAt = now
            record.pendingDropCount = 0
            record.pendingDropBytes = nil
            record.pendingDropTime = nil
            record.needsReanchor = false
            record.hasPendingQuotaEdit = nil
            record.hasPendingUsageEdit = nil
            state.records[cardKey] = record
            state.lastObservedCardKey = cardKey
            persist()
            return
        }

        // Built-in eSIM pre-configured with quota (without usage calibration) before first-ever connection
        // imports the initial device counter consistently with physical SIMs.
        if isFirstEverCard,
           record.hasPendingQuotaEdit == true,
           record.hasPendingUsageEdit != true {
            record.usedBytes = current
        }
        record.hasPendingQuotaEdit = nil
        record.hasPendingUsageEdit = nil

        // Card switch (manual or `dual_sim_smart_switch`) or offline calibration re-anchor: anchor only (`delta = 0`)
        if previousCardKey != cardKey || record.needsReanchor {
            record.lastRawBytes = current
            record.lastRawTime = monthlyTimeSeconds
            record.lastSampleAt = now
            record.pendingDropCount = 0
            record.pendingDropBytes = nil
            record.pendingDropTime = nil
            record.needsReanchor = false
            state.records[cardKey] = record
            state.lastObservedCardKey = cardKey
            persist()
            return
        }

        // Reject transient `0` modem glitch when `flux_monthly_time` did NOT drop
        if current == 0,
           record.lastRawBytes > 0,
           let curTime = monthlyTimeSeconds,
           let prevTime = record.lastRawTime,
           prevTime > 0,
           curTime >= prevTime {
            return
        }

        let timeDropped: Bool = {
            if let curT = monthlyTimeSeconds, let prevT = record.lastRawTime {
                return curT < prevT
            }
            return false
        }()

        if current < record.lastRawBytes || timeDropped {
            let droppedFurther: Bool = {
                guard record.pendingDropCount >= 1 else { return false }
                if let prevDropBytes = record.pendingDropBytes, current < prevDropBytes {
                    return true
                }
                if let curT = monthlyTimeSeconds, let prevDropT = record.pendingDropTime, curT < prevDropT {
                    return true
                }
                return false
            }()

            if record.pendingDropCount == 0 || droppedFurther {
                record.pendingDropCount = 1
                record.pendingDropBytes = current
                record.pendingDropTime = monthlyTimeSeconds
            } else {
                // Confirmed discontinuity across 2 consecutive non-decreasing polls on the new segment:
                // Only accumulate full `current` when provably a fresh zero-start counter reset;
                // for partial NVRAM checkpoint rollbacks (e.g. 100 GiB -> 95 GiB -> 96 GiB),
                // accumulate only the newly observed post-recovery delta (`96 - 95 = 1 GiB`) and re-anchor.
                let firstDropBytes = record.pendingDropBytes ?? current
                let firstDropTime = record.pendingDropTime ?? monthlyTimeSeconds
                let creditBytes: UInt64
                if Self.isConfirmedZeroStartReset(
                    previousRawBytes: record.lastRawBytes,
                    previousRawTime: record.lastRawTime,
                    previousSampleAt: record.lastSampleAt,
                    firstDropBytes: firstDropBytes,
                    firstDropTime: firstDropTime,
                    confirmedBytes: current,
                    confirmedTime: monthlyTimeSeconds,
                    now: now
                ) {
                    creditBytes = current
                } else {
                    creditBytes = current >= firstDropBytes ? (current - firstDropBytes) : 0
                }
                record.usedBytes = Self.saturatingAdd(record.usedBytes, creditBytes)
                record.lastRawBytes = current
                record.lastRawTime = monthlyTimeSeconds
                record.lastSampleAt = now
                record.pendingDropCount = 0
                record.pendingDropBytes = nil
                record.pendingDropTime = nil
            }
        } else {
            let delta = current - record.lastRawBytes
            record.usedBytes = Self.saturatingAdd(record.usedBytes, delta)
            record.lastRawBytes = current
            record.lastRawTime = monthlyTimeSeconds
            record.lastSampleAt = now
            record.pendingDropCount = 0
            record.pendingDropBytes = nil
            record.pendingDropTime = nil
        }

        state.records[cardKey] = record
        state.lastObservedCardKey = cardKey
        persist()
    }

    // MARK: - Queries & Local Mutations

    public var recordedLastActiveSim: SimCardOption? {
        guard let raw = state.lastActiveSimRaw else { return nil }
        return SimCardOption(rawValue: raw)
    }

    public var lastActiveSim: SimCardOption {
        recordedLastActiveSim ?? .sim2
    }

    public func hasRecord(for card: SimCardOption) -> Bool {
        state.records[storageKeyForOption(card)] != nil
    }

    public func summary(
        for card: SimCardOption?,
        liveDeviceRawBytes: UInt64? = nil,
        now: Date = Date()
    ) -> SimTrafficSummary {
        let target = card ?? lastActiveSim
        let key = storageKeyForOption(target)
        if let rec = state.records[key] {
            let expectedCycle = billingCycleStart(for: now, resetDay: rec.resetDay)
            let effectiveUsed: UInt64 = (expectedCycle > rec.storedCycleStart) ? 0 : rec.usedBytes
            let devBytes = liveDeviceRawBytes ?? rec.lastRawBytes
            return SimTrafficSummary(
                cardLabel: target.shortTitle,
                usedBytes: effectiveUsed,
                deviceCounterBytes: devBytes,
                quotaGB: rec.quotaGB,
                resetDay: rec.resetDay
            )
        }
        return SimTrafficSummary(
            cardLabel: target.shortTitle,
            usedBytes: 0,
            deviceCounterBytes: liveDeviceRawBytes ?? 0,
            quotaGB: 0,
            resetDay: 1
        )
    }

    public func saveQuota(for card: SimCardOption, quotaGB: Double, resetDay: Int, now: Date = Date()) {
        let clampedDay = min(28, max(1, resetDay))
        let cleanQuota = Self.sanitizeGB(quotaGB)
        let key = storageKeyForOption(card)
        let newCycle = billingCycleStart(for: now, resetDay: clampedDay)

        if var rec = state.records[key] {
            // Settle any elapsed billing cycle rollover under the previous `resetDay` BEFORE updating `storedCycleStart`,
            // so editing quota on an inactive card in a new month never resurrects last month's `usedBytes`.
            if billingCycleStart(for: now, resetDay: rec.resetDay) > rec.storedCycleStart {
                rec.usedBytes = 0
                rec.pendingDropCount = 0
                rec.pendingDropBytes = nil
                rec.pendingDropTime = nil
                rec.needsReanchor = true
            }
            rec.quotaGB = cleanQuota
            rec.resetDay = clampedDay
            // Preserve `usedBytes` on mid-month resetDay edit
            rec.storedCycleStart = newCycle
            if (key == "slot:\(card.rawValue)" && !card.isBuiltInESIM) || (state.lastObservedCardKey == nil && rec.lastSampleAt == nil) {
                rec.hasPendingQuotaEdit = true
            }
            state.records[key] = rec
        } else {
            state.records[key] = CardRecord(
                cardKey: key,
                simOptionRaw: card.rawValue,
                usedBytes: 0,
                lastRawBytes: 0,
                lastRawTime: nil,
                quotaGB: cleanQuota,
                resetDay: clampedDay,
                storedCycleStart: newCycle,
                pendingDropCount: 0,
                needsReanchor: true,
                hasPendingQuotaEdit: true
            )
        }
        persist()
    }

    public func calibrateUsage(
        for card: SimCardOption,
        usedGB: Double,
        currentOnlineRawBytes: UInt64? = nil,
        isCurrentlyActiveCard: Bool = false,
        now: Date = Date()
    ) {
        let clampedUsed = Self.sanitizeGB(usedGB)
        let targetBytes = UInt64(clampedUsed * SimTrafficSummary.bytesPerGiB)
        let key = storageKeyForOption(card)
        let hasLiveAnchor = isCurrentlyActiveCard && currentOnlineRawBytes != nil

        if var rec = state.records[key] {
            let expectedCycle = billingCycleStart(for: now, resetDay: rec.resetDay)
            if expectedCycle > rec.storedCycleStart {
                rec.storedCycleStart = expectedCycle
            }
            rec.usedBytes = targetBytes
            rec.lastRawTime = nil
            rec.pendingDropCount = 0
            rec.pendingDropBytes = nil
            rec.pendingDropTime = nil
            if let raw = currentOnlineRawBytes, isCurrentlyActiveCard {
                rec.lastRawBytes = raw
                rec.lastSampleAt = now
                rec.needsReanchor = false
                rec.hasPendingQuotaEdit = nil
                rec.hasPendingUsageEdit = nil
            } else {
                rec.lastSampleAt = nil
                rec.needsReanchor = true
                if !card.isBuiltInESIM && key == "slot:\(card.rawValue)" {
                    rec.hasPendingUsageEdit = true
                } else if state.lastObservedCardKey == nil {
                    rec.hasPendingUsageEdit = true
                }
            }
            state.records[key] = rec
        } else {
            let cycleStart = billingCycleStart(for: now, resetDay: 1)
            let raw = isCurrentlyActiveCard ? (currentOnlineRawBytes ?? 0) : 0
            state.records[key] = CardRecord(
                cardKey: key,
                simOptionRaw: card.rawValue,
                usedBytes: targetBytes,
                lastRawBytes: raw,
                lastRawTime: nil,
                lastSampleAt: hasLiveAnchor ? now : nil,
                quotaGB: 0,
                resetDay: 1,
                storedCycleStart: cycleStart,
                pendingDropCount: 0,
                needsReanchor: !hasLiveAnchor,
                hasPendingUsageEdit: !hasLiveAnchor ? true : nil
            )
        }
        persist()
    }

    public func resetUsage(
        for card: SimCardOption,
        currentOnlineRawBytes: UInt64? = nil,
        isCurrentlyActiveCard: Bool = false,
        now: Date = Date()
    ) {
        calibrateUsage(
            for: card,
            usedGB: 0,
            currentOnlineRawBytes: currentOnlineRawBytes,
            isCurrentlyActiveCard: isCurrentlyActiveCard,
            now: now
        )
    }

    public func lastOfflineHint(
        supportedCards: [SimCardOption] = SimCardOption.allCases,
        preferredSim: SimCardOption? = nil,
        now: Date = Date()
    ) -> String {
        let validSlots = supportedCards.isEmpty ? SimCardOption.allCases : supportedCards
        let resolvedCard: SimCardOption? = {
            if let pref = preferredSim, validSlots.contains(pref), hasRecord(for: pref) {
                return pref
            }
            if let last = recordedLastActiveSim, validSlots.contains(last), hasRecord(for: last) {
                return last
            }
            return validSlots.first(where: { hasRecord(for: $0) })
        }()
        guard let target = resolvedCard else { return "" }
        let sum = summary(for: target, liveDeviceRawBytes: nil, now: now)
        return String(format: "上次本地记录：本月已用 %.2f GB（%@）", sum.usedGB, target.shortTitle)
    }

    /// Sums `usedBytes` across the supported SIM slots' deduplicated ledger records (`1 GB = 1024^3` bytes),
    /// ensuring `多卡本月合计` always matches the sum of the visible cards and resets to `0` if all are zeroed.
    public func totalCurrentCycleUsedBytes(
        supportedCards: [SimCardOption] = SimCardOption.allCases,
        now: Date = Date()
    ) -> UInt64 {
        let slots = supportedCards.isEmpty ? SimCardOption.allCases : supportedCards
        let activeKeys = Set(slots.map { storageKeyForOption($0) })
        var total: UInt64 = 0
        for key in activeKeys {
            guard let rec = state.records[key] else { continue }
            let expectedCycle = billingCycleStart(for: now, resetDay: rec.resetDay)
            guard expectedCycle <= rec.storedCycleStart else { continue }
            let (sum, overflow) = total.addingReportingOverflow(rec.usedBytes)
            total = overflow ? UInt64.max : sum
        }
        return total
    }

    public func totalCurrentCycleUsedGB(
        supportedCards: [SimCardOption] = SimCardOption.allCases,
        now: Date = Date()
    ) -> Double {
        Double(totalCurrentCycleUsedBytes(supportedCards: supportedCards, now: now)) / SimTrafficSummary.bytesPerGiB
    }
}
