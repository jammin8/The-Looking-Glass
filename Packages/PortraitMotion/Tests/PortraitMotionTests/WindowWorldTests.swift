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
        valid = valid && color.x >= 0 && color.x <= 1 && color.y >= 0 && color.y <= 1 && color.z >= 0 && color.z <= 1 && color.w == 1
        materials.insert(Int(point.w))
    }
    #expect(valid)
    #expect(near < 5 && far > 45)
    let expected: [Set<Int>] = [[0, 1, 2, 3], [0, 1, 2, 5], [0, 1, 3, 4], [0, 1, 2, 3]]
    #expect(materials == expected[room])
}
