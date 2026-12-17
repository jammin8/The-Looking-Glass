import Testing
@testable import PortraitMotion

@Test func strideRejoinsAtContactWithContinuousVelocity() {
    func channels(_ cycle: Float) -> [Float] {
        let sample = WalkCapture(cycle: cycle, weight: 1)
        return [sample.pelvis, sample.lumbar, sample.chest, sample.head, sample.extensionForward,
                sample.spinalBend, sample.nod, sample.headTurn] + LimbID.allCases.flatMap {
            [sample.socket($0).x, sample.socket($0).y]
        }
    }
    let start = channels(0)
    #expect(start == channels(1))
    let before = channels(0.999)
    let after = channels(0.001)
    for i in start.indices {
        #expect(abs((start[i] - before[i]) - (after[i] - start[i])) < 0.00004)
    }
}

@Test func captureReleasesTheBodyForFlightAndRest() {
    var motion = CanineMotion()
    let rest = CaninePose(motion: motion, flight: 0, compression: 0, seconds: 0)
    motion.advance(meters: 0.19, jumping: false, seconds: 0.25)
    let walk = CaninePose(motion: motion, flight: 0, compression: 0, seconds: 0)
    #expect(walk.stride.socket(.frontLeft) != walk.stride.socket(.frontRight))
    let flight = CaninePose(motion: motion, flight: 0.5, compression: 0, seconds: 0)
    for pose in [rest, flight] {
        #expect(pose.stride.weight == 0)
        #expect(pose.stride.extensionForward == 0)
        #expect(pose.stride.nod == 0)
        for limb in LimbID.allCases { #expect(pose.stride.socket(limb) == .zero) }
    }
}
