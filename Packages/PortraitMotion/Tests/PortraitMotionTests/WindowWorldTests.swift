import Testing
import PortraitMotion

@Test(arguments: 0...3)
func fullWindowWorlds(room: Int) {
    let vertices = WindowWorld(room: room).vertices
    #expect(vertices.count % 6 == 0)
    #expect((1000..<28000).contains(vertices.count / 6))
    #expect(vertices == WindowWorld(room: room).vertices)
    var materials = Set<Int>()
    var valid = true
    var near = Float.infinity
    var far: Float = 0
    for index in stride(from: 0, to: vertices.count, by: 2) {
        let point = vertices[index]
        let color = vertices[index + 1]
        near = min(near, point.z)
        far = max(far, point.z)
        valid = valid && point.x.isFinite && point.y.isFinite && point.z > 0 && point.z < 80
        valid = valid && color.x >= 0 && color.x <= 1 && color.y >= 0 && color.y <= 1 && color.z >= 0 && color.z <= 1 && (point.w == 5 ? (0..<1).contains(color.w) : color.w == 1)
        materials.insert(Int(point.w))
    }
    #expect(valid)
    #expect(near < 5 && far > 45)
    let expected: [Set<Int>] = [[0, 1, 2, 3], [0, 1, 2, 5], [0, 1, 3, 4], [0, 1, 2, 3]]
    #expect(materials == expected[room])
}

@Test
func fountainDropsMoveAsWholeTriangles() {
    let mesh = WindowWorld(room: 1).vertices
    var phases = Set<Float>()
    var coherent = true
    for i in stride(from: 0, to: mesh.count, by: 6) where mesh[i].w == 5 {
        let phase = mesh[i+1].w
        coherent = coherent && mesh[i+3].w == phase && mesh[i+5].w == phase
        phases.insert(phase)
    }
    #expect(coherent)
    #expect(phases.count == 19)
}

@Test(arguments: 0...3)
func paintedTerrainKeepsItsProjectionAndWaterline(room: Int) {
    let mesh = WindowWorld(room: room, painted: true).vertices
    #expect(mesh == WindowWorld(room: room, painted: true).vertices)
    #expect(mesh.count.isMultiple(of: 6))
    #expect(mesh.count / 6 < 10000)
    var kinds = Set<Int>()
    var minZ: Float = 80
    var maxZ: Float = 0
    var valid = true
    var water = 0
    for i in stride(from: 0, to: mesh.count, by: 2) {
        let p = mesh[i]
        kinds.insert(Int(p.w))
        valid = valid && p.x.isFinite && p.y.isFinite && p.z > 0 && p.z < 80
        guard p.w == 7 else { continue }
        minZ = min(minZ,p.z)
        maxZ = max(maxZ,p.z)
        let u = 0.5 + 2 * p.x / p.z
        let v = 0.5 + (2 - p.y) / p.z
        valid = valid && u >= -0.0001 && u <= 1.0001 && v >= -0.0001 && v <= 1.0001
        if (room == 0 || room == 3) && v > 0.58 {
            water += 1
            valid = valid && abs(p.y) < 0.0001
        }
    }
    #expect(valid)
    #expect(minZ < 5 && maxZ > 60)
    #expect(kinds.isSuperset(of: [7,8]))
    #expect(kinds.contains(4) == (room == 2))
    #expect(kinds.contains(5) == (room == 1))
    #expect((water > 0) == (room == 0 || room == 3))
}
