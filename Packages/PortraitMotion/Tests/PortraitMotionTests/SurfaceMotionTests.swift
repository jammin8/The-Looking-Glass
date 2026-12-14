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
