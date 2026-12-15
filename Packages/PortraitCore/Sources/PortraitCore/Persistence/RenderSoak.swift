import Foundation

public struct RenderSoak: Sendable {
    public struct Run: Codable, Sendable, Equatable {
        public fileprivate(set) var elapsedSeconds: Double = 0
        public fileprivate(set) var frameIntervals: UInt64 = 0
        public fileprivate(set) var maxGapSeconds: Double = 0
        public fileprivate(set) var peakFootprintMiB: Double = 0
        public fileprivate(set) var highestThermalLevel: ThermalLevel = .nominal

        public var meanFPS: Double {
            elapsedSeconds > 0 ? Double(frameIntervals) / elapsedSeconds : 0
        }

        public var durationStatus: String {
            if elapsedSeconds >= 7 * 86_400 { return "7d reached" }
            if elapsedSeconds >= 72 * 3600 { return "72h reached" }
            return "72h pending"
        }

        fileprivate var valid: Bool {
            elapsedSeconds > 0 && elapsedSeconds.isFinite && frameIntervals > 0 &&
                maxGapSeconds > 0 && maxGapSeconds <= RenderSoak.maxFrameInterval &&
                elapsedSeconds <= Double(frameIntervals) * maxGapSeconds + 0.01 &&
                peakFootprintMiB >= 0 && peakFootprintMiB.isFinite && meanFPS.isFinite
        }

        fileprivate var duration: String {
            if elapsedSeconds < 60 { return String(format: "%.0fs", floor(elapsedSeconds)) }
            let hours = floor(elapsedSeconds / 3600)
            let minutes = floor(elapsedSeconds.truncatingRemainder(dividingBy: 3600) / 60)
            return String(format: "%.0fh %02.0fm", hours, minutes)
        }
    }

    public static let maxFrameInterval: TimeInterval = 5
    public private(set) var current = Run()
    public private(set) var longestPrevious: Run?
    private var lastFrame: TimeInterval?
    private var startedAt: TimeInterval?
    private var lastFootprintMiB: Double = 0
    private var lastThermal: ThermalLevel = .nominal

    private struct Evidence: Codable {
        let current: Run?
        let longestPrevious: Run?
    }

    public init() {}

    public init(restoringFrom url: URL) {
        guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 4096,
              let data = try? Data(contentsOf: url),
              let evidence = try? JSONDecoder().decode(Evidence.self, from: data) else { return }
        longestPrevious = [evidence.current, evidence.longestPrevious].compactMap { $0 }
            .filter(\.valid).max { $0.elapsedSeconds < $1.elapsedSeconds }
    }

    public mutating func recordCompletedFrame(at uptime: TimeInterval) {
        guard uptime.isFinite, uptime >= 0 else { return }
        if let previous = lastFrame, let start = startedAt {
            let gap = uptime - previous
            if gap == 0 { return }
            if gap > 0 && gap <= Self.maxFrameInterval {
                current.frameIntervals += 1
                current.elapsedSeconds = uptime - start
                current.maxGapSeconds = max(current.maxGapSeconds, gap)
                lastFrame = uptime
                return
            }
            finish()
        }
        lastFrame = uptime
        startedAt = uptime
        current.peakFootprintMiB = lastFootprintMiB
        current.highestThermalLevel = lastThermal
    }

    public mutating func sample(at uptime: TimeInterval, footprintMiB: Double, thermal: ThermalLevel) {
        guard uptime.isFinite, uptime >= 0 else { return }
        if let previous = lastFrame, uptime - previous > Self.maxFrameInterval || uptime < previous {
            finish()
        }
        lastFootprintMiB = footprintMiB.isFinite && footprintMiB > 0 ? footprintMiB : 0
        lastThermal = thermal
        guard lastFrame != nil else { return }
        current.peakFootprintMiB = max(current.peakFootprintMiB, lastFootprintMiB)
        current.highestThermalLevel = max(current.highestThermalLevel, thermal)
    }

    public mutating func finish() {
        if current.elapsedSeconds > (longestPrevious?.elapsedSeconds ?? 0) {
            longestPrevious = current
        }
        current = Run()
        lastFrame = nil
        startedAt = nil
        lastFootprintMiB = 0
        lastThermal = .nominal
    }

    public var summary: String {
        let metrics = String(format: "%.1f fps · max gap %.0f ms · peak %.1f MiB", current.meanFPS,
                             current.maxGapSeconds * 1000, current.peakFootprintMiB)
        let previous = longestPrevious.map { " · prior best \($0.duration)" } ?? ""
        return "Run \(current.duration) (\(current.durationStatus)) · \(metrics) · \(current.highestThermalLevel)\(previous)"
    }

    public func save(to url: URL) throws {
        guard current.frameIntervals > 0 || longestPrevious != nil else { return }
        let evidence = Evidence(current: current.frameIntervals > 0 ? current : nil, longestPrevious: longestPrevious)
        try JSONEncoder().encode(evidence).write(to: url, options: .atomic)
    }
}
