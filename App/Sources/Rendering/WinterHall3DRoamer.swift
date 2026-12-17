import Foundation
import simd
import PortraitCore
import PortraitMotion

struct Room3DSceneMetadata: Decodable, Sendable {
    struct NavTransition: Decodable, Sendable {
        let nodes: [String]
        let action: String
    }

    struct WalkableNavMesh: Decodable, Sendable {
        let nodes: [String: [Float]]
        let edges: [[String]]
        let obstacles: [String: [Float]]?
        let waypoints: [String: [Float]]?
        let transitions: [NavTransition]?
    }

    let viewMatrix: [Float]
    let projectionMatrix: [Float]
    let viewProjectionMatrix: [Float]
    let cameraPosition: [Float]
    let nearClip: Float
    let farClip: Float
    let depthMinM: Float
    let depthMaxM: Float
    let width: Int
    let height: Int
    let floorBounds: [Float]
    let walkableNavMesh: WalkableNavMesh

    static func makeMatrix(_ values: [Float]) -> simd_float4x4 {
        guard values.count == 16 else { return matrix_identity_float4x4 }
        return simd_float4x4(columns: (
            SIMD4<Float>(values[0], values[1], values[2], values[3]),
            SIMD4<Float>(values[4], values[5], values[6], values[7]),
            SIMD4<Float>(values[8], values[9], values[10], values[11]),
            SIMD4<Float>(values[12], values[13], values[14], values[15])
        ))
    }

    var simdViewMatrix: simd_float4x4 { Self.makeMatrix(viewMatrix) }
    var simdProjectionMatrix: simd_float4x4 { Self.makeMatrix(projectionMatrix) }
    var simdViewProjectionMatrix: simd_float4x4 { Self.makeMatrix(viewProjectionMatrix) }
    var simdFloorBounds: SIMD4<Float> {
        guard floorBounds.count == 4 else { return SIMD4<Float>(-2.7, 4.9, 0.65, 24.5) }
        return SIMD4<Float>(floorBounds[0], floorBounds[1], floorBounds[2], floorBounds[3])
    }
}

struct SpatialLightProbeGrid: Decodable, Sendable {
    struct Probe: Decodable, Sendable {
        let warm: [Float]
        let cool: [Float]
        let domDirXY: [Float]
        let fireWeight: Float
    }

    let gridSize: Int
    let boundsXY: [Float]
    let probes: [Probe]

    struct Sample: Sendable {
        var warm: SIMD3<Float>
        var cool: SIMD3<Float>
        var domDirXY: SIMD2<Float>
        var fireWeight: Float
    }

    func sample(x: Float, y: Float) -> Sample {
        guard gridSize >= 2, boundsXY.count == 4, probes.count == gridSize * gridSize else {
            return Sample(
                warm: SIMD3<Float>(0.55, 0.34, 0.16),
                cool: SIMD3<Float>(0.08, 0.12, 0.24),
                domDirXY: SIMD2<Float>(0.707, 0.707),
                fireWeight: 0.45
            )
        }
        let u = max(0.0, min(1.0, (x - boundsXY[0]) / max(0.01, boundsXY[1] - boundsXY[0])))
        let v = max(0.0, min(1.0, (y - boundsXY[2]) / max(0.01, boundsXY[3] - boundsXY[2])))
        let gx = u * Float(gridSize - 1)
        let gy = v * Float(gridSize - 1)
        let x0 = Int(floor(gx))
        let y0 = Int(floor(gy))
        let x1 = min(gridSize - 1, x0 + 1)
        let y1 = min(gridSize - 1, y0 + 1)
        let fx = gx - Float(x0)
        let fy = gy - Float(y0)

        func at(_ ix: Int, _ iy: Int) -> Sample {
            let p = probes[iy * gridSize + ix]
            let w = p.warm.count >= 3 ? SIMD3<Float>(p.warm[0], p.warm[1], p.warm[2]) : SIMD3<Float>(0.5, 0.3, 0.15)
            let c = p.cool.count >= 3 ? SIMD3<Float>(p.cool[0], p.cool[1], p.cool[2]) : SIMD3<Float>(0.06, 0.1, 0.2)
            let d = p.domDirXY.count >= 2 ? SIMD2<Float>(p.domDirXY[0], p.domDirXY[1]) : SIMD2<Float>(0.707, 0.707)
            return Sample(warm: w, cool: c, domDirXY: d, fireWeight: p.fireWeight)
        }

        let s00 = at(x0, y0)
        let s10 = at(x1, y0)
        let s01 = at(x0, y1)
        let s11 = at(x1, y1)

        func bilerp(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) -> SIMD3<Float> {
            let ab = simd_mix(a, b, SIMD3<Float>(repeating: fx))
            let cd = simd_mix(c, d, SIMD3<Float>(repeating: fx))
            return simd_mix(ab, cd, SIMD3<Float>(repeating: fy))
        }
        let warm = bilerp(s00.warm, s10.warm, s01.warm, s11.warm)
        let cool = bilerp(s00.cool, s10.cool, s01.cool, s11.cool)
        let d0 = simd_mix(s00.domDirXY, s10.domDirXY, SIMD2<Float>(repeating: fx))
        let d1 = simd_mix(s01.domDirXY, s11.domDirXY, SIMD2<Float>(repeating: fx))
        let domRaw = simd_mix(d0, d1, SIMD2<Float>(repeating: fy))
        let domLen = simd_length(domRaw)
        let domDir = domLen > 1e-4 ? (domRaw / domLen) : SIMD2<Float>(0.707, 0.707)
        let f0 = s00.fireWeight * (1 - fx) + s10.fireWeight * fx
        let f1 = s01.fireWeight * (1 - fx) + s11.fireWeight * fx
        return Sample(warm: warm, cool: cool, domDirXY: domDir, fireWeight: f0 * (1 - fy) + f1 * fy)
    }
}

enum RoamingDogPose: Int, Sendable {
    case walk1 = 0
    case walk2 = 1
    case walk3 = 2
    case sitWindow = 3
    case restSphinx = 4
    case restAsleep = 5
}

struct RoamingDogRenderState: Sendable {
    var isActive: Bool = false
    var daybedPatchWeight: Float = 1.0
    var spriteWeight: Float = 0.0
    var footUV: SIMD2<Float> = SIMD2<Float>(0.5, 0.35)
    var spriteSizeUV: SIMD2<Float> = SIMD2<Float>(0.18, 0.24)
    var axialDepthM: Float = 5.0
    var elevationM: Float = 0.0
    var supportElevationM: Float = 0.0
    var depthBiasM: Float = 0.0
    var lightmapUV: SIMD2<Float> = SIMD2<Float>(0.5, 0.5)
    var pose: RoamingDogPose = .walk2
    var nextPose: RoamingDogPose = .walk2
    var poseCrossfade: Float = 0.0
    var flipX: Bool = false
    var skipDepthOcclusion: Bool = false
    var castShadowDirUV: SIMD2<Float> = SIMD2<Float>(-0.04, -0.015)
    var warmIrradiance: SIMD4<Float> = SIMD4<Float>(0.55, 0.34, 0.16, 0.45)
    var coolIrradiance: SIMD4<Float> = SIMD4<Float>(0.08, 0.12, 0.24, 0.65)
    var stridePhase: Float = 0.0
    var walkProjection: WalkProjection?
    var shadowOffsetX: Float = 0
    var cushionLoad: Float = 0
    var contactMotion = SIMD4<Float>.zero
    var elevationAngleRad: Float = 0.20
    var chaiseCushionDent: Float = 0.0
    var chaiseCushionUV: SIMD2<Float> = SIMD2<Float>(0.68, 0.24)
    var restBreathWeight: Float = 1.0
    var currentZone: String = "daybed"
}

struct RoamerNavigationState: Sendable {
    var currentNode: String
    var pathQueue: [String]
    var segmentStartNode: String
    var segmentEndNode: String
    var segmentProgress: Float
    var facingRight: Bool
    var lastWalkStart: Double?
    var visitCounter: Int
    var worldPos: SIMD3<Float>
    var segmentControlPos: SIMD3<Float>
    var segmentStartsFromRest: Bool
    var walkDistanceM: Float
    var motion: CanineMotion
    var restPoseBlend: Float
    var currentSpriteHeightM: Float
    var cushion: CushionResponse
}

@MainActor
final class WinterHall3DRoamer {
    private let scene: Room3DSceneMetadata
    private let lightProbes: SpatialLightProbeGrid?
    private let hasDaybedPatch: Bool
    private let viewMat: simd_float4x4
    private let viewProjMat: simd_float4x4
    private let invViewProjMat: simd_float4x4
    private let nodes: [String: SIMD3<Float>]
    private let adjacency: [String: [String]]
    private let jumpPairs: Set<String>

    var reservedZone: String?
    private func available(_ zone: String) -> Bool {
        guard nodes[zone] != nil, zone != reservedZone else { return false }
        if zone == "window_seat" { return reservedZone != "persian_rug" }
        if zone == "persian_rug" { return reservedZone != "window_seat" }
        return true
    }

    #if DEBUG
    private static let previewRest = ProcessInfo.processInfo.environment["LG_INSPECT_REST"] == "1"
    #endif

    var isWalking: Bool { segmentProgress < 1 || !pathQueue.isEmpty }
    var settling: Bool { !isWalking && motion.rise > 0 }
    var destination: String { pathQueue.last ?? segmentEndNode }
    var zone: String { currentNode }
    private var currentNode: String = "daybed"
    private var pathQueue: [String] = []
    private var segmentStartNode: String = "daybed"
    private var segmentEndNode: String = "daybed"
    private var segmentStartPos: SIMD3<Float>
    private var segmentEndPos: SIMD3<Float>
    private var segmentProgress: Float = 1.0
    private var segmentIsJump: Bool = false
    private var segmentStartsFromRest: Bool = true
    private var segmentControlPos: SIMD3<Float> = .zero

    private var worldPos: SIMD3<Float>
    private var facingRight: Bool = false
    private var motion = CanineMotion()
    private var walkDistanceM: Float = 0.0
    private var lastWalkStart: Double?
    private var lastUpdateTime: Double? = nil
    private var restPoseBlend: Float = 1.0
    private var currentSpriteHeightM: Float = 0.90
    private var cushion: CushionResponse
    private var visitCounter: Int = 0

    private let preferredZones: [String] = [
        "hearth_apron",
        "window_seat",
        "persian_rug",
        "tree_base",
        "daybed"
    ]
    private let passThroughNodes: Set<String> = ["corridor_arch", "corridor_crossing"]
    private var flipDeadbandAccumX: Float = 0.0

    init(scene: Room3DSceneMetadata, lightProbes: SpatialLightProbeGrid? = nil, hasDaybedPatch: Bool = true, initialZone: String = "daybed", restoring state: RoamerNavigationState? = nil) {
        self.scene = scene
        self.lightProbes = lightProbes
        self.hasDaybedPatch = hasDaybedPatch
        self.viewMat = scene.simdViewMatrix
        self.viewProjMat = scene.simdViewProjectionMatrix
        self.invViewProjMat = scene.simdViewProjectionMatrix.inverse

        var parsedNodes: [String: SIMD3<Float>] = [:]
        for (name, coords) in scene.walkableNavMesh.nodes where coords.count == 3 {
            parsedNodes[name] = SIMD3<Float>(coords[0], coords[1], coords[2])
        }
        if !scene.isOrthographic, let bed = scene.walkableNavMesh.obstacles?["daybed"], bed.count == 4,
           var aisle = parsedNodes["chaise_aisle"], var rug = parsedNodes["persian_rug"] {
            let halfWidth: Float = 0.51
            aisle.x = bed[0] - halfWidth - 0.08
            aisle.y = max(bed[3] + 0.42, rug.y + 0.07)
            rug.x = min(rug.x, aisle.x - 0.67)
            parsedNodes["chaise_aisle"] = aisle
            parsedNodes["persian_rug"] = rug
        }
        if !scene.isOrthographic, scene.width > scene.height, var seat = parsedNodes["daybed"] {
            seat.x -= 0.15
            parsedNodes["daybed"] = seat
        }
        let furnished = !scene.isOrthographic && parsedNodes["window_seat"] != nil && parsedNodes["dining_aisle"] != nil && parsedNodes["chaise_aisle"] != nil
        if furnished {
            parsedNodes["dining_aisle"] = HallAisle.dining
            parsedNodes["window_seat"] = HallAisle.window
            parsedNodes["north_of_chair"] = HallAisle.turn
        }
        self.nodes = parsedNodes

        var adj: [String: [String]] = [:]
        for edge in scene.walkableNavMesh.edges where edge.count == 2 {
            if furnished && !HallAisle.allows(edge[0], edge[1]) { continue }
            adj[edge[0], default: []].append(edge[1])
            adj[edge[1], default: []].append(edge[0])
        }
        if furnished {
            adj["chaise_aisle", default: []].append("window_seat")
            adj["window_seat", default: []].append("chaise_aisle")
            adj["chaise_aisle", default: []].append("dining_aisle")
            adj["dining_aisle", default: []].append("chaise_aisle")
        }
        self.adjacency = adj

        var jumps: Set<String> = []
        for tr in scene.walkableNavMesh.transitions ?? [] where tr.action == "jump" && tr.nodes.count == 2 {
            jumps.insert("\(tr.nodes[0])->\(tr.nodes[1])")
            jumps.insert("\(tr.nodes[1])->\(tr.nodes[0])")
        }
        self.jumpPairs = jumps

        let start = parsedNodes[initialZone] == nil ? "daybed" : initialZone
        self.cushion = CushionResponse(occupied: start == "daybed")
        self.currentNode = start
        self.segmentStartNode = start
        self.segmentEndNode = start
        let fallbackPos = parsedNodes[start] ?? parsedNodes.values.first ?? SIMD3<Float>(1.3, 2.7, 0.48)
        if let s = state, let curPos = parsedNodes[s.currentNode] {
            self.currentNode = s.currentNode
            self.pathQueue = s.pathQueue.filter { parsedNodes[$0] != nil }
            self.facingRight = s.facingRight
            self.lastWalkStart = s.lastWalkStart
            self.visitCounter = s.visitCounter
            self.segmentControlPos = s.segmentControlPos
            self.segmentStartsFromRest = s.segmentStartsFromRest
            self.motion = s.motion
            self.walkDistanceM = s.walkDistanceM
            self.restPoseBlend = s.restPoseBlend
            self.currentSpriteHeightM = s.currentSpriteHeightM
            self.cushion = s.cushion
            if s.segmentProgress < 1.0,
               let p0 = parsedNodes[s.segmentStartNode],
               let p1 = parsedNodes[s.segmentEndNode] {
                self.segmentStartNode = s.segmentStartNode
                self.segmentEndNode = s.segmentEndNode
                self.segmentStartPos = p0
                self.segmentEndPos = p1
                self.segmentProgress = max(0.0, min(1.0, s.segmentProgress))
                self.segmentIsJump = jumps.contains("\(s.segmentStartNode)->\(s.segmentEndNode)")
                self.worldPos = s.worldPos
            } else {
                self.segmentStartNode = s.currentNode
                self.segmentEndNode = s.currentNode
                self.segmentStartPos = curPos
                self.segmentEndPos = curPos
                self.segmentProgress = 1.0
                self.worldPos = curPos
            }
        } else {
            self.worldPos = fallbackPos
            self.segmentStartPos = fallbackPos
            self.segmentEndPos = fallbackPos
        }
    }

    func exportNavigationState() -> RoamerNavigationState {
        RoamerNavigationState(
            currentNode: currentNode,
            pathQueue: pathQueue,
            segmentStartNode: segmentStartNode,
            segmentEndNode: segmentEndNode,
            segmentProgress: segmentProgress,
            facingRight: facingRight,
            lastWalkStart: lastWalkStart,
            visitCounter: visitCounter,
            worldPos: worldPos,
            segmentControlPos: segmentControlPos,
            segmentStartsFromRest: segmentStartsFromRest,
            walkDistanceM: walkDistanceM,
            motion: motion,
            restPoseBlend: restPoseBlend,
            currentSpriteHeightM: currentSpriteHeightM,
            cushion: cushion
        )
    }

    var sceneMetadata: Room3DSceneMetadata { scene }

    func corridorLight(at progress: Double) -> SIMD2<Float>? {
        guard let east = nodes["corridor_east_branch"], let west = nodes["corridor_west_branch"],
              let center = nodes["corridor_crossing"] else { return nil }
        let t = Float(progress)
        let route = t < 0.5 ? simd_mix(east, center, SIMD3<Float>(repeating: t * 2))
                            : simd_mix(center, west, SIMD3<Float>(repeating: t * 2 - 1))
        return projectWorldToUV(route + SIMD3<Float>(0, 0, 1.2))
    }

    func projectedWindowBreathPaneUV() -> SIMD2<Float>? {
        guard let ws = nodes["window_seat"] else { return nil }
        let noseWorld = SIMD3<Float>(ws.x - 0.38, ws.y + 0.38, ws.z + 0.92)
        return projectWorldToUV(noseWorld)
    }

    func commandRoamToTap(normalizedUV: SIMD2<Float>) {
        if scene.isOrthographic {
            let aspect = Float(scene.width) / Float(scene.height)
            let scale = SIMD2<Float>(aspect, 1)
            let targets = preferredZones.filter { available($0) }
            func distance(_ zone: String) -> Float {
                guard let node = nodes[zone] else { return .infinity }
                return simd_length_squared((normalizedUV - projectWorldToUV(node)) * scale)
            }
            if let target = targets.min(by: { distance($0) < distance($1) }) {
                navigate(to: target)
            }
            return
        }
        let ndcX = normalizedUV.x * 2.0 - 1.0
        let ndcY = normalizedUV.y * 2.0 - 1.0
        let pNearH = invViewProjMat * SIMD4<Float>(ndcX, ndcY, 0.0, 1.0)
        let pFarH = invViewProjMat * SIMD4<Float>(ndcX, ndcY, 1.0, 1.0)
        guard abs(pNearH.w) > 1e-5, abs(pFarH.w) > 1e-5 else {
            triggerNextRoamNow()
            return
        }
        let pNear = SIMD3<Float>(pNearH.x, pNearH.y, pNearH.z) / pNearH.w
        let pFar = SIMD3<Float>(pFarH.x, pFarH.y, pFarH.z) / pFarH.w
        let dir = pFar - pNear
        guard abs(dir.z) > 1e-5 else {
            triggerNextRoamNow()
            return
        }

        if let bedBounds = scene.walkableNavMesh.obstacles?["daybed"], bedBounds.count == 4, nodes["daybed"] != nil {
            let bedZ = nodes["daybed"]?.z ?? 0.48
            let tBed = (bedZ - pNear.z) / dir.z
            if tBed > 0 {
                let bedHit = pNear + dir * tBed
                if bedHit.x >= bedBounds[0] && bedHit.x <= bedBounds[1] && bedHit.y >= bedBounds[2] && bedHit.y <= bedBounds[3] {
                    navigate(to: "daybed")
                    return
                }
            }
        }

        let tFloor = (0.0 - pNear.z) / dir.z
        guard tFloor > 0 else {
            triggerNextRoamNow()
            return
        }
        let floorHit = pNear + dir * tFloor

        let candidates = preferredZones.filter { available($0) }
        let nearest = candidates.min { a, b in
            let pa = nodes[a]!
            let pb = nodes[b]!
            let da = simd_distance(SIMD2<Float>(pa.x, pa.y), SIMD2<Float>(floorHit.x, floorHit.y))
            let db = simd_distance(SIMD2<Float>(pb.x, pb.y), SIMD2<Float>(floorHit.x, floorHit.y))
            return da < db
        }
        if let target = nearest, target != currentNode || !pathQueue.isEmpty {
            navigate(to: target)
        } else {
            triggerNextRoamNow()
        }
    }

    func triggerNextRoamNow() {
        let stable = preferredZones.filter { available($0) }
        guard !stable.isEmpty else { return }
        for _ in 0..<stable.count {
            let target = stable[visitCounter % stable.count]
            visitCounter = (visitCounter + 1) % stable.count
            if target != currentNode {
                navigate(to: target)
                return
            }
        }
    }

    func navigate(to destination: String) {
        guard available(destination) else { return }
        let startAnchor = (segmentProgress < 1.0) ? segmentEndNode : currentNode
        guard let route = shortestPath(from: startAnchor, to: destination) else { return }
        let tail = Array(route.dropFirst())
        if segmentProgress < 1.0 {
            pathQueue = tail
        } else {
            pathQueue = tail
            _ = advanceToNextSegmentIfQueued()
        }
    }

    var restSurface: DogRestSurface {
        (pathQueue.last ?? segmentEndNode) == "daybed" ? .softBed : .floor
    }

    func update(elapsedSeconds: Double, behavior: DogBehaviorFrame, drawableAspect: Float, allowDeparture: Bool = true, continuousCoat: Bool = false) -> RoamingDogRenderState {
        let isSleeping = behavior.state.isAsleep
        if allowDeparture, behavior.movement == .walk, lastWalkStart != behavior.stateStartedAt {
            lastWalkStart = behavior.stateStartedAt
            if segmentProgress >= 1, pathQueue.isEmpty {
                let choices = preferredZones.filter { $0 != currentNode && available($0) }
                if !choices.isEmpty {
                    var random = SplitMix64(seed: behavior.stateStartedAt.bitPattern)
                    navigate(to: choices[random.nextInt(upperBound: choices.count)])
                }
            }
        }
        let dt: Double
        if let prev = lastUpdateTime {
            dt = max(0.0, min(0.25, elapsedSeconds - prev))
        } else {
            dt = 0.0
        }
        lastUpdateTime = elapsedSeconds

        let tangentNow = (segmentControlPos - segmentStartPos) * (1 - segmentProgress) + (segmentEndPos - segmentControlPos) * segmentProgress
        let course = isWalking ? atan2(tangentNow.y, tangentNow.x) : (motion.heading ?? 0)
        var target = course
        if currentNode == "window_seat" && !isWalking {
            target = HallAisle.windowHeading
        }
        if currentNode == "daybed", let bed = nodes["daybed"] {
            let rest: Float = scene.isOrthographic || scene.cameraPosition.count < 3 ? -0.34 :
                atan2(scene.cameraPosition[1] - bed.y, scene.cameraPosition[0] - bed.x) + 1.23
            target = motion.cushionHeading(toward: isWalking ? course : rest, rest: rest)
        }
        let steering = isWalking || motion.heading != nil ? motion.steer(toward: target, moving: isWalking, seconds: Float(dt)) : 0
        let startOfStep = worldPos
        var jumping = segmentIsJump && segmentProgress < 1
        var flight: Float = 0
        var landing: Float = 0
        var action: JumpAction?
        var gaze: Float = currentNode == "window_seat" ? 0.24 * motion.foldedWeight : 0
        var jumpCompression: Float = 0
        var airborne = false
        var loadedNode = currentNode
        var liftOff: Float = 1
        var supportSurfaceZ = nodes[currentNode]?.z ?? 0

        if segmentProgress < 1.0 {
            let endsAtRest = pathQueue.isEmpty && !passThroughNodes.contains(segmentEndNode)
            let tCur = segmentProgress
            let easeIn: Float = segmentStartsFromRest ? min(1.0, 0.22 + 0.78 * (tCur / 0.22)) : 1.0
            let easeOut: Float = endsAtRest ? min(1.0, 0.24 + 0.76 * ((1.0 - tCur) / 0.28)) : 1.0
            let prevUV = projectWorldToUV(worldPos)
            let previous = worldPos
            if segmentIsJump {
                let diff = segmentEndPos - segmentStartPos
                let jump = BedTraversal(rise: diff.z, distance: simd_length(SIMD2(diff.x, diff.y)))
                let waiting = segmentProgress == 0 && steering < 0.97
                segmentProgress = min(1, segmentProgress + (waiting ? 0 : Float(dt) / jump.duration))
                let sample = jump.sample(progress: segmentProgress)
                flight = sample.flight
                landing = sample.landing
                action = sample.action
                gaze = sample.gaze
                worldPos = segmentStartPos + diff * sample.travel
                worldPos.z = segmentStartPos.z + sample.height
                jumpCompression = sample.compression
                airborne = flight > 0 && flight < 1
                loadedNode = flight < 1 ? segmentStartNode : segmentEndNode
                liftOff = sample.load
                jumping = !sample.stepping
                let onBed = scene.walkableNavMesh.obstacles?["daybed"].map { box in
                    box.count == 4 && worldPos.x >= box[0] && worldPos.x <= box[1] && worldPos.y >= box[2] && worldPos.y <= box[3]
                } ?? false
                supportSurfaceZ = onBed ? max(segmentStartPos.z, segmentEndPos.z) : min(segmentStartPos.z, segmentEndPos.z)
            } else {
                let cadence: Float = 0.96 + 0.06 * sin(walkDistanceM * 9.8)
                let speed: Float = (isSleeping ? 0.56 : 0.68) * min(easeIn, easeOut) * cadence * steering
                let tangent = 2 * ((segmentControlPos - segmentStartPos) * (1 - tCur) + (segmentEndPos - segmentControlPos) * tCur)
                segmentProgress = min(1, segmentProgress + speed * Float(dt) / max(0.01, simd_length(tangent)))
                let t = segmentProgress
                let omt = 1 - t
                worldPos = (omt * omt) * segmentStartPos + (2 * omt * t) * segmentControlPos + (t * t) * segmentEndPos
                walkDistanceM += simd_distance(previous, worldPos)
            }
            let stepDist = simd_distance(previous, worldPos)
            let newUV = projectWorldToUV(worldPos)
            let worldDx = segmentEndPos.x - segmentStartPos.x
            if abs(worldDx) > 0.15 {
                let desiredRight = (newUV.x - prevUV.x) > 0
                if abs(newUV.x - prevUV.x) > 0.0006 {
                    flipDeadbandAccumX += (desiredRight ? 1.0 : -1.0) * stepDist
                    if flipDeadbandAccumX > 0.15 {
                        facingRight = true
                        flipDeadbandAccumX = 0.0
                    } else if flipDeadbandAccumX < -0.15 {
                        facingRight = false
                        flipDeadbandAccumX = 0.0
                    }
                }
            }

            if segmentProgress >= 1.0 {
                currentNode = segmentEndNode
                worldPos = segmentEndPos
                if !advanceToNextSegmentIfQueued(fromRest: false), passThroughNodes.contains(currentNode) {
                    triggerNextRoamNow()
                }
            }
        }

        let traveled = simd_distance(startOfStep, worldPos)
        motion.advance(meters: traveled, jumping: jumping, seconds: Float(dt))
        let isMoving = isWalking
        let onChaise = !airborne && loadedNode == "daybed"
        cushion.advance(seconds: Float(dt), loaded: onChaise, compression: jumpCompression)
        let chaiseUV = nodes["daybed"].map { projectWorldToUV($0) } ?? SIMD2<Float>(0.68, 0.24)

        let targetRest: Float = isMoving ? 0.0 : 1.0
        if restPoseBlend < targetRest {
            restPoseBlend = min(targetRest, restPoseBlend + Float(dt) * 5.8)
        } else {
            restPoseBlend = max(targetRest, restPoseBlend - Float(dt) * 6.5)
        }

        let stride = GroundStride(distance: walkDistanceM)
        let isHoppingDaybed = segmentIsJump && segmentProgress < 1
        let walkPose: RoamingDogPose
        if isHoppingDaybed {
            walkPose = airborne ? .walk1 : .walk2
        } else {
            walkPose = stride.drawing == 0 ? .walk1 : (stride.drawing == 2 ? .walk3 : .walk2)
        }

        let settledPose: RoamingDogPose
        switch currentNode {
        case "window_seat" where !isSleeping:
            settledPose = .sitWindow
        case "daybed", "persian_rug", "hearth_apron", "tree_base":
            settledPose = isSleeping ? .restAsleep : .restSphinx
        default:
            settledPose = isSleeping ? .restAsleep : .restSphinx
        }

        let seated = restPoseBlend >= 0.58 && !airborne
        let useChairPainting = hasDaybedPatch && seated && currentNode == "daybed" && motion.rise <= 0.08
        let activePose = seated ? settledPose : walkPose
        let poseFlipX = !seated && !facingRight

        let footPos = SIMD3<Float>(worldPos.x, worldPos.y, worldPos.z)
        let footUV = projectWorldToUV(footPos)
        let targetWorldHeightM: Float
        if onChaise && motion.rise < 0.44 {
            targetWorldHeightM = 0.82
        } else if !isMoving && settledPose == .sitWindow {
            targetWorldHeightM = 0.94
        } else if !isMoving && (settledPose == .restSphinx || settledPose == .restAsleep) {
            targetWorldHeightM = 0.90
        } else {
            targetWorldHeightM = 1.02
        }
        if continuousCoat && onChaise && motion.rise == 0 {
            currentSpriteHeightM = targetWorldHeightM
        } else {
            currentSpriteHeightM += (targetWorldHeightM - currentSpriteHeightM) * min(1.0, Float(dt) * 7.0)
        }
        let topUV = projectWorldToUV(SIMD3<Float>(worldPos.x, worldPos.y, worldPos.z + currentSpriteHeightM))
        let heightUV = max(0.012, min(0.85, topUV.y - footUV.y))
        let widthUV = heightUV / max(0.5, drawableAspect)

        let viewPos = viewMat * SIMD4<Float>(worldPos.x, worldPos.y, worldPos.z, 1.0)
        let axialDepth = max(scene.depthMinM, min(scene.depthMaxM, -viewPos.z))

        let fb = scene.simdFloorBounds
        let lmU = max(0.0, min(1.0, (worldPos.x - fb.x) / max(0.01, fb.y - fb.x)))
        let lmV = max(0.0, min(1.0, (fb.w - worldPos.y) / max(0.01, fb.w - fb.z)))

        let restingMesh = onChaise && continuousCoat
        let skipDaybedSelfOcc = restingMesh || (isHoppingDaybed && (airborne || supportSurfaceZ > 0)) || (onChaise && motion.rise > 0.08)
        let chaiseDepthBiasM: Float = (!hasDaybedPatch && !isMoving && currentNode == "daybed") ? 0.34 : 0
        var walkProjection: WalkProjection?
        var stance = SIMD2<Float>.zero
        var bodyLift: Float = -jumpCompression
        if isMoving && !isHoppingDaybed {
            let t = segmentProgress
            let tangent = (segmentControlPos - segmentStartPos) * (1 - t) + (segmentEndPos - segmentControlPos) * t
            let direction = tangent / max(0.001, simd_length(tangent))
            let locked = projectWorldToUV(footPos - direction * stride.stanceOffset)
            stance = (locked - footUV) / SIMD2<Float>(widthUV, heightUV) * (1 - restPoseBlend)
            bodyLift = stride.bodyLift * (1 - restPoseBlend)
        }
        let floorPose = currentNode != "daybed" && motion.heading != nil
        if !useChairPainting && (restingMesh || isMoving || floorPose || motion.rise > 0.08) {
            let heading = motion.heading ?? target
            let cameraHeading: Float = scene.isOrthographic || scene.cameraPosition.count < 2 ? -.pi / 2 :
                atan2(scene.cameraPosition[1] - worldPos.y, scene.cameraPosition[0] - worldPos.x)
            let forward = SIMD4<Float>(cos(heading), sin(heading), 0, 0)
            let right = SIMD4<Float>(sin(heading), -cos(heading), 0, 0)
            let basis = simd_float4x4(columns: (forward, SIMD4<Float>(0, 0, 1, 0), right, SIMD4(footPos, 1)))
            let h = heightUV * (1.34 / currentSpriteHeightM)
            var adjustment = Float(behavior.reposition) * (behavior.event == .reposition(.roll) ? -1 : 0.56)
            var thump = Float(behavior.tailThump)
            #if DEBUG
            if Self.previewRest {
                thump = max(0, 1 - abs(Float(elapsedSeconds - 2.25)) / 0.13)
                adjustment = max(0, 1 - abs(Float(elapsedSeconds - 2.64)) / 0.25)
            }
            #endif
            let pose = CaninePose(motion: motion, flight: flight, compression: jumpCompression, seconds: Float(elapsedSeconds), landing: landing, action: action, gaze: gaze, sitting: currentNode == "window_seat" && !isSleeping,
                                  thump: thump, adjustment: adjustment)
            walkProjection = WalkProjection(motion: motion, pose: pose, origin: SIMD2(worldPos.x, worldPos.y), onBed: onChaise, viewYaw: heading - cameraHeading, seconds: Float(dt), load: onChaise ? cushion.depth * liftOff : 0, transform: viewProjMat * basis,
                                            framing: SIMD4(footUV.x, footUV.y, h / max(0.5, drawableAspect), h))
        }
        let shadowUV = airborne ? projectWorldToUV(SIMD3<Float>(worldPos.x, worldPos.y, supportSurfaceZ)) : footUV
        let contactMotion = SIMD4<Float>(stance.x, stance.y, bodyLift / currentSpriteHeightM, shadowUV.y - footUV.y)

        let probe = lightProbes?.sample(x: worldPos.x, y: worldPos.y) ?? SpatialLightProbeGrid.Sample(
            warm: SIMD3<Float>(0.55, 0.34, 0.16),
            cool: SIMD3<Float>(0.08, 0.12, 0.24),
            domDirXY: SIMD2<Float>(0.707, 0.707),
            fireWeight: 0.45
        )
        let shadowTipWorld = SIMD3<Float>(
            worldPos.x - probe.domDirXY.x * 0.72,
            worldPos.y - probe.domDirXY.y * 0.72,
            supportSurfaceZ
        )
        let shadowTipUV = projectWorldToUV(shadowTipWorld)
        let rawCastDir = shadowTipUV - shadowUV
        let castLen = simd_length(rawCastDir)
        let clampedCastDir = castLen > 0.16 ? (rawCastDir * (0.16 / castLen)) : rawCastDir

        let lightSideWorld = SIMD3<Float>(
            worldPos.x + probe.domDirXY.x * 0.60,
            worldPos.y + probe.domDirXY.y * 0.60,
            worldPos.z + 0.35
        )
        let lightSideUV = projectWorldToUV(lightSideWorld)
        let rimSign = max(-1.0, min(1.0, (lightSideUV.x - footUV.x) * 14.0))

        let camPos = scene.cameraPosition.count >= 3
            ? SIMD3<Float>(scene.cameraPosition[0], scene.cameraPosition[1], scene.cameraPosition[2])
            : SIMD3<Float>(-0.55, -4.95, 1.32)
        let horizDist = max(0.4, simd_distance(SIMD2<Float>(camPos.x, camPos.y), SIMD2<Float>(worldPos.x, worldPos.y)))
        let elevAngle = atan2(max(0.0, camPos.z - (worldPos.z + 0.28)), horizDist)
        let stridePhase: Float = isMoving && !isHoppingDaybed ? stride.phase : 0.0

        return RoamingDogRenderState(
            isActive: true,
            daybedPatchWeight: useChairPainting ? 1 : 0,
            spriteWeight: useChairPainting ? 0 : 1,
            footUV: footUV,
            spriteSizeUV: SIMD2<Float>(widthUV, heightUV),
            axialDepthM: axialDepth,
            elevationM: max(0.0, worldPos.z),
            supportElevationM: max(0.0, supportSurfaceZ),
            depthBiasM: chaiseDepthBiasM,
            lightmapUV: SIMD2<Float>(lmU, lmV),
            pose: activePose,
            nextPose: activePose,
            poseCrossfade: 0,
            flipX: poseFlipX,
            skipDepthOcclusion: scene.isOrthographic || skipDaybedSelfOcc,
            castShadowDirUV: clampedCastDir,
            warmIrradiance: SIMD4<Float>(probe.warm.x, probe.warm.y, probe.warm.z, probe.fireWeight),
            coolIrradiance: SIMD4<Float>(probe.cool.x, probe.cool.y, probe.cool.z, rimSign),
            stridePhase: stridePhase,
            walkProjection: walkProjection,
            shadowOffsetX: shadowUV.x - footUV.x,
            cushionLoad: onChaise ? cushion.depth * liftOff : 0,
            contactMotion: contactMotion,
            elevationAngleRad: elevAngle,
            chaiseCushionDent: cushion.depth,
            chaiseCushionUV: chaiseUV,
            restBreathWeight: isMoving ? 0.0 : restPoseBlend,
            currentZone: currentNode
        )
    }

    private func advanceToNextSegmentIfQueued(fromRest: Bool = true) -> Bool {
        guard !pathQueue.isEmpty else { return false }
        let nextNode = pathQueue.removeFirst()
        guard let nextPos = nodes[nextNode] else { return false }
        segmentStartNode = currentNode
        segmentEndNode = nextNode
        segmentStartPos = worldPos
        segmentEndPos = nextPos
        segmentProgress = 0.0
        if fromRest { lastUpdateTime = nil }
        segmentStartsFromRest = fromRest
        let deltaU = projectWorldToUV(nextPos).x - projectWorldToUV(worldPos).x
        if abs(deltaU) > 0.005 {
            facingRight = deltaU > 0
            flipDeadbandAccumX = 0
        }
        segmentIsJump = jumpPairs.contains("\(segmentStartNode)->\(segmentEndNode)")

        let mid = (segmentStartPos + segmentEndPos) * 0.5
        let deltaXY = SIMD2<Float>(segmentEndPos.x - segmentStartPos.x, segmentEndPos.y - segmentStartPos.y)
        let dLen = simd_length(deltaXY)
        if ["dining_aisle", "window_seat"].contains(segmentStartNode) || ["dining_aisle", "window_seat"].contains(segmentEndNode) {
            segmentControlPos = HallAisle.control(segmentStartPos, segmentEndPos)
        } else if !segmentIsJump && dLen > 0.35 {
            let perp = SIMD2<Float>(-deltaXY.y / dLen, deltaXY.x / dLen)
            let curveSign: Float = ((visitCounter + nextNode.count) % 2 == 0) ? 1.0 : -1.0
            let arcMag = min(0.24, dLen * 0.095) * curveSign
            segmentControlPos = SIMD3<Float>(mid.x + perp.x * arcMag, mid.y + perp.y * arcMag, mid.z)
        } else {
            segmentControlPos = mid
        }
        return true
    }

    private func projectWorldToUV(_ p: SIMD3<Float>) -> SIMD2<Float> {
        let clip = viewProjMat * SIMD4<Float>(p.x, p.y, p.z, 1.0)
        let w = abs(clip.w) > 1e-5 ? clip.w : 1.0
        return SIMD2<Float>((clip.x / w) * 0.5 + 0.5, (clip.y / w) * 0.5 + 0.5)
    }

    private func shortestPath(from start: String, to goal: String) -> [String]? {
        if start == goal { return [start] }
        var queue: [[String]] = [[start]]
        var visited: Set<String> = [start]
        while !queue.isEmpty {
            let path = queue.removeFirst()
            guard let last = path.last else { continue }
            for neighbor in adjacency[last] ?? [] where !visited.contains(neighbor) && neighbor != reservedZone {
                let nextPath = path + [neighbor]
                if neighbor == goal { return nextPath }
                visited.insert(neighbor)
                queue.append(nextPath)
            }
        }
        return nil
    }
}
