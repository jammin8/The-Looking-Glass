import Foundation
import Testing
import PortraitMotion

@Test(arguments: [12,30,60])
func tailTracksTheStrideWithoutStretchingAndSettles(_ fps: Int) {
    var dog = CanineMotion()
    var tail = TailSpine()
    let dt = 1 / Float(fps)
    var travel: Float = 0
    var settledTip = SIMD3<Float>.zero
    var lowest: Float = 0
    var error: Float = 0
    for frame in 0..<(fps * 6) {
        let walking = frame < fps * 3
        _ = dog.steer(toward: frame < fps ? 0 : 1.7, moving: walking, seconds: dt)
        dog.advance(meters: walking ? 0.68 * dt : 0, jumping: false, seconds: dt)
        let pose = CaninePose(motion: dog, flight: 0, compression: 0, seconds: Float(frame) * dt)
        tail.advance(pose: pose, turn: dog.pivot, seconds: dt)
        if walking { travel = max(travel, abs(tail.points[TailSpine.count].z)) }
        if frame == fps * 5 { settledTip = tail.points[TailSpine.count] }
        for i in 1...TailSpine.count {
            let d = tail.points[i] - tail.points[i-1]
            let length = sqrt(d.x*d.x + d.y*d.y + d.z*d.z)
            error = max(error,abs(length - TailSpine.length / Float(TailSpine.count)))
            lowest = min(lowest,pose.hip + 0.045 + tail.points[i].y - 0.042)
        }
    }
    #expect(tail.points[0] == .zero)
    #expect(error < 0.000001)
    #expect(lowest >= 0)
    #expect(travel > 0.025 && travel < 0.23)
    #expect(tail.points[TailSpine.count] == settledTip)
}

@Test(arguments: [Float(-0.5),Float(0.5)])
func jumpOpensTheCurlAndReturnsWithoutSnapping(_ rise: Float) {
    var dog = CanineMotion()
    var tail = TailSpine()
    let dt: Float = 1 / 30
    for _ in 0..<36 { _ = dog.steer(toward: 0, moving: true, seconds: dt) }
    let jump = BedTraversal(rise: rise, distance: 1.7)
    var first = SIMD3<Float>.zero
    var previous = first
    var excursion: Float = 0
    var largestStep: Float = 0
    func length(_ p: SIMD3<Float>) -> Float { sqrt(p.x*p.x+p.y*p.y+p.z*p.z) }
    for frame in 0...Int((jump.duration+2) / dt) {
        let seconds = Float(frame) * dt
        let sample = jump.sample(progress: min(1,seconds / jump.duration))
        let pose = CaninePose(motion: dog, flight: sample.flight, compression: sample.compression, seconds: seconds, action: sample.action)
        tail.advance(pose: pose, turn: 0, seconds: dt)
        let tip = tail.points[TailSpine.count]
        if frame == 0 { first = tip } else { largestStep = max(largestStep, length(tip-previous)) }
        excursion = max(excursion,length(tip-first))
        previous = tip
    }
    #expect(excursion > 0.05)
    #expect(largestStep < 0.06)
    #expect(length(previous-first) < 0.001)
}

@Test(arguments: [true,false])
func tailLiesBesideTheHaunchOnTheRug(_ sitting: Bool) {
    var tail = TailSpine()
    let pose = CaninePose(motion: CanineMotion(), flight: 0, compression: 0, seconds: 0, sitting: sitting)
    tail.advance(pose: pose, turn: 0, seconds: 0)
    let tip = tail.points[TailSpine.count]
    #expect(tip.z > 0.18)
    #expect(tip.y < -0.07)
    #expect(tail.points.allSatisfy { $0.y <= 0 && $0.y + pose.hip + 0.045 >= 0.042 })
}

@Test(arguments: [true,false])
func restingTailTapLiftsTheTipWithoutStretching(onBed: Bool) {
    var tail = TailSpine()
    var start = SIMD3<Float>.zero
    for amount in [Float(0), 0.5, 1, 0.5, 0] {
        let pose = CaninePose(motion: CanineMotion(), flight: 0, compression: 0, seconds: 0, thump: amount)
        tail.advance(pose: pose, turn: 0, seconds: 1 / 30, onBed: onBed)
        let tip = tail.points[TailSpine.count]
        if start == .zero { start = tip }
        if amount == 0 { #expect(tip == start) }
        if amount == 1 { #expect(tip.y - start.y > 0.065) }
        #expect(tip.z > 0.18)
        for i in 1...TailSpine.count {
            let d = tail.points[i] - tail.points[i-1]
            let length = sqrt(d.x*d.x + d.y*d.y + d.z*d.z)
            #expect(abs(length - TailSpine.length / Float(TailSpine.count)) < 0.000001)
            if onBed { #expect(0.106 + 0.72 * tail.points[i].y > 0.035) }
        }
    }
}
