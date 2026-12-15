import PortraitCore
import PortraitMotion
import simd

extension Room3DSceneMetadata {
    var isOrthographic: Bool { projectionMatrix.last == 1 }

    static func painted(style: RoomStyleID, portrait: Bool) -> Self? {
        let room: PaintedStage.Room
        switch style {
        case .enchantedStoneHearth: room = .hearth
        case .botanicalConservatory: room = .conservatory
        case .sunlitStorybookCottage: room = .cottage
        case .candlelitWinterHall: return nil
        }
        let stage = PaintedStage(room, portrait: portrait)
        let jump = ["daybed", "chaise_aisle"]
        let mesh = WalkableNavMesh(
            nodes: stage.nodes.mapValues { [$0.x, $0.y, $0.z] },
            edges: [jump, ["chaise_aisle", "persian_rug"], ["chaise_aisle", "hearth_apron"]],
            obstacles: ["daybed": [-0.51, 0.51, -0.74, 0.38]],
            waypoints: nil,
            transitions: [NavTransition(nodes: jump, action: "jump")]
        )
        let transform = makeMatrix(stage.projection) * makeMatrix(stage.view)
        let columns = (0..<4).flatMap { i -> [Float] in
            let c = transform[i]
            return [c.x, c.y, c.z, c.w]
        }
        return Self(
            viewMatrix: stage.view, projectionMatrix: stage.projection, viewProjectionMatrix: columns,
            cameraPosition: stage.camera, nearClip: 0, farClip: 8, depthMinM: 0, depthMaxM: 8,
            width: portrait ? 1536 : 2048, height: portrait ? 2048 : 1536,
            floorBounds: [-1.5, 1.5, -2.5, 1], walkableNavMesh: mesh
        )
    }
}
