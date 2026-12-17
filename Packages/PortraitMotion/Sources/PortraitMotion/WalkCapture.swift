import Foundation

public struct WalkCapture: Sendable {
    private let body: SIMD8<Float>
    private let limbs: SIMD8<Float>
    public let weight: Float

    public var pelvis: Float { body[0] }
    public var lumbar: Float { body[1] }
    public var chest: Float { body[2] }
    public var head: Float { body[3] }
    public var extensionForward: Float { 0.012 * weight + body[4] * 0.82 }
    public var spinalBend: Float { body[5] * 0.52 }
    public var headTurn: Float { body[6] * 1.65 }
    public var nod: Float { body[7] * 2.1 - 0.065 * weight }

    public func socket(_ limb: LimbID) -> SIMD2<Float> {
        let index: Int
        switch limb {
        case .frontLeft: index = 0
        case .frontRight: index = 2
        case .rearLeft: index = 4
        case .rearRight: index = 6
        }
        return SIMD2(limbs[index] * 0.82, limbs[index + 1] * 0.85)
    }

    init(cycle: Float, weight: Float) {
        self.weight = weight
        let count = Self.spine.count
        let position = (cycle - floor(cycle)) * Float(count)
        let index = Int(position)
        let fraction = position - Float(index)
        func sample(_ keys: [SIMD8<Float>]) -> SIMD8<Float> {
            let a = keys[(index + count - 1) % count]
            let b = keys[index % count]
            let c = keys[(index + 1) % count]
            let d = keys[(index + 2) % count]
            let slope = (c - a) * 0.5
            let endSlope = (d - b) * 0.5
            let bridge = (b - c) * 2 + slope + endSlope
            let curve = (c - b) - slope - bridge
            let result = b + (slope + (curve + bridge * fraction) * fraction) * fraction
            return result * (weight * 0.001)
        }
        body = sample(Self.spine)
        limbs = sample(Self.sockets)
    }

    private static let spine: [SIMD8<Float>] = [
        SIMD8(5.32, 5.47, 3.19, -8.76, -3.39, -8.08, 16.49, -3.45),
        SIMD8(3.73, 4.41, 2.95, -8.07, -2.34, -7.10, 11.70, -3.66),
        SIMD8(3.37, 3.34, 2.54, -6.65, -1.19, -5.31, 5.93, -3.61),
        SIMD8(3.05, 2.28, 2.01, -4.39, -0.11, -3.06, -0.51, -3.05),
        SIMD8(1.82, 1.11, 1.33, -1.66, 0.89, -0.60, -6.66, -1.94),
        SIMD8(-0.42, 0.31, 1.36, 1.55, 1.66, 1.51, -12.25, -1.02),
        SIMD8(-2.80, 0.02, 1.78, 3.93, 2.12, 3.14, -16.69, 0.03),
        SIMD8(-4.87, -0.12, 2.11, 5.20, 2.16, 4.60, -20.56, 0.57),
        SIMD8(-6.02, -0.50, 1.97, 5.22, 1.92, 6.04, -22.87, 0.47),
        SIMD8(-6.10, -0.85, 1.54, 4.06, 1.59, 7.25, -23.01, -0.32),
        SIMD8(-6.47, -1.43, 0.79, 2.80, 1.42, 8.17, -21.43, -0.91),
        SIMD8(-7.77, -2.27, -0.24, 2.37, 1.44, 8.42, -19.32, -0.76),
        SIMD8(-7.17, -3.37, -1.72, 2.35, 1.52, 8.43, -17.36, -0.14),
        SIMD8(-5.29, -4.53, -3.38, 2.29, 1.57, 7.84, -15.06, 0.64),
        SIMD8(-2.75, -5.16, -4.84, 2.24, 1.56, 6.22, -10.92, 1.65),
        SIMD8(-0.76, -5.29, -5.52, 2.31, 1.51, 3.58, -4.29, 2.59),
        SIMD8(-0.12, -4.91, -5.47, 2.53, 1.27, 0.80, 3.19, 3.30),
        SIMD8(-0.15, -3.91, -4.53, 2.71, 0.83, -1.45, 10.31, 3.63),
        SIMD8(0.42, -1.99, -2.65, 3.02, 0.15, -3.42, 17.18, 3.77),
        SIMD8(2.19, 0.36, -0.65, 3.00, -0.78, -5.06, 22.53, 3.49),
        SIMD8(4.72, 2.37, 0.85, 1.75, -1.77, -6.14, 25.69, 2.53),
        SIMD8(7.61, 3.74, 1.49, -2.56, -3.21, -7.35, 26.26, 0.23),
        SIMD8(9.08, 4.64, 1.91, -6.84, -4.27, -8.37, 24.40, -1.81),
        SIMD8(7.86, 5.54, 2.86, -8.63, -4.09, -8.46, 20.71, -2.78),
    ]

    private static let sockets: [SIMD8<Float>] = [
        SIMD8(-3.79, -5.11, 6.67, -2.09, 5.46, 4.42, -5.46, -4.42),
        SIMD8(-1.18, -5.36, 5.34, -1.69, 4.91, 3.89, -4.91, -3.89),
        SIMD8(0.65, -2.20, 3.55, -1.17, 3.85, 3.43, -3.85, -3.43),
        SIMD8(2.04, 1.15, 0.91, -0.74, 2.53, 3.26, -2.53, -3.26),
        SIMD8(3.69, 2.96, -2.34, -0.30, 1.05, 3.62, -1.05, -3.62),
        SIMD8(5.77, 3.77, -5.65, -0.59, -0.18, 4.70, 0.18, -4.70),
        SIMD8(5.18, 2.56, -7.93, -1.57, -1.21, 5.97, 1.21, -5.97),
        SIMD8(6.07, -4.35, -9.91, -2.40, -2.19, 6.49, 2.19, -6.49),
        SIMD8(8.46, -7.06, -11.57, -2.98, -3.13, 5.73, 3.13, -5.73),
        SIMD8(9.53, -5.57, -12.97, -3.72, -3.84, 3.41, 3.84, -3.41),
        SIMD8(8.12, -2.42, -13.28, -3.96, -4.55, 0.95, 4.55, -0.95),
        SIMD8(7.21, 1.10, -12.43, -3.55, -4.85, -1.22, 4.85, 1.22),
        SIMD8(6.59, 4.51, -10.91, -2.49, -5.21, -2.03, 5.21, 2.03),
        SIMD8(5.98, 7.01, -7.46, -0.22, -5.28, -2.07, 5.28, 2.07),
        SIMD8(4.28, 8.47, -3.85, 1.82, -4.55, -2.47, 4.55, 2.47),
        SIMD8(1.82, 8.60, 1.34, 4.28, -3.13, -3.79, 3.13, 3.79),
        SIMD8(-0.85, 7.82, 5.63, 6.29, -1.60, -5.63, 1.60, 5.63),
        SIMD8(-3.55, 6.15, 8.58, 7.55, -0.19, -7.28, 0.19, 7.28),
        SIMD8(-6.51, 3.64, 10.67, 6.58, 1.17, -8.43, -1.17, 8.43),
        SIMD8(-9.29, 0.77, 11.51, 3.36, 2.39, -7.96, -2.39, 7.96),
        SIMD8(-12.33, -2.18, 12.00, 0.08, 3.19, -5.92, -3.19, 5.92),
        SIMD8(-13.50, -5.76, 11.43, -0.11, 3.99, -2.64, -3.99, 2.64),
        SIMD8(-12.17, -8.55, 9.61, -0.70, 5.00, 0.83, -5.00, -0.83),
        SIMD8(-9.58, -9.22, 8.05, -1.85, 5.51, 3.71, -5.51, -3.71),
    ]
}
