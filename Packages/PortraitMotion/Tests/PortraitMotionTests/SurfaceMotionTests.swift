import Testing
import PortraitMotion

@Suite("Canine surface contact")
struct SurfaceMotionTests {
    @Test(arguments: [Float(-0.5), 0, 0.5])
    func ballisticContact(rise: Float) {
        let jump = SurfaceJump(rise: rise)
        let t = jump.preparation
        let end = t + jump.flight
        let first = jump.sample(progress: 0)
        let last = jump.sample(progress: 1)
        #expect(first.height == 0 && first.travel == 0)
        #expect(last.height == rise && last.travel == 1)
        #expect(jump.sample(progress: t * 0.5 / jump.duration).compression > 0.05)
        #expect(jump.sample(progress: (end + 0.06) / jump.duration).compression > 0.04)
        let mid = t + jump.flight / 2
        let h = Float(0.04)
        func z(_ seconds: Float) -> Float { jump.sample(progress: seconds / jump.duration).height }
        let acceleration = (z(mid - h) + z(mid + h) - 2 * z(mid)) / (h * h)
        #expect(abs(acceleration + SurfaceJump.gravity) < 0.001)
        #expect(abs(z(t)) < 0.00001 && abs(z(end) - rise) < 0.00001)
        for i in 0...100 {
            let sample = jump.sample(progress: Float(i) / 100)
            #expect(sample.height >= rise * sample.travel - 0.00001)
        }
    }

    @Test(arguments: [6, 10, 12, 20, 30, 60])
    func strideContact(fps: Int) {
        var previous = GroundStride(distance: 0)
        var planted: Float = 0
        for i in 1...(fps * 4) {
            let x = Float(i) * 0.64 / Float(fps)
            let step = GroundStride(distance: x)
            #expect(abs(step.stanceOffset) <= GroundStride.length / 8 + 0.00001)
            #expect(step.bodyLift >= 0 && step.bodyLift <= 0.012)
            if step.drawing == previous.drawing {
                #expect(abs(x - step.stanceOffset - planted) < 0.00001)
            }
            planted = x - step.stanceOffset
            previous = step
        }
    }
}

@Suite("Daybed recovery")
struct CushionTests {
    @Test(arguments: [10, 12, 30, 60])
    func pressureAndRelease(fps: Int) {
        var cushion = CushionResponse(occupied: false)
        var reference = cushion
        let dt = 1 / Float(fps)
        for loaded in [true, false] {
            reference.advance(seconds: 0.5, loaded: loaded)
            for _ in 0..<(fps / 2) {
                let before = cushion.depth
                cushion.advance(seconds: dt, loaded: loaded)
                #expect(loaded ? cushion.depth >= before : cushion.depth <= before)
            }
            #expect(abs(cushion.depth - reference.depth) < 0.00001)
            #expect(loaded ? cushion.depth > 0.99 : cushion.depth > 0.1 && cushion.depth < 0.2)
        }
    }

    @Test func quickReturn() {
        var cushion = CushionResponse(occupied: true)
        cushion.advance(seconds: 0.1, loaded: false)
        let dent = cushion.depth
        cushion.advance(seconds: 0, loaded: true)
        #expect(cushion.depth == dent)
        cushion.advance(seconds: 0.18, loaded: true, compression: 0.06)
        #expect(cushion.depth > 1 && cushion.depth <= 1.32)
        cushion.advance(seconds: 1, loaded: true)
        #expect(abs(cushion.depth - 1) < 0.00001)
    }
}

@Test(arguments: [12, 30, 60])
func independentPawPressure(fps: Int) {
    var front = CushionPrint()
    var rear = CushionPrint()
    let toe = SIMD2<Float>(0.67,0.28)
    let heel = SIMD2<Float>(0.53,0.28)
    let dt = 1 / Float(fps)
    front.advance(at: toe, clearance: 0, load: 1, seconds: 0)
    rear.advance(at: heel, clearance: 0.04, load: 1, seconds: 0)
    #expect(front.pressure == 1 && rear.pressure == 0)
    for _ in 0..<(fps / 2) {
        let last = front.pressure
        front.advance(at: heel, clearance: 0.025, load: 1, seconds: dt)
        rear.advance(at: heel, clearance: 0, load: 1.29, seconds: dt)
        #expect(front.center == toe && front.pressure <= last)
        #expect(rear.center == heel && rear.pressure <= 1.29)
    }
    #expect(abs(front.pressure - 0.001503) < 0.00001)
    #expect(rear.pressure > 1.28)
    rear.advance(at: toe, clearance: 0, load: 0, seconds: dt)
    #expect(rear.center == heel && rear.pressure > 0 && rear.pressure < 1.28)
}
