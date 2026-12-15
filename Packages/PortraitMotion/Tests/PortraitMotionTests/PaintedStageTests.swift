import PortraitMotion
import Testing

private extension PaintedStage {
    func projected(_ p: SIMD3<Float>) -> SIMD3<Float> {
        func multiply(_ matrix: [Float], _ vector: SIMD4<Float>) -> SIMD4<Float> {
            var result = SIMD4<Float>.zero
            for i in 0..<4 {
                for j in 0..<4 {
                    result[i] += matrix[i + 4 * j] * vector[j]
                }
            }
            return result
        }
        let clip = multiply(projection, multiply(view, SIMD4(p, 1)))
        return SIMD3(clip.x * 0.5 + 0.5, clip.y * 0.5 + 0.5, clip.z)
    }
}

@Test(arguments: PaintedStage.Room.allCases, [true, false])
func paintedSeatAndFloorCoverage(room: PaintedStage.Room, portrait: Bool) throws {
    let stage = PaintedStage(room, portrait: portrait)
    let bed = try #require(stage.nodes["daybed"])
    let contact = stage.projected(bed)
    #expect(abs(contact.x - stage.seat.x) < 0.0001)
    #expect(abs(contact.y - stage.seat.y) < 0.0001)
    for node in stage.nodes.values {
        for side: Float in [-0.50, 0.50] {
            for depth: Float in [-0.42, 0.42] {
                let foot = stage.projected(node + SIMD3(side, depth, 0))
                let head = stage.projected(node + SIMD3(side, depth, 0.80))
                #expect(foot.x > 0 && foot.x < 1)
                #expect(foot.y > 0 && head.y < 1)
                #expect(foot.z < 1 && head.z > 0)
            }
        }
        #expect(stage.projected(node + SIMD3(0, -0.1, 0)).z < stage.projected(node).z)
    }
}

@Test(arguments: PaintedStage.Room.allCases)
func paintedRoomRotationAndJumps(room: PaintedStage.Room) throws {
    let landscape = PaintedStage(room, portrait: false)
    let portrait = PaintedStage(room, portrait: true)
    #expect(landscape.nodes == portrait.nodes)
    let bed = try #require(landscape.nodes["daybed"])
    let landing = try #require(landscape.nodes["chaise_aisle"])
    for (from, to) in [(bed, landing), (landing, bed)] {
        let delta = to - from
        let distance = (delta.x * delta.x + delta.y * delta.y).squareRoot()
        let jump = BedTraversal(rise: delta.z, distance: distance)
        var previously: Float = 0
        for frame in 0...90 {
            let sample = jump.sample(progress: Float(frame) / 90)
            #expect(sample.travel >= previously - 0.0001)
            previously = sample.travel
            let center = from + SIMD3(delta.x * sample.travel, delta.y * sample.travel, sample.height)
            for stage in [portrait, landscape] {
                #expect(stage.projected(center + SIMD3(0, 0, 0.75)).y < 1)
                #expect(stage.projected(center).y > 0.03)
            }
        }
        #expect(abs(previously - 1) < 0.0001)
    }
}

@Test(arguments: [true, false])
func conservatoryPawsClearLeatherBase(portrait: Bool) {
    let stage = PaintedStage(.conservatory, portrait: portrait)
    for point in stage.nodes.values where point.z == 0 {
        let rightPaw = stage.projected(point + SIMD3(0.25, 0, 0))
        #expect(rightPaw.x < (portrait ? 0.345 : 0.428))
    }
}
