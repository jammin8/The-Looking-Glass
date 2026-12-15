import Foundation

public struct PaintedLight: Sendable {
    public let sky: SIMD4<Float>
    public let lamp: SIMD4<Float>
    public let windowX: Float

    public init(room: RoomStyleID, portrait: Bool, windowX: Float, sundial: LivingSundialState,
                weather: WeatherState, candle: Float, fire: Float) {
        let altitude = Float(sundial.solarAltitudeDeg)
        let east = sin(Float(sundial.solarAzimuthDeg) * .pi / 180) * cos(altitude * .pi / 180)
        let cloud = Float(weather.cloudCover)
        let highSun = min(1, max(0, altitude / 60))
        let clearBeam = min(1, max(0, altitude / 11)) * (1 - cloud) * (1 - cloud)
        let night = min(1, max(0, -altitude / 8))
        let moon = min(1, max(0, Float(sundial.lunarAltitudeDeg) / 25))
            * Float(sundial.moonIllumination) * night * (1 - cloud)
        sky = SIMD4(east, highSun, clearBeam, moon)
        self.windowX = windowX
        switch room {
        case .enchantedStoneHearth:
            lamp = portrait ? SIMD4(0.109, 0.365, fire, 0.38) : SIMD4(0.165, 0.385, fire, 0.44)
        case .candlelitWinterHall:
            lamp = portrait ? SIMD4(0.728, 0.385, fire, 0.27) : SIMD4(0.736, 0.367, fire, 0.30)
        case .botanicalConservatory:
            lamp = SIMD4(0.90, portrait ? 0.598 : 0.79, (0.12 + 0.60 * candle + 0.22 * night) * (1 - clearBeam), 0.25)
        case .sunlitStorybookCottage:
            lamp = SIMD4(0, 0, 0, 1)
        }
    }

    public func passage(at point: SIMD2<Float>, window: SIMD4<Float>, drift: SIMD4<Float>) -> Float {
        let run = point.x - window.x + (0.5 - window.x + sky.x * 0.35) * (point.y - window.y)
        let sweep = min(1, max(0, 0.5 + run / max(0.14, 2 * window.z) + 0.08 * drift.w))
        let left = drift.x + (drift.y - drift.x) * sweep
        let right = drift.y + (drift.z - drift.y) * sweep
        return left + (right - left) * sweep
    }

    public func incident(at x: Float, width: Float, height: Float, cushion: Bool, passage: Float = 0) -> (left: SIMD3<Float>, right: SIMD3<Float>, cast: SIMD2<Float>, strength: Float) {
        let skyX = windowX + sky.x * 0.065
        let beam = 0.56 * sky.z * (1 + 0.17 * passage)
        let moon = 0.17 * sky.w * (1 + 0.063 * passage)
        let skyPower = beam + moon
        let amberPower = lamp.z / (1 + abs(lamp.x - x) * 2.5)
        let amber = SIMD3<Float>(1, 0.48, 0.18) * amberPower
        let key = SIMD3<Float>(1, 0.83 + 0.17 * sky.y, 0.62 + 0.38 * sky.y) * beam
            + SIMD3<Float>(0.40, 0.64, 1) * moon
        func fraction(_ source: Float) -> Float { min(1, max(0, 0.5 + (source - x) * 3)) }
        let right = key * fraction(skyX) + amber * fraction(lamp.x)
        let energy = skyPower + amberPower
        let distance = (x - skyX) * skyPower * (1 - 0.68 * sky.y) + (x - lamp.x) * amberPower
        let reach = min(0.55, max(-0.55, distance / max(0.08, energy)))
        let cast = SIMD2<Float>(reach * width, -height * 0.045) * (cushion ? 0.35 : 1)
        return (key + amber - right, right, cast, min(1, energy * 1.45))
    }
}

public struct WindowLightDrift: Sendable {
    private var phase = 0.0

    public init() {}

    public static func coefficients(_ drift: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4(drift.x, 2 * (drift.y - drift.x), drift.x - 2 * drift.y + drift.z, drift.w)
    }

    public mutating func advance(seconds: Double, wind: Float, reduced: Bool) -> SIMD4<Float> {
        guard !reduced else { return .zero }
        phase += min(0.25, max(0, seconds)) * (0.085 + 0.078 * Double(min(1, max(0, wind))))
        func sample(_ offset: Double) -> Float {
            Float(0.70 * sin(phase + offset) + 0.30 * sin(phase * 1.73 + offset * 0.61))
        }
        return SIMD4(sample(1.6), sample(0), sample(-1.6), Float(sin(phase * 0.47)))
    }
}
