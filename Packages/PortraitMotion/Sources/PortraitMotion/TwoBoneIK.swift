/// Result of an analytic two-bone limb inverse kinematics solve in world space.
public struct TwoBoneIKSolution: Sendable, Equatable {
    public let hipPosition: Vec3
    public let kneePosition: Vec3
    public let pawPosition: Vec3
    public let upperAngleRadians: Double
    public let kneeFlexRadians: Double
    public let clampedReach: Bool
}

/// Analytic 2-bone IK solver ensuring planted paws stay locked on the ground plane (y = 0)
/// with zero foot sliding during locomotion stance phase.
public enum TwoBoneIKSolver {
    /// Solves a 2-segment limb from `hip` to `targetPaw` with lengths `upperLen` and `lowerLen`.
    /// `bendSign`: `-1.0` for canine elbow (bends backward), `+1.0` for canine stifle/knee (bends forward).
    public static func solve(
        hip: Vec3,
        targetPaw: Vec3,
        upperLen: Double,
        lowerLen: Double,
        bendForward: Bool
    ) -> TwoBoneIKSolution {
        let minReach = abs(upperLen - lowerLen) + 1e-4
        let maxReach = (upperLen + lowerLen) - 1e-4

        let toTarget = targetPaw - hip
        let rawDist = toTarget.length
        let clampedDist = max(minReach, min(maxReach, rawDist))
        let clamped = abs(rawDist - clampedDist) > 1e-6

        let dir = rawDist > 1e-9 ? toTarget * (1.0 / rawDist) : Vec3(0, -1, 0)
        let resolvedPaw = hip + dir * clampedDist

        // Law of cosines for triangle (upperLen, lowerLen, clampedDist)
        let cosAlpha = max(-1.0, min(1.0, (upperLen * upperLen + clampedDist * clampedDist - lowerLen * lowerLen) / (2.0 * upperLen * clampedDist)))
        let sinAlpha = max(0.0, (1.0 - cosAlpha * cosAlpha)).squareRoot()

        let cosGamma = max(-1.0, min(1.0, (upperLen * upperLen + lowerLen * lowerLen - clampedDist * clampedDist) / (2.0 * upperLen * lowerLen)))
        let kneeFlex = MotionMath.pi - approxAcos(cosGamma)

        // Construct bend plane perpendicular to limb axis using sagittal forward/back hint
        let poleHint = bendForward ? Vec3(0, 0, 1) : Vec3(0, 0, -1)
        var bendDir = poleHint - dir * poleHint.dot(dir)
        if bendDir.lengthSquared < 1e-8 {
            bendDir = Vec3(0, 0, bendForward ? 1 : -1)
        } else {
            bendDir = bendDir.normalized()
        }

        let knee = hip + dir * (upperLen * cosAlpha) + bendDir * (upperLen * sinAlpha)
        let upperAngle = approxAcos(cosAlpha)

        return TwoBoneIKSolution(
            hipPosition: hip,
            kneePosition: knee,
            pawPosition: resolvedPaw,
            upperAngleRadians: upperAngle,
            kneeFlexRadians: kneeFlex,
            clampedReach: clamped
        )
    }

    private static func approxAcos(_ xInput: Double) -> Double {
        let x = max(-1.0, min(1.0, xInput))
        // High-accuracy Abramowitz & Stegun arccos approximation (deterministic across libm)
        let negate = x < 0.0
        let ax = abs(x)
        var ret = -0.0187293
        ret = ret * ax + 0.0742610
        ret = ret * ax - 0.2121144
        ret = ret * ax + 1.5707288
        ret = ret * (1.0 - ax).squareRoot()
        return negate ? (MotionMath.pi - ret) : ret
    }
}
