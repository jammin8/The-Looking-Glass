import Foundation
import PortraitCore

struct CLIOptions {
    var days: Int = 365
    var seeds: Int = 3
    var verify: Bool = false
    var showDayTimeline: Bool = false
}

func parseArgs() -> CLIOptions {
    var opts = CLIOptions()
    let args = CommandLine.arguments
    var i = 1
    while i < args.count {
        switch args[i] {
        case "--days":
            if i + 1 < args.count, let v = Int(args[i + 1]), v > 0 { opts.days = v; i += 1 }
        case "--seeds":
            if i + 1 < args.count, let v = Int(args[i + 1]), v > 0 { opts.seeds = v; i += 1 }
        case "--verify":
            opts.verify = true
        case "--timeline":
            opts.showDayTimeline = true
        default:
            break
        }
        i += 1
    }
    return opts
}

func logError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

let opts = parseArgs()
let startUnix: Int64 = 1_767_225_600 // 2026-01-01T00:00:00Z
let totalSeconds = Int64(opts.days) * 86_400

var allPassed = true

for seedIdx in 0..<opts.seeds {
    let seed = UInt64(0x2026_0001 + seedIdx * 7919)
    var engine = WorldEngine(
        worldSeed: seed,
        initialWallClock: PortraitTimestamp(unixSeconds: startUnix),
        initialMonotonicSeconds: 0,
        maxEnabledTier: .tier1AmbientAndKnock
    )

    var now = startUnix
    let endUnix = startUnix + totalSeconds
    var rareFireDays: [Int64] = []
    var prevRareCount = 0
    var maxSpotViolations = 0
    var allOffscreenMoments = 0
    var stepsExecuted = 0

    while now < endUnix {
        // Discrete-event jump: step to next dog decision or next 15-minute almanac boundary
        let nextDecision = engine.nextScheduledDecisionTime.unixSeconds
        let nextAlmanacCheck = ((now / 900) + 1) * 900
        let nextTime = min(endUnix, max(now + 1, min(nextDecision, nextAlmanacCheck)))
        now = nextTime
        stepsExecuted += 1

        engine.advance(
            wallClock: PortraitTimestamp(unixSeconds: now),
            monotonicSeconds: now - startUnix
        )

        if engine.reservations.hasCapacityViolation(in: engine.room) {
            maxSpotViolations += 1
        }
        if engine.dogs.allSatisfy({ $0.pose == .offscreen }) {
            allOffscreenMoments += 1
        }
        if engine.diagnostics.rareEventsFired > prevRareCount {
            prevRareCount = engine.diagnostics.rareEventsFired
            rareFireDays.append((now - startUnix) / 86_400)
        }

        if opts.showDayTimeline && seedIdx == 0 && (now - startUnix) < 86_400 && stepsExecuted % 40 == 0 {
            let snap = engine.renderSnapshot()
            let date = CivilDate(timestamp: snap.timestamp)
            let dogSummary = snap.dogs.map { "\($0.dogID):\($0.pose.rawValue)@\($0.spotID)" }.joined(separator: " | ")
            print(String(format: "Day0 %02d:%02d [%@/%@] %@", date.hour, date.minute, snap.sky.dayPhase.rawValue, snap.weather.kind.rawValue, dogSummary))
        }
    }

    var gaps: [Int64] = []
    if rareFireDays.count >= 2 {
        for idx in 1..<rareFireDays.count {
            gaps.append(rareFireDays[idx] - rareFireDays[idx - 1])
        }
    }
    let minGap = gaps.min() ?? 0
    let maxGap = gaps.max() ?? 0

    print("Seed #\(seedIdx + 1) (0x\(String(seed, radix: 16))) — \(opts.days) virtual days (\(stepsExecuted) discrete steps):")
    print("  Transitions: \(engine.diagnostics.totalTransitions) | Illegal attempts: \(engine.diagnostics.illegalTransitionAttempts) | Capacity violations: \(maxSpotViolations) | All-offscreen moments: \(allOffscreenMoments)")
    print("  Social interactions: \(engine.diagnostics.socialInteractionsAccepted) | Rare events: \(engine.diagnostics.rareEventsFired) (ledger=\(engine.ledger.consumedWindowIDs.count), gaps=\(minGap)...\(maxGap)d)")
    let poseDist = engine.diagnostics.poseCounts.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
    print("  Pose distribution: \(poseDist)")

    if opts.verify {
        if engine.diagnostics.illegalTransitionAttempts > 0 {
            logError("FAIL: illegal pose transitions detected")
            allPassed = false
        }
        if maxSpotViolations > 0 {
            logError("FAIL: spot capacity violations detected")
            allPassed = false
        }
        if allOffscreenMoments > 0 {
            logError("FAIL: all dogs offscreen simultaneously")
            allPassed = false
        }
        if opts.days >= 365 {
            let years = Double(opts.days) / 365.0
            let minExpected = max(4, Int((4.0 * years).rounded(.down)))
            let maxExpected = Int((8.0 * years).rounded(.up))
            if engine.diagnostics.rareEventsFired < minExpected || engine.diagnostics.rareEventsFired > maxExpected {
                logError("FAIL: expected \(minExpected)...\(maxExpected) rare events over \(opts.days)d, got \(engine.diagnostics.rareEventsFired)")
                allPassed = false
            }
            if minGap < 24 {
                logError("FAIL: rare event min gap \(minGap)d below 24d invariant")
                allPassed = false
            }
            let requiredPoses: [PoseState] = [.sleeping, .lyingAwake, .sitting, .standing, .walking, .watchingWindow]
            for req in requiredPoses {
                if (engine.diagnostics.poseCounts[req.rawValue] ?? 0) == 0 {
                    logError("FAIL: pose starvation for \(req.rawValue)")
                    allPassed = false
                }
            }
        }
    }
}

if opts.verify && !allPassed {
    exit(1)
}
print("PortraitSimCLI verification passed.")
