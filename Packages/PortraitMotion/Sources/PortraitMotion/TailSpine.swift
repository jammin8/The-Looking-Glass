import Foundation

public struct TailSpine: Sendable {
    public static let count = 24
    public static let length: Float = 0.398
    public private(set) var points = [SIMD3<Float>](repeating: .zero, count: count + 1)
    public private(set) var planeNormal = SIMD3<Float>(0,0,1)
    private var bend = [SIMD2<Float>](repeating: .zero, count: count)
    private var velocity = [SIMD2<Float>](repeating: .zero, count: count)

    public init() {}

    public mutating func advance(pose: CaninePose, turn: Float, seconds: Float, onBed: Bool = false) {
        let dt = min(0.1, max(0, seconds))
        let steering = max(-1, min(1, turn / max(0.001, 3.9 * dt)))
        let extensionAmount = min(1, max(0, pose.balance))
        let fold = 1 - CanineMotion.ease((pose.rise - 0.19) / 0.64)
        let rotation = fold * Float.pi * 0.5
        let vertical = SIMD3<Float>(0,cos(rotation),sin(rotation))
        planeNormal = SIMD3(0,-vertical.z,vertical.y)
        for i in 0..<Self.count {
            let t = (Float(i) + 0.5) / Float(Self.count)
            let phase = pose.phase - 1.45 * t
            let bounce = (0.085 + 0.16 * t) * sin(phase * 2 - 0.6) * pose.drive
            let sway = (0.17 + 0.24 * t) * sin(phase) * pose.drive
            let lift = bounce + extensionAmount * (0.25 + 1.22 * t) - pose.pitch * 1.4
            let hook = (2.05 * t - 0.27) * pose.stride.weight * CanineMotion.ease((pose.rise - 0.69) / 0.31)
            let lateralDrive = sway - steering * (0.21 + 0.37 * t)
            let target = SIMD2(lift + hook, lateralDrive)
            let rate = 31 - 19 * t
            let decay = exp(-rate * dt)
            let error = bend[i] - target
            let speed = velocity[i] + error * rate
            bend[i] = target + (error + speed * dt) * decay
            velocity[i] = (velocity[i] - speed * (rate * dt)) * decay
            let active = 3.035 - 3.55 * t - 1.49 * t * t + bend[i].x
            let settled = 3.18 - (onBed ? 2.52 : 3.32) * t
            let angle = active + (settled - active) * fold
            let drop = 0.68 * max(0, 1 - t * 1.45)
            let tap = pose.tailLift * (0.08 + 0.27 * t)
            let side = bend[i].y * (1 - fold) + fold * (drop - tap)
            let projected = cos(side) * (Self.length / Float(Self.count))
            let forward = SIMD3<Float>(cos(angle) * projected,0,0)
            let lateral = planeNormal * (sin(side) * (Self.length / Float(Self.count)))
            points[i+1] = points[i] + forward + vertical * (sin(angle) * projected) + lateral
        }
    }
}
