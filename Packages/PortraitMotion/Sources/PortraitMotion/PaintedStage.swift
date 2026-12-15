public struct PaintedStage: Sendable {
    public enum Room: Sendable, CaseIterable {
        case hearth, conservatory, cottage
    }

    public let seat: SIMD2<Float>
    public let nodes: [String: SIMD3<Float>]
    public let view: [Float]
    public let projection: [Float]
    public let camera: [Float]
    public let aspect: Float

    public init(_ room: Room, portrait: Bool) {
        let height: Float
        let scale: Float
        let recession: Float
        let landing: SIMD3<Float>
        let rug: SIMD3<Float>
        let other: SIMD3<Float>
        switch room {
        case .hearth:
            seat = portrait ? SIMD2(0.555, 0.224) : SIMD2(0.566, 0.413)
            height = 0.424
            scale = portrait ? 0.342 : 0.413
            recession = portrait ? 0.030 : 0.060
            landing = SIMD3(-0.23, -1.36, 0)
            rug = SIMD3(0.34, -1.54, 0)
            other = SIMD3(-0.65, -1.15, 0)
        case .conservatory:
            seat = portrait ? SIMD2(0.565, 0.212) : SIMD2(0.614, 0.268)
            height = 0.32
            scale = portrait ? 0.283 : 0.456
            recession = portrait ? 0.037 : 0.045
            landing = SIMD3(-0.885, -1.23, 0)
            rug = SIMD3(-0.947, -0.43, 0)
            other = SIMD3(-0.852, -1.77, 0)
        case .cottage:
            seat = portrait ? SIMD2(0.50, 0.365) : SIMD2(0.536, 0.337)
            height = 0.385
            scale = portrait ? 0.437 : 0.548
            recession = portrait ? 0.061 : 0.047
            landing = SIMD3(0, -1.33, 0)
            rug = SIMD3(-0.30, -1.56, 0)
            other = SIMD3(0.30, -1.49, 0)
        }

        nodes = ["daybed": SIMD3(0, 0, height), "chaise_aisle": landing,
                 "persian_rug": rug, "hearth_apron": other]
        aspect = portrait ? 0.75 : 4 / 3
        let magnification = (scale * scale + recession * recession).squareRoot()
        let pitchSin = recession / magnification
        let pitchCos = scale / magnification
        camera = [0, -4 * pitchCos, 4 * pitchSin]
        view = [
            1, 0, 0, 0,
            0, pitchSin, -pitchCos, 0,
            0, pitchCos, pitchSin, 0,
            0, 0, -4, 1
        ]
        projection = [
            2 * magnification / aspect, 0, 0, 0,
            0, 2 * magnification, 0, 0,
            0, 0, -0.125, 0,
            2 * seat.x - 1, 2 * (seat.y - scale * height) - 1, 0, 1
        ]
    }
}
