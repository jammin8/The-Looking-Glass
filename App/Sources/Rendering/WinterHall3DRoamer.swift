import Foundation
import simd

/// Decoded 1:1 camera-calibrated 3D Winter Hall metadata exported by `tools/art/build_winter_hall_3d.py`.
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

    func makeMatrix(_ values: [Float]) -> simd_float4x4 {
        guard values.count == 16 else { return matrix_identity_float4x4 }
        return simd_float4x4(columns: (
            SIMD4<Float>(values[0], values[1], values[2], values[3]),
            SIMD4<Float>(values[4], values[5], values[6], values[7]),
            SIMD4<Float>(values[8], values[9], values[10], values[11]),
            SIMD4<Float>(values[12], values[13], values[14], values[15])
        ))
    }

    var simdViewMatrix: simd_float4x4 { makeMatrix(viewMatrix) }
    var simdProjectionMatrix: simd_float4x4 { makeMatrix(projectionMatrix) }
    var simdViewProjectionMatrix: simd_float4x4 { makeMatrix(viewProjectionMatrix) }
    var simdFloorBounds: SIMD4<Float> {
        guard floorBounds.count == 4 else { return SIMD4<Float>(-2.7, 4.9, 0.65, 24.5) }
        return SIMD4<Float>(floorBounds[0], floorBounds[1], floorBounds[2], floorBounds[3])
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
    /// 1.0 when settled on the olive velvet daybed (use pixel-locked `dog_chair_patch`), 0.0 while roaming the hall.
    var daybedPatchWeight: Float = 1.0
    /// 1.0 when drawing the 3D projected roaming/resting sprite in the hall.
    var spriteWeight: Float = 0.0
    /// Bottom-center foot contact in Metal UV space (0..1, bottom-left origin).
    var footUV: SIMD2<Float> = SIMD2<Float>(0.5, 0.35)
    /// Projected square sprite dimensions in UV space (widthUV, heightUV).
    var spriteSizeUV: SIMD2<Float> = SIMD2<Float>(0.18, 0.24)
    /// Positive axial camera distance in meters (matches `winter_hall_depth16.png`).
    var axialDepthM: Float = 5.0
    /// Height above floor in meters (>0 during daybed hop).
    var elevationM: Float = 0.0
    /// Normalized floor lightmap UV (top-left PNG convention, row 0 = maxY).
    var lightmapUV: SIMD2<Float> = SIMD2<Float>(0.5, 0.5)
    /// Active sprite pose & optional crossfade target.
    var pose: RoamingDogPose = .walk2
    var nextPose: RoamingDogPose = .walk2
    var poseCrossfade: Float = 0.0
    /// True when sprite should mirror horizontally (walk sprites natively face right).
    var flipX: Bool = false
    /// True during daybed hop-off/hop-on so daybed front bolster never clips the leaping dog in half.
    var skipDepthOcclusion: Bool = false
    /// Current named zone for diagnostics.
    var currentZone: String = "daybed"
}

struct RoamerNavigationState: Sendable {
    var currentNode: String
    var pathQueue: [String]
    var segmentStartNode: String
    var segmentEndNode: String
    var segmentProgress: Float
    var facingRight: Bool
    var dwellRemainingSeconds: Double
    var daybedBlend: Float
    var visitCounter: Int
}

/// Calm, foot-locked 3D NavMesh controller for roaming the 1:1 Candlelit Winter Hall.
/// Moves between verified obstacle-free waypoints (daybed, Persian rug, snowy window seat,
/// candlelit pine tree base, and vaulted oak corridor) with parabolic daybed hops,
/// 12 fps "on twos" gait cadence, and tap-to-call-over raycasting.
@MainActor
final class WinterHall3DRoamer {
    private let scene: Room3DSceneMetadata
    private let viewMat: simd_float4x4
    private let viewProjMat: simd_float4x4
    private let invViewProjMat: simd_float4x4
    private let nodes: [String: SIMD3<Float>]
    private let adjacency: [String: [String]]
    private let jumpPairs: Set<String>

    private var currentNode: String = "daybed"
    private var pathQueue: [String] = []
    private var segmentStartNode: String = "daybed"
    private var segmentEndNode: String = "daybed"
    private var segmentStartPos: SIMD3<Float>
    private var segmentEndPos: SIMD3<Float>
    private var segmentProgress: Float = 1.0
    private var segmentLengthM: Float = 0.0
    private var segmentIsJump: Bool = false

    private var worldPos: SIMD3<Float>
    private var facingRight: Bool = false
    private var walkDistanceM: Float = 0.0
    private var dwellRemainingSeconds: Double = 7.5
    private var lastUpdateTime: Double? = nil
    private var daybedBlend: Float = 1.0
    private var restPoseBlend: Float = 1.0
    private var visitCounter: Int = 0

    // Canonical roaming zones in pleasing visual order for natural variety
    private let preferredZones: [String] = [
        "window_seat",
        "persian_rug",
        "tree_base",
        "corridor_arch",
        "daybed"
    ]

    init(scene: Room3DSceneMetadata, restoring state: RoamerNavigationState? = nil) {
        self.scene = scene
        self.viewMat = scene.simdViewMatrix
        self.viewProjMat = scene.simdViewProjectionMatrix
        self.invViewProjMat = scene.simdViewProjectionMatrix.inverse

        var parsedNodes: [String: SIMD3<Float>] = [:]
        for (name, coords) in scene.walkableNavMesh.nodes where coords.count == 3 {
            parsedNodes[name] = SIMD3<Float>(coords[0], coords[1], coords[2])
        }
        self.nodes = parsedNodes

        var adj: [String: [String]] = [:]
        for edge in scene.walkableNavMesh.edges where edge.count == 2 {
            adj[edge[0], default: []].append(edge[1])
            adj[edge[1], default: []].append(edge[0])
        }
        self.adjacency = adj

        var jumps: Set<String> = []
        for tr in scene.walkableNavMesh.transitions ?? [] where tr.action == "jump" && tr.nodes.count == 2 {
            jumps.insert("\(tr.nodes[0])->\(tr.nodes[1])")
            jumps.insert("\(tr.nodes[1])->\(tr.nodes[0])")
        }
        self.jumpPairs = jumps

        let fallbackPos = parsedNodes["daybed"] ?? parsedNodes.values.first ?? SIMD3<Float>(1.3, 2.7, 0.48)
        if let s = state, let curPos = parsedNodes[s.currentNode] {
            self.currentNode = s.currentNode
            self.pathQueue = s.pathQueue.filter { parsedNodes[$0] != nil }
            self.facingRight = s.facingRight
            self.dwellRemainingSeconds = s.dwellRemainingSeconds
            self.daybedBlend = s.daybedBlend
            self.visitCounter = s.visitCounter
            if s.segmentProgress < 1.0,
               let p0 = parsedNodes[s.segmentStartNode],
               let p1 = parsedNodes[s.segmentEndNode] {
                self.segmentStartNode = s.segmentStartNode
                self.segmentEndNode = s.segmentEndNode
                self.segmentStartPos = p0
                self.segmentEndPos = p1
                self.segmentLengthM = simd_distance(p0, p1)
                self.segmentProgress = max(0.0, min(1.0, s.segmentProgress))
                self.segmentIsJump = jumps.contains("\(s.segmentStartNode)->\(s.segmentEndNode)")
                var pos = simd_mix(p0, p1, SIMD3<Float>(repeating: self.segmentProgress))
                if self.segmentIsJump {
                    pos.z += sin(self.segmentProgress * .pi) * 0.24
                }
                self.worldPos = pos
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
            dwellRemainingSeconds: dwellRemainingSeconds,
            daybedBlend: daybedBlend,
            visitCounter: visitCounter
        )
    }

    var sceneMetadata: Room3DSceneMetadata { scene }

    /// Commands the dog to roam to the nearest reachable 3D zone to a tapped screen UV (bottom-left 0..1).
    func commandRoamToTap(normalizedUV: SIMD2<Float>) {
        // Raycast screen UV onto Z = 0 oak floor plane (and check daybed top at Z = 0.48)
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

        // Ray-test the actual 3D daybed cushion box (z = 0.48m) first so taps on tree_base/corridor behind it never misroute to daybed!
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

        let candidates = preferredZones.filter { nodes[$0] != nil }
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

    /// Immediately picks the next unvisited iconic Winter Hall zone from the stable cycle (never skips persian_rug!).
    func triggerNextRoamNow() {
        let stable = preferredZones.filter { nodes[$0] != nil }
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
        guard nodes[destination] != nil else { return }
        let startAnchor = (segmentProgress < 1.0) ? segmentEndNode : currentNode
        guard let route = shortestPath(from: startAnchor, to: destination) else { return }
        let tail = Array(route.dropFirst())
        if segmentProgress < 1.0 {
            pathQueue = tail
        } else {
            pathQueue = tail
            _ = advanceToNextSegmentIfQueued()
        }
        dwellRemainingSeconds = 0
    }

    func update(elapsedSeconds: Double, isNightSleep: Bool, drawableAspect: Float) -> RoamingDogRenderState {
        let dt: Double
        if let prev = lastUpdateTime {
            dt = max(0.0, min(0.25, elapsedSeconds - prev))
        } else {
            dt = 0.0
        }
        lastUpdateTime = elapsedSeconds

        let isMoving = (segmentProgress < 1.0) || !pathQueue.isEmpty

        if segmentProgress < 1.0 {
            let speedMps: Float = segmentIsJump ? 1.15 : 0.72
            let stepDist = speedMps * Float(dt)
            let dProg = segmentLengthM > 0.01 ? (stepDist / segmentLengthM) : 1.0
            segmentProgress = min(1.0, segmentProgress + dProg)

            let prevUV = projectWorldToUV(worldPos)
            let t = segmentProgress
            var pos = simd_mix(segmentStartPos, segmentEndPos, SIMD3<Float>(repeating: t))
            if segmentIsJump {
                // Gentle natural parabolic hop when stepping off/onto the 0.48m velvet daybed
                pos.z += sin(t * .pi) * 0.24
            }
            worldPos = pos

            if !segmentIsJump {
                walkDistanceM += stepDist
            }

            let newUV = projectWorldToUV(worldPos)
            let dx = newUV.x - prevUV.x
            if abs(dx) > 0.00025 {
                facingRight = (dx > 0)
            }

            if segmentProgress >= 1.0 {
                currentNode = segmentEndNode
                worldPos = segmentEndPos
                if !advanceToNextSegmentIfQueued() {
                    // Calmly settle at this destination for 26–52 seconds before next leisurely stroll
                    let baseDwell: Double = isNightSleep ? 65.0 : (currentNode == "corridor_arch" ? 10.0 : 32.0)
                    dwellRemainingSeconds = baseDwell + Double((visitCounter * 7) % 18)
                }
            }
        } else {
            if !advanceToNextSegmentIfQueued() {
                dwellRemainingSeconds -= dt
                if dwellRemainingSeconds <= 0 {
                    // During deep night sleep, prefer returning to the cozy velvet daybed
                    if isNightSleep && currentNode != "daybed" && nodes["daybed"] != nil {
                        navigate(to: "daybed")
                    } else if !isNightSleep {
                        triggerNextRoamNow()
                    } else {
                        dwellRemainingSeconds = 60.0
                    }
                }
            }
        }

        // Sequential non-overlapping transition between curled daybed oil patch and 3D roaming sprite
        // (eliminates double-dog ghosting: daybed patch fades cleanly out BEFORE walk sprite fades in!)
        let settledOnDaybed = (!isMoving && currentNode == "daybed")
        let targetDaybed: Float = settledOnDaybed ? 1.0 : 0.0
        let fadeSpeed = Float(dt) * 4.5
        if daybedBlend < targetDaybed {
            daybedBlend = min(targetDaybed, daybedBlend + fadeSpeed)
        } else {
            daybedBlend = max(targetDaybed, daybedBlend - fadeSpeed)
        }
        let patchAlpha = max(0.0, min(1.0, (daybedBlend - 0.5) * 2.0))
        let spriteAlpha = max(0.0, min(1.0, (0.5 - daybedBlend) * 2.0))

        let targetRest: Float = isMoving ? 0.0 : 1.0
        if restPoseBlend < targetRest {
            restPoseBlend = min(targetRest, restPoseBlend + Float(dt) * 2.2)
        } else {
            restPoseBlend = max(targetRest, restPoseBlend - Float(dt) * 4.5)
        }

        // Choose hand-painted sprite frame (12 fps "on twos" gait cycle while walking; calm pose while resting)
        let walkFrames: [RoamingDogPose] = [.walk1, .walk2, .walk3, .walk2]
        let strideLengthM: Float = 0.62
        let gaitStep = Int(floor((walkDistanceM / strideLengthM) * 4.0)) & 3
        let walkPose = walkFrames[gaitStep]

        let settledPose: RoamingDogPose
        var poseFlipX = !facingRight
        switch currentNode {
        case "window_seat":
            settledPose = .sitWindow
            poseFlipX = false // `spotted_sit_window` natively faces left toward the snowy Gothic window!
        case "persian_rug", "tree_base":
            settledPose = isNightSleep ? .restAsleep : .restSphinx
            poseFlipX = (currentNode == "tree_base")
        default:
            settledPose = .walk2
        }

        let activePose: RoamingDogPose
        let nextPose: RoamingDogPose
        let poseCrossfade: Float
        if isMoving {
            activePose = walkPose
            nextPose = walkPose
            poseCrossfade = 0.0
            poseFlipX = !facingRight
        } else {
            activePose = walkPose
            nextPose = settledPose
            poseCrossfade = restPoseBlend
        }

        // Project exact 3D feet & head height through Blender's camera matrix!
        let footPos = SIMD3<Float>(worldPos.x, worldPos.y, worldPos.z)
        let footUV = projectWorldToUV(footPos)
        // Standing herding dog scaled cleanly to match the daybed & furniture proportions at every depth
        let spriteWorldHeightM: Float
        if !isMoving && settledPose == .sitWindow {
            spriteWorldHeightM = 0.94
        } else if !isMoving && (settledPose == .restSphinx || settledPose == .restAsleep) {
            spriteWorldHeightM = 0.90
        } else {
            spriteWorldHeightM = 1.02
        }
        let topUV = projectWorldToUV(SIMD3<Float>(worldPos.x, worldPos.y, worldPos.z + spriteWorldHeightM))
        let heightUV = max(0.035, min(0.85, topUV.y - footUV.y))
        let widthUV = heightUV / max(0.5, drawableAspect)

        // Exact axial camera depth matching `winter_hall_depth16.png` (`-camZ`)
        let viewPos = viewMat * SIMD4<Float>(worldPos.x, worldPos.y, worldPos.z, 1.0)
        let axialDepth = max(scene.depthMinM, min(scene.depthMaxM, -viewPos.z))

        // Floor lightmap UV (`lightmapOrigin = bottom left at minX,minY; PNG row zero at maxY`)
        let fb = scene.simdFloorBounds
        let lmU = max(0.0, min(1.0, (worldPos.x - fb.x) / max(0.01, fb.y - fb.x)))
        let lmV = max(0.0, min(1.0, (fb.w - worldPos.y) / max(0.01, fb.w - fb.z)))

        let isHoppingDaybed = segmentIsJump && (segmentProgress < 1.0)

        return RoamingDogRenderState(
            isActive: true,
            daybedPatchWeight: patchAlpha,
            spriteWeight: spriteAlpha,
            footUV: footUV,
            spriteSizeUV: SIMD2<Float>(widthUV, heightUV),
            axialDepthM: axialDepth,
            elevationM: max(0.0, worldPos.z),
            lightmapUV: SIMD2<Float>(lmU, lmV),
            pose: activePose,
            nextPose: nextPose,
            poseCrossfade: poseCrossfade,
            flipX: poseFlipX,
            skipDepthOcclusion: isHoppingDaybed,
            currentZone: currentNode
        )
    }

    private func advanceToNextSegmentIfQueued() -> Bool {
        guard !pathQueue.isEmpty else { return false }
        let nextNode = pathQueue.removeFirst()
        guard let nextPos = nodes[nextNode] else { return false }
        segmentStartNode = currentNode
        segmentEndNode = nextNode
        segmentStartPos = worldPos
        segmentEndPos = nextPos
        segmentLengthM = simd_distance(segmentStartPos, segmentEndPos)
        segmentProgress = 0.0
        segmentIsJump = jumpPairs.contains("\(segmentStartNode)->\(segmentEndNode)")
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
            for neighbor in adjacency[last] ?? [] where !visited.contains(neighbor) {
                let nextPath = path + [neighbor]
                if neighbor == goal { return nextPath }
                visited.insert(neighbor)
                queue.append(nextPath)
            }
        }
        return nil
    }
}
