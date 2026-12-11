import Foundation

struct DogBehaviorBreathing: Sendable, Codable {
    private var rng: SplitMix64
    private var cycleStartedAt: TimeInterval?
    private var cycleEndsAt: TimeInterval = 0
    private var cycleLength: TimeInterval = 60 / 19.0
    private var phase = 0.0
    private var rate = 19.0
    private var baseAmplitude = 1.0
    private var targetAmplitude = 1.0
    private var amplitudeFactor = 1.0
    private var rateDrift = 0.0
    private var remGroupDrift = 0.0
    private var remGroupBreaths = 0
    private var sighBudget: TimeInterval = 0
    private var sighAvailableAt: TimeInterval?
    private var sighRecoveryBreaths = 0

    init(seed: UInt64) {
        rng = SplitMix64(seed: seed)
        sighBudget = rng.dogExponential(mean: Self.sighMean)
    }

    var breathPhase: Double { phase }
    var isSighing: Bool { amplitudeFactor > 1 }

    var breathAmount: Double {
        if phase < 0.34 { return dogEase(phase / 0.34) }
        if phase < 0.94 { return 1 - dogEase((phase - 0.34) / 0.60) }
        return 0
    }

    var breathAmplitude: Double {
        let baseline = baseAmplitude + (targetAmplitude - baseAmplitude) * phase
        return baseline * amplitudeFactor
    }

    mutating func advance(
        from start: TimeInterval,
        to end: TimeInterval,
        state: DogBehaviorState,
        settledAt: TimeInterval?,
        allowsSigh: Bool = true
    ) {
        if cycleStartedAt == nil {
            startCycle(at: start, state: state, canSigh: false)
        }

        var cursor = start
        while cycleEndsAt <= end {
            accrueSighTime(from: cursor, to: cycleEndsAt, settledAt: settledAt)
            cursor = cycleEndsAt
            startCycle(at: cursor, state: state, canSigh: allowsSigh && settledAt != nil && sighBudget <= 0)
        }
        accrueSighTime(from: cursor, to: end, settledAt: settledAt)
        phase = min(1.0.nextDown, phase + (end - cursor) / cycleLength)
    }

    private static let sighMean: TimeInterval = 3600 / 2.3 - 90

    private mutating func accrueSighTime(from start: TimeInterval, to end: TimeInterval, settledAt: TimeInterval?) {
        guard let settledAt else { return }
        let eligibleStart = max(start, sighAvailableAt ?? start)
        guard eligibleStart < end else { return }
        let settlingBonus = max(0, min(end, settledAt + 60) - eligibleStart)
        sighBudget -= end - eligibleStart + settlingBonus
    }

    private mutating func startCycle(at now: TimeInterval, state: DogBehaviorState, canSigh: Bool) {
        let profile = Self.profile(for: state)
        rate += (profile.rate - rate) * 0.35
        baseAmplitude = targetAmplitude
        targetAmplitude += (profile.amplitude - targetAmplitude) * 0.4
        rateDrift = 0.8 * rateDrift + 0.2 * rng.dogUniform(-1...1)

        var intervalFactor = 1 + 0.08 * rateDrift + rng.dogUniform(-profile.jitter...profile.jitter)
        if state == .rem {
            if remGroupBreaths == 0 {
                remGroupDrift = rng.dogUniform(-0.16...0.16)
                remGroupBreaths = rng.nextInt(in: 2...4)
            }
            intervalFactor += remGroupDrift
            remGroupBreaths -= 1
        } else {
            remGroupBreaths = 0
        }

        amplitudeFactor = 1
        if canSigh {
            amplitudeFactor = rng.dogUniform(1.4...1.8)
            intervalFactor *= rng.dogUniform(1.25...1.6)
            sighRecoveryBreaths = 2
            sighAvailableAt = now + 90
            sighBudget = rng.dogExponential(mean: Self.sighMean)
        } else if sighRecoveryBreaths > 0 {
            amplitudeFactor = sighRecoveryBreaths == 2 ? 0.78 : 0.94
            sighRecoveryBreaths -= 1
        }

        cycleStartedAt = now
        cycleLength = (60 / rate) * intervalFactor
        cycleEndsAt = now + max(cycleLength, now.ulp)
        phase = 0
    }

    private static func profile(for state: DogBehaviorState) -> (rate: Double, amplitude: Double, jitter: Double) {
        switch state {
        case .nrem: (14, 0.88, 0.08)
        case .rem: (15, 0.62, 0.09)
        case .drowsy: (17, 0.95, 0.11)
        default: (19, 1, 0.12)
        }
    }
}

extension SplitMix64 {
    mutating func dogUniform(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * nextUnitDouble()
    }

    mutating func dogTriangular(_ minimum: Double, _ mode: Double, _ maximum: Double) -> Double {
        let roll = nextUnitDouble()
        let width = maximum - minimum
        if roll < (mode - minimum) / width {
            return minimum + (roll * width * (mode - minimum)).squareRoot()
        }
        return maximum - ((1 - roll) * width * (maximum - mode)).squareRoot()
    }

    mutating func dogExponential(mean: Double) -> Double {
        -log1p(-nextUnitDouble()) * mean
    }

    mutating func dogSide() -> DogSide {
        nextInt(upperBound: 2) == 0 ? .left : .right
    }
}

func dogProgress(_ value: Double) -> Double {
    min(1, max(0, value))
}

func dogEase(_ value: Double) -> Double {
    let progress = dogProgress(value)
    return progress * progress * (3 - 2 * progress)
}

func dogEnvelope(elapsed: TimeInterval, attack: TimeInterval, hold: TimeInterval, release: TimeInterval) -> Double {
    if elapsed < attack { return dogEase(elapsed / attack) }
    return 1 - dogEase((elapsed - attack - hold) / release)
}
