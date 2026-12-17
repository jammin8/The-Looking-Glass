#if LG_PROFILE
import Foundation
import QuartzCore
import Metal

@MainActor
final class FrameBenchmark {
    static let shared = FrameBenchmark()
    private let enabled = ProcessInfo.processInfo.environment["LG_BENCHMARK"] == "1"
    private var start = 0.0
    private var finished = false
    private var cpu = [[Double](), [Double]()]
    private var gpu = [[Double](), [Double]()]
    private var intervals = [[Double](), [Double]()]
    private var submissions = [0, 0]
    private var presented = Array(repeating: [(time: Double, fps: Int)](), count: 2)
    private var timeline = [Double]()
    private var last = 0.0

    func begin(_ renderer: MetalPortraitRenderer?) -> Double {
        guard enabled, !finished else { return 0 }
        let now = CACurrentMediaTime()
        if start == 0 { start = now }
        let elapsed = now - start
        if elapsed >= 56 {
            let ordered = timeline.sorted()
            if let longest = zip(ordered, ordered.dropFirst()).max(by: { a, b in a.1 - a.0 < b.1 - b.0 }) {
                print("[Presentation] frames=\(ordered.count) longestMs=\((longest.1 - longest.0) * 1000) atSeconds=\(longest.0 - start)")
            }
            finished = true
            for i in 0...1 {
                let times = presented[i].sorted { $0.time < $1.time }
                let gaps = zip(times, times.dropFirst()).map { ($1.time - $0.time) * 1000 }
                let late = zip(gaps, times).filter { gap, frame in
                    gap > 1000.0 / Double(max(1, frame.fps)) + 1000.0 / 120.0
                }.count
                let rates = Set(times.map { $0.fps }).sorted()
                print("[Benchmark] stage=\(i) submitted=\(submissions[i]) displayed=\(times.count) presentation=\(summary(gaps)) late=\(late) maxMs=\(gaps.max() ?? 0) targetFPS=\(rates)")
                print("[Benchmark] stage=\(i) cpu=\(summary(cpu[i])) gpu=\(summary(gpu[i])) interval=\(summary(intervals[i])) thermal=\(ProcessInfo.processInfo.thermalState.rawValue)")
            }
            return 0
        }
        if elapsed >= 30, elapsed < 55, renderer?.hallMotion == false { renderer?.triggerNextRoamZone() }
        return now
    }

    func end(_ time: Double) {
        guard time > 0 else { return }
        defer { last = time }
        guard let stage = stage(time), stage == self.stage(last) else { return }
        cpu[stage].append((CACurrentMediaTime() - time) * 1000)
        intervals[stage].append((time - last) * 1000)
    }

    func observe(_ drawable: any CAMetalDrawable, submitted: Double, targetFPS: Int) {
        guard enabled, !finished, submitted - start < 55 else { return }
        let index = stage(submitted)
        if let index { submissions[index] += 1 }
        drawable.addPresentedHandler { frame in
            let timestamp = frame.presentedTime
            guard timestamp > 0 else { return }
            Task { @MainActor in
                FrameBenchmark.shared.timeline.append(timestamp)
                if let index { FrameBenchmark.shared.presented[index].append((timestamp, targetFPS)) }
            }
        }
    }

    func completed(_ time: Double, milliseconds: Double) {
        guard enabled, !finished, let stage = stage(time) else { return }
        gpu[stage].append(milliseconds)
    }

    private func stage(_ time: Double) -> Int? {
        switch time - start {
        case 5..<30: return 0
        case 31..<55: return 1
        default: return nil
        }
    }

    private func summary(_ samples: [Double]) -> String {
        let sorted = samples.sorted()
        guard !sorted.isEmpty else { return "empty" }
        return String(format: "n%d/p50%.3f/p95%.3f/p99%.3f", sorted.count, sorted[sorted.count / 2],
                      sorted[sorted.count * 95 / 100], sorted[sorted.count * 99 / 100])
    }
}
#endif
