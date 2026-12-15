import Foundation

public struct AmbientDisplaySlewState: Sendable, Codable, Equatable {
    public var currentBrightness: Double
    public var currentWhitePointKelvin: Double
    public let slewTimeConstantSeconds: Double

    public init(
        initialBrightness: Double = 0.55,
        initialWhitePointKelvin: Double = 6000.0,
        slewTimeConstantSeconds: Double = 45.0
    ) {
        self.currentBrightness = max(0.08, min(0.85, initialBrightness))
        self.currentWhitePointKelvin = max(4800.0, min(6500.0, initialWhitePointKelvin))
        self.slewTimeConstantSeconds = max(15.0, min(90.0, slewTimeConstantSeconds))
    }

    public static func targetDisplayState(
        ambientEV: Double?,
        almanacTargetBrightness: Double,
        isNightDimWindow: Bool
    ) -> (brightness: Double, whitePointKelvin: Double) {
        if isNightDimWindow {
            return (0.08, 4800.0)
        }
        if let ev = ambientEV {
            let norm = max(0.0, min(1.0, (ev + 2.0) / 11.0))
            let b = 0.12 + 0.73 * pow(norm, 0.85)
            let k = 4800.0 + 1700.0 * norm
            return (max(0.08, min(0.85, b)), max(4800.0, min(6500.0, k)))
        }
        let clampedB = max(0.08, min(0.85, almanacTargetBrightness))
        let normB = (clampedB - 0.08) / 0.77
        let k = 4800.0 + 1700.0 * max(0.0, min(1.0, normB))
        return (clampedB, k)
    }

    public mutating func step(
        dtSeconds: Double,
        ambientEV: Double?,
        almanacTargetBrightness: Double,
        isNightDimWindow: Bool
    ) {
        let dt = max(0.0, min(30.0, dtSeconds))
        let target = Self.targetDisplayState(
            ambientEV: ambientEV,
            almanacTargetBrightness: almanacTargetBrightness,
            isNightDimWindow: isNightDimWindow
        )
        let alpha = 1.0 - exp(-dt / slewTimeConstantSeconds)
        currentBrightness += (target.brightness - currentBrightness) * alpha
        currentWhitePointKelvin += (target.whitePointKelvin - currentWhitePointKelvin) * alpha
        currentBrightness = max(0.08, min(0.85, currentBrightness))
        currentWhitePointKelvin = max(4800.0, min(6500.0, currentWhitePointKelvin))
    }

    public var whitePointLinearMultiplier: (r: Double, g: Double, b: Double) {
        let warmT = max(0.0, min(1.0, (6500.0 - currentWhitePointKelvin) / 1700.0))
        return (
            r: 1.0 + 0.04 * warmT,
            g: 1.0 - 0.03 * warmT,
            b: 1.0 - 0.15 * warmT
        )
    }
}
