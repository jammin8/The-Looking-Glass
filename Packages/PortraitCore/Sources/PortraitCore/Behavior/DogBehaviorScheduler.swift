import Foundation

public struct DogBehaviorScheduler: Sendable, Codable {
    public var restSurface: DogRestSurface
    public private(set) var nextStateTransitionAt: TimeInterval?

    private var state: DogBehaviorState = .quietAwake
    private var stateStartedAt: TimeInterval = 0
    private var stateDuration: TimeInterval = 0
    private var lastStepAt: TimeInterval?
    private var settledAt: TimeInterval?
    private var sleepStartedAt: TimeInterval?
    private var recentlySlept = false
    private var movePlan: MovePlan?
    private var settleVariant: DogSettleVariant?
    private var rng: SplitMix64
    private var breathing: DogBehaviorBreathing
    private var gestures: DogBehaviorGestures

    public init(seed: UInt64, restSurface: DogRestSurface = .floor) {
        self.restSurface = restSurface
        var seeds = SplitMix64(seed: seed)
        rng = SplitMix64(seed: seeds.nextUInt64())
        breathing = DogBehaviorBreathing(seed: seeds.nextUInt64())
        gestures = DogBehaviorGestures(seed: seeds.nextUInt64())
    }

    public mutating func step(now: TimeInterval, localHour: Double, cue: Cue? = nil, manualMove: Bool = false) -> DogBehaviorFrame {
        guard now.isFinite, localHour.isFinite, now >= (lastStepAt ?? now) else {
            return frame(at: lastStepAt ?? 0)
        }

        var cursor = lastStepAt ?? now
        if lastStepAt == nil {
            enter(.quietAwake, at: now, localHour: Self.hour(localHour))
        }

        while let stateDeadline = nextStateTransitionAt {
            let deadline = min(stateDeadline, gestures.nextDeadline)
            guard deadline <= now else { break }
            advanceBreathing(from: cursor, to: deadline)
            cursor = deadline
            gestures.clearExpired(at: cursor)
            if stateDeadline == deadline {
                advanceState(at: cursor, localHour: Self.hour(localHour - (now - cursor) / 3600))
            }
            if let response = gestures.takeCue(at: cursor, state: state) {
                switch response {
                case .rise:
                    enter(.rise, at: cursor, localHour: localHour)
                case .wake(let side):
                    enter(.briefWake, at: cursor, localHour: localHour, allowsEntryGesture: false)
                    gestures.startCueGesture(.headLift(side), at: cursor)
                case .gesture(let event):
                    gestures.startCueGesture(event, at: cursor)
                }
            }
            gestures.advanceIdle(at: cursor, allowsIdle: !breathing.isSighing)
        }

        advanceBreathing(from: cursor, to: now)
        lastStepAt = now
        if manualMove {
            enter(.quietAwake, at: now, localHour: Self.hour(localHour), allowsEntryGesture: false)
        } else if let cue { gestures.receive(cue, at: now, state: state) }
        return frame(at: now)
    }

    private mutating func advanceBreathing(from start: TimeInterval, to end: TimeInterval) {
        breathing.advance(from: start, to: end, state: state, settledAt: settledAt, allowsSigh: gestures.active == nil)
    }

    private static func hour(_ value: Double) -> Double {
        let hour = value.truncatingRemainder(dividingBy: 24)
        return hour < 0 ? hour + 24 : hour
    }

    private enum DayPeriod {
        case night
        case peak
        case daytime

        init(hour: Double) {
            if hour >= 21 || hour < 6 {
                self = .night
            } else if (6..<9).contains(hour) || (16.5..<20).contains(hour) {
                self = .peak
            } else {
                self = .daytime
            }
        }

        var drowsyProbability: Double {
            switch self {
            case .night: 0.90
            case .peak: 0.28
            case .daytime: 0.58
            }
        }

        func quietDuration(using rng: inout SplitMix64) -> TimeInterval {
            switch self {
            case .night: 60 * rng.dogTriangular(1, 3, 8)
            case .peak: 60 * rng.dogTriangular(5, 16, 32)
            case .daytime: 60 * rng.dogTriangular(4, 12, 28)
            }
        }
    }

    private mutating func advanceState(at now: TimeInterval, localHour: Double) {
        let next: DogBehaviorState
        switch state {
        case .quietAwake:
            let period = DayPeriod(hour: localHour)
            next = rng.nextUnitDouble() < period.drowsyProbability ? .drowsy : .rise
        case .drowsy:
            next = rng.nextUnitDouble() < 0.90 ? .nrem : .quietAwake
        case .nrem:
            let roll = rng.nextUnitDouble()
            if roll >= 0.90 {
                nextStateTransitionAt = now + 60 * rng.dogTriangular(3, 7, 14)
                return
            }
            next = roll < 0.70 ? .rem : .briefWake
        case .rem:
            next = rng.nextUnitDouble() < 0.60 ? .briefWake : .nrem
        case .briefWake, .settle:
            next = .quietAwake
        case .rise:
            next = .move
        case .move:
            next = .settle
        }
        enter(next, at: now, localHour: localHour)
    }

    private mutating func enter(
        _ next: DogBehaviorState,
        at now: TimeInterval,
        localHour: Double,
        allowsEntryGesture: Bool = true
    ) {
        let previous = nextStateTransitionAt == nil ? nil : state
        state = next
        stateStartedAt = now
        if next.isResting {
            settledAt = settledAt ?? now
        } else {
            settledAt = nil
        }

        if next.isAsleep {
            sleepStartedAt = sleepStartedAt ?? now
        } else if let sleepStartedAt {
            recentlySlept = recentlySlept || now - sleepStartedAt >= 180
            self.sleepStartedAt = nil
        }

        movePlan = nil
        settleVariant = nil
        stateDuration = duration(for: next, at: now, localHour: localHour)
        let deadline = now + stateDuration
        nextStateTransitionAt = deadline
        gestures.enter(
            next,
            from: previous,
            at: now,
            until: deadline,
            settledAt: settledAt,
            allowsEntryGesture: allowsEntryGesture && !breathing.isSighing
        )
    }

    private mutating func duration(for state: DogBehaviorState, at now: TimeInterval, localHour: Double) -> TimeInterval {
        switch state {
        case .quietAwake:
            return DayPeriod(hour: localHour).quietDuration(using: &rng)
        case .drowsy:
            return 60 * rng.dogTriangular(0.3, 0.9, 2)
        case .nrem:
            return 60 * rng.dogTriangular(3, 7, 14)
        case .rem:
            return 60 * rng.dogTriangular(1, 3, 5)
        case .briefWake:
            return 60 * rng.dogTriangular(0.15, 0.35, 1)
        case .rise:
            return rng.dogTriangular(1, 1.5, 2.6)
        case .move:
            let plan = MovePlan(start: now, afterSleep: recentlySlept, using: &rng)
            recentlySlept = false
            movePlan = plan
            return plan.end - now
        case .settle:
            let curlChance = restSurface == .softBed ? 0.45 : 0.20
            let roll = rng.nextUnitDouble()
            switch roll {
            case ..<curlChance: settleVariant = .turnAndCurl
            case ..<(curlChance + 0.18): settleVariant = .sideFlop
            default: settleVariant = .directLieDown
            }
            return rng.dogTriangular(1, 2.5, 6)
        }
    }

    private func frame(at now: TimeInterval) -> DogBehaviorFrame {
        let gesture = gestures.active
        let event = gesture?.event
        let eventAmount = gesture?.amount(at: now) ?? 0
        let eyelidClosure: Double
        if state.isAsleep {
            eyelidClosure = event == .sleepLid ? 1 - 0.25 * eventAmount : 1
        } else {
            let restingClosure = state == .drowsy ? 0.68 * dogEase((now - stateStartedAt) / 7) : 0
            eyelidClosure = event == .blink ? restingClosure + (1 - restingClosure) * eventAmount : restingClosure
        }

        let headLift: Double
        switch event {
        case .headLift, .lightGlance: headLift = eventAmount
        default: headLift = 0
        }

        let movement = movePlan?.movement(at: now)
        let postRise = movePlan?.actions.first { now < $0.end }
        return DogBehaviorFrame(
            state: state,
            stateStartedAt: stateStartedAt,
            stateProgress: stateDuration > 0 ? dogProgress((now - stateStartedAt) / stateDuration) : 0,
            wantsToMove: state == .rise || state == .move,
            movement: movement?.kind,
            movementProgress: movement?.progress ?? 0,
            settleVariant: settleVariant,
            postRiseAction: postRise?.kind,
            postRiseProgress: postRise?.progress(at: now) ?? 0,
            postRiseAmount: postRise?.amount(at: now) ?? 0,
            breathPhase: breathing.breathPhase,
            breathAmount: breathing.breathAmount,
            breathAmplitude: breathing.breathAmplitude,
            eyelidClosure: eyelidClosure,
            event: event,
            eventStartedAt: gesture?.start,
            eventAmount: eventAmount,
            headLift: headLift,
            earAttention: gesture?.earAttention(at: now) ?? 0
        )
    }

    private struct MovePlan: Sendable, Codable {
        let walkStart: TimeInterval
        let walkEnd: TimeInterval
        let end: TimeInterval
        let actions: [PostRisePlan]

        init(start: TimeInterval, afterSleep: Bool, using rng: inout SplitMix64) {
            var actions: [PostRisePlan] = []
            var cursor = start
            if afterSleep {
                if rng.nextUnitDouble() < 0.20 {
                    let fore = PostRisePlan.stretch(.forequarterStretch, at: cursor, using: &rng)
                    actions.append(fore)
                    cursor = fore.end
                    if rng.nextUnitDouble() < 0.33 {
                        let hind = PostRisePlan.stretch(.hindStretch, at: cursor, using: &rng)
                        actions.append(hind)
                        cursor = hind.end
                    }
                }
                if rng.nextUnitDouble() < 0.055 {
                    let shake = PostRisePlan.shake(at: cursor, using: &rng)
                    actions.append(shake)
                    cursor = shake.end
                }
            }
            self.actions = actions
            walkStart = cursor
            let walkEnd = cursor + rng.dogTriangular(4, 9, 20)
            self.walkEnd = walkEnd
            end = rng.nextUnitDouble() < 0.30 ? walkEnd + rng.dogTriangular(5, 15, 45) : walkEnd
        }

        func movement(at now: TimeInterval) -> (kind: DogMovement, progress: Double)? {
            if now < walkStart { return nil }
            if now < walkEnd { return (.walk, dogProgress((now - walkStart) / (walkEnd - walkStart))) }
            if end > walkEnd { return (.investigate, dogProgress((now - walkEnd) / (end - walkEnd))) }
            return nil
        }
    }

    private struct PostRisePlan: Sendable, Codable {
        let kind: DogPostRiseAction
        let start: TimeInterval
        let reach: TimeInterval
        let hold: TimeInterval
        let recover: TimeInterval

        var duration: TimeInterval { reach + hold + recover }
        var end: TimeInterval { start + duration }

        static func stretch(_ kind: DogPostRiseAction, at now: TimeInterval, using rng: inout SplitMix64) -> Self {
            Self(
                kind: kind,
                start: now,
                reach: rng.dogUniform(0.4...0.8),
                hold: rng.dogUniform(0.6...1.6),
                recover: rng.dogUniform(0.4...0.8)
            )
        }

        static func shake(at now: TimeInterval, using rng: inout SplitMix64) -> Self {
            let oscillations = rng.nextInt(in: 3...5)
            let frequency = rng.dogUniform(4.5...6)
            return Self(
                kind: .shakeOff(oscillations: oscillations, frequency: frequency),
                start: now,
                reach: 0.12,
                hold: Double(oscillations) / frequency - 0.24,
                recover: 0.12
            )
        }

        func progress(at now: TimeInterval) -> Double {
            dogProgress((now - start) / duration)
        }

        func amount(at now: TimeInterval) -> Double {
            let envelope = dogEnvelope(elapsed: now - start, attack: reach, hold: hold, release: recover)
            if case .shakeOff(_, let frequency) = kind {
                return envelope * (1 - cos(2 * Double.pi * (now - start) * frequency)) / 2
            }
            return envelope
        }
    }
}
