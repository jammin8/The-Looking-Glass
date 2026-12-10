/// Parametric physical identity for a dog built on the shared fixed-topology quadruped template.
/// Private dogs are defined purely by this tiny JSON sheet + an abstract 2–4 color UV marking map.
public struct LikenessSheet: Sendable, Codable, Equatable {
    public let id: String
    /// Total shoulder height in meters (e.g., 0.30 small terrier ... 0.65 large retriever).
    public let shoulderHeightMeters: Double
    /// Spine length relative to shoulder height (e.g., 1.15 compact ... 1.45 long-backed).
    public let bodyLengthRatio: Double
    /// Leg length relative to shoulder height (e.g., 0.48 short-legged ... 0.62 tall-legged).
    public let legLengthRatio: Double
    public let chestDepthRatio: Double
    public let muzzleLengthRatio: Double
    /// -1.0 = fully floppy drop ears, 0.0 = rose/button ears, +1.0 = upright pricked ears.
    public let earCarriage: Double
    /// -1.0 = low relaxed tail, 0.0 = level, +1.0 = curled high over back.
    public let tailCarriage: Double
    /// Fur shell expansion in meters (0.005 smooth coat ... 0.035 fluffy coat).
    public let furVolumeShellMeters: Double

    public init(
        id: String,
        shoulderHeightMeters: Double = 0.45,
        bodyLengthRatio: Double = 1.25,
        legLengthRatio: Double = 0.56,
        chestDepthRatio: Double = 0.42,
        muzzleLengthRatio: Double = 0.36,
        earCarriage: Double = -0.35,
        tailCarriage: Double = 0.25,
        furVolumeShellMeters: Double = 0.015
    ) {
        self.id = id
        self.shoulderHeightMeters = max(0.18, min(0.90, shoulderHeightMeters))
        self.bodyLengthRatio = max(0.95, min(1.75, bodyLengthRatio))
        self.legLengthRatio = max(0.35, min(0.68, legLengthRatio))
        self.chestDepthRatio = max(0.28, min(0.60, chestDepthRatio))
        self.muzzleLengthRatio = max(0.15, min(0.55, muzzleLengthRatio))
        self.earCarriage = max(-1.0, min(1.0, earCarriage))
        self.tailCarriage = max(-1.0, min(1.0, tailCarriage))
        self.furVolumeShellMeters = max(0.003, min(0.05, furVolumeShellMeters))
    }

    public static let demoStandIn = LikenessSheet(
        id: "demo-standin",
        shoulderHeightMeters: 0.46,
        bodyLengthRatio: 1.24,
        legLengthRatio: 0.56,
        chestDepthRatio: 0.42,
        muzzleLengthRatio: 0.35,
        earCarriage: -0.25,
        tailCarriage: 0.30,
        furVolumeShellMeters: 0.018
    )
}

/// Fixed 40-bone quadruped deform skeleton (ADR-001: plain deform hierarchy, no animator control rig).
public enum CanineBone: String, Sendable, Codable, Equatable, CaseIterable, Hashable {
    // Root & Spine (6)
    case root
    case pelvis
    case spineLower
    case spineMid
    case spineChest
    case sternumBreathing

    // Neck, Head & Face (10)
    case neckBase
    case neckUpper
    case head
    case jaw
    case earLeftBase
    case earLeftTip
    case earRightBase
    case earRightTip
    case eyeLeft
    case eyeRight

    // Tail (4)
    case tailBase
    case tailMid1
    case tailMid2
    case tailTip

    // Front Left Leg (5)
    case frontLeftScapula
    case frontLeftUpper
    case frontLeftLower
    case frontLeftWrist
    case frontLeftPaw

    // Front Right Leg (5)
    case frontRightScapula
    case frontRightUpper
    case frontRightLower
    case frontRightWrist
    case frontRightPaw

    // Rear Left Leg (5)
    case rearLeftHip
    case rearLeftUpper
    case rearLeftLower
    case rearLeftHock
    case rearLeftPaw

    // Rear Right Leg (5)
    case rearRightHip
    case rearRightUpper
    case rearRightLower
    case rearRightHock
    case rearRightPaw

    public var parent: CanineBone? {
        switch self {
        case .root: return nil
        case .pelvis: return .root
        case .spineLower: return .pelvis
        case .spineMid: return .spineLower
        case .spineChest: return .spineMid
        case .sternumBreathing: return .spineChest

        case .neckBase: return .spineChest
        case .neckUpper: return .neckBase
        case .head: return .neckUpper
        case .jaw: return .head
        case .earLeftBase: return .head
        case .earLeftTip: return .earLeftBase
        case .earRightBase: return .head
        case .earRightTip: return .earRightBase
        case .eyeLeft: return .head
        case .eyeRight: return .head

        case .tailBase: return .pelvis
        case .tailMid1: return .tailBase
        case .tailMid2: return .tailMid1
        case .tailTip: return .tailMid2

        case .frontLeftScapula: return .spineChest
        case .frontLeftUpper: return .frontLeftScapula
        case .frontLeftLower: return .frontLeftUpper
        case .frontLeftWrist: return .frontLeftLower
        case .frontLeftPaw: return .frontLeftWrist

        case .frontRightScapula: return .spineChest
        case .frontRightUpper: return .frontRightScapula
        case .frontRightLower: return .frontRightUpper
        case .frontRightWrist: return .frontRightLower
        case .frontRightPaw: return .frontRightWrist

        case .rearLeftHip: return .pelvis
        case .rearLeftUpper: return .rearLeftHip
        case .rearLeftLower: return .rearLeftUpper
        case .rearLeftHock: return .rearLeftLower
        case .rearLeftPaw: return .rearLeftHock

        case .rearRightHip: return .pelvis
        case .rearRightUpper: return .rearRightHip
        case .rearRightLower: return .rearRightUpper
        case .rearRightHock: return .rearRightLower
        case .rearRightPaw: return .rearRightHock
        }
    }

    public var limits: JointLimits {
        switch self {
        case .neckBase, .neckUpper:
            return JointLimits(minPitch: -0.65, maxPitch: 0.75, minYaw: -0.55, maxYaw: 0.55, minRoll: -0.25, maxRoll: 0.25)
        case .head:
            return JointLimits(minPitch: -0.55, maxPitch: 0.65, minYaw: -0.75, maxYaw: 0.75, minRoll: -0.45, maxRoll: 0.45)
        case .jaw:
            return JointLimits(minPitch: 0.0, maxPitch: 0.85, minYaw: 0.0, maxYaw: 0.0, minRoll: 0.0, maxRoll: 0.0)
        case .earLeftBase, .earRightBase, .earLeftTip, .earRightTip:
            return JointLimits(minPitch: -1.1, maxPitch: 1.1, minYaw: -0.5, maxYaw: 0.5, minRoll: -0.8, maxRoll: 0.8)
        case .tailBase, .tailMid1, .tailMid2, .tailTip:
            return JointLimits(minPitch: -0.9, maxPitch: 1.2, minYaw: -0.85, maxYaw: 0.85, minRoll: -0.3, maxRoll: 0.3)
        default:
            return JointLimits(minPitch: -1.9, maxPitch: 1.9, minYaw: -0.5, maxYaw: 0.5, minRoll: -0.5, maxRoll: 0.5)
        }
    }
}

public enum LimbID: String, Sendable, Codable, Equatable, CaseIterable {
    case frontLeft
    case frontRight
    case rearLeft
    case rearRight
}

public struct CanineSkeletonMetrics: Sendable, Equatable {
    public let likeness: LikenessSheet
    public let pelvisHeight: Double
    public let bodyLength: Double
    public let shoulderWidth: Double
    public let upperLimbLength: Double
    public let lowerLimbLength: Double

    public init(likeness: LikenessSheet) {
        self.likeness = likeness
        let legTotal = likeness.shoulderHeightMeters * likeness.legLengthRatio
        // Natural athletic knee bend (~90% of full extension) ensures full IK reach across the entire stance stride
        self.pelvisHeight = legTotal * 0.90
        self.bodyLength = likeness.shoulderHeightMeters * likeness.bodyLengthRatio
        self.shoulderWidth = likeness.shoulderHeightMeters * 0.34
        self.upperLimbLength = legTotal * 0.52
        self.lowerLimbLength = legTotal * 0.48
    }

    public func hipOrigin(for limb: LimbID, rootPosition: Vec3) -> Vec3 {
        let halfW = shoulderWidth * 0.5
        let halfL = bodyLength * 0.42
        switch limb {
        case .frontLeft:
            return rootPosition + Vec3(-halfW, pelvisHeight, halfL)
        case .frontRight:
            return rootPosition + Vec3(halfW, pelvisHeight, halfL)
        case .rearLeft:
            return rootPosition + Vec3(-halfW, pelvisHeight, -halfL)
        case .rearRight:
            return rootPosition + Vec3(halfW, pelvisHeight, -halfL)
        }
    }
}
