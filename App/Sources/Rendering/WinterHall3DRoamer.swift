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

/// Compact 16x16 floor spatial irradiance & dominant-light probe grid baked from real 3D physical emitters.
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
    /// Height above floor in meters (>0 during daybed hop or on elevated chaise).
    var elevationM: Float = 0.0
    /// Support-surface height in meters (0.0 on floor, ~0.50 on daybed) so contact shadows stay grounded on elevated furniture!
    var supportElevationM: Float = 0.0
    /// Targeted foreground-rim depth bias (meters) replacing blanket depth-occlusion disable on chaise.
    var depthBiasM: Float = 0.0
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
    /// Screen-space directional cast shadow vector pointing away from dominant local physical light (hearth/window).
    var castShadowDirUV: SIMD2<Float> = SIMD2<Float>(-0.04, -0.015)
    /// Local physical warm irradiance RGB + w=hearth fire flicker coupling weight (0..1).
    var warmIrradiance: SIMD4<Float> = SIMD4<Float>(0.55, 0.34, 0.16, 0.45)
    /// Local physical cool moonlight irradiance RGB + w=horizontal rim light direction (-1 left, +1 right).
    var coolIrradiance: SIMD4<Float> = SIMD4<Float>(0.08, 0.12, 0.24, 0.65)
    /// Continuous 0..1 gait stride phase for subtle per-paw contact shadow modulation (0 when settled).
    var stridePhase: Float = 0.0
    /// True physical camera elevation angle (radians) looking down at the dog from the chamber lens.
    var elevationAngleRad: Float = 0.20
    /// 0..1 rebounding viscoelastic velvet chaise cushion dent ("The Room Remembers Him").
    var chaiseCushionDent: Float = 0.0
    /// Projected chaise cushion center UV in bottom-left Metal UV space.
    var chaiseCushionUV: SIMD2<Float> = SIMD2<Float>(0.68, 0.24)
    /// 0..1 gentle ribcage breathing weight (1 when resting, 0 while striding/hopping).
    var restBreathWeight: Float = 1.0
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
    private let lightProbes: SpatialLightProbeGrid?
    private let hasDaybedPatch: Bool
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
    private var segmentStartsFromRest: Bool = true
    private var segmentControlPos: SIMD3<Float> = .zero

    private var worldPos: SIMD3<Float>
    private var facingRight: Bool = false
    private var walkDistanceM: Float = 0.0
    private var dwellRemainingSeconds: Double = 7.5
    private var lastUpdateTime: Double? = nil
    private var daybedBlend: Float = 1.0
    private var restPoseBlend: Float = 1.0
    private var currentSpriteHeightM: Float = 0.90
    private var chaiseDentAmount: Float = 0.65
    private var visitCounter: Int = 0

    // Canonical resting zones (corridor nodes are pass-through only so the dog never freezes mid-stride in the hall!)
    private let preferredZones: [String] = [
        "hearth_apron",
        "window_seat",
        "persian_rug",
        "tree_base",
        "daybed"
    ]
    private let passThroughNodes: Set<String> = ["corridor_arch", "corridor_crossing"]
    private var flipDeadbandAccumX: Float = 0.0

    init(scene: Room3DSceneMetadata, lightProbes: SpatialLightProbeGrid? = nil, hasDaybedPatch: Bool = true, restoring state: RoamerNavigationState? = nil) {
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

    /// Projects the dog's window-seat nose height (~0.92 m) onto the cold leaded Gothic glass in Metal UV space.
    func projectedWindowBreathPaneUV() -> SIMD2<Float>? {
        guard let ws = nodes["window_seat"] else { return nil }
        // Offset ~0.55 m northwest toward the leaded glass plane at seated nose elevation
        let noseWorld = SIMD3<Float>(ws.x - 0.38, ws.y + 0.38, ws.z + 0.92)
        return projectWorldToUV(noseWorld)
    }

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
            let endsAtRest = pathQueue.isEmpty && !passThroughNodes.contains(segmentEndNode)
            // Natural ease-in/ease-out animal pacing (replaces robotic constant 0.72 m/s linear lerp!)
            let tCur = segmentProgress
            let easeIn: Float = segmentStartsFromRest ? min(1.0, 0.22 + 0.78 * (tCur / 0.22)) : 1.0
            let easeOut: Float = endsAtRest ? min(1.0, 0.24 + 0.76 * ((1.0 - tCur) / 0.28)) : 1.0
            let strideCadencePulse: Float = segmentIsJump ? 1.0 : (0.92 + 0.14 * sin(walkDistanceM * 9.8))
            let baseSpeed: Float = segmentIsJump ? 1.08 : (isNightSleep ? 0.56 : 0.68)
            let speedMps = baseSpeed * min(easeIn, easeOut) * strideCadencePulse

            let stepDist = speedMps * Float(dt)
            let dProg = segmentLengthM > 0.01 ? (stepDist / segmentLengthM) : 1.0
            segmentProgress = min(1.0, segmentProgress + dProg)

            let prevUV = projectWorldToUV(worldPos)
            let t = segmentProgress
            var pos: SIMD3<Float>
            if segmentIsJump {
                // Pre-jump crouch-load (0..0.14) -> ballistic parabolic arc (0.14..0.86) -> cushion landing settle
                if t < 0.14 {
                    let u = t / 0.14
                    pos = simd_mix(segmentStartPos, segmentEndPos, SIMD3<Float>(repeating: u * 0.06))
                    pos.z -= sin(u * .pi) * 0.045
                } else if t < 0.86 {
                    let u = (t - 0.14) / 0.72
                    let arcT = 0.06 + u * 0.88
                    pos = simd_mix(segmentStartPos, segmentEndPos, SIMD3<Float>(repeating: arcT))
                    pos.z += pow(max(0.0, sin(u * .pi)), 0.85) * 0.28
                } else {
                    let u = (t - 0.86) / 0.14
                    let settleT = 0.94 + u * 0.06
                    pos = simd_mix(segmentStartPos, segmentEndPos, SIMD3<Float>(repeating: settleT))
                    pos.z -= sin(u * .pi) * 0.032
                }
            } else {
                // Organic curved quadratic Bezier floor stroll + gentle natural gait bob (±1.2 cm)
                let omt = 1.0 - t
                pos = (omt * omt) * segmentStartPos + (2.0 * omt * t) * segmentControlPos + (t * t) * segmentEndPos
                let bob = abs(sin((walkDistanceM / 0.62) * .pi * 2.0)) * 0.012 * min(easeIn, easeOut)
                pos.z += bob
            }
            worldPos = pos

            if !segmentIsJump {
                walkDistanceM += stepDist
            }

            let newUV = projectWorldToUV(worldPos)
            // Apply ±0.15 m world-X hysteresis deadband before flipping direction during transit
            // so walking along the corridor view axis never flickers left/right!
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
                if !advanceToNextSegmentIfQueued(fromRest: false) {
                    if passThroughNodes.contains(currentNode) {
                        // Corridor nodes are strictly pass-through: never freeze mid-stride as a statue!
                        dwellRemainingSeconds = 0.0
                        triggerNextRoamNow()
                    } else {
                        // Calmly settle at this destination for 26–52 seconds before next leisurely stroll
                        let baseDwell: Double = isNightSleep ? 65.0 : 32.0
                        dwellRemainingSeconds = baseDwell + Double((visitCounter * 7) % 18)
                    }
                }
            }
        } else {
            if !advanceToNextSegmentIfQueued(fromRest: true) {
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

        // Update "The Room Remembers Him" viscoelastic velvet chaise cushion dent (~5.5 min rebound after leaving!)
        let occupyingChaise = (!isMoving && currentNode == "daybed")
        if occupyingChaise {
            chaiseDentAmount = min(1.0, chaiseDentAmount + Float(dt) / 18.0)
        } else {
            chaiseDentAmount *= exp(-Float(dt) / 330.0)
            if chaiseDentAmount < 0.004 { chaiseDentAmount = 0.0 }
        }
        let chaiseUV = nodes["daybed"].map { projectWorldToUV($0) } ?? SIMD2<Float>(0.68, 0.24)

        // Sequential non-overlapping transition between curled daybed oil patch and 3D roaming sprite
        // (eliminates double-dog ghosting; when no baked daybed patch exists yet, keep 3D sprite visible on chaise!)
        let settledOnDaybed = (!isMoving && currentNode == "daybed" && hasDaybedPatch)
        let targetDaybed: Float = settledOnDaybed ? 1.0 : 0.0
        let fadeSpeed = Float(dt) * 4.5
        if daybedBlend < targetDaybed {
            daybedBlend = min(targetDaybed, daybedBlend + fadeSpeed)
        } else {
            daybedBlend = max(targetDaybed, daybedBlend - fadeSpeed)
        }
        let patchAlpha: Float = hasDaybedPatch ? max(0.0, min(1.0, (daybedBlend - 0.5) * 2.0)) : 0.0
        let spriteAlpha: Float = hasDaybedPatch ? max(0.0, min(1.0, (0.5 - daybedBlend) * 2.0)) : 1.0

        let targetRest: Float = isMoving ? 0.0 : 1.0
        // Crisp 0.18 s settle avoids prolonged double-exposure ghosting between standing walk and resting sphinx!
        if restPoseBlend < targetRest {
            restPoseBlend = min(targetRest, restPoseBlend + Float(dt) * 5.8)
        } else {
            restPoseBlend = max(targetRest, restPoseBlend - Float(dt) * 6.5)
        }

        // Choose hand-painted sprite frame (smooth gait cycle while walking; calm pose while resting)
        let walkFrames: [RoamingDogPose] = [.walk1, .walk2, .walk3, .walk2]
        let strideLengthM: Float = 0.62
        let gaitStep = Int(floor((walkDistanceM / strideLengthM) * 4.0)) & 3
        let walkPose = walkFrames[gaitStep]

        let settledPose: RoamingDogPose
        // Never mirror asymmetric coat markings while resting at a node!
        var poseFlipX = false
        switch currentNode {
        case "window_seat":
            settledPose = .sitWindow
        case "daybed", "persian_rug", "hearth_apron", "tree_base":
            settledPose = isNightSleep ? .restAsleep : .restSphinx
        default:
            settledPose = isNightSleep ? .restAsleep : .restSphinx
        }

        let activePose: RoamingDogPose
        let nextPose: RoamingDogPose
        let poseCrossfade: Float
        if isMoving {
            activePose = walkPose
            nextPose = walkPose
            poseCrossfade = 0.0
            poseFlipX = !facingRight
        } else if restPoseBlend > 0.96 {
            activePose = settledPose
            nextPose = settledPose
            poseCrossfade = 0.0
        } else {
            // Transition strictly from neutral stance (.walk2) into settled pose (never mid-stride ghosting!)
            activePose = .walk2
            nextPose = settledPose
            poseCrossfade = restPoseBlend
        }

        // Project exact 3D feet & smoothly interpolated head height (eliminates 1.02->0.90 height pop on stop!)
        let footPos = SIMD3<Float>(worldPos.x, worldPos.y, worldPos.z)
        let footUV = projectWorldToUV(footPos)
        let targetWorldHeightM: Float
        if !isMoving && settledPose == .sitWindow {
            targetWorldHeightM = 0.94
        } else if !isMoving && (settledPose == .restSphinx || settledPose == .restAsleep) {
            targetWorldHeightM = 0.90
        } else {
            targetWorldHeightM = 1.02
        }
        currentSpriteHeightM += (targetWorldHeightM - currentSpriteHeightM) * min(1.0, Float(dt) * 7.0)
        let topUV = projectWorldToUV(SIMD3<Float>(worldPos.x, worldPos.y, worldPos.z + currentSpriteHeightM))
        let heightUV = max(0.012, min(0.85, topUV.y - footUV.y))
        let widthUV = heightUV / max(0.5, drawableAspect)

        // Exact axial camera depth matching `winter_hall_depth16.png` (`-camZ`)
        let viewPos = viewMat * SIMD4<Float>(worldPos.x, worldPos.y, worldPos.z, 1.0)
        let axialDepth = max(scene.depthMinM, min(scene.depthMaxM, -viewPos.z))

        // Floor lightmap UV (`lightmapOrigin = bottom left at minX,minY; PNG row zero at maxY`)
        let fb = scene.simdFloorBounds
        let lmU = max(0.0, min(1.0, (worldPos.x - fb.x) / max(0.01, fb.y - fb.x)))
        let lmV = max(0.0, min(1.0, (fb.w - worldPos.y) / max(0.01, fb.w - fb.z)))

        let isHoppingDaybed = segmentIsJump && (segmentProgress < 1.0)
        // Use targeted chaise-rim depth bias (0.34 m) instead of blanket occlusion disable so foreground throw/bolsters
        // still interact cleanly while the dog never slices through the chaise seat!
        let isSettledOnDaybed = (!isMoving && currentNode == "daybed")
        let skipDaybedSelfOcc = isHoppingDaybed
        let chaiseDepthBiasM: Float = (!hasDaybedPatch && isSettledOnDaybed) ? 0.34 : 0.0
        let supportSurfaceZ: Float = isHoppingDaybed
            ? min(segmentStartPos.z, segmentEndPos.z)
            : (nodes[currentNode]?.z ?? 0.0)

        // Sample physical 3D spatial light field & project exact directional cast shadow away from dominant light!
        let probe = lightProbes?.sample(x: worldPos.x, y: worldPos.y) ?? SpatialLightProbeGrid.Sample(
            warm: SIMD3<Float>(0.55, 0.34, 0.16),
            cool: SIMD3<Float>(0.08, 0.12, 0.24),
            domDirXY: SIMD2<Float>(0.707, 0.707),
            fireWeight: 0.45
        )
        let shadowTipWorld = SIMD3<Float>(
            worldPos.x - probe.domDirXY.x * 0.72,
            worldPos.y - probe.domDirXY.y * 0.72,
            worldPos.z
        )
        let shadowTipUV = projectWorldToUV(shadowTipWorld)
        let rawCastDir = shadowTipUV - footUV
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
        let stridePhase: Float = isMoving && !isHoppingDaybed ? (walkDistanceM / strideLengthM).truncatingRemainder(dividingBy: 1.0) : 0.0

        return RoamingDogRenderState(
            isActive: true,
            daybedPatchWeight: patchAlpha,
            spriteWeight: spriteAlpha,
            footUV: footUV,
            spriteSizeUV: SIMD2<Float>(widthUV, heightUV),
            axialDepthM: axialDepth,
            elevationM: max(0.0, worldPos.z),
            supportElevationM: max(0.0, supportSurfaceZ),
            depthBiasM: chaiseDepthBiasM,
            lightmapUV: SIMD2<Float>(lmU, lmV),
            pose: activePose,
            nextPose: nextPose,
            poseCrossfade: poseCrossfade,
            flipX: poseFlipX,
            skipDepthOcclusion: skipDaybedSelfOcc,
            castShadowDirUV: clampedCastDir,
            warmIrradiance: SIMD4<Float>(probe.warm.x, probe.warm.y, probe.warm.z, probe.fireWeight),
            coolIrradiance: SIMD4<Float>(probe.cool.x, probe.cool.y, probe.cool.z, rimSign),
            stridePhase: stridePhase,
            elevationAngleRad: elevAngle,
            chaiseCushionDent: chaiseDentAmount,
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
        segmentLengthM = simd_distance(segmentStartPos, segmentEndPos)
        segmentProgress = 0.0
        segmentStartsFromRest = fromRest
        segmentIsJump = jumpPairs.contains("\(segmentStartNode)->\(segmentEndNode)")

        // Compute gentle perpendicular quadratic Bezier control point so walks curve naturally
        // instead of sliding along robotic ruler-straight rails!
        let mid = (segmentStartPos + segmentEndPos) * 0.5
        let deltaXY = SIMD2<Float>(segmentEndPos.x - segmentStartPos.x, segmentEndPos.y - segmentStartPos.y)
        let dLen = simd_length(deltaXY)
        if !segmentIsJump && dLen > 0.35 {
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
