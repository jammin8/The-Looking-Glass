import Foundation

struct DogBehaviorGestures: Sendable, Codable {
    enum CueResponse: Sendable, Codable {
        case rise
        case wake(DogSide)
        case gesture(DogBehaviorEvent)
    }

    private struct PendingCue: Sendable, Codable {
        let time: TimeInterval
        let wasAsleep: Bool
        let response: CueResponse
    }

    private var rng: SplitMix64
    private var blinkClock = EventClock()
    private var earClock = EventClock()
    private var lipClock = EventClock()
    private var repositionClock = EventClock()
    private var repositionAvailableAt: TimeInterval?
    private var yawnAvailableAt: TimeInterval?
    private var remTwitches: [TimeInterval] = []
    private var lastCueTimes: [Cue: TimeInterval] = [:]
    private var pendingCue: PendingCue?
    private(set) var active: Gesture?

    init(seed: UInt64) {
        rng = SplitMix64(seed: seed)
        blinkClock.remaining = rng.dogTriangular(3, 8, 24)
        earClock.remaining = rng.dogExponential(mean: Self.earWait)
        lipClock.remaining = rng.dogExponential(mean: Self.lipWait)
        repositionClock.remaining = rng.dogExponential(mean: Self.repositionWait)
    }

    private static let earWait = 3600 / 5.0 - 20
    private static let lipWait = 3600 / 3.0 - 45
    private static let repositionWait = 3600 / 2.3 - 180

    var nextDeadline: TimeInterval {
        let awake = min(
            blinkClock.deadline ?? .infinity,
            min(earClock.deadline ?? .infinity, lipClock.deadline ?? .infinity)
        )
        let rest = min(repositionClock.deadline ?? .infinity, remTwitches.first ?? .infinity)
        let attention = min(pendingCue?.time ?? .infinity, active?.end ?? .infinity)
        return min(awake, min(rest, attention))
    }

    mutating func enter(
        _ state: DogBehaviorState,
        from previous: DogBehaviorState?,
        at now: TimeInterval,
        until end: TimeInterval,
        settledAt: TimeInterval?,
        allowsEntryGesture: Bool = true
    ) {
        if active?.supports(state) == false { active = nil }
        blinkClock.setEligible(state.isLyingAwake ? now : nil, at: now)
        earClock.setEligible(state.allowsAwakeGestures ? now : nil, at: now)
        lipClock.setEligible(state.allowsAwakeGestures ? now : nil, at: now)
        repositionClock.setEligible(settledAt.map { max(now, $0 + 180) }, at: now)

        if state == .rem {
            scheduleTwitches(from: now, to: end)
        } else {
            remTwitches.removeAll(keepingCapacity: true)
        }

        guard allowsEntryGesture, active == nil else { return }
        let wokeFromSleep = state == .briefWake && previous?.isAsleep == true
        if state == .drowsy || wokeFromSleep {
            if now >= (yawnAvailableAt ?? now), rng.nextUnitDouble() < 0.10 {
                yawnAvailableAt = now + 300
                active = Gesture(.yawn, at: now, pattern: .arc(rng.dogTriangular(1.2, 2, 3.5)))
            }
        }
        if wokeFromSleep, active == nil, now >= (repositionAvailableAt ?? now), rng.nextUnitDouble() < 0.28 {
            beginReposition(at: now)
        }
    }

    mutating func clearExpired(at now: TimeInterval) {
        if let active, active.end <= now { self.active = nil }
    }

    mutating func receive(_ cue: Cue, at now: TimeInterval, state: DogBehaviorState) {
        let repeats = lastCueTimes[cue].map { now - $0 < 30 } ?? false
        lastCueTimes[cue] = now
        guard state.isResting, pendingCue == nil else { return }

        let roll = rng.nextUnitDouble() * (repeats && cue == .mildSound ? 2 : 1)
        let response: CueResponse
        let delay: TimeInterval
        switch cue {
        case .mildSound:
            guard let soundResponse = soundResponse(roll: roll, asleep: state.isAsleep) else { return }
            response = soundResponse
            delay = state.isAsleep ? rng.dogTriangular(0.4, 0.9, 2.5) : rng.dogTriangular(0.15, 0.35, 1.2)
        case .suddenLight:
            guard roll < (state.isAsleep ? 0.025 : 0.175) else { return }
            let lightEvent: DogBehaviorEvent
            if state.isAsleep {
                lightEvent = .sleepLid
            } else {
                lightEvent = rng.nextInt(upperBound: 2) == 0 ? .blink : .lightGlance
            }
            response = .gesture(lightEvent)
            delay = rng.dogTriangular(0.2, 0.45, 1.2)
        case .warmFamiliar:
            guard state.isLyingAwake, roll < 0.10 else { return }
            response = .gesture(.tailThump(taps: rng.nextInt(in: 1...3)))
            delay = rng.dogTriangular(0.15, 0.35, 1.2)
        }
        pendingCue = PendingCue(time: now + delay, wasAsleep: state.isAsleep, response: response)
    }

    private mutating func soundResponse(roll: Double, asleep: Bool) -> CueResponse? {
        if asleep {
            if roll < 0.09 {
                return .gesture(rng.nextInt(upperBound: 2) == 0 ? .earAttention(rng.dogSide()) : .sleepLid)
            }
            if roll < 0.12 {
                let side = rng.dogSide()
                return rng.nextInt(upperBound: 2) == 0 ? .gesture(.headLift(side)) : .wake(side)
            }
            return nil
        }
        if roll < 0.02 { return .rise }
        if roll < 0.20 { return .gesture(.headLift(rng.dogSide())) }
        if roll < 0.55 { return .gesture(.earAttention(rng.dogSide())) }
        return nil
    }

    mutating func takeCue(at now: TimeInterval, state: DogBehaviorState) -> CueResponse? {
        guard let pendingCue, pendingCue.time <= now else { return nil }
        self.pendingCue = nil
        guard state.isResting, state.isAsleep == pendingCue.wasAsleep else { return nil }
        if case .gesture(.tailThump) = pendingCue.response, !state.isLyingAwake { return nil }
        return pendingCue.response
    }

    mutating func startCueGesture(_ event: DogBehaviorEvent, at now: TimeInterval) {
        switch active?.event {
        case .reposition, .headLift, .lightGlance:
            return
        default:
            break
        }
        let pattern: Gesture.Pattern
        switch event {
        case .headLift:
            pattern = .attention(
                lead: rng.dogUniform(0.10...0.35),
                rise: rng.dogUniform(0.22...0.45),
                hold: rng.dogUniform(0.6...3),
                lower: rng.dogUniform(0.6...1.5),
                height: 1
            )
        case .lightGlance:
            pattern = .attention(lead: 0, rise: 0.25, hold: 0.6, lower: 0.6, height: 0.3)
        case .earAttention:
            pattern = .arc(rng.dogTriangular(0.3, 0.65, 1.25))
        case .sleepLid:
            pattern = .arc(rng.dogTriangular(0.18, 0.33, 0.65))
        case .tailThump(let taps):
            let spacing = rng.dogUniform(0.25...0.45)
            let width = rng.dogUniform(0.16...0.22)
            pattern = .pulses(count: taps, spacing: spacing, width: width, lead: 0, total: Double(taps - 1) * spacing + width)
        default:
            pattern = .arc(rng.dogTriangular(0.12, 0.19, 0.30))
        }
        active = Gesture(event, at: now, pattern: pattern)
    }

    mutating func advanceIdle(at now: TimeInterval, allowsIdle: Bool = true) {
        if let due = remTwitches.first, due <= now {
            remTwitches.removeFirst()
            if allowsIdle, active == nil { beginTwitch(at: now) }
        }
        if repositionClock.isDue(at: now) {
            if allowsIdle, active == nil, now >= (repositionAvailableAt ?? now) {
                beginReposition(at: now)
            } else {
                repositionClock.restart(after: 180 + rng.dogExponential(mean: Self.repositionWait), at: now)
            }
        }
        if lipClock.isDue(at: now) {
            lipClock.restart(after: 45 + rng.dogExponential(mean: Self.lipWait), at: now)
            if allowsIdle, active == nil {
                active = Gesture(.lipLick, at: now, pattern: .arc(rng.dogTriangular(0.15, 0.28, 0.55)))
            }
        }
        if earClock.isDue(at: now) {
            earClock.restart(after: 20 + rng.dogExponential(mean: Self.earWait), at: now)
            if allowsIdle, active == nil {
                let side = rng.dogSide()
                active = Gesture(.earFlick(side), at: now, pattern: .arc(rng.dogTriangular(0.12, 0.22, 0.5)))
            }
        }
        if blinkClock.isDue(at: now) {
            blinkClock.restart(after: rng.dogTriangular(3, 8, 24), at: now)
            if allowsIdle, active == nil { beginBlink(at: now) }
        }
    }

    private mutating func beginBlink(at now: TimeInterval) {
        let duration = rng.dogTriangular(0.12, 0.19, 0.30)
        let pattern: Gesture.Pattern
        if rng.nextUnitDouble() < 0.075 {
            let secondStart = rng.dogUniform(max(0.2, duration)...0.5)
            let second = rng.dogTriangular(0.12, 0.19, 0.30)
            pattern = .doubleBlink(first: duration, secondStart: secondStart, second: second)
        } else {
            pattern = .arc(duration)
        }
        active = Gesture(.blink, at: now, pattern: pattern)
    }

    private mutating func beginReposition(at now: TimeInterval) {
        repositionAvailableAt = now + 180
        repositionClock.restart(after: 180 + rng.dogExponential(mean: Self.repositionWait), at: now)
        let roll = rng.nextUnitDouble() < 0.30
        let duration = roll ? rng.dogTriangular(1.6, 2.8, 5) : rng.dogTriangular(0.5, 1.3, 3)
        active = Gesture(.reposition(roll ? .roll : .adjust), at: now, pattern: .arc(duration))
    }

    private mutating func scheduleTwitches(from start: TimeInterval, to end: TimeInterval) {
        let roll = rng.nextUnitDouble()
        let count: Int
        switch roll {
        case ..<0.25: count = 0
        case ..<0.70: count = 1
        case ..<0.95: count = 2
        default: count = 3
        }
        remTwitches.removeAll(keepingCapacity: true)
        guard count > 0 else { return }
        let slot = (end - start) / Double(count)
        for index in 0..<count {
            remTwitches.append(start + (Double(index) + rng.dogUniform(0.15...0.85)) * slot)
        }
    }

    private mutating func beginTwitch(at now: TimeInterval) {
        let duration = rng.dogTriangular(0.35, 0.8, 2.5)
        let count = rng.nextInt(in: 1...min(5, Int(0.8 * duration / 0.07)))
        let spacing = duration / Double(count)
        let width = rng.dogUniform(0.07...min(0.25, 0.8 * spacing))
        let targets = DogTwitchTarget.allCases
        let target = targets[rng.nextInt(upperBound: targets.count)]
        active = Gesture(
            .remTwitch(target, pulses: count),
            at: now,
            pattern: .pulses(count: count, spacing: spacing, width: width, lead: (spacing - width) / 2, total: duration)
        )
    }

    private struct EventClock: Sendable, Codable {
        var remaining: TimeInterval = 0
        private var startedAt: TimeInterval?
        private(set) var deadline: TimeInterval?

        mutating func setEligible(_ eligibleAt: TimeInterval?, at now: TimeInterval) {
            if let eligibleAt {
                if deadline == nil {
                    startedAt = eligibleAt
                    deadline = eligibleAt + remaining
                }
            } else if let startedAt {
                remaining = max(0, remaining - max(0, now - startedAt))
                self.startedAt = nil
                deadline = nil
            }
        }

        func isDue(at now: TimeInterval) -> Bool {
            if let deadline { return deadline <= now }
            return false
        }

        mutating func restart(after delay: TimeInterval, at now: TimeInterval) {
            remaining = delay
            if let startedAt {
                let start = max(now, startedAt)
                self.startedAt = start
                deadline = start + delay
            }
        }
    }

    struct Gesture: Sendable, Codable {
        enum Pattern: Sendable, Codable {
            case arc(TimeInterval)
            case doubleBlink(first: TimeInterval, secondStart: TimeInterval, second: TimeInterval)
            case pulses(count: Int, spacing: TimeInterval, width: TimeInterval, lead: TimeInterval, total: TimeInterval)
            case attention(lead: TimeInterval, rise: TimeInterval, hold: TimeInterval, lower: TimeInterval, height: Double)

            var duration: TimeInterval {
                switch self {
                case .arc(let duration): duration
                case .doubleBlink(_, let secondStart, let second): secondStart + second
                case .pulses(_, _, _, _, let total): total
                case .attention(let lead, let rise, let hold, let lower, _): lead + rise + hold + lower
                }
            }
        }

        let event: DogBehaviorEvent
        let start: TimeInterval
        private let pattern: Pattern

        init(_ event: DogBehaviorEvent, at start: TimeInterval, pattern: Pattern) {
            self.event = event
            self.start = start
            self.pattern = pattern
        }

        var end: TimeInterval { start + pattern.duration }

        func supports(_ state: DogBehaviorState) -> Bool {
            switch event {
            case .blink, .tailThump: state.isLyingAwake
            case .earFlick, .lipLick, .yawn, .lightGlance: state.allowsAwakeGestures
            case .remTwitch: state == .rem
            case .sleepLid: state.isAsleep
            case .reposition, .earAttention, .headLift: state.isResting
            }
        }

        func amount(at now: TimeInterval) -> Double {
            let elapsed = now - start
            switch pattern {
            case .arc(let duration):
                return Self.arc(elapsed, duration: duration)
            case .doubleBlink(let first, let secondStart, let second):
                if elapsed < first { return Self.arc(elapsed, duration: first) }
                return Self.arc(elapsed - secondStart, duration: second)
            case .pulses(let count, let spacing, let width, let lead, _):
                let pulseTime = elapsed - lead
                guard pulseTime >= 0, pulseTime < Double(count - 1) * spacing + width else { return 0 }
                return Self.arc(pulseTime.truncatingRemainder(dividingBy: spacing), duration: width)
            case .attention(let lead, let rise, let hold, let lower, let height):
                return height * dogEnvelope(elapsed: elapsed - lead, attack: rise, hold: hold, release: lower)
            }
        }

        func earAttention(at now: TimeInterval) -> Double {
            switch event {
            case .earAttention:
                return amount(at: now)
            case .headLift:
                let duration = pattern.duration
                return dogEnvelope(elapsed: now - start, attack: 0.10, hold: duration * 0.55, release: duration * 0.45 - 0.10)
            default:
                return 0
            }
        }

        private static func arc(_ elapsed: TimeInterval, duration: TimeInterval) -> Double {
            dogEnvelope(elapsed: elapsed, attack: duration * 0.4, hold: 0, release: duration * 0.6)
        }
    }
}
