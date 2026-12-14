#if LG_PROFILE
import Foundation
import QuartzCore

@MainActor
final class FrameBenchmark {
    static let shared = FrameBenchmark()
    private let enabled = ProcessInfo.processInfo.environment["LG_BENCHMARK"] == "1"
    private var start = 0.0
    private var finished = false
    private var cpu = [[Double](), [Double]()]
    private var gpu = [[Double](), [Double]()]
    private var intervals = [[Double](), [Double]()]
    private var last = 0.0

    func begin(_ renderer: MetalPortraitRenderer?) -> Double {
        guard enabled, !finished else { return 0 }
        let now = CACurrentMediaTime()
        if start == 0 { start = now }
        let elapsed = now - start
        if elapsed >= 55 {
            finished = true
            for i in 0...1 {
                print("[Benchmark] stage=\(i) cpu=\(summary(cpu[i])) gpu=\(summary(gpu[i])) interval=\(summary(intervals[i])) thermal=\(ProcessInfo.processInfo.thermalState.rawValue)")
            }
            return 0
        }
        if elapsed >= 30, renderer?.hallMotion == false { renderer?.triggerNextRoamZone() }
        return now
    }

    func end(_ time: Double) {
        guard time > 0 else { return }
        defer { last = time }
        guard let stage = stage(time), stage == self.stage(last) else { return }
        cpu[stage].append((CACurrentMediaTime() - time) * 1000)
        intervals[stage].append((time - last) * 1000)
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
