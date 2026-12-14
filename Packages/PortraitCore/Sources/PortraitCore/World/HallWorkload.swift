public struct HallLightGrid: Sendable {
    public private(set) var tiles = Array(repeating: SIMD2<UInt32>.zero, count: 256)

    public init() {}

    public mutating func insertStar(index: Int, camera: SIMD3<Float>, tangents: SIMD2<Float>) {
        let tolerance: Float = 0.024
        guard (0..<56).contains(index), camera.z > -tolerance else { return }
        let scale = tangents * max(0, camera.z)
        let reach = (1 + tangents) * tolerance + scale / 16
        guard abs(camera.x) <= scale.x + reach.x, abs(camera.y) <= scale.y + reach.y else { return }
        for y in 0..<16 where abs((Float(y) - 7.5) * scale.y / 8 - camera.y) <= reach.y {
            for x in 0..<16 where abs((Float(x) - 7.5) * scale.x / 8 - camera.x) <= reach.x {
                tiles[y * 16 + x][index / 32] |= UInt32(1) << (index % 32)
            }
        }
    }

    public mutating func insert(index: Int, uv: SIMD2<Float>, radius: Float) {
        guard (0..<56).contains(index) else { return }
        let reach = max(0.006, radius) * 2.4
        let halfTile: Float = 0.5 / 16
        let lean: Float = 0.0008
        for y in 0..<16 where abs((Float(y) + 0.5) / 16 - uv.y) <= reach + halfTile + 0.00001 {
            for x in 0..<16 where abs((Float(x) + 0.5) / 16 - uv.x) <= reach + halfTile + lean + 0.00001 {
                tiles[y * 16 + x][index / 32] |= UInt32(1) << (index % 32)
            }
        }
    }
}

public struct MoistureActivity: Sendable {
    public static let evaporation: Float = 0.016
    public private(set) var isDry = true
    private var unstampedSeconds: Float = 0

    public init() {}

    public mutating func encoded(dt: Float, stamped: Bool) {
        if stamped {
            isDry = false
            unstampedSeconds = 0
        } else if !isDry {
            unstampedSeconds += min(0.25, max(0, dt))
            isDry = unstampedSeconds >= 120
        }
    }
}
