import Foundation

public struct CanineMotion: Sendable {
    public private(set) var heading: Float?
    public private(set) var look: Float = 0
    public private(set) var rise: Float = 0
    public private(set) var distance: Float = 0
    public private(set) var drive: Float = 0
    public private(set) var pivot: Float = 0

    public init() {}

    public mutating func steer(toward target: Float, moving: Bool, seconds: Float) -> Float {
        let dt = min(0.1, max(0, seconds))
        let current = heading ?? target
        let error = atan2(sin(target - current), cos(target - current))
        let turn = min(3.9 * dt, max(-3.9 * dt, error * (1 - exp(-10 * dt))))
        heading = current + turn
        look += (min(0.52, max(-0.52, error)) - look) * (1 - exp(-12 * dt))
        pivot = turn
        rise = min(1, max(0, rise + dt * (moving ? 1.15 : -0.91)))
        return max(0, cos(error - turn)) * Self.ease((rise - 0.72) / 0.28)
    }

    public mutating func advance(meters: Float, jumping: Bool, seconds: Float) {
        let step = jumping ? 0 : meters + abs(pivot) * 0.135
        distance += step
        let target = min(1, step / max(0.0001, seconds * 0.38))
        drive += (target - drive) * (1 - exp(-12 * seconds))
    }

    public static func ease(_ x: Float) -> Float {
        let t = max(0, min(1, x))
        return t * t * (3 - 2 * t)
    }
}

public struct CaninePose: Sendable {
    public let hip: Float
    public let shoulder: Float
    public let head: Float
    public let reach: Float
    public let tuck: Float
    public let rearLift: Float
    public let phase: Float
    public let drive: Float
    public let rise: Float

    public init(motion: CanineMotion, flight: Float, compression: Float, seconds: Float, landing: Float = 0) {
        let lift = CanineMotion.ease((motion.rise - 0.27) / 0.73)
        let press = CanineMotion.ease(motion.rise / 0.74)
        phase = motion.distance / GroundStride.length * 2 * .pi
        drive = motion.drive
        rise = motion.rise
        let arc = sin(.pi * min(1, max(0, flight)))
        reach = arc * (0.10 + 0.065 * flight)
        tuck = arc * (1 - flight)
        rearLift = reach * 0.74 + landing * 0.091
        let pitch = arc * (0.065 - 0.17 * flight)
        let transfer = cos(2 * phase) * drive * 0.012
        hip = 0.106 + 0.216 * lift + transfer - compression - pitch + 0.038 * landing
        shoulder = 0.127 + 0.204 * press - transfer - compression + pitch
        head = shoulder + 0.119 + 0.022 * sin(phase * 2 - 0.9) * drive + 0.004 * sin(seconds * 2.3)
    }
}

public struct BedTraversal: Sendable {
    public let jump: SurfaceJump
    public let tread: Float
    public let duration: Float

    public init(rise: Float, distance: Float) {
        jump = SurfaceJump(rise: rise)
        tread = min(0.25, 0.48 / max(0.01, distance))
        duration = jump.duration + 0.79
    }

    public func sample(progress: Float) -> (travel: Float, height: Float, compression: Float, flight: Float, stepping: Bool, load: Float, landing: Float) {
        let down = jump.rise < 0
        let time = progress * duration - (down ? 0.79 : 0)
        let phase = jump.sample(progress: time / jump.duration)
        let step = CanineMotion.ease((time - (down ? -0.79 : jump.duration)) / 0.79)
        let travel = step * tread + phase.travel * (1 - tread)
        let weight = down ? (jump.preparation - time) / 0.10 : (time - jump.preparation - jump.flight) / 0.10
        let impact = time - jump.preparation - jump.flight
        let landing = CanineMotion.ease(1 + impact / 0.19) * (1 - CanineMotion.ease(impact / 0.145))
        return (travel, phase.height, phase.compression, phase.travel, time < 0 || time > jump.duration, CanineMotion.ease(weight), landing)
    }
}

public struct GroundPlant: Sendable {
    private var planted: SIMD2<Float>?
    private var adjustment = SIMD2<Float>.zero

    public init() {}

    public mutating func position(local: SIMD2<Float>, origin: SIMD2<Float>, heading: Float,
                                  contact: Bool, swing: Float, weight: Float) -> SIMD2<Float> {
        guard weight > 0.15 else {
            planted = nil
            adjustment = .zero
            return local
        }
        guard contact else {
            planted = nil
            return local + adjustment * (1 - CanineMotion.ease(swing * 1.5)) * weight
        }
        let forward = SIMD2(cos(heading), sin(heading))
        let side = SIMD2(forward.y, -forward.x)
        let position = origin + forward * local.x + side * local.y
        let error = (planted ?? position) - position
        let length = (error.x * error.x + error.y * error.y).squareRoot()
        let limit = min(1, 0.074 / max(0.001, length))
        planted = position + error * limit
        adjustment = SIMD2(error.x * forward.x + error.y * forward.y, error.x * side.x + error.y * side.y) * limit
        return local + adjustment * weight
    }
}
