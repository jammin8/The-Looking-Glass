import Foundation

public struct WalkingLimb: Sendable {
    public let paw: Vec3
    public let joint: Vec3
    public let ankle: Vec3
    public let root: Vec3
    public let planted: Bool
    public let roll: Double

    public init(_ limb: LimbID, distance: Double, forward: SIMD2<Double> = SIMD2(1, 0)) {
        let hind = limb == .rearLeft || limb == .rearRight
        let far = limb == .rearLeft || limb == .frontLeft
        let length = Double(GroundStride.length)
        let cycle = distance / length
        let beat = cycle - GaitGenerator.phaseOffset(for: limb)
        let phase = beat - floor(beat)
        let duty = hind ? 0.58 : 0.62
        let t = max(0, (phase - duty) / (1 - duty))
        let travel = t * t * t * (10 + t * (6 * t - 15))
        let step = (duty * 0.5 - phase + travel) * length
        let arc = 16 * t * t * (1 - t) * (1 - t)
        let lift = arc * (hind ? 0.061 : 0.051) * (1.20 - 0.40 * t)
        let height = 0.006 * cos(4 * Double.pi * (cycle - (hind ? 0 : 0.25)))
        let side = far ? -0.07 : 0.07
        let center = hind ? 0.286 : 0.635
        let lateral = far ? 0.012 : -0.012
        planted = phase < duty
        roll = arc * (1 - t)
        root = Vec3(side, (hind ? 0.394 : 0.406) + height, center + lateral)
        paw = Vec3(side, 0.081 + lift + step * forward.y, center + lateral + step * forward.x)
        let fraction = hind ? 0.25 : 0.15
        ankle = Vec3(side, paw.y + (hind ? 0.092 : 0.058),
                     paw.z - (hind ? 0.048 : 0.026) + (center - paw.z) * fraction + roll * (hind ? -0.043 : 0.060))
        let solution = TwoBoneIKSolver.solve(hip: root, targetPaw: ankle,
            upperLen: hind ? 0.168 : 0.174, lowerLen: hind ? 0.148 : 0.163, bendForward: hind)
        joint = solution.kneePosition
    }
}
