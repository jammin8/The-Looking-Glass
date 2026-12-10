import Testing
@testable import PortraitMotion

@Suite("PortraitMotion Skeleton, IK & Gait Tests")
struct PortraitMotionTests {

    @Test("Fixed quadruped template has exactly 40 bones and an acyclic parent tree rooted at .root")
    func skeletonTopologyInvariant() {
        #expect(CanineBone.allCases.count == 40)
        #expect(CanineBone.root.parent == nil)
        for bone in CanineBone.allCases where bone != .root {
            #expect(bone.parent != nil)
            // Walk up to root without cycling
            var curr: CanineBone? = bone
            var hops = 0
            while let p = curr?.parent {
                curr = p
                hops += 1
                #expect(hops <= 12)
            }
            #expect(curr == .root)
        }
    }

    @Test("Procedural walk gait achieves zero foot-slide (< 1 mm) during stance phase and exact ground contact")
    func zeroFootSlideAndGroundContact() {
        let metrics = CanineSkeletonMetrics(likeness: .demoStandIn)
        let gait = GaitGenerator(metrics: metrics)

        // Sample 240 steps over 2 full stride cycles
        let dt = (gait.cycleDurationSeconds * 2.0) / 240.0
        var lastStancePos: [LimbID: Vec3] = [:]
        var maxSlideMeters = 0.0
        var maxStanceHeightError = 0.0
        var minSwingY = 0.0

        for step in 0...240 {
            let t = Double(step) * dt
            let frame = gait.evaluate(at: t, origin: .zero)

            for sample in frame.limbs {
                let paw = sample.ik.pawPosition
                if sample.isInStance {
                    // Ground contact: planted paw stays on y = 0 within 1 mm
                    maxStanceHeightError = max(maxStanceHeightError, abs(paw.y))
                    if let prev = lastStancePos[sample.limb] {
                        let slide = prev.distance(to: paw)
                        maxSlideMeters = max(maxSlideMeters, slide)
                    }
                    lastStancePos[sample.limb] = paw
                } else {
                    // Never sink below floor during swing
                    minSwingY = min(minSwingY, paw.y)
                    lastStancePos[sample.limb] = nil
                }
            }
        }

        #expect(maxSlideMeters < 0.001, "Stance foot slide \(maxSlideMeters)m exceeded 1mm threshold")
        #expect(maxStanceHeightError < 0.001, "Planted paw height error \(maxStanceHeightError)m exceeded 1mm threshold")
        #expect(minSwingY >= -0.0005, "Swing paw penetrated floor plane: \(minSwingY)m")
    }

    @Test("Pose evaluator clamps extreme look-at targets to anatomical joint limits and quantizes on twos")
    func jointLimitClampingAndOnTwosQuantization() {
        let stand = PoseCard.standardCard(for: .standing)
        let sit = PoseCard.standardCard(for: .sitting)

        let inputA = AdditiveMotionInput(
            timeSeconds: 1.01,
            poseHz: 12,
            tailWagIntensity: 1.0,
            earAlertness: 1.0,
            lookAtYawRadians: 5.0,   // absurdly extreme target
            lookAtPitchRadians: -4.0
        )
        let inputB = AdditiveMotionInput(
            timeSeconds: 1.04,       // falls into same 12 Hz bucket (1.000...1.0833)
            poseHz: 12,
            tailWagIntensity: 1.0,
            earAlertness: 1.0,
            lookAtYawRadians: 5.0,
            lookAtPitchRadians: -4.0
        )

        let poseA = PoseEvaluator.evaluate(from: stand, to: sit, blendT: 0.5, likeness: .demoStandIn, additive: inputA)
        let poseB = PoseEvaluator.evaluate(from: stand, to: sit, blendT: 0.5, likeness: .demoStandIn, additive: inputB)

        // Identical within same 12 Hz "on twos" frame bucket
        #expect(poseA == poseB)

        // Every bone strictly obeys its anatomical joint limits
        for bone in CanineBone.allCases {
            let angle = poseA.rotations[bone] ?? .zero
            let lim = bone.limits
            #expect(angle.pitch >= lim.minPitch && angle.pitch <= lim.maxPitch)
            #expect(angle.yaw >= lim.minYaw && angle.yaw <= lim.maxYaw)
            #expect(angle.roll >= lim.minRoll && angle.roll <= lim.maxRoll)
        }
    }
}
