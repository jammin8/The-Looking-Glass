import Foundation

public struct WindowVisit: Sendable {
    public let elapsed: Float
    public let secret: Float
    public var visible: Bool { elapsed >= 0 && elapsed < 13 }
    public var flying: Bool { visible && (elapsed < 2.4 || elapsed > 10.8) }

    public init(room: Int, seconds: Double, requested: Double?, sun: Float, wet: Bool, reduced: Bool) {
        let interval = [547, 661, 743, 859][room]
        let offset = Double(97 + 113 * room)
        let phase = (seconds + offset).truncatingRemainder(dividingBy: Double(interval))
        let nocturnal = room == 3
        let awake = nocturnal ? sun < 1 : sun > -3
        let automatic = awake && !wet && phase < 13 ? Float(phase) : -1
        if let requested, requested >= 0, requested < 13 {
            elapsed = reduced ? 5 : Float(requested)
        } else {
            elapsed = reduced ? -1 : automatic
        }
        let eligible: Bool = switch room {
        case 0: sun < 6
        case 1: sun > 5 && !wet
        case 2: sun > 0 && sun < 42 && wet
        default: sun < -6 && !wet
        }
        let event = (seconds + offset * 2).truncatingRemainder(dividingBy: 397)
        secret = !reduced && eligible && event < 16 ? Float(event / 16) : -1
    }
}

public struct PerchingBird: Sendable {
    public private(set) var vertices: [SIMD4<Float>] = []

    public init(room: Int) {
        let owl = room == 3
        let mantle = [0x654739, 0x176985, 0x294780, 0x877664][room]
        let breast = [0xde6526, 0xffbc49, 0xf5e4ca, 0xddd3bb][room]
        let wing = [0x4f3934, 0x184257, 0x172846, 0x594033][room]
        let head = owl ? 0.247 : 0.217
        func oval(_ origin: SIMD3<Float>, _ radius: SIMD3<Float>, _ rgb: Int, _ joint: Float, tilt: Float = 0, splay: Float = 0) {
            let color = SIMD4<Float>(Float(rgb >> 16), Float((rgb >> 8) & 255), Float(rgb & 255), 255) / 255
            func point(_ i: Int, _ j: Int) -> SIMD4<Float> {
                let u = Float(i) * .pi / 5, v = Float(j) * .pi / 6 - .pi / 2
                var p = SIMD3(cos(v) * cos(u), sin(v), cos(v) * sin(u)) * radius
                p.y += p.z * tilt
                p.x += p.z * splay
                return SIMD4(origin + p, joint)
            }
            for j in 0..<6 {
                for i in 0..<10 {
                    let a = point(i,j), b = point(i+1,j), c = point(i+1,j+1), d = point(i,j+1)
                    if j > 0 { vertices += [a,color,b,color,c,color] }
                    if j < 5 { vertices += [a,color,c,color,d,color] }
                }
            }
        }
        let y = Float(head)
        oval(SIMD3(0,0.122,0.012), SIMD3(0.082,0.103,0.093), mantle, 10, tilt: -0.29)
        oval(SIMD3(0,0.122,-0.037), SIMD3(0.074,0.091,0.060), breast, 10)
        oval(SIMD3(0,y,-0.028), owl ? SIMD3(0.111,0.094,0.090) : SIMD3(0.073,0.071,0.070), mantle, 11)
        for side: Float in [-1,1] {
            let eye = SIMD3<Float>(side * (owl ? 0.043 : 0.039), y + 0.007, owl ? -0.111 : -0.086)
            if owl {
                oval(eye + SIMD3(0,0,0.015), SIMD3(0.053,0.065,0.026), 0xe6d9c3, 11)
                oval(eye, SIMD3(repeating: 0.026), 0xe69c2f, 11)
                oval(SIMD3(side * 0.075,0.312,-0.005), SIMD3(0.019,0.046,0.017), wing, 11)
            }
            let pupil = eye - SIMD3(0,0,owl ? 0.018 : 0.005)
            oval(pupil, SIMD3(repeating: owl ? 0.017 : 0.011), 0x140f16, 11)
            oval(pupil + SIMD3(-0.004,0.004,owl ? -0.016 : -0.010), SIMD3(repeating: 0.004), 0xffefd3, 11)
            let ankle = SIMD3<Float>(side * 0.036, 0.004, -0.007)
            let width: Float = owl ? 0.007 : 0.005
            oval(ankle + SIMD3(0,0.025,0), SIMD3(width,0.025,width), 0x674d40, 10)
            for toe: Float in [-1,0,1] {
                let reach: Float = toe == 0 ? 0.058 : 0.043
                let spread = side * 0.18 + toe * 0.52
                let center = ankle + SIMD3(spread * reach,0,-reach) * 0.5
                oval(center, SIMD3(width,0.004,reach * 0.55), toe == 0 ? 0x997052 : 0x765340, 10, splay: -spread)
            }
            oval(ankle + SIMD3(0,0,0.014), SIMD3(width,0.004,0.018), 0x60483b, 10)
            oval(SIMD3(side * 0.079,0.127,0.031), SIMD3(0.026,0.058,0.112), wing, 12, tilt: -0.46)
            for i in 0..<5 {
                let n = Float(i)
                oval(SIMD3(side * (0.084 + 0.003 * n),0.14 - n * 0.012,0.068 + 0.014 * n),
                     SIMD3(0.013,0.018,0.108), i % 2 == 0 ? mantle : wing, 12, tilt: -0.45)
            }
            oval(SIMD3(side * 0.02,0.084,0.145), SIMD3(0.024,0.011,room == 2 ? 0.151 : 0.096), wing, 10, tilt: -0.19)
        }
        oval(SIMD3(0,y - 0.019,owl ? -0.13 : -0.107), SIMD3(0.015,0.014,0.034), 0xd69034, 11, tilt: 0.23)
    }
}
