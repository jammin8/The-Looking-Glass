import Foundation
import Testing
import PortraitMotion

@Suite("Distance driven four beat gait")
struct WalkingLimbTests {
    @Test func toePivotStaysPlanted() {
        for id in LimbID.allCases {
            let hind = id == .rearLeft || id == .rearRight
            let reach: Float = hind ? 0.040 : 0.038
            var highest: Float = 0
            var previous: Float?
            for tick in 0...500 {
                let limb = WalkingLimb(id, distance: Double(tick) * Double(GroundStride.length) / 500)
                let offset = limb.heelOffset(drive: 1)
                let angle = limb.pushOff
                if let previous { #expect(abs(previous-angle) < 0.01) }
                previous = angle
                #expect(limb.heelOffset(drive: 0) == .zero)
                if limb.planted {
                    highest = max(highest, offset.y)
                    #expect(abs(offset.x + reach*cos(angle) + 0.026*sin(angle) - reach) < 0.00001)
                    #expect(abs(offset.y + reach*sin(angle) - 0.026*cos(angle) + 0.026) < 0.00001)
                }
                if limb.swing > 0.4 { #expect(angle == 0) }
            }
            #expect(highest > 0.007)
        }
    }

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
                #expect(leg.paw.y >= 0.081 + (leg.paw.z - (leg.root.z < 0.5 ? 0.286 : 0.635) - (leg.root.x < 0 ? 0.012 : -0.012)) * direction.y / direction.x - 1e-8)
                last = leg
            }
        }
    }
}

@Test(arguments: [1.0, -1.0])
func projectedTurn(facing: Double) {
    for limb in LimbID.allCases {
        var contact = PawContact()
        var anchor: SIMD2<Double>?
        for i in 0...90 {
            let t = Double(i) / 90
            let scale = SIMD2(0.21 * facing, 0.28) * (1 + t * 0.07)
            let origin = SIMD2(0.5 + facing * 0.21 * t, 0.3 + t * t * 0.02)
            let leg = WalkingLimb(limb, distance: t, forward: SIMD2(1, t * 0.14))
            let correction = contact.correction(for: leg, origin: origin, scale: scale)
            if leg.planted {
                let point = origin + (SIMD2(leg.paw.z - 0.5, leg.paw.y - 0.0808) + correction) * scale
                if let anchor {
                    #expect(abs(point.x - anchor.x) < 1e-8)
                    #expect(abs(point.y - anchor.y) < 1e-8)
                }
                anchor = point
            } else {
                anchor = nil
            }
        }
    }
}

@Test func depthAndShoulderTravel() {
    var minimum = 1.0
    var maximum = 0.0
    for i in 0...120 {
        let distance = Double(i) * 0.62 / 120
        let far = WalkingLimb(.frontLeft, distance: distance, depthSeparation: 0.019)
        let near = WalkingLimb(.frontRight, distance: distance, depthSeparation: 0.019)
        if far.planted && near.planted {
            #expect(abs(far.paw.y - near.paw.y - 0.019) < 0.00001)
        }
        minimum = min(minimum, near.root.z)
        maximum = max(maximum, near.root.z)
    }
    #expect(maximum - minimum > 0.035)
    #expect(maximum - minimum < 0.06)
}

@Test func crossingClearance() {
    for (near, far) in [(LimbID.rearRight, LimbID.rearLeft), (.frontRight, .frontLeft)] {
        for i in 0...240 {
            let distance = Double(i) * Double(GroundStride.length) / 240
            let a = WalkingLimb(near, distance: distance, depthSeparation: 0.022)
            let b = WalkingLimb(far, distance: distance, depthSeparation: 0.022)
            if abs(a.paw.z - b.paw.z) < 0.042 {
                #expect(abs(a.paw.y - b.paw.y) > 0.038)
            }
        }
    }
}
