import Foundation

public struct CanineMotion: Sendable {
    public private(set) var heading: Float?
    public private(set) var look: Float = 0
    public private(set) var rise: Float = 0
    public private(set) var distance: Float = 0
    public private(set) var drive: Float = 0
    public private(set) var pivot: Float = 0

    public init() {}

    public var foldedWeight: Float {
        1 - Self.ease((rise - 0.08) / 0.29)
    }

    public var cushionTurn: Float {
        Self.ease((rise - 0.716) / 0.20)
    }

    public var portraitRegistration: Float {
        1 - Self.ease((rise - 0.32) / 0.19)
    }

    public func cushionHeading(toward target: Float, rest: Float = -0.34) -> Float {
        let delta = atan2(sin(target - rest), cos(target - rest))
        return rest + delta * cushionTurn
    }

    public mutating func steer(toward target: Float, moving: Bool, seconds: Float) -> Float {
        let dt = min(0.1, max(0, seconds))
        let current = heading ?? target
        let error = atan2(sin(target - current), cos(target - current))
        let turn = min(3.9 * dt, max(-3.9 * dt, error * (1 - exp(-10 * dt))))
        heading = current + turn
        look += (min(0.52, max(-0.52, error)) - look) * (1 - exp(-12 * dt))
        pivot = turn
        let finishingTurn = !moving && rise >= 0.75 && abs(error - turn) > 0.22
        if !finishingTurn {
            rise = min(1, max(0, rise + dt * (moving ? 1.15 : -0.91)))
        }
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
    public let tailLift: Float
    public let restShift: Float
    public let windowSit: Bool
    public let sit: Float
    public let stride: WalkCapture
    public let pelvisShift: Float
    public let ribShift: Float
    public let neckShift: Float
    public let hip: Float
    public let shoulder: Float
    public let head: Float
    public let reach: Float
    public let tuck: Float
    public let rearLift: Float
    public let rearReach: Float
    public let foreLift: Float
    public let pitch: Float
    public let gaze: Float
    public let balance: Float
    public let phase: Float
    public let drive: Float
    public let rise: Float

    public func foldedPaw(hind: Bool, near: Bool) -> Float {
        let start: Float = (hind ? 0.390 : 0.183) + (near ? 0.122 : 0)
        return 1 - CanineMotion.ease((rise - start) / 0.204)
    }

    public func unfoldingPaw(hind: Bool, near: Bool) -> SIMD2<Float> {
        let folded = foldedPaw(hind: hind, near: near)
        if windowSit {
            return SIMD2((hind ? 0.068 : 0.022) * folded, 0.052 * folded * (1 - folded))
        }
        let reach: Float = hind ? 0.073 : 0.089
        let clearance: Float = hind ? 0.024 : 0.032
        return SIMD2(reach * folded, clearance * 4 * folded * (1 - folded))
    }

    public func guidedRearKnee(_ knee: SIMD3<Float>, hipZ: Float, near: Bool) -> SIMD3<Float> {
        guard !near, !windowSit, rise > 0.385, rise < 0.695 else { return knee }
        let engage = CanineMotion.ease((rise - 0.385) / 0.085)
        let release = CanineMotion.ease((rise - 0.57) / 0.125)
        let lift = CanineMotion.ease((rise - 0.40) / 0.10)
        let lower = CanineMotion.ease((rise - 0.50) / 0.14)
        let target = SIMD3<Float>(-0.119, 0.095 + 0.016 * lift - 0.026 * lower, hipZ - 0.003)
        return knee + (target - knee) * (engage * (1 - release))
    }

    public var footDrive: Float {
        stride.weight * CanineMotion.ease((rise - 0.716) / 0.164)
    }

    public func supportShift(hind: Bool) -> Float {
        func unload(_ near: Bool) -> Float {
            let fold = foldedPaw(hind: hind, near: near)
            return 4 * fold * (1 - fold)
        }
        return (unload(false) - unload(true)) * (hind ? 0.012 : 0.015)
    }

    public var chestReach: Float {
        CanineMotion.ease((rise - 0.12) / 0.32) * (1 - CanineMotion.ease((rise - 0.46) / 0.43)) * 0.022
    }

    public var headLead: Float {
        CanineMotion.ease(rise / 0.23) * (1 - CanineMotion.ease((rise - 0.26) / 0.39))
    }

    public init(motion: CanineMotion, flight: Float, compression: Float, seconds: Float, landing: Float = 0, action: JumpAction? = nil, gaze: Float = 0, sitting: Bool = false,
                thump: Float = 0, adjustment: Float = 0) {
        let quiet = sitting ? Float(0) : motion.foldedWeight
        tailLift = min(1, max(0, thump)) * quiet
        restShift = max(-1, min(1, adjustment)) * quiet * 0.013
        let lift = CanineMotion.ease((motion.rise - 0.40) / 0.55)
        let press = CanineMotion.ease((motion.rise - 0.23) / 0.52)
        phase = motion.distance / GroundStride.length * 2 * .pi
        drive = motion.drive
        rise = motion.rise
        let arc = sin(.pi * min(1, max(0, flight)))
        reach = action?.front ?? arc * (0.10 + 0.065 * flight)
        rearReach = action?.rear ?? -reach
        tuck = arc * (1 - flight)
        foreLift = action?.foreLift ?? tuck * 0.085
        rearLift = action?.rearLift ?? reach * 0.74 + landing * 0.091
        pitch = action?.pitch ?? arc * (0.065 - 0.17 * flight)
        balance = action?.balance ?? 0
        let walking = action == nil ? drive * (1 - arc) : 0
        stride = WalkCapture(cycle: motion.distance / GroundStride.length, weight: walking)
        self.gaze = gaze + stride.nod
        let rearSupport = phase - 0.58 * .pi
        let frontSupport = phase - 1.12 * .pi
        pelvisShift = -0.013 * cos(rearSupport) * walking
        ribShift = -0.010 * cos(frontSupport) * walking
        neckShift = -0.005 * cos(frontSupport - 0.38) * walking
        let rearRise = 0.004 * cos(2 * rearSupport) * walking + stride.pelvis * 0.82
        let frontRise = 0.003 * cos(2 * frontSupport) * walking + stride.chest
        hip = 0.106 + 0.216 * lift + rearRise - compression - pitch + (action == nil ? 0.038 * landing : 0)
        windowSit = sitting
        sit = sitting ? 1 - press : 0
        shoulder = 0.127 + 0.204 * press + frontRise - compression + pitch + 0.197 * sit
        head = shoulder + 0.119 + pitch * 0.58 + gaze * 0.072 - frontRise * 0.8 + stride.head * 0.78 + 0.004 * sin(seconds * 2.3) * (1 - quiet)
    }
}

public struct JumpAction: Sendable {
    public let front: Float
    public let rear: Float
    public let foreLift: Float
    public let rearLift: Float
    public let pitch: Float
    public let balance: Float
}

public struct BedTraversal: Sendable {
    public let jump: SurfaceJump
    public let tread: Float
    public let duration: Float
    public let speed: Float
    private let distance: Float
    private let approach: Float

    public init(rise: Float, distance: Float) {
        jump = SurfaceJump(rise: rise)
        self.distance = max(0.01, distance)
        tread = min(0.41, (rise < 0 ? 0.63 : 0.68) / self.distance)
        approach = 1.14
        duration = jump.duration + approach
        speed = self.distance * (1 - tread) / (jump.flight + (jump.preparation + jump.recovery) * 0.5)
    }

    public func sample(progress: Float) -> (travel: Float, height: Float, compression: Float, flight: Float, stepping: Bool, load: Float, landing: Float, action: JumpAction?, gaze: Float) {
        let down = jump.rise < 0
        let time = min(1, max(0, progress)) * duration - (down ? approach : 0)
        let phase = jump.sample(progress: time / jump.duration)
        let step = CanineMotion.ease((time - (down ? -approach : jump.duration)) / approach)
        let impact = time - jump.preparation - jump.flight
        let push = min(1, max(0, time / jump.preparation))
        let brake = min(1, max(0, impact / jump.recovery))
        let accelerationDistance = speed * jump.preparation * 0.5
        let brakingDistance = speed * jump.recovery * 0.5
        let pushed = accelerationDistance * push * push
        let remaining = brakingDistance * (1 - brake) * (1 - brake)
        let airborne = speed * jump.flight * phase.travel
        let travel = step * tread + (pushed + airborne + brakingDistance - remaining) / distance
        let weight = down ? (jump.preparation - time) / 0.10 : impact / 0.10
        let landing = CanineMotion.ease(1 + impact / 0.19) * (1 - CanineMotion.ease(impact / 0.145))
        let stepping = time < 0 || time > jump.duration
        let action = stepping ? nil : articulation(push: push, pushed: pushed, flight: phase.travel,
                                                  remaining: remaining, brake: brake, landing: landing)
        let focus = CanineMotion.ease((time + 0.5) / 0.52)
        let release = CanineMotion.ease((impact + 0.14) / (jump.recovery + 0.14))
        let gaze = down ? -0.39 * focus * (1 - release) : 0.18 * focus * (1 - CanineMotion.ease(phase.travel / 0.75))
        return (min(1, max(0, travel)), phase.height, phase.compression, phase.travel, stepping, CanineMotion.ease(weight), landing, action, gaze)
    }

    private func articulation(push: Float, pushed: Float, flight: Float, remaining: Float, brake: Float, landing: Float) -> JumpAction {
        let down = jump.rise < 0
        let gather = CanineMotion.ease((push - 0.28) / 0.72)
        let extend = CanineMotion.ease((flight - 0.08) / 0.78)
        let trail = CanineMotion.ease(flight / 0.35)
        let swing = CanineMotion.ease((flight - 0.32) / 0.68)
        let arc = sin(.pi * flight)
        let rearPlant = CanineMotion.ease(push / 0.38) * speed * jump.preparation * 0.21 - pushed
        let rear = (rearPlant * (1 - trail) - 0.146 * trail) * (1 - swing) + remaining * 0.22 * landing
        let front = -min(pushed, 0.035) * (1 - gather) + gather * (0.032 * (1 - extend) + remaining * extend)
        let foreLift = gather * (1 - extend) * (down ? 0.078 : 0.146)
        let rearLift = 0.052 * arc + 0.091 * landing
        let takeoff: Float = down ? -0.018 : 0.054
        let pitch = takeoff * gather * (1 - extend) - (down ? 0.055 : 0.021) * extend * (1 - CanineMotion.ease(brake))
        let balance = gather * (0.68 + 0.32 * arc) * (1 - CanineMotion.ease((brake + 0.16 * flight) / 1.16))
        return JumpAction(front: front, rear: rear, foreLift: foreLift, rearLift: rearLift, pitch: pitch, balance: balance)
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
