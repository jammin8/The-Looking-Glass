/// Original, trademark-free identifiers for rare magical manifestations.
public enum RareEventKind: String, Sendable, Codable, Equatable, CaseIterable {
    case luminousApparition
    case woodlandFireflies
    case starlightSnowfall
}

public enum AftermathTraceKind: String, Sendable, Codable, Equatable {
    case luminousPawprints
    case frostFernsOnGlass
    case glowingPollenMotes
}

/// Deterministic opportunity window computed purely from `(worldSeed, blockIndex)`.
/// A single 3-night window opens inside each jittered `blockLengthDays` period (~60 days),
/// guaranteeing minimum and maximum spacing without stateful RNG drift.
public struct RareEventWindow: Sendable, Codable, Equatable, Hashable {
    public let windowID: String
    public let blockIndex: Int64
    public let kind: RareEventKind
    public let startDayEpoch: Int64
    public let endDayEpoch: Int64 // inclusive (e.g., 3 nights: startDayEpoch...startDayEpoch+2)

    public init(
        windowID: String,
        blockIndex: Int64,
        kind: RareEventKind,
        startDayEpoch: Int64,
        endDayEpoch: Int64
    ) {
        self.windowID = windowID
        self.blockIndex = blockIndex
        self.kind = kind
        self.startDayEpoch = startDayEpoch
        self.endDayEpoch = endDayEpoch
    }

    public func contains(dayEpoch: Int64) -> Bool {
        dayEpoch >= startDayEpoch && dayEpoch <= endDayEpoch
    }

    public func isFinalNight(dayEpoch: Int64) -> Bool {
        dayEpoch == endDayEpoch
    }
}

/// Privacy-safe persisted consumption ledger.
/// Stores ONLY consumed window IDs — never firing timestamps, visitor times, or household histories.
public struct EventConsumptionLedger: Sendable, Codable, Equatable {
    public private(set) var consumedWindowIDs: [String]
    public let maxEntries: Int

    public init(consumedWindowIDs: [String] = [], maxEntries: Int = 256) {
        self.consumedWindowIDs = Array(consumedWindowIDs.suffix(maxEntries))
        self.maxEntries = maxEntries
    }

    public func hasConsumed(_ windowID: String) -> Bool {
        consumedWindowIDs.contains(windowID)
    }

    public mutating func markConsumed(_ windowID: String) {
        guard !hasConsumed(windowID) else { return }
        consumedWindowIDs.append(windowID)
        if consumedWindowIDs.count > maxEntries {
            consumedWindowIDs.removeFirst(consumedWindowIDs.count - maxEntries)
        }
    }
}

public struct ActiveRareEvent: Sendable, Codable, Equatable {
    public let windowID: String
    public let kind: RareEventKind
    public let startedAt: PortraitTimestamp
    public let durationSeconds: Int64
    public let isPreview: Bool

    public func isActive(at now: PortraitTimestamp) -> Bool {
        let elapsed = now.unixSeconds - startedAt.unixSeconds
        return elapsed >= 0 && elapsed < durationSeconds
    }

    public func progress(at now: PortraitTimestamp) -> Double {
        guard durationSeconds > 0 else { return 1.0 }
        let elapsed = now.unixSeconds - startedAt.unixSeconds
        return max(0.0, min(1.0, Double(elapsed) / Double(durationSeconds)))
    }
}

public struct RareEventTriggerResult: Sendable, Equatable {
    public let event: ActiveRareEvent
    public let aftermathTrace: AftermathTraceKind
}

/// Stateless jittered-block rare event scheduler paired with the privacy-safe consumption ledger.
public struct RareEventScheduler: Sendable {
    public let worldSeed: UInt64
    /// Nominal period per block (e.g., 60 days yields ~1 signature manifestation every 30–90 days).
    public let blockLengthDays: Int64
    /// Minimum buffer from each block edge so adjacent blocks always have >= 2 * edgeMarginDays gap.
    public let edgeMarginDays: Int64
    public let windowNights: Int64
    public let presenceRequiredSeconds: Int64
    public let durationSeconds: Int64

    public init(
        worldSeed: UInt64,
        blockLengthDays: Int64 = 60,
        edgeMarginDays: Int64 = 12,
        windowNights: Int64 = 3,
        presenceRequiredSeconds: Int64 = 120,
        durationSeconds: Int64 = 90
    ) {
        precondition(blockLengthDays > edgeMarginDays * 2 + windowNights)
        self.worldSeed = worldSeed
        self.blockLengthDays = blockLengthDays
        self.edgeMarginDays = edgeMarginDays
        self.windowNights = windowNights
        self.presenceRequiredSeconds = presenceRequiredSeconds
        self.durationSeconds = durationSeconds
    }

    /// Computes the deterministic opportunity window for a given block index.
    public func window(forBlock blockIndex: Int64) -> RareEventWindow {
        let usableSpan = blockLengthDays - edgeMarginDays * 2 - windowNights
        let raw = AlmanacHash.hash(seed: worldSeed, domain: 901, counter: blockIndex)
        let offset = edgeMarginDays + Int64(raw % UInt64(max(1, usableSpan)))
        let startDay = blockIndex * blockLengthDays + offset
        let endDay = startDay + windowNights - 1
        let windowID = "luminous-b\(blockIndex)"
        return RareEventWindow(
            windowID: windowID,
            blockIndex: blockIndex,
            kind: .luminousApparition,
            startDayEpoch: startDay,
            endDayEpoch: endDay
        )
    }

    /// Returns the window covering `dayEpoch`, if any.
    public func activeWindow(onDayEpoch dayEpoch: Int64) -> RareEventWindow? {
        let block = CivilDate.floorDiv(dayEpoch, blockLengthDays)
        for candidateBlock in [block - 1, block, block + 1] {
            let win = window(forBlock: candidateBlock)
            if win.contains(dayEpoch: dayEpoch) {
                return win
            }
        }
        return nil
    }

    /// Evaluates whether the signature rare event should fire right now.
    /// - Presence-gated during evening/night hours (`19:00...23:59` or `00:00...04:59`) when sensors are enabled.
    /// - Final-night fallback: if sensors are disabled or no presence arrived by `22:30` on the final night,
    ///   fires autonomously and leaves an aftermath trace until morning.
    public func evaluate(
        now: PortraitTimestamp,
        localDate: CivilDate,
        sensorsEnabled: Bool,
        continuousPresenceSeconds: Int64,
        ledger: inout EventConsumptionLedger
    ) -> RareEventTriggerResult? {
        guard let win = activeWindow(onDayEpoch: localDate.daysSinceEpoch) else {
            return nil
        }
        if ledger.hasConsumed(win.windowID) {
            return nil
        }

        let isEligibleNightHour = localDate.hour >= 19 || localDate.hour < 5
        guard isEligibleNightHour else {
            return nil
        }

        let presenceSatisfied = sensorsEnabled && continuousPresenceSeconds >= presenceRequiredSeconds
        let isFinalNightFallback = win.isFinalNight(dayEpoch: localDate.daysSinceEpoch) &&
            (localDate.hour >= 22 && localDate.minute >= 30 || localDate.hour >= 23)

        guard presenceSatisfied || isFinalNightFallback else {
            return nil
        }

        ledger.markConsumed(win.windowID)
        let event = ActiveRareEvent(
            windowID: win.windowID,
            kind: win.kind,
            startedAt: now,
            durationSeconds: durationSeconds,
            isPreview: false
        )
        let trace: AftermathTraceKind = (localDate.season() == .winter) ? .frostFernsOnGlass : .luminousPawprints
        return RareEventTriggerResult(event: event, aftermathTrace: trace)
    }

    /// Developer / owner preview trigger. Never touches `EventConsumptionLedger`.
    public func makePreviewEvent(at now: PortraitTimestamp, kind: RareEventKind = .luminousApparition) -> ActiveRareEvent {
        ActiveRareEvent(
            windowID: "preview-\(now.unixSeconds)",
            kind: kind,
            startedAt: now,
            durationSeconds: durationSeconds,
            isPreview: true
        )
    }
}
