/// Minimal, zero-dependency 3D math primitives for deterministic cross-platform kinematics.
public struct Vec3: Sendable, Codable, Equatable {
    public var x: Double
    public var y: Double
    public var z: Double

    public static let zero = Vec3(0, 0, 0)
    public static let up = Vec3(0, 1, 0)
    public static let forward = Vec3(0, 0, 1)
    public static let right = Vec3(1, 0, 0)

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public var lengthSquared: Double { x * x + y * y + z * z }
    public var length: Double { lengthSquared.squareRoot() }

    public func normalized() -> Vec3 {
        let len = length
        guard len > 1e-9 else { return .zero }
        return Vec3(x / len, y / len, z / len)
    }

    public func dot(_ other: Vec3) -> Double {
        x * other.x + y * other.y + z * other.z
    }

    public func cross(_ other: Vec3) -> Vec3 {
        Vec3(
            y * other.z - z * other.y,
            z * other.x - x * other.z,
            x * other.y - y * other.x
        )
    }

    public func distance(to other: Vec3) -> Double {
        (self - other).length
    }

    public func lerp(to other: Vec3, t: Double) -> Vec3 {
        let c = max(0.0, min(1.0, t))
        return Vec3(
            x + (other.x - x) * c,
            y + (other.y - y) * c,
            z + (other.z - z) * c
        )
    }

    public static func + (lhs: Vec3, rhs: Vec3) -> Vec3 {
        Vec3(lhs.x + rhs.x, lhs.y + rhs.y, lhs.z + rhs.z)
    }

    public static func - (lhs: Vec3, rhs: Vec3) -> Vec3 {
        Vec3(lhs.x - rhs.x, lhs.y - rhs.y, lhs.z - rhs.z)
    }

    public static func * (lhs: Vec3, rhs: Double) -> Vec3 {
        Vec3(lhs.x * rhs, lhs.y * rhs, lhs.z * rhs)
    }
}

/// Euler angles in radians (pitch X, yaw Y, roll Z) used for human-readable pose cards and joint limits.
public struct EulerAngles: Sendable, Codable, Equatable {
    public var pitch: Double // X
    public var yaw: Double   // Y
    public var roll: Double  // Z

    public static let zero = EulerAngles(pitch: 0, yaw: 0, roll: 0)

    public init(pitch: Double = 0, yaw: Double = 0, roll: Double = 0) {
        self.pitch = pitch
        self.yaw = yaw
        self.roll = roll
    }

    public func lerp(to other: EulerAngles, t: Double) -> EulerAngles {
        let c = max(0.0, min(1.0, t))
        return EulerAngles(
            pitch: pitch + (other.pitch - pitch) * c,
            yaw: yaw + (other.yaw - yaw) * c,
            roll: roll + (other.roll - roll) * c
        )
    }

    public static func + (lhs: EulerAngles, rhs: EulerAngles) -> EulerAngles {
        EulerAngles(pitch: lhs.pitch + rhs.pitch, yaw: lhs.yaw + rhs.yaw, roll: lhs.roll + rhs.roll)
    }
}

public struct JointLimits: Sendable, Codable, Equatable {
    public let minPitch: Double
    public let maxPitch: Double
    public let minYaw: Double
    public let maxYaw: Double
    public let minRoll: Double
    public let maxRoll: Double

    public static let unrestricted = JointLimits(
        minPitch: -3.14159, maxPitch: 3.14159,
        minYaw: -3.14159, maxYaw: 3.14159,
        minRoll: -3.14159, maxRoll: 3.14159
    )

    public init(
        minPitch: Double, maxPitch: Double,
        minYaw: Double, maxYaw: Double,
        minRoll: Double, maxRoll: Double
    ) {
        self.minPitch = minPitch
        self.maxPitch = maxPitch
        self.minYaw = minYaw
        self.maxYaw = maxYaw
        self.minRoll = minRoll
        self.maxRoll = maxRoll
    }

    public func clamp(_ angles: EulerAngles) -> EulerAngles {
        EulerAngles(
            pitch: max(minPitch, min(maxPitch, angles.pitch)),
            yaw: max(minYaw, min(maxYaw, angles.yaw)),
            roll: max(minRoll, min(maxRoll, angles.roll))
        )
    }
}

/// Pure polynomial trig helpers matching `PortraitCore` to keep motion bit-consistent across Linux & Darwin.
public enum MotionMath {
    public static let pi: Double = 3.14159265358979323846
    public static let twoPi: Double = 6.28318530717958647692

    public static func sin(_ xInput: Double) -> Double {
        var x = xInput.truncatingRemainder(dividingBy: twoPi)
        if x > pi { x -= twoPi }
        if x < -pi { x += twoPi }
        if x > pi * 0.5 { x = pi - x }
        if x < -pi * 0.5 { x = -pi - x }
        let x2 = x * x
        return x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 / 362880.0))))
    }

    public static func cos(_ x: Double) -> Double {
        sin(x + pi * 0.5)
    }

    /// Quantizes continuous time to discrete storybook "on twos" pose updates (e.g. 12 Hz)
    /// so skinned motion looks hand-painted rather than glossy CG.
    public static func quantizePoseTime(_ seconds: Double, poseHz: Int = 12) -> Double {
        let hz = Double(max(1, poseHz))
        return (seconds * hz).rounded(.down) / hz
    }
}
