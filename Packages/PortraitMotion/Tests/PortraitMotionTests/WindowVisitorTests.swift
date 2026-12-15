import PortraitMotion
import Testing

@Test(arguments: 0...3)
func visitorsFlyPerchAndDepart(_ room: Int) {
    let mesh = PerchingBird(room: room).vertices
    #expect(mesh.count % 6 == 0 && !mesh.isEmpty)
    let joints = Set(stride(from: 0, to: mesh.count, by: 2).map { mesh[$0].w })
    #expect(joints == [10,11,12])
    func visit(_ age: Double?, reduced: Bool = false) -> WindowVisit {
        WindowVisit(room: room, seconds: 106, requested: age, sun: 11, wet: true, reduced: reduced)
    }
    #expect(!visit(nil).visible)
    #expect(visit(1).flying)
    #expect(visit(6).visible && !visit(6).flying)
    #expect(visit(12).flying && !visit(14).visible)
    #expect(!visit(1, reduced: true).flying)
    let timed = Double(397 - ((97 + 113 * room) * 2 % 397) + 5)
    let active = WindowVisit(room: room, seconds: timed, requested: nil, sun: room == 0 || room == 3 ? -8 : 22, wet: room == 2, reduced: false)
    #expect(active.secret > 0 && active.secret < 1)
}

@Test(arguments: 0...3)
func feetRestOnSillWithSeparatedToes(_ room: Int) {
    let mesh = PerchingBird(room: room).vertices
    let points = stride(from: 0, to: mesh.count, by: 2).map { mesh[$0] }
    #expect(points.allSatisfy { $0.y >= -0.00001 })
    for side: Float in [-1,1] {
        let contact = points.filter { $0.x * side > 0 && $0.y < 0.00001 }
        let forward = contact.filter { $0.z < -0.025 }
        #expect(Set(forward.map { Int(($0.x * 1000).rounded()) }).count >= 3)
        #expect(contact.contains { $0.z > 0 })
    }
}
