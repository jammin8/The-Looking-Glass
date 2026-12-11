import Foundation
import Testing
@testable import PortraitCore

@Suite("AmbientDisplayMath: Backlight & Warm White-Point Slew")
struct AmbientDisplayMathTests {

    @Test("Dark room EV slews smoothly toward warm 4800 K low brightness without snapping")
    func darkRoomExponentialSlew() {
        var state = AmbientDisplaySlewState(initialBrightness: 0.72, initialWhitePointKelvin: 6500.0, slewTimeConstantSeconds: 45.0)
        // Step 10 seconds in a dark bedroom (EV = -1.5)
        state.step(dtSeconds: 10.0, ambientEV: -1.5, almanacTargetBrightness: 0.5, isNightDimWindow: false)
        // Must move monotonically downward, NOT snap instantly
        #expect(state.currentBrightness < 0.72 && state.currentBrightness > 0.55)
        #expect(state.currentWhitePointKelvin < 6500.0 && state.currentWhitePointKelvin > 5900.0)

        // After 5 minutes (300 s), settles close to target floor & warm 4800 K tint
        for _ in 0..<30 {
            state.step(dtSeconds: 10.0, ambientEV: -2.0, almanacTargetBrightness: 0.5, isNightDimWindow: false)
        }
        #expect(state.currentBrightness < 0.16)
        #expect(state.currentWhitePointKelvin < 4950.0)
        let rgb = state.whitePointLinearMultiplier
        #expect(rgb.r > rgb.b)
    }

    @Test("Night-dim window overrides EV to 0.08 floor and 4800 K")
    func nightDimOverridesEV() {
        let target = AmbientDisplaySlewState.targetDisplayState(ambientEV: 7.0, almanacTargetBrightness: 0.72, isNightDimWindow: true)
        #expect(target.brightness == 0.08)
        #expect(target.whitePointKelvin == 4800.0)
    }
}
