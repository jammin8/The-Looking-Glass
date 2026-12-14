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
