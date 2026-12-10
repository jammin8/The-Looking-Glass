/// Privacy-ordered sensing tiers matching ADR-001.
public enum SensorPrivacyTier: Int, Sendable, Codable, Equatable, Comparable {
    /// Autonomous world + direct touch (no front glass). Zero permissions, zero OS indicator dots.
    case tier0Touch = 0
    /// Ambient illumination + CoreMotion frame-knock accelerometer. Zero permissions, zero OS dots.
    case tier1AmbientAndKnock = 1
    /// Opt-in microphone transient detection (orange OS indicator).
    case tier2Microphone = 2
    /// Opt-in continuous low-FPS front camera + EXIF BrightnessValue (green OS indicator).
    case tier3Camera = 3

    public static func < (lhs: SensorPrivacyTier, rhs: SensorPrivacyTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum ObservationKind: String, Sendable, Codable, Equatable, Hashable {
    case touchTap
    case frameKnock
    case motionPassBy
    case personApproach
    case personLinger
    case roomLightsOn
    case roomLightsOff
    case acousticTransient
}

/// Coalesced, typed environmental observation. Never carries raw camera frames, audio, or identity.
public struct WorldObservation: Sendable, Codable, Equatable {
    public let kind: ObservationKind
    public let tier: SensorPrivacyTier
    public let monotonicSeconds: Int64
    public let confidence: Double // 0.0...1.0
    public let intensity: Double  // 0.0...1.0
    /// Optional coarse horizontal direction [-1.0 left ... +1.0 right] for gentle glance bias (never exact gaze chasing).
    public let coarseHorizontalZone: Double

    public init(
        kind: ObservationKind,
        tier: SensorPrivacyTier,
        monotonicSeconds: Int64,
        confidence: Double,
        intensity: Double,
        coarseHorizontalZone: Double = 0.0
    ) {
        self.kind = kind
        self.tier = tier
        self.monotonicSeconds = monotonicSeconds
        self.confidence = max(0.0, min(1.0, confidence))
        self.intensity = max(0.0, min(1.0, intensity))
        self.coarseHorizontalZone = max(-1.0, min(1.0, coarseHorizontalZone))
    }
}

/// Debounces noisy sensor observations using confidence thresholds, per-channel cooldowns, and hysteresis.
public struct ObservationDebouncer: Sendable, Codable, Equatable {
    public var maxEnabledTier: SensorPrivacyTier
    public var minimumConfidence: Double
    private var lastAcceptedByKind: [String: Int64]

    public init(
        maxEnabledTier: SensorPrivacyTier = .tier1AmbientAndKnock,
        minimumConfidence: Double = 0.55
    ) {
        self.maxEnabledTier = maxEnabledTier
        self.minimumConfidence = minimumConfidence
        self.lastAcceptedByKind = [:]
    }

    public func cooldownSeconds(for kind: ObservationKind) -> Int64 {
        switch kind {
        case .touchTap: return 2
        case .frameKnock: return 6
        case .motionPassBy: return 12
        case .personApproach: return 18
        case .personLinger: return 30
        case .roomLightsOn, .roomLightsOff: return 20
        case .acousticTransient: return 10
        }
    }

    /// Returns `true` if the observation passes tier gating, confidence threshold, and per-kind cooldown.
    public mutating func accept(_ observation: WorldObservation) -> Bool {
        guard observation.tier <= maxEnabledTier else {
            return false
        }
        guard observation.confidence >= minimumConfidence else {
            return false
        }
        let key = observation.kind.rawValue
        let cooldown = cooldownSeconds(for: observation.kind)
        if let prev = lastAcceptedByKind[key], observation.monotonicSeconds - prev < cooldown {
            return false
        }
        lastAcceptedByKind[key] = observation.monotonicSeconds
        return true
    }
}
