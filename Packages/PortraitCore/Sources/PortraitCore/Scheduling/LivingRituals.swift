import Foundation

public enum HousekeepingPhase: String, Sendable, Codable, Equatable {
    case idle
    case besomSweeping
    case mopGliding
    case dusterSundayOnly
    case returningToRecess
}

public struct HousekeepingSnapshot: Sendable, Codable, Equatable {
    public let phase: HousekeepingPhase
    public let phaseProgress: Double
    public let recessToolsVisible: Bool
    public let actorUVX: Double
    public let actorUVY: Double
    public let emitCanineTailThumpCue: Bool
}

public enum LamplighterPhase: String, Sendable, Codable, Equatable {
    case idle
    case eastApproach
    case lightingCorridor
    case archThresholdPause
    case westDeparture
}

public struct LamplighterSnapshot: Sendable, Codable, Equatable {
    public let phase: LamplighterPhase
    public let progress: Double
    public let isShadowOnlyNight: Bool
    public let corridorSpanT: Double
    public let chamberCandleCascade: Double
    public let emitCanineTailThumpCue: Bool
}

public enum NosePrintPhase: String, Sendable, Codable, Equatable {
    case idle
    case foregroundApproach
    case breathFogBloom
    case nosePrintLingering
}

public struct NosePrintSnapshot: Sendable, Codable, Equatable {
    public let phase: NosePrintPhase
    public let frontGlassFog: Double
    public let nosePrintOpacity: Double
}

public struct LivingRitualsController: Sendable, Codable, Equatable {
    public let worldSeed: UInt64
    public static let minLightningIntervalSeconds: Int64 = 40
    public static let nosePrintCooldownSeconds: Int64 = 7 * 86_400

    public private(set) var lastLightningUnixSeconds: Int64 = -10_000
    public private(set) var lastNosePrintUnixSeconds: Int64 = -1_000_000
    public private(set) var nosePrintStartedUnixSeconds: Int64? = nil
    public private(set) var fallenPineNeedlesCount: Int = 0
    public private(set) var lastSeenSeason: HallSeasonMode? = nil

    public init(worldSeed: UInt64 = 0x4C49_5649_4E47_5249) {
        self.worldSeed = worldSeed
    }

    public func evaluateHousekeeping(localDate: CivilDate) -> HousekeepingSnapshot {
        let dayHash = Self.mix64(worldSeed ^ UInt64(bitPattern: localDate.daysSinceEpoch) ^ 0x484F_5553)
        let jitterSec = Int(dayHash % 2401) - 1200
        let startSec = 10 * 3600 + 15 * 60 + jitterSec
        let elapsed = localDate.secondsOfDay - startSec
        let isSunday = (localDate.dayOfWeek == 0)
        let totalDuration = isSunday ? 55 : 45

        guard elapsed >= 0 && elapsed < totalDuration else {
            return HousekeepingSnapshot(
                phase: .idle,
                phaseProgress: 0,
                recessToolsVisible: true,
                actorUVX: 0.5,
                actorUVY: 0.5,
                emitCanineTailThumpCue: false
            )
        }

        let tailThump = elapsed < 3
        if elapsed < 18 {
            let p = Double(elapsed) / 18.0
            return HousekeepingSnapshot(
                phase: .besomSweeping,
                phaseProgress: p,
                recessToolsVisible: false,
                actorUVX: 0.30 + 0.38 * p,
                actorUVY: 0.32 + 0.08 * sin(p * .pi * 3.0),
                emitCanineTailThumpCue: tailThump
            )
        } else if elapsed < 38 {
            let p = Double(elapsed - 18) / 20.0
            return HousekeepingSnapshot(
                phase: .mopGliding,
                phaseProgress: p,
                recessToolsVisible: false,
                actorUVX: 0.68 - 0.34 * p,
                actorUVY: 0.28 + 0.12 * sin(p * .pi * 2.0),
                emitCanineTailThumpCue: false
            )
        } else if isSunday && elapsed < 49 {
            let p = Double(elapsed - 38) / 11.0
            return HousekeepingSnapshot(
                phase: .dusterSundayOnly,
                phaseProgress: p,
                recessToolsVisible: false,
                actorUVX: 0.24 + 0.52 * p,
                actorUVY: 0.54,
                emitCanineTailThumpCue: false
            )
        } else {
            let remStart = isSunday ? 49 : 38
            let remDur = max(1, totalDuration - remStart)
            let p = Double(elapsed - remStart) / Double(remDur)
            return HousekeepingSnapshot(
                phase: .returningToRecess,
                phaseProgress: p,
                recessToolsVisible: false,
                actorUVX: 0.50,
                actorUVY: 0.48 + 0.10 * p,
                emitCanineTailThumpCue: false
            )
        }
    }

    public func evaluateLamplighter(localDate: CivilDate, civilDuskSecondsOfDay: Int) -> LamplighterSnapshot {
        let dayHash = Self.mix64(worldSeed ^ UInt64(bitPattern: localDate.daysSinceEpoch) ^ 0x4C41_4D50)
        let shadowOnly = (dayHash % 7) == 0
        let elapsed = localDate.secondsOfDay - civilDuskSecondsOfDay

        let cascade = max(0.0, min(1.0, Double(elapsed - 40) / 480.0))

        guard elapsed >= 0 && elapsed < 70 else {
            return LamplighterSnapshot(
                phase: .idle,
                progress: 0,
                isShadowOnlyNight: shadowOnly,
                corridorSpanT: 0,
                chamberCandleCascade: cascade,
                emitCanineTailThumpCue: false
            )
        }

        if elapsed < 16 {
            let p = Double(elapsed) / 16.0
            return LamplighterSnapshot(
                phase: .eastApproach,
                progress: p,
                isShadowOnlyNight: shadowOnly,
                corridorSpanT: 0.20 * p,
                chamberCandleCascade: cascade,
                emitCanineTailThumpCue: false
            )
        } else if elapsed < 42 {
            let p = Double(elapsed - 16) / 26.0
            return LamplighterSnapshot(
                phase: .lightingCorridor,
                progress: p,
                isShadowOnlyNight: shadowOnly,
                corridorSpanT: 0.20 + 0.30 * p,
                chamberCandleCascade: cascade,
                emitCanineTailThumpCue: false
            )
        } else if elapsed < 44 {
            let p = Double(elapsed - 42) / 2.0
            return LamplighterSnapshot(
                phase: .archThresholdPause,
                progress: p,
                isShadowOnlyNight: shadowOnly,
                corridorSpanT: 0.50,
                chamberCandleCascade: cascade,
                emitCanineTailThumpCue: true
            )
        } else {
            let p = Double(elapsed - 44) / 26.0
            return LamplighterSnapshot(
                phase: .westDeparture,
                progress: p,
                isShadowOnlyNight: shadowOnly,
                corridorSpanT: 0.50 + 0.50 * p,
                chamberCandleCascade: cascade,
                emitCanineTailThumpCue: false
            )
        }
    }

    public mutating func evaluateLightningFlash(
        at now: PortraitTimestamp,
        subSecondFraction: Double,
        isStormActive: Bool
    ) -> Double {
        guard isStormActive else { return 0.0 }
        let sinceLast = now.unixSeconds - lastLightningUnixSeconds
        if sinceLast >= Self.minLightningIntervalSeconds {
            let h = Self.mix64(worldSeed ^ UInt64(bitPattern: now.unixSeconds) ^ 0x5448_554E)
            if (h % 23) == 0 {
                lastLightningUnixSeconds = now.unixSeconds
            }
        }
        let dt = Double(now.unixSeconds - lastLightningUnixSeconds) + max(0.0, min(0.999, subSecondFraction))
        guard dt >= 0.0 && dt <= 1.2 else { return 0.0 }
        return exp(-dt / 0.16)
    }

    public mutating func observeSeasonAndHousekeeping(season: HallSeasonMode, housekeeping: HousekeepingSnapshot) {
        if let prev = lastSeenSeason, prev == .winterYule && season != .winterYule {
            fallenPineNeedlesCount = 3
        }
        lastSeenSeason = season
        if housekeeping.phase == .besomSweeping && housekeeping.phaseProgress > 0.5 {
            fallenPineNeedlesCount = 0
        }
    }

    @discardableResult
    public mutating func triggerNosePrintIfEligible(
        at now: PortraitTimestamp,
        outdoorTempCelsius: Double,
        absenceSeconds: Int64
    ) -> Bool {
        guard outdoorTempCelsius < 7.0 else { return false }
        guard absenceSeconds >= 1800 else { return false }
        guard (now.unixSeconds - lastNosePrintUnixSeconds) >= Self.nosePrintCooldownSeconds else { return false }
        lastNosePrintUnixSeconds = now.unixSeconds
        nosePrintStartedUnixSeconds = now.unixSeconds
        return true
    }

    public func evaluateNosePrint(at now: PortraitTimestamp) -> NosePrintSnapshot {
        guard let started = nosePrintStartedUnixSeconds else {
            return NosePrintSnapshot(phase: .idle, frontGlassFog: 0, nosePrintOpacity: 0)
        }
        let dt = Double(now.unixSeconds - started)
        if dt < 0 || dt > 88.0 {
            return NosePrintSnapshot(phase: .idle, frontGlassFog: 0, nosePrintOpacity: 0)
        } else if dt < 4.0 {
            return NosePrintSnapshot(phase: .foregroundApproach, frontGlassFog: 0, nosePrintOpacity: 0)
        } else if dt < 24.0 {
            let p = (dt - 4.0) / 20.0
            let fog = p < 0.15 ? (p / 0.15) : max(0.0, 1.0 - (p - 0.15) / 0.85)
            let nose = min(1.0, p / 0.25)
            return NosePrintSnapshot(phase: .breathFogBloom, frontGlassFog: fog, nosePrintOpacity: nose)
        } else {
            let p = (dt - 24.0) / 64.0
            let nose = max(0.0, 1.0 - p * p)
            return NosePrintSnapshot(phase: .nosePrintLingering, frontGlassFog: 0, nosePrintOpacity: nose)
        }
    }

    private static func mix64(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
