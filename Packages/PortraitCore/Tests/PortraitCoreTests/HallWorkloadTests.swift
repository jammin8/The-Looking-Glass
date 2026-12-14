import Testing
import PortraitCore

@Suite("Hall rendering work bounds")
struct HallWorkloadTests {
    @Test func candleCoverage() {
        var grid = HallLightGrid()
        let centers: [SIMD2<Float>] = [.zero, SIMD2(0.5625, 0.499), SIMD2(1, 1)]
        for i in 0..<56 {
            grid.insert(index: i, uv: centers[i % 3], radius: 0.024)
        }
        #expect(grid.tiles.count * MemoryLayout<SIMD2<UInt32>>.stride == 2048)
        for i in 0..<56 {
            for aspect: Float in [0.75, 4.0 / 3.0] {
                for x: Float in [-1, 0, 1] {
                    for y: Float in [-1, 0, 1] {
                        let u = centers[i % 3].x + x * (1.8 * 0.024 / aspect + 0.0007)
                        let v = centers[i % 3].y + y * 2.4 * 0.024
                        guard u >= 0 && v >= 0 && u <= 1 && v <= 1 else { continue }
                        let tile = min(15, Int(v * 16)) * 16 + min(15, Int(u * 16))
                        let bit = UInt32(1) << (i % 32)
                        #expect(grid.tiles[tile][i / 32] & bit != 0)
                    }
                }
            }
        }
        #expect(grid.tiles[4 * 16 + 4] == .zero)
    }

    @Test func moistureExpiresOnlyAfterSimulatedDrying() {
        var field = MoistureActivity()
        #expect(field.isDry)
        field.encoded(dt: 0, stamped: true)
        field.encoded(dt: 600, stamped: false)
        for _ in 0..<400 { field.encoded(dt: 0.25, stamped: false) }
        #expect(!field.isDry)
        field.encoded(dt: 0.1, stamped: true)
        for _ in 0..<479 { field.encoded(dt: 0.25, stamped: false) }
        #expect(!field.isDry)
        field.encoded(dt: 0.25, stamped: false)
        #expect(field.isDry)
        field.encoded(dt: 0.1, stamped: true)
        #expect(!field.isDry)
    }
}
