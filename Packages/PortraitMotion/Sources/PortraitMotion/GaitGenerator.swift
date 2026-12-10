public struct LimbSample: Sendable, Equatable {
    public let limb: LimbID
    public let isInStance: Bool
    public let ik: TwoBoneIKSolution
}

public struct GaitFrame: Sendable, Equatable {
    public let timeSeconds: Double
    public let rootPosition: Vec3
    public let pelvisBobOffset: Double
    public let limbs: [LimbSample]
}

/// Procedural four-beat canine walk generator with exact stance-phase world-space paw locking.
/// Stance paws stay anchored at a fixed world Z coordinate so foot-slide is mathematically zero.
public struct GaitGenerator: Sendable {
    public let metrics: CanineSkeletonMetrics
    public let strideLengthMeters: Double
    public let cycleDurationSeconds: Double
    /// Fraction of each stride cycle the paw stays planted on the floor (walk ≈ 0.65).
    public let dutyFactor: Double
    public let stepHeightMeters: Double

    /// Standard canine lateral-sequence walk phase offsets: RL (0.0), FL (0.25), RR (0.50), FR (0.75).
    public static func phaseOffset(for limb: LimbID) -> Double {
        switch limb {
        case .rearLeft: return 0.00
        case .frontLeft: return 0.25
        case .rearRight: return 0.50
        case .frontRight: return 0.75
        }
    }

    public init(
        metrics: CanineSkeletonMetrics,
        strideLengthMeters: Double? = nil,
        cycleDurationSeconds: Double = 0.95,
        dutyFactor: Double = 0.65,
        stepHeightMeters: Double? = nil
    ) {
        self.metrics = metrics
        // Keep stride comfortably inside anatomical reach of the limbs
        let maxComfortableStride = metrics.pelvisHeight * 0.72
        self.strideLengthMeters = min(maxComfortableStride, strideLengthMeters ?? (metrics.pelvisHeight * 0.62))
        self.cycleDurationSeconds = max(0.35, cycleDurationSeconds)
        self.dutyFactor = max(0.50, min(0.80, dutyFactor))
        self.stepHeightMeters = stepHeightMeters ?? (metrics.pelvisHeight * 0.14)
    }

    public var walkSpeedMetersPerSecond: Double {
        strideLengthMeters / cycleDurationSeconds
    }

    /// Evaluates the full gait frame at `timeSeconds` traveling along +Z from `origin`.
    public func evaluate(at timeSeconds: Double, origin: Vec3 = .zero) -> GaitFrame {
        let forwardTravel = timeSeconds * walkSpeedMetersPerSecond
        let cycleFloat = timeSeconds / cycleDurationSeconds
        let pelvisBob = MotionMath.sin(cycleFloat * MotionMath.twoPi * 2.0) * (metrics.pelvisHeight * 0.025)
        let rootPos = Vec3(origin.x, origin.y + pelvisBob, origin.z + forwardTravel)

        var samples: [LimbSample] = []
        for limb in LimbID.allCases {
            let phaseOff = GaitGenerator.phaseOffset(for: limb)
            let limbCycle = cycleFloat + phaseOff
            let strideIndex = limbCycle.rounded(.down)
            let localPhase = limbCycle - strideIndex // [0.0, 1.0)

            let hipRestAtOrigin = metrics.hipOrigin(for: limb, rootPosition: origin)
            let hipNow = metrics.hipOrigin(for: limb, rootPosition: rootPos)

            // Each stride index `k` anchors the stance foot at a fixed world Z so it NEVER slides
            // while `localPhase < dutyFactor`.
            let stanceAnchorZ = hipRestAtOrigin.z + (strideIndex + dutyFactor * 0.5 - phaseOff) * strideLengthMeters
            let nextAnchorZ = stanceAnchorZ + strideLengthMeters

            let isStance = localPhase < dutyFactor
            let targetPaw: Vec3
            if isStance {
                // World-locked planted paw on floor plane (y = origin.y)
                targetPaw = Vec3(hipNow.x, origin.y, stanceAnchorZ)
            } else {
                let swingT = (localPhase - dutyFactor) / (1.0 - dutyFactor)
                let smoothT = swingT * swingT * (3.0 - 2.0 * swingT)
                let z = stanceAnchorZ + (nextAnchorZ - stanceAnchorZ) * smoothT
                let y = origin.y + MotionMath.sin(swingT * MotionMath.pi) * stepHeightMeters
                targetPaw = Vec3(hipNow.x, y, z)
            }

            let isRear = (limb == .rearLeft || limb == .rearRight)
            let ik = TwoBoneIKSolver.solve(
                hip: hipNow,
                targetPaw: targetPaw,
                upperLen: metrics.upperLimbLength,
                lowerLen: metrics.lowerLimbLength,
                bendForward: isRear
            )
            samples.append(LimbSample(limb: limb, isInStance: isStance, ik: ik))
        }

        return GaitFrame(
            timeSeconds: timeSeconds,
            rootPosition: rootPos,
            pelvisBobOffset: pelvisBob,
            limbs: samples
        )
    }
}
