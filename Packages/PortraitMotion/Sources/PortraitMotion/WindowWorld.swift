import Foundation

public struct WindowWorld: Sendable {
    public let vertices: [SIMD4<Float>]

    public init(room: Int, painted: Bool = false) {
        let landscape = Landscape()
        if painted {
            landscape.paintedVista(room: room)
            vertices = landscape.mesh
            return
        }
        switch room {
        case 0: landscape.alpineValley()
        case 1: landscape.garden()
        case 2: landscape.meadow()
        default: landscape.citadel()
        }
        vertices = landscape.mesh
    }
}

private typealias V = SIMD3<Float>

private final class Landscape {
    var mesh: [SIMD4<Float>] = []
    private var state: UInt32 = 0x67cd9f01
    private let sides: [Float] = [-1, 1]
    private let slate = 0x494460
    private let granite = 0xb19a97
    private let cream = 0xffde95
    private let gold = 0xffb43e

    private func random(_ a: Float, _ b: Float) -> Float {
        state = state &* 1664525 &+ 1013904223
        return a + (b - a) * Float(state >> 8) / 16777216
    }

    private func triangle(_ a: V, _ b: V, _ c: V, _ rgb: Int, _ material: Float = 0) {
        let gain: Float = material == 3 ? 1 : random(0.94, 1.04)
        let tint = V(Float(rgb >> 16), Float(rgb >> 8 & 255), Float(rgb & 255)) * (gain / 255)
        let color = SIMD4<Float>(min(1, tint.x), min(1, tint.y), min(1, tint.z), 1)
        mesh.append(SIMD4(a, material))
        mesh.append(color)
        mesh.append(SIMD4(b, material))
        mesh.append(color)
        mesh.append(SIMD4(c, material))
        mesh.append(color)
    }

    private func quad(_ a: V, _ b: V, _ c: V, _ d: V, _ color: Int, _ material: Float = 0) {
        triangle(a, b, c, color, material)
        triangle(c, d, a, color, material)
    }

    private func block(_ p: V, _ width: Float, _ height: Float, _ depth: Float, _ color: Int, _ material: Float = 0) {
        let a = p - V(width / 2, 0, depth / 2)
        let u = V(width, 0, 0)
        let v = V(0, height, 0)
        let w = V(0, 0, depth)
        let b = a + u
        let c = b + w
        let d = a + w
        quad(a, a + v, b + v, b, color, material)
        quad(b, b + v, c + v, c, color, material)
        quad(c, c + v, d + v, d, color, material)
        quad(d, d + v, a + v, a, color, material)
        quad(a + v, d + v, c + v, b + v, color, material)
        quad(a, b, c, d, color, material)
    }

    private func ring(_ p: V, _ low: Float, _ high: Float, _ height: Float, _ color: Int, _ material: Float = 0, count: Int = 8) {
        let q = p + V(0, height, 0)
        var prior = V(1, 0, 0)
        for i in 1...count {
            let t = Float(i) * 2 * .pi / Float(count)
            let next = i == count ? V(1, 0, 0) : V(cos(t), 0, sin(t))
            let a = p + prior * low
            let b = p + next * low
            let c = q + next * high
            let d = q + prior * high
            triangle(a, d, b, color, material)
            if high > 0 {
                triangle(b, d, c, color, material)
                triangle(q, c, d, color, material)
            }
            prior = next
        }
    }

    private func crown(_ p: V, _ radius: Float, _ height: Float, _ color: Int, _ material: Float = 1) {
        let top = p + V(0, height, 0)
        let bottom = p - V(0, height * 0.72, 0)
        let u = V(radius, 0, 0)
        let w = V(0, 0, radius)
        let points = [p + u, p + w, p - u, p - w, p + u]
        for i in 0..<4 {
            triangle(points[i], top, points[i + 1], color, material)
            triangle(points[i], points[i + 1], bottom, color, material)
        }
    }

    private func hills(snow: Bool) {
        for band in 0...2 {
            let z = Float(53 - band * 12)
            let radius = z * 0.18
            for i in -4...4 {
                let x = Float(i) * radius * 0.63 + random(-1, 1)
                let base = V(x, -1, z + random(-2, 2))
                let scale: Float = snow ? 1 : 0.55
                let h = z * random(0.24, 0.40) * scale * (1 - 0.24 * Float(band))
                let peak = base + V(random(-2, 2), h, 0)
                let rock = [0x8e91b5, 0x646989, 0x44546c][band]
                let ridge = [0xa8a3bd, 0x8b90a5, 0x6a7e76][band]
                var last = base + V(radius, 0, 0)
                var line = last + (peak - last) * 0.57
                for j in 1...12 {
                    let theta = Float(j) * .pi / 6
                    let foot = base + V(cos(theta), 0, sin(theta)) * radius * random(0.78, 1.12)
                    let edge = foot + (peak - foot) * random(0.43, 0.79)
                    quad(last, line, edge, foot, j % 3 == 0 ? ridge : rock)
                    triangle(line, peak, edge, snow && band < 2 ? (j % 2 == 0 ? 0xe1deea : 0xc0c8e2) : ridge)
                    last = foot
                    line = edge
                }
            }
        }
    }

    private func pine(_ p: V, _ h: Float) {
        ring(p, h * 0.038, h * 0.024, 0.58 * h, 0x563536, count: 5)
        for i in 0...6 {
            let k = Float(i)
            let radius = h * (0.225 - k * 0.028)
            let base = p + V(0, (0.14 + k * 0.117) * h, 0)
            let apex = base + V(0, h * (0.34 - k * 0.028), 0)
            var tips = [V]()
            for j in 0..<16 {
                let a = Float(j) * .pi / 8 + k * 1.18
                let length = (j % 2 == 0 ? 1 : Float(0.64)) * random(0.83,1.13)
                tips.append(base + V(cos(a)*length,0.46-length*0.49,sin(a)*length)*radius)
            }
            for j in tips.indices {
                let green = j % 2 == 0 ? 0x235048 : 0x3a6c59
                triangle(tips[j],apex,tips[(j+1)%16],i == 0 ? 0x193746 : green,1)
            }
        }
    }

    private func grove(_ p: V, _ h: Float, _ foliage: Int) {
        ring(p, h * 0.044, h * 0.023, h * 0.78, 0x5b3e38, count: 6)
        for _ in 0..<14 {
            let offset = V(random(-0.19, 0.19), random(0.60, 0.93), random(-0.16, 0.16)) * h
            crown(p + offset, h * random(0.12, 0.22), h * 0.21, foliage)
        }
    }

    private func cottage(_ p: V, _ w: Float, _ wall: Int, _ roof: Int) {
        let h = w * 0.62
        block(p, w, h, w * 0.74, wall)
        let front = p + V(0, h, -w * 0.42)
        let top = front + V(0, 0.38 * w, 0)
        let dx = V(w * 0.56, 0, 0)
        let dz = V(0, 0, w * 0.84)
        triangle(front - dx, top, front + dx, wall)
        quad(front - dx, front - dx + dz, top + dz, top, roof)
        quad(top, top + dz, front + dx + dz, front + dx, roof)
        block(p + V(0.28 * w, h, 0), 0.12 * w, 0.42 * w, 0.12 * w, 0x83534c)
        block(p - V(0, 0, w * 0.38), 0.17 * w, 0.38 * w, 0.03 * w, 0x483042)
        for side in sides {
            let window = p + V(side * w * 0.31, h * 0.34, -0.38 * w)
            block(window, 0.16 * w, 0.21 * w, w * 0.03, slate)
            block(window + V(0, w * 0.025, -0.02 * w), 0.115 * w, 0.16 * w, 0.02 * w, cream, 3)
        }
    }

    private func shore() {
        block(V(0, -0.3, 17), 20, 0.3, 29, 0x42839a, 2)
        for side in sides {
            for i in 0..<32 {
                let z = 4 + Float(i) * 0.43
                let edge = side * z * random(0.18, 0.28)
                crown(V(edge, 0.03, z), random(0.34, 0.72), random(0.23, 0.57), 0x687169, 0)
                if i % 5 == 0 { pine(V(edge * 1.15, 0.18, z), z * random(0.21, 0.47)) }
            }
        }
    }

    func alpineValley() {
        hills(snow: true)
        shore()
        for row in 0...2 {
            let y = Float(row) * 1.2
            let z = 16 + Float(row) * 4
            block(V(0, -1, z + 0.5), 19, y + 1.38, 4.4, 0x526956)
            for i in -3...3 {
                let x = 2.54 * Float(i) + random(-0.42, 0.42)
                cottage(V(x, y + 0.38, z), random(1.6, 2.25), i % 2 == 0 ? 0xe2b387 : 0xd78960, i == 0 ? slate : 0x923c35)
                pine(V(x - 1.08, y + 0.38, z - 0.71), random(1.75, 3.12))
            }
        }
        let bell = V(1.3, 1.45, 19.6)
        block(bell, 1.2, 4, 1.2, 0xe8cc99)
        block(bell + V(0, 3, -0.61), 0.43, 0.68, 0.05, gold, 3)
        ring(bell + V(0, 4, 0), 1.08, 0, 2.35, slate)
        for i in 0..<36 {
            let a = Float(i) / 36 * .pi
            let b = Float(i + 1) / 36 * .pi
            let start = V(-2.66 * cos(a), 1.12 * sin(a), 8.96)
            let end = V(-2.66 * cos(b), 1.12 * sin(b), 8.96)
            let topA = V(-3.12 * cos(a), 1.43 + 0.19 * sin(a), 8.96)
            let topB = V(-3.12 * cos(b), 1.43 + 0.19 * sin(b), 8.96)
            let span = V(0, 0, 1.08)
            let rail = V(0, 0.19, -0.015)
            quad(start, topA, topB, end, i % 2 == 0 ? granite : 0xa48d81)
            quad(start, end, end + span, start + span, slate)
            quad(topA, topA + span, topB + span, topB, 0xc8a886)
            quad(topA, topA + rail, topB + rail, topB, 0x776162)
            if i.isMultiple(of: 4) { block(topA, 0.11, 0.31, 0.15, slate) }
        }
    }

    func garden() {
        hills(snow: false)
        block(V(0, -0.5, 19), 20, 0.5, 34, 0x709350)
        block(V(0, 0, 11), 2.42, 0.04, 16, 0xc5ad8a)
        for i in 0..<4 {
            let p = V(0, Float(i) * 0.53, 14 + Float(i) * 3)
            block(p, 17, 0.53, 3.2, 0x879357)
            for side in sides {
                block(p + V(3.1 * side, 0.53, 0), 3.8, 0.75, 1.5, 0x326541, 1)
                grove(p + V((1.65 + Float(i) * 0.60) * side, 0.53, 0.6), random(3.6, 5.7), i % 2 == 0 ? 0xce6c81 : 0x73964e)
            }
        }
        for side in sides {
            for i in 0..<7 {
                let p = V(1.52 * side, 0, 5.3 + Float(i) * 1.1)
                block(p, 0.85, 0.52, 1.12, 0x23573d, 1)
                crown(p + V(0, 0.65, 0), 0.57, 0.62, 0x50834c)
                blossoms(near: p + V(0, 0.9, 0), count: 16, span: 0.42)
            }
        }
        fountain()
    }

    private func fountain() {
        let f = V(0, 0.04, 9)
        ring(f, 1.37, 1.4, 0.36, granite, count: 20)
        ring(f + V(0, 0.36, 0), 1.27, 1.27, 0.026, 0x63a7af, 2, count: 20)
        ring(f, 0.42, 0.13, 1.22, 0xc6b090)
        ring(f + V(0, 1.21, 0), 0.17, 0.72, 0.26, 0xe4c5a2, count: 16)
        for i in 0..<12 {
            let t = Float(i) * .pi / 6
            let axis = V(cos(t), 0, sin(t))
            for j in 0..<19 {
                let phase = Float(j) / 19
                let center = f + axis * 0.18 + V(0, 1.48, 0)
                let first = mesh.count
                crown(center, 0.021, 0.048, 0xb2e9eb, 5)
                for index in stride(from: first+1, to: mesh.count, by: 2) { mesh[index].w = phase }
            }
        }
    }

    private func blossoms(near p: V, count: Int, span: Float) {
        let palette = [0xffb837, 0xd13a37, 0xffdfbd, 0xd8707c, 0x9a80ce]
        for i in 0..<count {
            let bud = p + V(random(-span, span), random(-0.15, 0.13), random(-span, span))
            let stem = bud - V(0, 0.62, 0)
            triangle(stem - V(0.016, 0, 0), bud, stem + V(0.016, 0, 0), 0x49673f, 1)
            crown(bud, random(0.035, 0.082), 0.056, palette[i % palette.count])
        }
    }

    func meadow() {
        hills(snow: false)
        func trail(_ z: Float) -> V {
            V(sin(z * 0.44) * z * 0.10 + 0.98, 0.42 + 0.44 * sin((z - 4) * 0.16), z)
        }
        for i in 0..<40 {
            let a = trail(3.5 + Float(i) * 0.76)
            let b = trail(a.z + 0.76)
            let width = V(0.31, 0, 0)
            quad(a - width, b - width, b + width, a + width, 0xdfb274)
            for side in sides {
                let outerA = V(11 * side, a.y + 0.62, a.z)
                let outerB = V(11 * side, b.y + 0.62, b.z)
                let start = a + width * side
                let end = b + width * side
                let grass = i % 9 < 5 ? 0xabb353 : 0x93a147
                if side < 0 { quad(outerA, outerB, end, start, grass) }
                else { quad(start, end, outerB, outerA, grass) }
                if a.z < 12 {
                    let patch = start + V(side * 1.25, 0.31, 0.38)
                    blossoms(near: patch, count: 22, span: 1.15)
                }
            }
        }
        for side in sides {
            grove(V(side * 2.65, 0.78, 11.5), 3.6, 0x657b32)
            grove(V(side * 4.1, 0.68, 18.1), 5.4, 0x698747)
        }
        cottage(V(2.36, 0.69, 17.6), 2.68, 0xffdfa3, 0xb6492d)
        mill()
    }

    private func mill() {
        let p = V(-0.9, 0.75, 15.35)
        ring(p, 1.23, 0.76, 3.67, 0xf2cf96, count: 12)
        ring(p + V(0, 3.66, 0), 1.1, 0, 1.04, 0x994337, count: 12)
        block(p + V(0, 0, -1.16), 0.43, 0.84, 0.08, slate)
        block(p + V(0, 1.79, -1.042), 0.29, 0.52, 0.06, gold, 3)
        let center = V(-0.9, 4.25, 14)
        block(center - V(0, 0.13, 0), 0.26, 0.26, 0.72, 0x633532)
        for axis in [V(1, 0, 0), V(-1, 0, 0), V(0, 1, 0), V(0, -1, 0)] {
            let side = V(-axis.y, axis.x, 0)
            let root = center + axis * 0.62
            let tip = center + axis * 2.54
            quad(root, root + side * 0.22, tip + side * 0.46, tip, 0xffe5b0, 4)
            quad(center - side * 0.055, center, tip, tip - side * 0.055, 0x622c24, 4)
        }
    }

    func citadel() {
        hills(snow: true)
        shore()
        block(V(0, -1, 25), 19, 1.62, 12, 0x4e5c6e)
        for side in sides {
            for i in 0...8 {
                let x = (2.5 + Float(i) * 0.62) * side
                pine(V(x, 0.62, random(19.1, 21.25)), random(2.2, 5.85))
            }
        }
        block(V(0, 0.62, 23), 7, 3.24, 2.7, 0x958697)
        block(V(0, 0.62, 21.56), 1.15, 1.84, 0.27, 0x403044)
        for i in -7...7 { block(V(Float(i) * 0.44, 3.86, 21.91), 0.24, 0.33, 0.34, granite) }
        for (x, h, z) in [(Float(0), Float(7.3), Float(25)), (-2.1, 5.45, 23.8), (1.87, 5.9, 23.6), (-3.2, 3.84, 21.7), (3.2, 4.36, 21.7)] {
            let p = V(x, 0.62, z)
            let radius = h * 0.16
            ring(p, radius, radius, h, granite, count: 12)
            ring(p + V(0, h - 0.32, 0), radius, radius * 1.16, 0.32, 0xd3a584, count: 12)
            ring(p + V(0, h, 0), radius * 1.32, 0, h * 0.39, 0x37355c, count: 12)
            crown(p + V(0, h * 1.39, 0), 0.11, 0.22, gold, 0)
            for side in sides {
                let window = p + V(side * radius * 0.36, h - 1.45, -radius * 0.95)
                block(window, 0.17, 0.72, 0.08, cream, 3)
            }
        }
    }
}

private extension Landscape {
    func paintedVista(room: Int) {
        let shore: Float = room == 0 ? 0.566 : 0.578
        let lake = room == 0 || room == 3
        let palette = [0x827047,0x73904a,0xc29645,0x365144]
        let far: Float = lake ? 2 / (shore - 0.5) : (room == 1 ? 22 : 38)
        let rim: Float = lake ? shore : (room == 1 ? 0.58 : 0.37)
        func vertex(_ x: Float, _ y: Float) -> V {
            let ridge = 0.28 + 0.084 * sin(x * 5) + 0.026 * sin(x * 16)
            let slope = CanineMotion.ease((y - ridge) / (rim - ridge))
            let relief = (5 * sin(11*x) + 3 * sin(22*x + y*7)) * slope * (1 - slope)
            let z: Float
            if y < rim {
                z = 69 + (far - 69) * slope + relief
            } else if lake {
                z = 2 / (y - 0.5)
            } else {
                let t = (y - rim) / (1 - rim)
                z = 1 / ((1-t) / far + t / 3.8) + t * (1-t) * sin(9*x + 4*y)
            }
            return V((x - 0.5) * z * 0.5, 2 + (0.5 - y) * z, z)
        }
        var previous = [V]()
        for j in 0...48 {
            let y = j <= 24 ? rim * Float(j) / 24 : rim + (1 - rim) * Float(j-24) / 24
            let row = (0...28).map { vertex(Float($0) / 28, y) }
            if j > 0 {
                for i in 0..<28 {
                    quad(previous[i],previous[i+1],row[i+1],row[i],0xffffff,7)
                }
            }
            previous = row
        }
        if room == 1 { fountain() }
        if room == 2 { mill() }
        for side in sides {
            for cluster in 0..<15 {
                let t = Float(cluster) / 15
                let v = 0.97 - 0.26*t
                var edge: Float = 0.46 - (1 - t) * 0.16
                if room == 0 { edge += 0.13 * side - 0.035 }
                if room == 3 { edge -= side * 0.046 }
                let root = vertex(0.5 + side * edge,v)
                let p = V(root.x,root.y-0.024,root.z-0.065)
                if lake {
                    crown(p,random(0.085,0.22),random(0.09,0.17),room == 0 ? 0x786346 : 0x535054,0)
                }
                for _ in 0..<14 {
                    let base = p + V(random(-0.095,0.095),0,random(-0.042,0.042))
                    let h = random(0.14,0.52) * (1 - 0.52*t)
                    let axis = V(random(-0.22,0.22),h,random(-0.10,0.09))
                    let curve = base + V(axis.x*0.28,h*0.62,axis.z*0.47)
                    let r = V(random(0.006,0.022),0,0)
                    let tint = random(0,1) > 0.6 ? palette[room] : 0x586035
                    triangle(base,curve+r,curve-r,tint,8)
                    triangle(curve-r,curve+r,base+axis,tint,8)
                    if random(0,1) > 0.62 {
                        let flower = [0xb38092,0xe7ada3,0xbc4124,0x967d9d][room]
                        let tip = base + axis
                        for j in 0..<5 {
                            let angle = Float(j) * 1.256637
                            let petal = V(cos(angle),sin(angle),random(-0.36,0.36)) * random(0.012,0.032)
                            let wing = V(-petal.y,petal.x,0) * 0.61
                            triangle(tip,tip+petal+wing,tip+petal-wing,j == 0 ? 0xffd48a : flower,8)
                        }
                    }
                }
            }
        }
    }
}
