import Foundation

public struct TailSpine: Sendable {
    public static let count = 24
    public static let length: Float = 0.398
    public private(set) var points = [SIMD3<Float>](repeating: .zero, count: count + 1)
    private var bend = [SIMD2<Float>](repeating: .zero, count: count)
    private var velocity = [SIMD2<Float>](repeating: .zero, count: count)

    public init() {}

    public mutating func advance(pose: CaninePose, turn: Float, seconds: Float) {
        let dt = min(0.1, max(0, seconds))
        let steering = max(-1, min(1, turn / max(0.001, 3.9 * dt)))
        let extensionAmount = min(1, max(0, pose.balance))
        for i in 0..<Self.count {
            let t = (Float(i) + 0.5) / Float(Self.count)
            let phase = pose.phase - 1.45 * t
            let bounce = (0.085 + 0.16 * t) * sin(phase * 2 - 0.6) * pose.drive
            let sway = (0.17 + 0.24 * t) * sin(phase) * pose.drive
            let lift = bounce + extensionAmount * (0.25 + 1.22 * t) - pose.pitch * 1.4
            let target = SIMD2(lift, sway - steering * (0.21 + 0.37 * t))
            let rate = 31 - 19 * t
            let decay = exp(-rate * dt)
            let error = bend[i] - target
            let speed = velocity[i] + error * rate
            bend[i] = target + (error + speed * dt) * decay
            velocity[i] = (velocity[i] - speed * (rate * dt)) * decay
            let angle = 3.035 - 3.55 * t - 1.49 * t * t + bend[i].x
            let side = bend[i].y
            let projected = cos(side) * (Self.length / Float(Self.count))
            points[i+1] = points[i] + SIMD3(cos(angle) * projected, sin(angle) * projected, sin(side) * (Self.length / Float(Self.count)))
        }
    }
}
