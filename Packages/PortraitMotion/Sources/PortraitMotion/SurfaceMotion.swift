import Foundation

public struct SurfaceJump: Sendable {
    public let rise: Float
    public let launchSpeed: Float
    public let flight: Float
    public let preparation: Float = 0.24
    public let recovery: Float = 0.18
    public static let gravity: Float = 9.81
    public var duration: Float { preparation + flight + recovery }

    public init(rise: Float) {
        self.rise = rise
        let apex = max(0, rise) + (rise < 0 ? 0.042 : 0.11)
        launchSpeed = (2 * Self.gravity * apex).squareRoot()
        flight = (launchSpeed + (2 * Self.gravity * (apex - rise)).squareRoot()) / Self.gravity
    }

    public func sample(progress: Float) -> (travel: Float, height: Float, compression: Float) {
        let seconds = min(1, max(0, progress)) * duration - preparation
        if seconds <= 0 {
            let u = max(0, 1 + seconds / preparation)
            return (0, 0, 0.065 * 4 * u * (1 - u))
        }
        if seconds >= flight {
            let u = min(1, (seconds - flight) / recovery)
            return (1, rise, 0.05 * 6.75 * u * (1 - u) * (1 - u))
        }
        return (seconds / flight, seconds * (launchSpeed - 0.5 * Self.gravity * seconds), 0)
    }
}

public struct GroundStride: Sendable {
    public static let length: Float = 0.62
    public let phase: Float
    public let drawing: Int
    public let stanceOffset: Float
    public let bodyLift: Float

    public init(distance: Float) {
        phase = (distance / Self.length).truncatingRemainder(dividingBy: 1)
        let step = phase * 4
        let nearest = step.rounded()
        drawing = Int(nearest) & 3
        let local = step - nearest
        stanceOffset = local * (Self.length * 0.25)
        bodyLift = 0.012 * (drawing.isMultiple(of: 2) ? 1 - 2 * local * local : 2 * local * local)
    }
}

public struct CushionResponse: Sendable {
    public private(set) var depth: Float
    private var speed: Float = 0

    public init(occupied: Bool) {
        depth = occupied ? 1 : 0
    }

    public mutating func advance(seconds: Float, loaded: Bool, compression: Float = 0) {
        guard seconds > 0 else { return }
        let target: Float = loaded ? 1 + min(0.32, max(0, compression) * 6) : 0
        let rate: Float = loaded ? 19 : 7
        let displacement = depth - target
        let slope = speed + rate * displacement
        let decay = exp(-rate * seconds)
        depth = target + (displacement + slope * seconds) * decay
        speed = (speed - rate * slope * seconds) * decay
    }
}

public struct CushionPrint: Sendable {
    public private(set) var center = SIMD2<Float>.zero
    public private(set) var pressure: Float = 0
    private var initialized = false

    public init() {}

    public mutating func advance(at point: SIMD2<Float>, clearance: Float, load: Float, seconds: Float) {
        let weight = max(0, min(1.32, load)) * (1 - CanineMotion.ease(clearance / 0.018))
        let dt = min(0.25, max(0, seconds))
        if initialized && dt == 0 { return }
        if weight > 0 {
            let offset = point - center
            if offset.x * offset.x + offset.y * offset.y > 0.0009 { pressure = 0 }
            center = point
        }
        let rate: Float = weight > pressure ? 31 : 13
        pressure = initialized ? weight + (pressure - weight) * exp(-rate * dt) : weight
        if pressure < 0.001 { pressure = 0 }
        initialized = true
    }
}
