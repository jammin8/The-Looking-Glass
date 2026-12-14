import PortraitCore
import Testing

@Test("Fixed frame modes compensate only until the window matches the requested orientation")
func frameOrientationFallback() {
    #expect(FrameOrientationMode.portrait3x4.canvasQuarterTurns(width: 1024, height: 768) == 1)
    #expect(FrameOrientationMode.landscape4x3.canvasQuarterTurns(width: 768, height: 1024) == -1)
    #expect(FrameOrientationMode.portrait3x4.canvasQuarterTurns(width: 768, height: 1024) == 0)
    #expect(FrameOrientationMode.landscape4x3.canvasQuarterTurns(width: 1024, height: 768) == 0)
    #expect(FrameOrientationMode.autoFollowDevice.canvasQuarterTurns(width: 1024, height: 768) == 0)
    #expect(FrameOrientationMode.autoFollowDevice.canvasQuarterTurns(width: 768, height: 1024) == 0)
}
