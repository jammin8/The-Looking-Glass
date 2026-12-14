import Foundation
import Testing
@testable import PortraitCore

@Suite("Dog behavior scheduler", .serialized)
struct DogBehaviorSchedulerTests {
    @Test("Hall movement drives frame pacing within thermal ceilings")
    func activePacing() {
        let engine = WorldEngine()
        #expect(engine.renderSnapshot(visibleMotion: false).targetFPS <= 12)
        #expect(engine.renderSnapshot(visibleMotion: true).targetFPS == 30)
        #expect(engine.renderSnapshot(thermalLevel: .fair, visibleMotion: true).targetFPS == 20)
        #expect(engine.renderSnapshot(thermalLevel: .serious, visibleMotion: true).targetFPS == 10)
        #expect(engine.renderSnapshot(thermalLevel: .critical, visibleMotion: true).targetFPS == 6)
    }

    @Test("Manual navigation wakes a sleeping dog and cancels the scheduled departure")
    func manualNavigation() throws {
        var dog = DogBehaviorScheduler(seed: 42)
        var frame = dog.step(now: 0, localHour: 0)
        for _ in 0..<100 where !frame.state.isAsleep {
            frame = dog.step(now: try #require(dog.nextStateTransitionAt), localHour: 0)
        }
        try #require(frame.state.isAsleep)
        let now = frame.stateStartedAt + 1
        let awake = dog.step(now: now, localHour: 0, manualMove: true)
        #expect(awake.state == .quietAwake)
        #expect(awake.eyelidClosure == 0)
        #expect(dog.step(now: now + 30, localHour: 0).movement == nil)
    }

    @Test("The seed, clock and cues replay exactly across a Codable snapshot")
    func snapshotReplay() throws {
        var original = DogBehaviorScheduler(seed: 0x5448_554E_4445_52, restSurface: .softBed)
        var replay = DogBehaviorScheduler(seed: 0x5448_554E_4445_52, restSurface: .softBed)
        var other = DogBehaviorScheduler(seed: 17, restSurface: .softBed)
        var differed = false

        for tick in 0..<4000 {
            let time = 1_765_324_800 + Double(tick) * 0.5
            let cue: Cue?
            switch tick % 97 {
            case 0: cue = .mildSound
            case 1: cue = .mildSound
            case 2: cue = .suddenLight
            case 3: cue = .warmFamiliar
            default: cue = nil
            }
            let hour = localHour(at: time)
            let frame = original.step(now: time, localHour: hour, cue: cue)
            let replayed = replay.step(now: time, localHour: hour, cue: cue)
            let unrelated = other.step(now: time, localHour: hour, cue: cue)
            try #require(frame == replayed)
            differed = differed || unrelated != frame

            if tick == 1 || tick == 777 || tick == 2620 {
                let snapshot = try JSONEncoder().encode(original)
                replay = try JSONDecoder().decode(DogBehaviorScheduler.self, from: snapshot)
                #expect(replay.restSurface == .softBed)
                #expect(replay.nextStateTransitionAt == original.nextStateTransitionAt)
            }
        }
        #expect(differed)
    }

    @Test("Coarse sampling preserves the timeline")
    func samplingCadence() throws {
        var fine = DogBehaviorScheduler(seed: 1729)
        var coarse = fine
        _ = coarse.step(now: 0, localHour: localHour(at: 0))
        for tick in 0...16000 {
            let now = Double(tick) * 0.125
            let frame = fine.step(now: now, localHour: localHour(at: now))
            if tick.isMultiple(of: 271) {
                let checkpoint = coarse.step(now: now, localHour: localHour(at: now))
                try #require(frame.state == checkpoint.state && frame.stateStartedAt == checkpoint.stateStartedAt)
                try #require(frame.event == checkpoint.event && frame.eventStartedAt == checkpoint.eventStartedAt)
                try #require(abs(frame.breathPhase - checkpoint.breathPhase) < 1e-9)
                try #require(abs(frame.breathAmplitude - checkpoint.breathAmplitude) < 1e-9)
            }
        }
    }

    @Test("Breath phase continues through each state transition")
    func breathingContinuity() throws {
        var scheduler = DogBehaviorScheduler(seed: 94)
        _ = scheduler.step(now: 0, localHour: localHour(at: 0))
        var checked = Set<DogBehaviorState>()
        for _ in 0..<320 {
            let boundary = try #require(scheduler.nextStateTransitionAt)
            let before = scheduler.step(now: boundary - 0.001, localHour: localHour(at: boundary - 0.001))
            let after = scheduler.step(now: boundary + 0.001, localHour: localHour(at: boundary + 0.001))
            let rawDelta = after.breathPhase - before.breathPhase
            let wrappedDelta = rawDelta < 0 ? rawDelta + 1 : rawDelta
            try #require(wrappedDelta >= 0 && wrappedDelta < 0.002)
            try #require((0...1).contains(after.breathAmount) && (0..<1).contains(after.breathPhase))
            if after.state == .rise || after.state == .move {
                try #require(after.wantsToMove && after.event == nil)
            }
            if after.state == .settle {
                try #require(!after.wantsToMove && after.settleVariant != nil && after.event == nil)
            }
            checked.insert(after.state)
        }
        #expect(checked == [.quietAwake, .drowsy, .nrem, .rem, .briefWake, .rise, .move, .settle])
    }

    @Test("Awake and NREM breathing rates, sigh cooldown and phase shape stay within bounds")
    func breathingRates() throws {
        var breathing = DogBehaviorBreathing(seed: 263)
        var previousPhase = 0.0
        var previousTime = 0.0
        var previousSigh: TimeInterval?
        var sighs = 0
        var awakeBreaths = 0
        var nremBreaths = 0
        var pauseSamples = 0

        let awakeDuration: TimeInterval = 8 * 3600
        let end = 16 * 3600
        for tick in 1...(end * 4) {
            let time = Double(tick) / 4
            let state: DogBehaviorState = time <= awakeDuration ? .quietAwake : .nrem
            breathing.advance(from: previousTime, to: time, state: state, settledAt: 0)
            if breathing.breathPhase < previousPhase {
                if state == .quietAwake { awakeBreaths += 1 } else { nremBreaths += 1 }
                if breathing.breathAmplitude > 1.2 {
                    if let previousSigh { try #require(time - previousSigh >= 90) }
                    previousSigh = time
                    sighs += 1
                }
            }
            if breathing.breathPhase >= 0.94 {
                try #require(breathing.breathAmount == 0)
                pauseSamples += 1
            }
            previousPhase = breathing.breathPhase
            previousTime = time
        }

        let awakeBPM = Double(awakeBreaths) / (awakeDuration / 60)
        let nremBPM = Double(nremBreaths) / ((Double(end) - awakeDuration) / 60)
        #expect((18...20).contains(awakeBPM))
        #expect((13...15).contains(nremBPM))
        #expect((1...4).contains(Double(sighs) / 16))
        #expect(pauseSamples > 5000)
    }

    @Test("Resting gestures stay within their hourly bounds and respect cooldowns")
    func idleGestureRates() throws {
        var gestures = DogBehaviorGestures(seed: 85)
        let hours = 96.0
        let end = hours * 3600
        gestures.enter(.quietAwake, from: nil, at: 0, until: end, settledAt: 0)
        var previousBlink: TimeInterval?
        var previousEar: TimeInterval?
        var previousLick: TimeInterval?
        var previousReposition: TimeInterval?
        var blinks = 0
        var ears = 0
        var licks = 0
        var repositions = 0

        while gestures.nextDeadline < end {
            let time = gestures.nextDeadline
            gestures.clearExpired(at: time)
            gestures.advanceIdle(at: time)
            guard let active = gestures.active, active.start == time else { continue }
            switch active.event {
            case .blink:
                if let previousBlink { try #require(time - previousBlink >= 3) }
                previousBlink = time
                blinks += 1
            case .earFlick:
                if let previousEar { try #require(time - previousEar >= 20) }
                previousEar = time
                ears += 1
            case .lipLick:
                if let previousLick { try #require(time - previousLick >= 45) }
                previousLick = time
                licks += 1
            case .reposition:
                if let previousReposition { try #require(time - previousReposition >= 180) }
                previousReposition = time
                repositions += 1
            default:
                Issue.record("Unexpected event during uncued, quiet wakefulness: \(active.event)")
            }
        }
        #expect((250...330).contains(Double(blinks) / hours))
        #expect((2...8).contains(Double(ears) / hours))
        #expect((1...5).contains(Double(licks) / hours))
        #expect((1...4).contains(Double(repositions) / hours))
    }

    @Test("Sound cues lead head lifts with an ear response and familiar cues gate tail taps")
    func cueEnvelopes() throws {
        var soundResponses = 0
        var headLifts = 0
        var familiarTaps = 0

        for seed in 0..<160 {
            var sound = DogBehaviorScheduler(seed: UInt64(seed))
            var familiar = sound
            _ = sound.step(now: 0, localHour: 18, cue: .mildSound)
            _ = familiar.step(now: 0, localHour: 18, cue: .warmFamiliar)
            var didRespondToSound = false
            var didLift = false
            var didThump = false
            var heardEarAt: TimeInterval?

            for tick in 1...120 {
                let time = Double(tick) / 20
                let soundFrame = sound.step(now: time, localHour: 18)
                let familiarFrame = familiar.step(now: time, localHour: 18)
                try #require(soundFrame.tailThump == 0)
                if soundFrame.wantsToMove || soundFrame.earAttention > 0 { didRespondToSound = true }
                if case .headLift = soundFrame.event, soundFrame.earAttention > 0 && heardEarAt == nil {
                    heardEarAt = time
                    let start = try #require(soundFrame.eventStartedAt)
                    try #require((0.15...1.2).contains(start))
                }
                if soundFrame.headLift > 0, !didLift {
                    let earStart = try #require(heardEarAt)
                    try #require(time - earStart >= 0.05)
                    didLift = true
                }
                if case .tailThump(let taps) = familiarFrame.event {
                    try #require((1...3).contains(taps) && familiarFrame.state == .quietAwake)
                    didThump = didThump || familiarFrame.tailThump > 0
                }
            }
            if didRespondToSound { soundResponses += 1 }
            if didLift { headLifts += 1 }
            if didThump { familiarTaps += 1 }
        }

        #expect((61...115).contains(soundResponses))
        #expect((12...50).contains(headLifts))
        #expect((5...29).contains(familiarTaps))
    }

    @Test("A seeded year produces plausible sleep, REM share and bout duration")
    func yearOfSleep() {
        var scheduler = DogBehaviorScheduler(seed: 0x365_D06)
        let days = 365.0
        let end = days * 86400
        var now = 0.0
        var frame = scheduler.step(now: now, localHour: localHour(at: now))
        var sleep = 0.0
        var rem = 0.0
        var bouts = 0

        while now < end {
            guard let scheduled = scheduler.nextStateTransitionAt, scheduled > now else {
                Issue.record("State timeline did not advance at \(now)")
                return
            }
            let next = min(end, scheduled)
            let duration = next - now
            if frame.state.isAsleep {
                sleep += duration
                if frame.state == .rem { rem += duration }
            }
            let wasAsleep = frame.state.isAsleep
            frame = scheduler.step(now: next, localHour: localHour(at: next))
            if frame.state.isAsleep && !wasAsleep { bouts += 1 }
            now = next
        }

        let sleepPerDay = sleep / (days * 3600)
        let remShare = rem / sleep
        let minutesPerBout = sleep / (Double(bouts) * 60)
        print(String(format: "365-day sleep simulation measured %.2f hours/day, %.2f%% REM and %.2f minutes/bout", sleepPerDay, remShare * 100, minutesPerBout))
        #expect((9...12).contains(sleepPerDay))
        #expect((0.15...0.28).contains(remShare))
        #expect((12...20).contains(minutesPerBout))
    }

    @Test("Quiet dwell uses the requested local-hour boundaries")
    func localHourBands() throws {
        func dwell(at hour: Double) throws -> TimeInterval {
            var scheduler = DogBehaviorScheduler(seed: 0x17)
            _ = scheduler.step(now: 0, localHour: hour)
            return try #require(scheduler.nextStateTransitionAt)
        }

        let night = try dwell(at: 21)
        let peak = try dwell(at: 6)
        let daytime = try dwell(at: 9)
        #expect((60...480).contains(night))
        #expect((300...1920).contains(peak))
        #expect((240...1680).contains(daytime))
        #expect(try dwell(at: 5.99) == night)
        #expect(try dwell(at: 29.99) == night)
        #expect(try dwell(at: 8.99) == peak)
        #expect(try dwell(at: 16.5) == peak)
        #expect(try dwell(at: 19.99) == peak)
        #expect(try dwell(at: 16.49) == daytime)
        #expect(try dwell(at: 20) == daytime)
    }

    @Test("REM twitch clusters and repeated sound cues use the requested distributions")
    func remClustersAndCueHabituation() throws {
        var gestures = DogBehaviorGestures(seed: 1347)
        var clusterCounts = [0, 0, 0, 0]
        var firstResponses = 0
        var repeatedResponses = 0
        let episodes = 1000

        for episode in 0..<episodes {
            let start = Double(episode) * 200
            let end = start + 180
            gestures.enter(.rem, from: .nrem, at: start, until: end, settledAt: nil)
            var clusters = 0
            while gestures.nextDeadline < end {
                let time = gestures.nextDeadline
                gestures.clearExpired(at: time)
                gestures.advanceIdle(at: time)
                if let active = gestures.active, active.start == time, case .remTwitch(_, let pulses) = active.event {
                    try #require((1...5).contains(pulses))
                    try #require((0.35...2.5).contains(active.end - active.start))
                    clusters += 1
                }
            }
            try #require((0...3).contains(clusters))
            clusterCounts[clusters] += 1

            gestures.enter(.quietAwake, from: .rem, at: end, until: end + 20, settledAt: nil)
            gestures.receive(.mildSound, at: end + 1, state: .quietAwake)
            if gestures.takeCue(at: end + 3, state: .quietAwake) != nil { firstResponses += 1 }
            gestures.receive(.mildSound, at: end + 8, state: .quietAwake)
            if gestures.takeCue(at: end + 10, state: .quietAwake) != nil { repeatedResponses += 1 }
        }

        #expect((190...310).contains(clusterCounts[0]))
        #expect((375...525).contains(clusterCounts[1]))
        #expect((190...310).contains(clusterCounts[2]))
        #expect((20...80).contains(clusterCounts[3]))
        #expect((480...620).contains(firstResponses))
        #expect((215...335).contains(repeatedResponses))
    }

    private func localHour(at time: TimeInterval) -> Double {
        (time / 3600).truncatingRemainder(dividingBy: 24)
    }
}
