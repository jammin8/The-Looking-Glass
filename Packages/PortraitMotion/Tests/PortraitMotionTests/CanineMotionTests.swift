import Foundation
import PortraitMotion
import Testing

@Test(arguments: [12, 30, 60])
func reversalRequiresFootwork(fps: Int) {
    var dog = CanineMotion()
    let dt = 1 / Float(fps)
    for _ in 0..<fps { _ = dog.steer(toward: 0, moving: true, seconds: dt) }
    #expect(dog.rise == 1)
    for i in 0..<(fps * 2) {
        let speed = dog.steer(toward: 3.13, moving: true, seconds: dt)
        dog.advance(meters: 0, jumping: false, seconds: dt)
        #expect(abs(dog.pivot) <= 3.91 * dt)
        if i == 0 { #expect(speed == 0) }
    }
    #expect(abs((dog.heading ?? 0) - 3.13) < 0.001)
    #expect(dog.distance > 0.4)
    #expect(dog.steer(toward: -3.13, moving: true, seconds: dt) > 0.99)
}

@Test func continuousRiseFlightAndSettle() {
    var dog = CanineMotion()
    func pose(_ t: Float) -> CaninePose {
        CaninePose(motion: dog, flight: t, compression: 0, seconds: 0)
    }
    let resting = pose(0)
    for i in 0..<30 {
        let speed = dog.steer(toward: 1, moving: true, seconds: 1 / 30)
        if i == 10 {
            #expect(speed == 0)
            #expect(pose(0).shoulder - resting.shoulder > pose(0).hip - resting.hip)
        }
    }
    #expect(pose(0.5).reach > 0.12)
    #expect(pose(0.25).tuck > pose(0.75).tuck)
    #expect(pose(0.75).hip > pose(0.75).shoulder)
    #expect(abs(pose(1).hip - pose(0).hip) < 0.0001)
    for _ in 0..<40 { _ = dog.steer(toward: 1, moving: false, seconds: 1 / 30) }
    #expect(pose(0).hip == resting.hip)
}

@Test(arguments: [Float(-0.5), 0.5])
func stepsStayOnCushion(rise: Float) {
    let traversal = BedTraversal(rise: rise, distance: 2.21)
    var previous: Float = 0
    for i in 0...300 {
        let p = traversal.sample(progress: Float(i) / 300)
        #expect(p.travel >= previous)
        if p.stepping {
            #expect(p.height == max(0, rise))
            #expect(p.load == 1)
        }
        if p.flight > 0 && p.flight < 1 { #expect(p.load == 0) }
        previous = p.travel
    }
    #expect(abs(previous - 1) < 0.00001)
}

@Test func plantedToeStaysOnFloorThroughTurn() {
    var foot = GroundPlant()
    for i in 0..<12 {
        let heading = Float(i) * 0.02
        let origin = SIMD2<Float>(0.004 * Float(i), 0)
        let p = foot.position(local: SIMD2(0.14, 0.07), origin: origin, heading: heading, contact: true, swing: 0, weight: 1)
        let x = origin.x + cos(heading) * p.x + sin(heading) * p.y
        let y = origin.y + sin(heading) * p.x - cos(heading) * p.y
        #expect(abs(x - 0.14) < 0.00001)
        #expect(abs(y + 0.07) < 0.00001)
    }
}

@Test func forepawsAbsorbLandingFirst() {
    let traversal = BedTraversal(rise: -0.5, distance: 2)
    let contact = traversal.duration - traversal.jump.recovery
    let sample = traversal.sample(progress: contact / traversal.duration)
    let pose = CaninePose(motion: CanineMotion(), flight: sample.flight, compression: sample.compression, seconds: contact, landing: sample.landing)
    #expect(pose.rearLift > 0.085)
    #expect(abs(pose.tuck) < 0.001)
    #expect(traversal.sample(progress: 1).landing == 0)
}

@Test(arguments: [Float(-0.5), 0.5], [Float(1.745), 1.875])
func continuousBedVelocity(rise: Float, distance: Float) {
    let route = BedTraversal(rise: rise, distance: distance)
    let impact = rise < 0 ? route.duration - route.jump.recovery : route.jump.preparation + route.jump.flight
    let launch = impact - route.jump.flight
    func location(_ t: Float) -> Float { route.sample(progress: t / route.duration).travel * distance }
    let dt: Float = 0.001
    #expect(route.speed < 2)
    for t in [launch, impact] {
        let left = (location(t) - location(t - dt)) / dt
        let right = (location(t + dt) - location(t)) / dt
        #expect(abs(left - right) < 0.015)
        #expect(abs(route.speed - right) < 0.015)
    }
    let contact = location(impact + route.jump.recovery)
    for i in 0..<18 {
        let t = impact + Float(i) * route.jump.recovery / 18
        let sample = route.sample(progress: t / route.duration)
        let toe = location(t) + (sample.action?.front ?? -1)
        #expect(abs(toe - contact) < 0.0001)
        #expect((sample.action?.foreLift ?? 1) < 0.0001)
    }
}

@Test func rearPushAndRecovery() throws {
    let route = BedTraversal(rise: -0.5, distance: 1.75)
    let contact = route.duration - route.jump.recovery
    let launch = contact - route.jump.flight
    let toeAtLaunch = route.sample(progress: launch / route.duration)
    let action = try #require(toeAtLaunch.action)
    #expect(action.rear < -0.10)
    #expect(action.foreLift > 0.07)
    let earlier = route.sample(progress: (launch - 0.09) / route.duration)
    let pushing = try #require(earlier.action)
    #expect(abs((toeAtLaunch.travel - earlier.travel) * 1.75 + action.rear - pushing.rear) < 0.001)
    let mid = route.sample(progress: (launch + 0.5 * route.jump.flight) / route.duration)
    #expect((mid.action?.rear ?? 0) < -0.09)
    let landing = try #require(route.sample(progress: contact / route.duration).action)
    #expect(landing.rearLift > 0.085)
    #expect(landing.pitch < -0.04)
    #expect(landing.front > 0.12)
    #expect(route.jump.flight < 0.44)
}

@Test func lookBeforeLeavingCushion() throws {
    let route = BedTraversal(rise: -0.5, distance: 1.745)
    let start = route.duration - route.jump.duration
    let push = route.sample(progress: start / route.duration)
    #expect(push.gaze < -0.35)
    #expect(push.travel * 1.745 < 0.65)
    let flight = route.sample(progress: (start + route.jump.preparation + 0.2) / route.duration)
    let pose = try #require(flight.action)
    #expect(pose.balance > 0.9)
    #expect(abs(route.sample(progress: 1).gaze) < 0.001)
    #expect(abs(route.sample(progress: 1).action?.balance ?? 0) < 0.001)
}

@Test(arguments: [12, 30, 60])
func cushionFoldFollowsRise(fps: Int) {
    var dog = CanineMotion()
    let dt = 1 / Float(fps)
    #expect(dog.foldedWeight == 1)
    for moving in [true, false] {
        var intermediate = 0
        for _ in 0..<(fps * 2) {
            let previous = dog.foldedWeight
            let speed = dog.steer(toward: -0.62, moving: moving, seconds: dt)
            let weight = dog.foldedWeight
            #expect(moving ? weight <= previous : weight >= previous)
            if weight > 0 && weight < 1 { intermediate += 1 }
            if speed > 0 { #expect(weight == 0) }
        }
        #expect(intermediate >= fps / 5)
        #expect(dog.foldedWeight == (moving ? 0 : 1))
    }
}

@Test(arguments: [12, 30, 60])
func cushionRiseSequencesContact(fps: Int) {
    var dog = CanineMotion()
    let dt = 1 / Float(fps)
    var lastHeading: Float = -0.34
    var starts = [Int](repeating: -1, count: 4)
    for tick in 0..<fps {
        let target = dog.cushionHeading(toward: -1.91)
        let speed = dog.steer(toward: target, moving: true, seconds: dt)
        let pose = CaninePose(motion: dog, flight: 0, compression: 0, seconds: Float(tick) * dt)
        let heading = dog.heading ?? 0
        #expect(abs(heading - lastHeading) <= 3.91 * dt)
        lastHeading = heading
        if dog.foldedWeight > 0 {
            #expect(abs(heading + 0.34) < 0.001)
            #expect(abs(pose.hip - 0.106) < 0.001)
        }
        for leg in 0..<4 {
            let paw = pose.unfoldingPaw(hind: leg > 1, near: leg % 2 == 1)
            if paw.y > 0 && starts[leg] < 0 { starts[leg] = tick }
            if speed > 0 { #expect(paw == .zero) }
            #expect(paw.y >= 0 && paw.y <= 0.033)
        }
    }
    #expect(starts[0] >= 0 && starts[1] < starts[2])
    #expect(starts[2] <= starts[3])
    if fps >= 30 { #expect(starts[0] < starts[1] && starts[2] < starts[3]) }
}

@Test(arguments: [Float(-0.34), -0.86], [12, 30, 60])
func cameraRegistrationHoldsUntilUnfolding(rest: Float, fps: Int) {
    var dog = CanineMotion()
    for moving in [true,false] {
        for _ in 0..<(fps * 2) {
            let target = dog.cushionHeading(toward: moving ? 1.89 : rest, rest: rest)
            let speed = dog.steer(toward: target, moving: moving, seconds: 1 / Float(fps))
            if dog.foldedWeight > 0.10 { #expect(dog.portraitRegistration == 1) }
            if speed > 0 { #expect(dog.portraitRegistration == 0) }
            if dog.rise < 0.3 { #expect(abs((dog.heading ?? 0) - rest) < 0.1) }
        }
    }
}

@Test func weightFollowsSupportingFeet() {
    for (cycle, side) in [(Float(0.29), Float(-1)), (0.79, 1)] {
        var motion = CanineMotion()
        motion.advance(meters: GroundStride.length * cycle, jumping: false, seconds: 0.3)
        let rear = CaninePose(motion: motion, flight: 0, compression: 0, seconds: 0)
        #expect(rear.pelvisShift * side > 0.012)
        #expect(abs(rear.ribShift) < 0.003)
        motion.advance(meters: GroundStride.length * 0.27, jumping: false, seconds: 0.3)
        let front = CaninePose(motion: motion, flight: 0, compression: 0, seconds: 0)
        #expect(front.ribShift * side > 0.009)
        #expect(abs(front.neckShift) < abs(front.ribShift))
        let flight = CaninePose(motion: motion, flight: 0.5, compression: 0, seconds: 0)
        #expect(abs(flight.pelvisShift) + abs(flight.ribShift) < 0.00001)
    }
}

@Test func toesRollOnlyDuringRecovery() {
    for id in LimbID.allCases {
        let steps = (0...200).map { WalkingLimb(id, distance: Double(GroundStride.length) * Double($0) / 200) }
        #expect(steps.filter(\.planted).allSatisfy { $0.toePitch == 0 })
        #expect(steps.contains { $0.toePitch < -0.2 })
        #expect(steps.contains { $0.toePitch > 0.03 })
        #expect(steps.allSatisfy { abs($0.toePitch) < 0.45 })
    }
}

@Test(arguments: [12, 30, 60])
func braceBeforeUnfolding(fps: Int) {
    var dog = CanineMotion()
    let dt = 1 / Float(fps)
    for moving in [true, false] {
        var peak: Float = 0
        for _ in 0..<(fps * 2) {
            _ = dog.steer(toward: 0, moving: moving, seconds: dt)
            let p = CaninePose(motion: dog, flight: 0, compression: 0, seconds: 0)
            peak = max(peak, p.chestReach)
            if p.rise > 0.09 && p.rise < 0.18 {
                #expect(p.headLead > 0)
                #expect(p.foldedPaw(hind: false, near: false) == 1)
            }
            for hind in [true, false] {
                let left = p.unfoldingPaw(hind: hind, near: false)
                let right = p.unfoldingPaw(hind: hind, near: true)
                let shift = p.supportShift(hind: hind)
                #expect((left.y - right.y) * shift >= 0)
                #expect(abs(shift) <= 0.015)
                if left.y == 0 && right.y == 0 { #expect(shift == 0) }
                if left.y > 0 && right.y > 0 { #expect(min(left.y,right.y) < 0.019) }
            }
            if p.rise == 0 || p.rise == 1 {
                #expect(p.headLead == 0 && p.chestReach == 0)
            }
        }
        #expect(peak > 0.021)
    }
}

@Test(arguments: [30, 60])
func pawTravelDuringRise(fps: Int) {
    for hind in [true, false] {
        for near in [true, false] {
            var dog = CanineMotion()
            var last: Float?
            for moving in [true, false] {
                for _ in 0..<(fps * 2) {
                    _ = dog.steer(toward: 0, moving: moving, seconds: 1 / Float(fps))
                    let pose = CaninePose(motion: dog, flight: 0, compression: 0, seconds: 0)
                    let paw = pose.unfoldingPaw(hind: hind, near: near)
                    let folded = pose.foldedPaw(hind: hind, near: near)
                    let position = paw.x + folded * (hind ? 0.063 : 0.069)
                    if let last {
                        #expect(abs(position - last) * Float(fps) < 1.35)
                        #expect(moving ? position <= last : position >= last)
                    }
                    last = position
                }
            }
        }
    }
}

@Test(arguments: [10, 12, 30, 60])
func cushionPivotWaitsForSupport(fps: Int) {
    let dt = 1 / Float(fps)
    var dog = CanineMotion()
    let rest: Float = -0.34
    for moving in [true, false] {
        for _ in 0..<(fps * 3) {
            let heading = dog.cushionHeading(toward: moving ? 2.7 : rest, rest: rest)
            let speed = dog.steer(toward: heading, moving: moving, seconds: dt)
            dog.advance(meters: speed * dt * 0.6, jumping: false, seconds: dt)
            let pose = CaninePose(motion: dog, flight: 0, compression: 0, seconds: 0)
            if pose.rise < 0.716 {
                #expect(pose.footDrive == 0)
                #expect(abs((dog.heading ?? rest) - rest) < 0.23)
            }
            if pose.rise < 0.4 { #expect(abs(dog.pivot) < 0.01) }
        }
        #expect(dog.rise == (moving ? 1 : 0))
    }
}

@Test func flightDoesNotInheritStride() {
    var dog = CanineMotion()
    for _ in 0..<30 {
        _ = dog.steer(toward: 0, moving: true, seconds: 1 / 30)
        dog.advance(meters: 0.02, jumping: false, seconds: 1 / 30)
    }
    let leap = BedTraversal(rise: -0.5, distance: 2)
    let sample = leap.sample(progress: 0.8)
    let pose = CaninePose(motion: dog, flight: sample.flight, compression: sample.compression, seconds: 2, action: sample.action)
    #expect(dog.drive > 0.95)
    #expect(sample.action != nil)
    #expect(pose.footDrive == 0)
}

@Test func restGesturesReleaseBeforeWalking() {
    var motion = CanineMotion()
    func sample(_ t: Float, sitting: Bool = false) -> CaninePose {
        CaninePose(motion: motion, flight: 0, compression: 0, seconds: t, sitting: sitting,
                   thump: 1, adjustment: -1)
    }
    let reclined = sample(0)
    #expect(reclined.head == sample(0.7).head)
    #expect(reclined.tailLift == 1)
    #expect(reclined.restShift < 0)
    #expect(sample(0, sitting: true).tailLift == 0)
    var previous = reclined.tailLift
    for _ in 0..<30 {
        _ = motion.steer(toward: 0, moving: true, seconds: 1 / 30)
        let pose = sample(1)
        #expect(pose.tailLift <= previous)
        previous = pose.tailLift
        if pose.rise >= 0.37 {
            #expect(pose.restShift == 0)
            #expect(pose.tailLift == 0)
        }
    }
}

@Test
func firstRearKneeTracksHipDuringDeepFlexion() {
    let solved = SIMD3<Float>(-0.138, 0.05, -0.14)
    var dog = CanineMotion()
    var guidedSamples = 0
    var previous = solved
    for _ in 0..<1000 {
        _ = dog.steer(toward: 0, moving: true, seconds: 0.001)
        let pose = CaninePose(motion: dog, flight: 0, compression: 0, seconds: 0)
        let hipZ = -0.07 + pose.supportShift(hind: true)
        let knee = pose.guidedRearKnee(solved, hipZ: hipZ, near: false)
        #expect(pose.guidedRearKnee(solved, hipZ: hipZ, near: true) == solved)
        if pose.rise <= 0.385 || pose.rise >= 0.695 {
            #expect(knee == solved)
        }
        if (0.47...0.57).contains(pose.rise) {
            #expect(abs(knee.z - hipZ) < 0.004)
            #expect(knee.y > 0.097)
            guidedSamples += 1
        }
        let delta = knee - previous
        #expect(max(abs(delta.x), abs(delta.y), abs(delta.z)) < 0.002)
        previous = knee
    }
    #expect(guidedSamples > 80)
}
