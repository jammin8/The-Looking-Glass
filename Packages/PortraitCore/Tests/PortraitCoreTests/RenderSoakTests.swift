import Foundation
import Testing
import PortraitCore

@Suite("Render continuity evidence")
struct RenderSoakTests {
    @Test("Only completed frame intervals contribute to elapsed time and frame rate")
    func sampling() {
        var soak = RenderSoak()
        soak.sample(at: 900, footprintMiB: 82, thermal: .fair)
        soak.recordCompletedFrame(at: 901)
        soak.recordCompletedFrame(at: 901)
        soak.recordCompletedFrame(at: 901.125)
        soak.sample(at: 901.2, footprintMiB: 110.5, thermal: .serious)
        soak.recordCompletedFrame(at: 901.5)
        soak.recordCompletedFrame(at: 901.75)
        soak.sample(at: 902, footprintMiB: 90, thermal: .nominal)
        #expect(soak.current.frameIntervals == 3)
        #expect(soak.current.elapsedSeconds == 0.75)
        #expect(soak.current.maxGapSeconds == 0.375)
        #expect(soak.current.meanFPS == 4)
        #expect(soak.current.peakFootprintMiB == 110.5)
        #expect(soak.current.highestThermalLevel == .serious)
        #expect(soak.summary.contains("72h pending"))
    }

    @Test("Lifecycle interruptions, stalled rendering and backwards uptime split runs")
    func interrupted() {
        var soak = RenderSoak()
        soak.recordCompletedFrame(at: 1)
        soak.recordCompletedFrame(at: 2)
        soak.finish()
        soak.finish()
        #expect(soak.current.elapsedSeconds == 0)
        #expect(soak.longestPrevious?.elapsedSeconds == 1)
        soak.recordCompletedFrame(at: 2.1)
        soak.recordCompletedFrame(at: 5.1)
        soak.recordCompletedFrame(at: 12)
        #expect(soak.current.elapsedSeconds == 0)
        #expect(abs((soak.longestPrevious?.elapsedSeconds ?? 0) - 3) < 0.001)
        soak.recordCompletedFrame(at: 13)
        soak.sample(at: 20, footprintMiB: 101, thermal: .fair)
        #expect(soak.current.frameIntervals == 0)
        soak.recordCompletedFrame(at: 21)
        soak.recordCompletedFrame(at: 23)
        soak.recordCompletedFrame(at: 1)
        #expect(soak.current.elapsedSeconds == 0)
        soak.recordCompletedFrame(at: .nan)
        soak.recordCompletedFrame(at: .infinity)
        soak.recordCompletedFrame(at: 2)
        #expect(soak.current.elapsedSeconds == 1)
    }

    @Test("A checkpoint preserves prior evidence without crediting a restart as continuous operation")
    func restart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var soak = RenderSoak(restoringFrom: url)
        soak.recordCompletedFrame(at: 8_765_432)
        soak.sample(at: 8_765_433, footprintMiB: 97, thermal: .nominal)
        soak.recordCompletedFrame(at: 8_765_434)
        try soak.save(to: url)
        let data = try Data(contentsOf: url)
        #expect(data.count < 1024)
        #expect(!String(decoding: data, as: UTF8.self).contains("876543"))
        var restored = RenderSoak(restoringFrom: url)
        #expect(restored.longestPrevious == soak.current)
        #expect(restored.current.frameIntervals == 0)
        restored.recordCompletedFrame(at: 8_765_435)
        restored.recordCompletedFrame(at: 8_765_436)
        try restored.save(to: url)
        #expect(RenderSoak(restoringFrom: url).longestPrevious == soak.current)
        try Data("broken".utf8).write(to: url)
        #expect(RenderSoak(restoringFrom: url).longestPrevious == nil)
    }

    @Test("Duration milestones count a single uninterrupted run")
    func milestones() {
        var soak = RenderSoak()
        for tick in stride(from: 0, to: 72 * 3600, by: 5) {
            soak.recordCompletedFrame(at: Double(tick))
        }
        #expect(soak.current.durationStatus == "72h pending")
        soak.recordCompletedFrame(at: 72 * 3600)
        #expect(soak.current.durationStatus == "72h reached")
        for tick in stride(from: 72 * 3600 + 5, through: 7 * 86_400, by: 5) {
            soak.recordCompletedFrame(at: Double(tick))
        }
        #expect(soak.current.durationStatus == "7d reached")
        soak.finish()
        #expect(soak.current.durationStatus == "72h pending")
        #expect(soak.longestPrevious?.durationStatus == "7d reached")
    }
}
