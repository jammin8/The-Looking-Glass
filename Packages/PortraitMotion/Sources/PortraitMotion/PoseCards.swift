public enum PoseCardID: String, Sendable, Codable, Equatable, CaseIterable {
    case standing
    case sitting
    case lyingAwake
    case sleeping
    case stretching
    case yawning
    case watchingWindow
}

/// Data-driven key pose card defining pelvis drop and target joint rotations on the 40-bone skeleton.
public struct PoseCard: Sendable, Codable, Equatable {
    public let id: PoseCardID
    /// Vertical pelvis offset relative to standing height (0.0 = standing, negative = lowered).
    public let pelvisDropFactor: Double
    public let boneRotations: [CanineBone: EulerAngles]

    public init(id: PoseCardID, pelvisDropFactor: Double, boneRotations: [CanineBone: EulerAngles]) {
        self.id = id
        self.pelvisDropFactor = pelvisDropFactor
        self.boneRotations = boneRotations
    }

    public static func standardCard(for id: PoseCardID) -> PoseCard {
        switch id {
        case .standing:
            return PoseCard(id: .standing, pelvisDropFactor: 0.0, boneRotations: [
                .neckBase: EulerAngles(pitch: -0.20),
                .head: EulerAngles(pitch: 0.15),
                .tailBase: EulerAngles(pitch: 0.25)
            ])
        case .sitting:
            return PoseCard(id: .sitting, pelvisDropFactor: -0.38, boneRotations: [
                .pelvis: EulerAngles(pitch: -0.45),
                .spineLower: EulerAngles(pitch: 0.20),
                .neckBase: EulerAngles(pitch: -0.15),
                .head: EulerAngles(pitch: 0.10),
                .rearLeftUpper: EulerAngles(pitch: 1.15),
                .rearLeftLower: EulerAngles(pitch: -1.45),
                .rearRightUpper: EulerAngles(pitch: 1.15),
                .rearRightLower: EulerAngles(pitch: -1.45)
            ])
        case .lyingAwake:
            return PoseCard(id: .lyingAwake, pelvisDropFactor: -0.78, boneRotations: [
                .pelvis: EulerAngles(pitch: -0.08),
                .neckBase: EulerAngles(pitch: -0.35),
                .head: EulerAngles(pitch: 0.22),
                .frontLeftUpper: EulerAngles(pitch: -0.95),
                .frontLeftLower: EulerAngles(pitch: 0.95),
                .frontRightUpper: EulerAngles(pitch: -0.95),
                .frontRightLower: EulerAngles(pitch: 0.95),
                .rearLeftUpper: EulerAngles(pitch: 1.25),
                .rearRightUpper: EulerAngles(pitch: 1.25)
            ])
        case .sleeping:
            return PoseCard(id: .sleeping, pelvisDropFactor: -0.82, boneRotations: [
                .pelvis: EulerAngles(pitch: -0.05, roll: 0.25),
                .spineMid: EulerAngles(yaw: 0.35),
                .neckBase: EulerAngles(pitch: 0.25, yaw: 0.30),
                .head: EulerAngles(pitch: 0.20, yaw: 0.25, roll: 0.20),
                .tailBase: EulerAngles(pitch: -0.40, yaw: 0.45)
            ])
        case .stretching:
            return PoseCard(id: .stretching, pelvisDropFactor: -0.25, boneRotations: [
                .pelvis: EulerAngles(pitch: 0.35),
                .spineChest: EulerAngles(pitch: -0.45),
                .neckBase: EulerAngles(pitch: -0.35),
                .frontLeftUpper: EulerAngles(pitch: -1.10),
                .frontRightUpper: EulerAngles(pitch: -1.10),
                .tailBase: EulerAngles(pitch: 0.55)
            ])
        case .yawning:
            return PoseCard(id: .yawning, pelvisDropFactor: -0.74, boneRotations: [
                .neckBase: EulerAngles(pitch: -0.45),
                .head: EulerAngles(pitch: -0.20),
                .jaw: EulerAngles(pitch: 0.72),
                .earLeftBase: EulerAngles(pitch: -0.35),
                .earRightBase: EulerAngles(pitch: -0.35)
            ])
        case .watchingWindow:
            return PoseCard(id: .watchingWindow, pelvisDropFactor: -0.34, boneRotations: [
                .pelvis: EulerAngles(pitch: -0.42),
                .neckBase: EulerAngles(pitch: -0.35),
                .head: EulerAngles(pitch: -0.15),
                .earLeftBase: EulerAngles(pitch: 0.25),
                .earRightBase: EulerAngles(pitch: 0.25)
            ])
        }
    }
}

/// Additive procedural motion parameters layered onto blended pose cards.
public struct AdditiveMotionInput: Sendable, Equatable {
    public let timeSeconds: Double
    /// Pose cadence ("on twos" = 12 Hz).
    public let poseHz: Int
    /// Breathing rate in Hz (e.g., 0.22 sleeping, 0.35 awake).
    public let breathRateHz: Double
    public let breathAmplitude: Double
    /// Tail wag intensity [0.0...1.0].
    public let tailWagIntensity: Double
    /// Ear alertness [0.0...1.0].
    public let earAlertness: Double
    /// Desired viewer look-at yaw/pitch in radians (automatically split & clamped across neck + head).
    public let lookAtYawRadians: Double
    public let lookAtPitchRadians: Double

    public init(
        timeSeconds: Double,
        poseHz: Int = 12,
        breathRateHz: Double = 0.25,
        breathAmplitude: Double = 0.06,
        tailWagIntensity: Double = 0.0,
        earAlertness: Double = 0.0,
        lookAtYawRadians: Double = 0.0,
        lookAtPitchRadians: Double = 0.0
    ) {
        self.timeSeconds = timeSeconds
        self.poseHz = poseHz
        self.breathRateHz = breathRateHz
        self.breathAmplitude = breathAmplitude
        self.tailWagIntensity = max(0.0, min(1.0, tailWagIntensity))
        self.earAlertness = max(0.0, min(1.0, earAlertness))
        self.lookAtYawRadians = lookAtYawRadians
        self.lookAtPitchRadians = lookAtPitchRadians
    }
}

public struct EvaluatedPose: Sendable, Equatable {
    public let quantizedTimeSeconds: Double
    public let pelvisDropFactor: Double
    public let rotations: [CanineBone: EulerAngles]
}

/// Blends pose cards and layers procedural breathing, tail wag, ear perk, and clamped viewer look-at.
public enum PoseEvaluator {
    public static func evaluate(
        from startCard: PoseCard,
        to endCard: PoseCard,
        blendT: Double,
        likeness: LikenessSheet,
        additive: AdditiveMotionInput
    ) -> EvaluatedPose {
        let qTime = MotionMath.quantizePoseTime(additive.timeSeconds, poseHz: additive.poseHz)
        let t = max(0.0, min(1.0, blendT))
        let smoothT = t * t * (3.0 - 2.0 * t)
        let pelvisDrop = startCard.pelvisDropFactor + (endCard.pelvisDropFactor - startCard.pelvisDropFactor) * smoothT

        var out: [CanineBone: EulerAngles] = [:]
        for bone in CanineBone.allCases {
            let a = startCard.boneRotations[bone] ?? .zero
            let b = endCard.boneRotations[bone] ?? .zero
            out[bone] = a.lerp(to: b, t: smoothT)
        }

        // Likeness baseline carriage for ears & tail
        let earRestPitch = likeness.earCarriage * 0.55
        out[.earLeftBase] = (out[.earLeftBase] ?? .zero) + EulerAngles(pitch: earRestPitch + additive.earAlertness * 0.35)
        out[.earRightBase] = (out[.earRightBase] ?? .zero) + EulerAngles(pitch: earRestPitch + additive.earAlertness * 0.35)
        out[.tailBase] = (out[.tailBase] ?? .zero) + EulerAngles(pitch: likeness.tailCarriage * 0.45)

        // Breathing ribcage expansion
        let breathWave = MotionMath.sin(qTime * additive.breathRateHz * MotionMath.twoPi) * additive.breathAmplitude
        out[.sternumBreathing] = (out[.sternumBreathing] ?? .zero) + EulerAngles(pitch: breathWave)

        // Spring-delayed tail wag wave traveling down the tail chain
        if additive.tailWagIntensity > 0.001 {
            let wagFreq = 2.4
            let baseWag = MotionMath.sin(qTime * wagFreq * MotionMath.twoPi) * 0.45 * additive.tailWagIntensity
            let mid1Wag = MotionMath.sin((qTime - 0.06) * wagFreq * MotionMath.twoPi) * 0.35 * additive.tailWagIntensity
            let mid2Wag = MotionMath.sin((qTime - 0.12) * wagFreq * MotionMath.twoPi) * 0.25 * additive.tailWagIntensity
            out[.tailBase] = (out[.tailBase] ?? .zero) + EulerAngles(yaw: baseWag)
            out[.tailMid1] = (out[.tailMid1] ?? .zero) + EulerAngles(yaw: mid1Wag)
            out[.tailMid2] = (out[.tailMid2] ?? .zero) + EulerAngles(yaw: mid2Wag)
        }

        // Distribute viewer look-at across neckBase (25%), neckUpper (30%), head (45%)
        out[.neckBase] = (out[.neckBase] ?? .zero) + EulerAngles(
            pitch: additive.lookAtPitchRadians * 0.25,
            yaw: additive.lookAtYawRadians * 0.25
        )
        out[.neckUpper] = (out[.neckUpper] ?? .zero) + EulerAngles(
            pitch: additive.lookAtPitchRadians * 0.30,
            yaw: additive.lookAtYawRadians * 0.30
        )
        out[.head] = (out[.head] ?? .zero) + EulerAngles(
            pitch: additive.lookAtPitchRadians * 0.45,
            yaw: additive.lookAtYawRadians * 0.45
        )

        // Enforce anatomical joint limits on every bone
        for bone in CanineBone.allCases {
            if let angle = out[bone] {
                out[bone] = bone.limits.clamp(angle)
            }
        }

        return EvaluatedPose(
            quantizedTimeSeconds: qTime,
            pelvisDropFactor: pelvisDrop,
            rotations: out
        )
    }
}
