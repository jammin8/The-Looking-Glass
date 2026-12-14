import Testing
import PortraitMotion

@Suite("Distance driven four beat gait")
struct WalkingLimbTests {
    @Test func contacts() {
        let length = Double(GroundStride.length)
        for (index, limb) in [LimbID.rearLeft, .frontLeft, .rearRight, .frontRight].enumerated() {
            let onset = Double(index) / 4
            #expect(!WalkingLimb(limb, distance: (onset - 0.001) * length).planted)
            #expect(WalkingLimb(limb, distance: (onset + 0.001) * length).planted)
        }
        for i in 0...400 {
            let distance = Double(i) * length / 400
            let legs = LimbID.allCases.map { WalkingLimb($0, distance: distance) }
            #expect(legs.filter(\.planted).count >= 2)
            #expect(legs.contains { $0.root.z < 0.5 && $0.planted })
            #expect(legs.contains { $0.root.z > 0.5 && $0.planted })
        }
    }

    @Test(arguments: [SIMD2<Double>(1, 0), SIMD2(0.55, -0.13), SIMD2(0.2, 0.23)])
    func continuousPlacement(direction: SIMD2<Double>) {
        for limb in LimbID.allCases {
            var last = WalkingLimb(limb, distance: 0, forward: direction)
            for i in 1...1240 {
                let leg = WalkingLimb(limb, distance: Double(i) * 0.001, forward: direction)
                if last.planted && leg.planted {
                    #expect(abs(leg.paw.z - last.paw.z + 0.001 * direction.x) < 1e-8)
                    #expect(abs(leg.paw.y - last.paw.y + 0.001 * direction.y) < 1e-8)
                }
                #expect(leg.paw.distance(to: last.paw) < 0.005)
                #expect(leg.joint.distance(to: last.joint) < 0.008)
                #expect(leg.paw.y >= 0.081 + (leg.paw.z - leg.root.z) * direction.y / direction.x - 1e-8)
                last = leg
            }
        }
    }
}
