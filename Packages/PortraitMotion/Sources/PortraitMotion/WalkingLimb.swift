import Foundation

public struct WalkingLimb: Sendable {
    public let paw: Vec3
    private let hind: Bool

    public var joint: Vec3 {
        TwoBoneIKSolver.solve(hip: root, targetPaw: ankle,
            upperLen: hind ? 0.152 : 0.163, lowerLen: hind ? 0.139 : 0.150, bendForward: hind).kneePosition
    }

    public var toePitch: Float {
        let t = Float(swing)
        return 16 * t * t * (1 - t) * (1 - t) * (t - 0.68) * (hind ? 1.05 : 1.45)
    }

    public let pushOff: Float

    public func heelOffset(drive: Float) -> SIMD2<Float> {
        let angle = pushOff * drive
        let reach: Float = hind ? 0.040 : 0.038
        let depth: Float = 0.026
        let c = cos(angle)
        let s = sin(angle)
        return SIMD2(reach*(1-c) - depth*s, -reach*s - depth*(1-c))
    }

    public let ankle: Vec3
    public let root: Vec3
    public let planted: Bool
    public let roll: Double
    public let swing: Double

    public init(_ limb: LimbID, distance: Double, forward: SIMD2<Double> = SIMD2(1, 0), correction: SIMD2<Double> = .zero, depthSeparation: Double = 0) {
        hind = limb == .rearLeft || limb == .rearRight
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
        let clearance = min(0.025, max(0, depthSeparation))
        let crossing = arc * arc * (far ? 0 : clearance * 0.75)
        let lift = arc * (hind ? 0.061 : 0.054) * (1.20 - 0.40 * t) + crossing
        let height = 0.009 * cos(4 * Double.pi * (cycle - (hind ? 0 : 0.25)))
        let side = far ? -0.07 : 0.07
        let center = hind ? 0.286 : 0.635
        let lateral = far ? 0.012 : -0.012
        let loading = CanineMotion.ease(Float((phase - duty + 0.105) / 0.105))
        let release = 1 - CanineMotion.ease(Float(t / 0.39))
        pushOff = (hind ? -0.30 : -0.22) * loading * release
        swing = t
        planted = phase < duty
        roll = arc * (1 - t)
        let perspective = far ? min(0.025, max(0, depthSeparation)) : 0
        let shoulder = step * forward.x * (hind ? 0.037 : 0.115)
        root = Vec3(side, (hind ? 0.394 : 0.406) + height + perspective * 0.35, center + lateral + shoulder)
        paw = Vec3(side, 0.081 + perspective + lift + step * forward.y + correction.y, center + lateral + step * forward.x + correction.x)
        let fraction = hind ? 0.135 : 0.15
        ankle = Vec3(side, paw.y + (hind ? 0.078 : 0.057) + roll * (hind ? 0.015 : 0.026),
                     paw.z - (hind ? 0.038 : 0.026) + (center - paw.z) * fraction + roll * (hind ? -0.010 : 0.069))
    }
}

public struct PawContact: Sendable {
    private var anchor: SIMD2<Double>?
    private var release = SIMD2<Double>.zero

    public init() {}

    public mutating func correction(for leg: WalkingLimb, origin: SIMD2<Double>, scale: SIMD2<Double>) -> SIMD2<Double> {
        let toe = SIMD2(leg.paw.z - 0.5, leg.paw.y - 0.0808)
        let position = origin + toe * scale
        if leg.planted {
            let offset = ((anchor ?? position) - position) / scale
            if abs(offset.x) > 0.07 || abs(offset.y) > 0.055 {
                anchor = position
                release = .zero
            } else {
                if anchor == nil { anchor = position }
                release = offset
            }
            return release
        }
        anchor = nil
        let t = min(1, leg.swing * 1.6)
        return release * (1 - t * t * (3 - 2 * t))
    }
}
