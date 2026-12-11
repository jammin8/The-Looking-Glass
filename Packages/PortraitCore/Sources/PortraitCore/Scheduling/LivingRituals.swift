import Foundation

/// Active enchanted housekeeping phase (~45 s mid-morning ritual, seeded ±20 min around 10:15 AM local).
public enum HousekeepingPhase: String, Sendable, Codable, Equatable {
    case idle
    case besomSweeping       // Sweeps along oak planks, raising dust visible only in active sun shafts
    case mopGliding          // Writes wet oak trail into shared 512x256 R8 moisture field (dries faster near hearth)
    case dusterSundayOnly    // Feather duster appears on Sundays only
    case returningToRecess
}

public struct HousekeepingSnapshot: Sendable, Codable, Equatable {
    public let phase: HousekeepingPhase
    /// Normalized 0...1 progress within the active phase.
    public let phaseProgress: Double
    /// False while tools are actively sweeping/mopping so the corridor storage recess visibly empties!
    public let recessToolsVisible: Bool
    /// Normalized world-space sweep UV along oak floor for dust motes / moisture stamp injection.
    public let actorUVX: Double
    public let actorUVY: Double
    /// True during the first 3 s of housekeeping so resting dogs lift their head & thump their tail once.
    public let emitCanineTailThumpCue: Bool
}

/// Active civil-dusk corridor lamplighter phase (~70 s traversing East -> Arch -> West corridor T-junction).
public enum LamplighterPhase: String, Sendable, Codable, Equatable {
    case idle
    case eastApproach        // Warm lantern glow & long shadow precede silhouette from East wing
    case lightingCorridor    // Ignites corridor sconces in true spatial order
    case archThresholdPause  // 2.0 s pause at main arch (face never resolved); dog thumps tail
    case westDeparture       // Turns West down corridor branch as glow fades around corner
}

public struct LamplighterSnapshot: Sendable, Codable, Equatable {
    public let phase: LamplighterPhase
    public let progress: Double
    /// True on 1 night in 7 for the ultra-subtle shadow-and-lantern-glow-only variant.
    public let isShadowOnlyNight: Bool
    /// Normalized corridor progression (0 = East wing, 0.5 = main arch, 1 = West wing).
    public let corridorSpanT: Double
    /// 0...1 smooth 8-minute cascading self-ignition ramp for chamber candles after corridor lighting.
    public let chamberCandleCascade: Double
    public let emitCanineTailThumpCue: Bool
}

/// Weekly cold-day "Nose Print on the Looking Glass" foreground beat (triggered by tap/audio presence, no camera).
public enum NosePrintPhase: String, Sendable, Codable, Equatable {
    case idle
    case foregroundApproach
    case breathFogBloom      // Stamped onto front-glass layer of shared moisture field
    case nosePrintLingering  // Fog shrinks inward over 20 s revealing one damp nose print (~60 s evaporate)
}

public struct NosePrintSnapshot: Sendable, Codable, Equatable {
    public let phase: NosePrintPhase
    /// 0...1 breath condensation ring intensity on the iPad glass itself.
    public let frontGlassFog: Double
    /// 0...1 damp nose-print silhouette opacity lingering after breath fog shrinks inward.
    public let nosePrintOpacity: Double
}

/// Unified deterministic living-world rituals, thunderstorm tracery flash limiter,
/// overnight seasonal evidence ledger, and weekly cold-day Nose Print state machine.
public struct LivingRitualsController: Sendable, Codable, Equatable {
    public let worldSeed: UInt64
    /// Minimum 40 s cooldown between thunderstorm lightning flashes (never strobes!).
    public static let minLightningIntervalSeconds: Int64 = 40
    /// Weekly cold-day Nose Print cooldown (7 days).
    public static let nosePrintCooldownSeconds: Int64 = 7 * 86_400

    public private(set) var lastLightningUnixSeconds: Int64 = -10_000
    public private(set) var lastNosePrintUnixSeconds: Int64 = -1_000_000
    public private(set) var nosePrintStartedUnixSeconds: Int64? = nil
    /// Persistent overnight seasonal redecoration traces (e.g., 3 fallen pine needles after Yule takedown
    /// that stay on the oak floor until the next morning's besom sweeps them away!).
    public private(set) var fallenPineNeedlesCount: Int = 0
    public private(set) var lastSeenSeason: HallSeasonMode? = nil

    public init(worldSeed: UInt64 = 0x4C49_5649_4E47_5249) {
        self.worldSeed = worldSeed
    }

    /// Evaluates the daily ~45 s mid-morning housekeeping ritual (seeded ±20 min around 10:15 AM local).
    public func evaluateHousekeeping(localDate: CivilDate) -> HousekeepingSnapshot {
        let dayHash = Self.mix64(worldSeed ^ UInt64(bitPattern: localDate.daysSinceEpoch) ^ 0x484F_5553)
        // Seeded ±20 min (-1200..+1200 s) around 10:15:00 local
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

    /// Evaluates the ~70 s civil-dusk corridor lamplighter ritual + 8-minute chamber candle cascade.
    public func evaluateLamplighter(localDate: CivilDate, civilDuskSecondsOfDay: Int) -> LamplighterSnapshot {
        let dayHash = Self.mix64(worldSeed ^ UInt64(bitPattern: localDate.daysSinceEpoch) ^ 0x4C41_4D50)
        let shadowOnly = (dayHash % 7) == 0
        let elapsed = localDate.secondsOfDay - civilDuskSecondsOfDay

        // 8-minute (480 s) cascading main chamber candle ignition starting right as corridor sconces finish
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
            // Exact 2.0 s pause at the main corridor arch threshold (face never resolved); dog thumps tail!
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

    /// Evaluates thunderstorm lightning flash envelope (soft 400 ms exponential decay, <= 1 flash / 40 s).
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
        // Soft 400 ms exponential decay flashing the baked mullion-tracery light group
        return exp(-dt / 0.16)
    }

    /// Tracks overnight seasonal changeover evidence (3 fallen pine needles until besom sweeps them away).
    public mutating func observeSeasonAndHousekeeping(season: HallSeasonMode, housekeeping: HousekeepingSnapshot) {
        if let prev = lastSeenSeason, prev == .winterYule && season != .winterYule {
            fallenPineNeedlesCount = 3
        }
        lastSeenSeason = season
        if housekeeping.phase == .besomSweeping && housekeeping.phaseProgress > 0.5 {
            fallenPineNeedlesCount = 0
        }
    }

    /// Triggers the weekly cold-day "Nose Print on the Looking Glass" beat via tap or audio presence (no camera).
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

    /// Evaluates the front-glass breath fog bloom (20 s shrink-inward) & lingering damp nose print (~60 s).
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
            // Breath fog blooms rapidly then shrinks inward over 20 s
            let p = (dt - 4.0) / 20.0
            let fog = p < 0.15 ? (p / 0.15) : max(0.0, 1.0 - (p - 0.15) / 0.85)
            let nose = min(1.0, p / 0.25)
            return NosePrintSnapshot(phase: .breathFogBloom, frontGlassFog: fog, nosePrintOpacity: nose)
        } else {
            // Tiny damp nose print lingers ~60 s and evaporates smoothly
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
