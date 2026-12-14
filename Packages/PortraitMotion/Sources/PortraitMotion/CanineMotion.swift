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
    public let phase: Float
    public let drive: Float
    public let rise: Float

    public init(motion: CanineMotion, flight: Float, compression: Float, seconds: Float) {
        let lift = CanineMotion.ease((motion.rise - 0.27) / 0.73)
        let press = CanineMotion.ease(motion.rise / 0.74)
        phase = motion.distance / GroundStride.length * 2 * .pi
        drive = motion.drive
        rise = motion.rise
        let arc = sin(.pi * min(1, max(0, flight)))
        reach = arc * (0.10 + 0.065 * flight)
        tuck = arc * (1 - flight)
        let pitch = arc * (0.065 - 0.17 * flight)
        let transfer = cos(2 * phase) * drive * 0.012
        hip = 0.106 + 0.216 * lift + transfer - compression - pitch
        shoulder = 0.127 + 0.204 * press - transfer - compression + pitch
        head = shoulder + 0.119 + 0.022 * sin(phase * 2 - 0.9) * drive + 0.004 * sin(seconds * 2.3)
    }
}
