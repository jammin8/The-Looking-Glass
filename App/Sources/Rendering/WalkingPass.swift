import Metal
import PortraitMotion
import simd

struct WalkProjection {
    let motion: CanineMotion
    let pose: CaninePose
    let origin: SIMD2<Float>
    let onBed: Bool
    let viewYaw: Float
    let seconds: Float
    let load: Float
    let transform: simd_float4x4
    let framing: SIMD4<Float>
}

private typealias Point = SIMD3<Float>

private struct Section {
    var center: SIMD4<Float>
    var normal: SIMD4<Float>
    var lateral: SIMD4<Float>
    var mapping: SIMD4<Float>
}

private struct CoatMesh {
    var skin: CanineSkin?
    var sections = [Section]()
    var faceFrame = SIMD4<Float>.zero
    var coatBind = SIMD4<Float>.zero
    var prints = [CushionPrint](repeating: CushionPrint(), count: 4)
    private var plants = [GroundPlant](repeating: GroundPlant(), count: 4)
    private var tail = TailSpine()
    private var previous: Section?
    var rounded = [Section]()

    mutating func roundContours() {
        rounded.removeAll(keepingCapacity: true)
        rounded.reserveCapacity(sections.count * 2)
        for i in stride(from: 0, to: sections.count, by: 2) {
            let a = sections[i], b = sections[i+1]
            let span = SIMD3<Float>(a.center.x-b.center.x,a.center.y-b.center.y,a.center.z-b.center.z)
            if simd_length_squared(span) < 0.00032 || a.center.w == 1 || a.center.w == 3 {
                rounded.append(a)
                rounded.append(b)
                continue
            }
            let start = a.normal.x == 0 && a.normal.y == 0 && a.normal.z == 0
            let end = b.normal.x == 0 && b.normal.y == 0 && b.normal.z == 0
            let before = start || i == 0 ? a : sections[i-2]
            let after = end || i+3 >= sections.count ? b : sections[i+3]
            func curve(_ p: SIMD4<Float>, _ q: SIMD4<Float>, _ r: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> {
                let midpoint = (q+r)*0.5
                return midpoint + ((q-p)+(r-s))*0.0625
            }
            var mid = Section(center: curve(before.center,a.center,b.center,after.center),
                              normal: curve(before.normal,a.normal,b.normal,after.normal),
                              lateral: curve(before.lateral,a.lateral,b.lateral,after.lateral),
                              mapping: (a.mapping+b.mapping)*0.5)
            mid.center.w = a.center.w
            if start || end {
                mid.center = (a.center + b.center)*0.5
                mid.center.w = a.center.w
                mid.normal = (a.normal + b.normal)*0.68
                mid.lateral = (a.lateral + b.lateral)*0.68
                mid.normal.w = (a.normal.w+b.normal.w)*0.5
                mid.lateral.w = (a.lateral.w+b.lateral.w)*0.5
            }
            rounded.append(a)
            rounded.append(mid)
            rounded.append(mid)
            rounded.append(b)
        }
    }

    mutating func slice(_ p: Point, _ height: Float, _ width: Float, _ u: Float, _ v: Float,
                        _ angle: Float = 0, _ material: Float = 0, yaw: Float = 0) {
        let c = cos(yaw), s = sin(yaw)
        let axis = Point(-sin(angle) * c, cos(angle), -sin(angle) * s)
        let side = Point(-s, 0, c)
        let ring = Section(center: SIMD4(p, material), normal: SIMD4(axis * height, u),
                           lateral: SIMD4(side * width, v), mapping: SIMD4(-sin(angle) * height, -cos(angle) * height, 0, 0))
        if let previous {
            sections.append(previous)
            sections.append(ring)
            self.previous = height == 0 ? nil : ring
        } else {
            previous = ring
        }
    }

    mutating func oval(_ p: Point, _ radius: Point, _ material: Float, pitch: Float = 0) {
        for i in 0...6 {
            let a = Float(i) * .pi / 6
            let r = i == 0 || i == 6 ? 0 : sin(a)
            let axis = Point(cos(pitch), sin(pitch), 0)
            slice(p - axis * (radius.x * cos(a)), r * radius.y, r * radius.z, 0, 0, pitch, material)
        }
    }

    mutating func build(_ walk: WalkProjection, portraitHeight: Float, attention: Float, earMotion: Float) {
        sections.removeAll(keepingCapacity: true)
        let pose = walk.pose
        let sway = pose.pelvisShift
        tail.advance(pose: pose, turn: walk.motion.pivot, seconds: walk.seconds, onBed: walk.onBed)
        if let skin {
            skin.pose(walk, tail: tail, attention: attention, ear: earMotion)
            for (index, id) in [LimbID.rearLeft, .frontLeft, .rearRight, .frontRight].enumerated() {
                leg(id, walk, sway, index)
            }
            return
        }
        let hip = pose.hip, chest = pose.shoulder
        let stride = pose.stride
        let bridge = stride.lumbar - (stride.pelvis * 0.82 + stride.chest) * 0.5
        let back = (hip + chest) * 0.5 + bridge
        let waist = (sway + pose.ribShift) * 0.5 + stride.spinalBend
        let reach = stride.extensionForward
        slice(Point(-0.328, hip, sway), 0, 0, 0.218, 0.627)
        slice(Point(-0.298, hip, sway), 0.077, 0.069, 0.243, 0.625)
        slice(Point(-0.233, hip, sway), 0.111, 0.101, 0.284, 0.623)
        slice(Point(-0.161, hip + bridge * 0.4, (sway + waist) * 0.5), 0.104, 0.094, 0.34, 0.625)
        slice(Point(-0.073, back + 0.008, waist), 0.097, 0.084, 0.427, 0.614)
        slice(Point(0.03, back - 0.007, (waist + pose.ribShift) * 0.5), 0.122, 0.101, 0.53, 0.622)
        slice(Point(0.121, chest, pose.ribShift), 0.132, 0.106, 0.621, 0.617)
        slice(Point(0.18, chest + 0.015, pose.ribShift), 0.112, 0.091, 0.673, 0.6, 0.42)
        slice(Point(0.215 + reach * 0.4, chest + 0.057, pose.ribShift), 0.092, 0.078, 0.701, 0.551, 0.86)
        slice(Point(0.255 + reach, pose.head - 0.022, (pose.ribShift + pose.neckShift) * 0.5), 0.076, 0.068, 0.746, 0.514, 0.65)
        slice(Point(0.306 + reach, pose.head, pose.neckShift), 0, 0, 0.796, 0.484)
        let resting = walk.onBed ? 1 - CanineMotion.ease((pose.rise - 0.33) / 0.53) : 0
        let folded = walk.onBed ? walk.motion.foldedWeight : 0
        if resting > 0 {
            for i in sections.indices {
                let fullness = 1 - CanineMotion.ease((sections[i].center.x - 0.14) / 0.13)
                let lift = resting * fullness
                let rump = 1 - CanineMotion.ease((sections[i].center.x + 0.32) / 0.21)
                let bib = CanineMotion.ease((sections[i].center.x - 0.05) / 0.16)
                sections[i].center.x += (0.060 * bib - 0.056 * rump) * resting
                sections[i].center.y += 0.049 * lift + 0.030 * resting * rump
                sections[i].normal.y *= 1 + 0.49 * lift + 0.24 * resting * bib
                sections[i].lateral.z *= 1 + 0.34 * lift + 0.43 * resting * bib
                sections[i].mapping.z = resting
                sections[i].mapping.w = (hip - 0.106) + (chest - hip - 0.021) * CanineMotion.ease((sections[i].center.x + 0.21) / 0.36)
            }
        }
        let ruff = sections.count
        if resting > 0 {
            oval(Point(0.205, chest + 0.107 * resting, 0), Point(0.155, 0.189, 0.141) * resting, 0)
        }
        for i in ruff..<sections.count {
            sections[i].mapping.z = resting
            sections[i].mapping.w = chest - 0.127
            sections[i].normal.w = 0.673
            sections[i].lateral.w = 0.6
        }
        let headStart = sections.count
        let gazeHold = walk.onBed ? 1 - CanineMotion.ease((pose.rise - 0.34) / 0.46) : 0
        let yaw = (-walk.motion.look + pose.ribShift * 1.2 + stride.headTurn) * (1 - gazeHold) + gazeHold * 1.23
        let azimuth = walk.viewYaw - yaw
        let frontal = CanineMotion.ease((cos(azimuth) + 0.32) / 1.17)
        let headLift = CanineMotion.ease((pose.rise - 0.14) / 0.24)
        let base = Point(0.235 + reach - 0.021 * resting, pose.head + resting * (0.104 + 0.024 * headLift), pose.neckShift)
        func skull(_ x: Float, _ y: Float, _ z: Float = 0) -> Point {
            let snout = max(0, x - 0.112) * gazeHold
            let length = x - 0.33 * snout
            let reach = length * cos(pose.gaze) - y * sin(pose.gaze)
            let elevation = length * sin(pose.gaze) + y * cos(pose.gaze)
            return base + Point(reach * cos(yaw) - z * sin(yaw), elevation, z * cos(yaw) + reach * sin(yaw))
        }
        slice(skull(-0.045, 0), 0, 0, 0.755, 0.475, pose.gaze, yaw: yaw)
        slice(skull(0.01, 0.012), 0.076, 0.07, 0.778, 0.469, pose.gaze, yaw: yaw)
        slice(skull(0.061, 0.018), 0.088, 0.084, 0.804, 0.46, pose.gaze, yaw: yaw)
        slice(skull(0.102, 0.012), 0.075, 0.066, 0.835, 0.462, pose.gaze, yaw: yaw)
        slice(skull(0.132, 0), 0.046, 0.049, 0.867, 0.476, pose.gaze, yaw: yaw)
        slice(skull(0.188, -0.008), 0.032, 0.035, 0.913, 0.486, pose.gaze, yaw: yaw)
        slice(skull(0.211, -0.005), 0, 0, 0.927, 0.483, pose.gaze, yaw: yaw)
        oval(skull(0.198, 0.007), Point(0.019, 0.016, 0.028), 1)
        for sign: Float in [-1, 1] {
            let drift = 0.006 * sin(pose.phase * 2 - 1.04 + sign * 0.22) * stride.weight
            let listen = sign * max(0, sign * yaw) * 0.013 * stride.weight
            slice(skull(0.025, 0.009, sign * 0.045), 0, 0, 0.79, 0.438, 1.57 + pose.gaze, 2, yaw: yaw)
            slice(skull(0.031, 0.044, sign * 0.056), 0.029, 0.041, 0.79, 0.415, 1.57 + pose.gaze, 2, yaw: yaw)
            slice(skull(0.036, 0.077, sign * 0.055), 0.037, 0.046, 0.79, 0.401, 1.57 + pose.gaze, 2, yaw: yaw)
            slice(skull(0.035, 0.121, sign * 0.074), 0.023, 0.038, 0.795, 0.362, 1.57 + pose.gaze, 2, yaw: yaw)
            let flick = earMotion * sign > 0 ? earMotion * folded * 0.021 : 0
            let tipLag = flick + listen + sign * 0.008 * sin(.pi * CanineMotion.ease((pose.rise-0.26)/0.54))
            slice(skull(0.044 + drift * 0.7, 0.157, sign * 0.087 + tipLag), 0.014, 0.020, 0.802, 0.344, 1.57 + pose.gaze, 2, yaw: yaw)
            slice(skull(0.05 + drift, 0.175, sign * 0.091 + tipLag), 0, 0, 0.805, 0.336, 1.57 + pose.gaze, 2, yaw: yaw)
            let farSide = CanineMotion.ease((-sign * sin(azimuth) - 0.38) / 0.45)
            let socket = 0.024 * farSide
            oval(skull(0.112 - socket, 0.035, sign * (0.056 - socket)), Point(0.012, 0.011, 0.012), 1)
            oval(skull(0.119 - socket, 0.039, sign * (0.063 - socket)), Point(repeating: 0.003), 3)
        }
        let skullScale = 1.11 + 0.31 * resting
        let pivot = SIMD4(skull(0.055,0.01), Float(0))
        let scale = SIMD4<Float>(skullScale,skullScale,skullScale,1)
        var correction = SIMD4<Float>.zero
        if walk.onBed && portraitHeight > 0 && walk.motion.portraitRegistration > 0 {
            let eye = pivot + (SIMD4(skull(0.112,0.035),Float(0)) - pivot) * scale
            let clip = walk.transform * SIMD4(eye.x,eye.y,eye.z,1)
            let portraitWidth = portraitHeight * walk.framing.z / walk.framing.w
            let center = SIMD2<Float>(walk.framing.x,walk.framing.y)
            let target = center + SIMD2<Float>(0.231 * portraitWidth,(0.463 + 0.014 * attention * folded + 0.027 * headLift) * portraitHeight)
            let xy = (target * 2 - SIMD2<Float>(repeating: 1)) * clip.w
            let registered = walk.transform.inverse * SIMD4(xy.x,xy.y,clip.z,clip.w)
            if abs(registered.w) > 0.0001 {
                let delta = registered / registered.w - eye
                correction = SIMD4(delta.x,delta.y,delta.z,0) * walk.motion.portraitRegistration
            }
        }
        if resting > 0 {
            for i in 0..<ruff {
                let neck = CanineMotion.ease((sections[i].center.x - 0.14) / 0.13)
                sections[i].center += correction * neck
                sections[i].center.y += neck * resting * 0.062
            }
        }
        let registration = walk.onBed ? 1 - CanineMotion.ease((pose.rise - 0.20) / 0.30) : 0
        let focus = 0.014 * attention * folded + 0.027 * headLift
        coatBind = SIMD4(walk.framing.w / max(0.001,portraitHeight),registration,focus,pose.gaze)
        faceFrame = SIMD4(base, yaw) + correction
        for i in headStart..<sections.count {
            sections[i].center = pivot + (sections[i].center - pivot) * scale + correction
            sections[i].normal *= scale
            sections[i].lateral *= scale
            sections[i].mapping.z = -0.001 - frontal
            sections[i].mapping.w = 1 / skullScale
        }
        let visibility = 1 - 0.76 * resting
        let root = Point(-0.269, hip + 0.045 * visibility, sway)
        for i in 0...TailSpine.count {
            let t = Float(i) / Float(TailSpine.count)
            let before = tail.points[max(0,i-1)]
            let after = tail.points[min(TailSpine.count,i+1)]
            let tangent = simd_normalize(after - before)
            let up = simd_normalize(simd_cross(tail.planeNormal,tangent))
            let across = simd_cross(tangent, up)
            let tip = CanineMotion.ease((t - 0.55) / 0.45)
            let radius: Float = i == 0 || i == TailSpine.count ? 0 : (0.033 + 0.009 * sin(t * .pi)) * sqrt(1 - tip)
            let point = root + tail.points[i] * visibility
            let atlasAngle = -1.23 - 4.49 * t
            let uv = SIMD2<Float>(0.218,0.478) + SIMD2(cos(atlasAngle),-sin(atlasAngle)) * (0.102 - 0.035 * t)
            let mapping = SIMD4<Float>(cos(atlasAngle)*radius,-sin(atlasAngle)*radius,0,t)
            let ring = Section(center: SIMD4(point,5), normal: SIMD4(up*radius,uv.x),
                               lateral: SIMD4(across*radius,uv.y), mapping: mapping)
            if let previous { sections.append(previous); sections.append(ring) }
            previous = i == TailSpine.count ? nil : ring
        }
        for (index, id) in [LimbID.rearLeft, .frontLeft, .rearRight, .frontRight].enumerated() {
            leg(id, walk, sway, index)
        }
    }

    private mutating func leg(_ id: LimbID, _ walk: WalkProjection, _ sway: Float, _ index: Int) {
        let pose = walk.pose
        let limb = WalkingLimb(id, distance: Double(walk.motion.distance))
        let hind = id == .rearLeft || id == .rearRight
        let side = Float(limb.paw.x)
        let x: Float = hind ? -0.214 : 0.135
        let socket = pose.stride.socket(id)
        let glide = (Float(limb.root.z) - 0.5 - x) * pose.footDrive
        let seat = pose.sit
        let shoulderFit: Float = skin == nil ? 0 : (hind ? 0.008 * pose.rise + 0.057 * seat : 0.034 * pose.rise)
        let brace = skin != nil && !pose.windowSit
        let shift = brace ? pose.supportShift(hind: hind) + pose.restShift * (hind ? -0.42 : 1) : 0
        let reach = brace ? pose.chestReach * (hind ? 0.43 : 1) : 0
        let anchor = Point(x + glide + socket.x + shoulderFit + reach, (hind ? pose.hip : pose.shoulder) + socket.y,
                           side + shift + (hind ? sway : pose.ribShift))
        let step = (Float(limb.paw.z) - 0.5 - x) * pose.footDrive
        let unfold = walk.onBed || skin != nil ? pose.unfoldingPaw(hind: hind, near: side > 0)
            : SIMD2<Float>((1 - pose.rise) * (hind ? 0.068 : 0.155 - 0.133 * pose.sit), 0)
        let lead = (side > 0 ? 1 : -1) * min(0.016, (hind ? pose.rearLift : pose.foreLift) * 0.21)
        let lift = (Float(limb.paw.y) - 0.081) * pose.footDrive + (hind ? pose.rearLift : pose.foreLift) + lead
        let swing = Float(limb.swing)
        let recovery = sin(.pi * swing)
        let outside = (side > 0 ? Float(0.012) : -0.012) * recovery * recovery * pose.footDrive
        let folded = walk.onBed || skin != nil ? pose.foldedPaw(hind: hind, near: side > 0)
            : 1 - CanineMotion.ease((pose.rise - (hind ? 0.39 : 0.22)) / 0.30)
        let support: Float = skin == nil || pose.windowSit ? 0 : folded
        let padReach: Float = hind ? 0.063 : (walk.onBed ? 0.069 : 0.066)
        let extensionX = x + step + unfold.x - lead + (hind ? pose.rearReach : pose.reach)
        let clearanceArc = brace && hind ? min(1, unfold.y / 0.024) : 0
        let haunchClearance = (0.48 + 0.09 * (1 - folded)) * clearanceArc + (hind ? 0.17 * support * (1 - support) : 0)
        let local = SIMD2(extensionX + support * padReach, side * (1 + support * 0.46 + haunchClearance) + outside)
        let toe = plants[index].position(local: local, origin: walk.origin, heading: walk.motion.heading ?? 0,
                                         contact: limb.planted, swing: Float(limb.swing), weight: unfold.y > 0 ? 0 : pose.footDrive)
        let clearance = max(0, lift + unfold.y)
        let clip = walk.transform * SIMD4<Float>(toe.x + 0.005, 0, toe.y, 1)
        let uv = SIMD2(clip.x,clip.y) * (0.5 / max(0.001,clip.w)) + SIMD2<Float>(repeating: 0.5)
        let loadTransfer = shift * (side > 0 ? Float(16) : -16)
        let weight = walk.load * (1 - walk.motion.foldedWeight * 0.62) * (1 + loadTransfer)
        prints[index].advance(at: uv, clearance: clearance, load: weight, seconds: walk.seconds)
        let sink = prints[index].pressure * 0.016 * (1 - CanineMotion.ease(clearance / 0.018)) * min(1,walk.load)
        let heel = skin == nil ? SIMD2<Float>.zero : limb.heelOffset(drive: pose.footDrive)
        let heelHeight: Float = skin == nil ? 0.015 - sink : 0.026 - min(0.004, sink * 0.42)
        let paw = Point(toe.x + heel.x, heelHeight + clearance + support * 0.006 + heel.y, toe.y)
        let flex = Float(limb.roll) * pose.footDrive
        let offset: Float = hind ? (skin == nil ? -0.048 : -0.024) : -0.025
        let trailing = CanineMotion.ease(-pose.rearReach / 0.14)
        let sweep = hind ? 0.063 * trailing : flex * (skin == nil ? 0.065 : 0.078)
        let wristHeight: Float = hind ? (skin == nil ? 0.072 : 0.081) - 0.014 * trailing : 0.047
        let restWeight: Float = walk.onBed ? 1 : (skin == nil ? 0 : 1 - seat)
        let fold = pose.windowSit && skin != nil ? 0 : restWeight * folded
        let wristFold: Float = skin == nil ? 0.72 : 0.53
        let foldReach: Float = skin != nil && hind ? 0.047 : 0.034
        let wrist = paw + Point(offset - step * 0.14 + sweep - foldReach * fold, wristHeight * (1 - wristFold * fold - 0.12 * support) + flex * 0.026, 0)
        func v(_ p: Point) -> Vec3 { Vec3(Double(p.z), Double(p.y), Double(p.x)) }
        let k = TwoBoneIKSolver.solve(hip: v(anchor), targetPaw: v(wrist), upperLen: hind ? 0.152 : 0.163,
                                      lowerLen: hind ? 0.139 : 0.150, bendForward: hind).kneePosition
        let bend = Point(Float(k.z), max(0.036, Float(k.y)), Float(k.x))
        let extensionWeight = hind ? 0.13 + trailing * 0.11 : CanineMotion.ease(pose.reach / 0.145) * 0.32
        let articulated = bend + ((anchor + wrist) * 0.5 - bend) * extensionWeight
        let tucked = Point(hind ? -0.192 + 0.032 * support : 0.072,0.049 + 0.009 * support,side * (1.37 + 0.13 * support))
        let kneeFold = hind && skin != nil ? fold * fold : fold
        var knee = articulated + (tucked - articulated) * kneeFold
        if hind && brace {
            let clearance = CanineMotion.ease((pose.rise - 0.29) / 0.15) * fold
            knee.y += 0.027 * clearance
            knee.z -= side * 0.30 * clearance
            knee = pose.guidedRearKnee(knee, hipZ: anchor.z, near: side > 0)
        }
        let toePitch = limb.toePitch * pose.footDrive * CanineMotion.ease(clearance / 0.019)
        if let skin {
            skin.leg(index, anchor: anchor, knee: knee, wrist: wrist, paw: paw, pitch: toePitch + limb.pushOff * pose.footDrive)
            return
        }
        let u: Float = hind ? 0.298 : 0.618
        let thigh = atan2(knee.y-anchor.y, knee.x-anchor.x)
        let shin = atan2(wrist.y-knee.y, wrist.x-knee.x)
        let ankle = atan2(paw.y-wrist.y, paw.x-wrist.x)
        func between(_ a: Float, _ b: Float) -> Float {
            a + 0.5 * atan2(sin(b-a),cos(b-a))
        }
        let start = sections.count
        let protraction = step * 0.16
        let scapula = Point(-0.039 - protraction, 0.096 + flex * 0.014, -side * 0.68)
        let shoulder = anchor + Point(0.009 + protraction * 0.38, 0.008 + flex * 0.011, -side * 0.31)
        slice(anchor + (hind ? Point(0,0.081,0) : scapula), 0, 0, u, 0.56)
        slice(hind ? anchor : shoulder, hind ? 0.071 : 0.069, hind ? 0.046 : 0.054, u, 0.62, between(-.pi/2,thigh))
        let upper = (anchor + knee) * 0.5
        let elbowArc = Point(0.008,0.009,-side * 0.085)
        slice(hind ? upper : upper + elbowArc, hind ? 0.063 : 0.051, 0.038, u, 0.668, thigh)
        slice(knee + (anchor - knee) * 0.18, 0.039, 0.032, u, 0.686, thigh, 4)
        slice(knee + (anchor + wrist - knee * 2) * 0.065, 0.036, 0.031, u, 0.694, between(thigh,shin), 4)
        slice(knee + (wrist - knee) * 0.18, 0.031, 0.026, u, 0.697, shin, 4)
        slice((knee + wrist) * 0.5, 0.027, 0.022, u, 0.699, shin, 4)
        let entry = wrist + (knee - wrist) * (hind ? 0.32 : 0.21)
        let exit = wrist + (paw - wrist) * (hind ? 0.49 : 0.38)
        for j in 0...4 {
            let t = Float(j) * 0.25
            let a = entry + (wrist - entry) * t
            let b = wrist + (exit - wrist) * t
            let tangent = atan2(b.y - a.y, b.x - a.x)
            let radius = 0.024 - 0.005 * t + (hind ? 0.012 : 0.004) * t * (1 - t)
            slice(a + (b - a) * t, radius, 0.021 - 0.003 * t, u, 0.705 + 0.005 * t, tangent, 4)
        }
        slice(paw - Point(0.007, 0, 0), 0.017, 0.018, u, 0.715, ankle, 4)
        slice(paw, 0, 0, u, 0.715, ankle, 4)
        oval(paw + Point(0.005, 0.002, 0), Point(0.037 + 0.008 * fold, 0.017 + 0.006 * fold, 0.026 + 0.006 * fold), 4, pitch: toePitch)
        for i in start..<sections.count {
            let ring = (i - start + 1) / 2
            let along = min(1, Float(ring) / 13)
            sections[i].mapping.z = 2 + fold
            sections[i].mapping.w = (hind ? -1 : 1) * (0.01 + along)
        }
    }
}

@MainActor
final class WalkingPass {
    private let pipeline: any MTLRenderPipelineState
    private let depthState: any MTLDepthStencilState
    private let depth: any MTLTexture
    private let target: any MTLTexture
    private var mesh = CoatMesh()
    private let skin: CanineSkin?
    private var cachedRest: (WalkProjection, ObjectIdentifier)?
    func impression(_ index: Int) -> SIMD4<Float> {
        let mark = mesh.prints[index]
        return SIMD4(mark.center.x,mark.center.y,mark.pressure,0)
    }

    init?(device: any MTLDevice, library: any MTLLibrary) {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "canineVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "canineCoat")
        descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm_srgb
        descriptor.depthAttachmentPixelFormat = .depth16Unorm
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 896, height: 896, mipmapped: false)
        spec.usage = [.renderTarget, .shaderRead]
        spec.storageMode = .private
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor),
              let texture = device.makeTexture(descriptor: spec) else { return nil }
        spec.usage = .renderTarget
        spec.pixelFormat = .depth16Unorm
        spec.storageMode = .memoryless
        let state = MTLDepthStencilDescriptor()
        state.depthCompareFunction = .less
        state.isDepthWriteEnabled = true
        guard let depth = device.makeTexture(descriptor: spec),
              let depthState = device.makeDepthStencilState(descriptor: state) else { return nil }
        skin = CanineSkin(device: device, library: library)
        if skin != nil { print("[Portrait] Connected canine skin loaded") }
        self.depth = depth
        self.depthState = depthState
        self.pipeline = pipeline
        target = texture
    }

    func contains(_ texture: any MTLTexture) -> Bool { texture === target }

    func encode(_ walk: WalkProjection, coat: any MTLTexture, portrait: (any MTLTexture)?, portraitHeight: Float, painted: Bool, blink: (any MTLTexture)?, closure: Float, attention: Float, earMotion: Float, command: any MTLCommandBuffer) -> (any MTLTexture)? {
        let still = walk.onBed && painted && walk.motion.rise == 0 && walk.motion.drive < 0.0001 &&
            walk.pose.tailLift == 0 && walk.pose.restShift == 0 && closure == 0 && attention == 0 && earMotion == 0 && abs(walk.load - 1) < 0.001
        let identity = ObjectIdentifier(portrait ?? coat)
        if still, let (last, texture) = cachedRest, texture == identity,
           mesh.prints.allSatisfy({ abs($0.pressure - 0.38) < 0.002 }),
           last.framing == walk.framing, simd_equal(last.transform, walk.transform) { return target }
        cachedRest = nil
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        mesh.skin = painted ? skin : nil
        mesh.build(walk, portraitHeight: painted ? portraitHeight : 0, attention: attention, earMotion: earMotion)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setFragmentTexture(coat, index: 0)
        encoder.setFragmentTexture(portrait ?? coat, index: 1)
        encoder.setFragmentTexture(blink ?? portrait ?? coat, index: 2)
        var lid = closure
        encoder.setFragmentBytes(&lid, length: MemoryLayout<Float>.size, index: 1)
        var bind = mesh.coatBind
        encoder.setVertexBytes(&bind, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
        var face = mesh.faceFrame
        encoder.setVertexBytes(&face, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        var paintedCoat: Int32 = painted ? (portrait == nil ? 1 : 2) : 0
        encoder.setFragmentBytes(&paintedCoat, length: MemoryLayout<Int32>.stride, index: 0)
        var transform = walk.transform
        var framing = walk.framing
        encoder.setVertexBytes(&transform, length: MemoryLayout<simd_float4x4>.stride, index: 1)
        encoder.setVertexBytes(&framing, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        if let skin = mesh.skin {
            skin.draw(encoder, closure: closure)
            encoder.endEncoding()
            if still { cachedRest = (walk,identity) }
            return target
        }
        var spine = SIMD2<Float>(walk.pose.hip,walk.pose.shoulder)
        encoder.setVertexBytes(&spine, length: MemoryLayout<SIMD2<Float>>.stride, index: 5)
        mesh.roundContours()
        mesh.rounded.withUnsafeBufferPointer { rings in
            guard let start = rings.baseAddress else { return }
            for offset in stride(from: 0, to: rings.count, by: 60) {
                let count = min(60, rings.count - offset)
                encoder.setVertexBytes(start.advanced(by: offset), length: count * MemoryLayout<Section>.stride, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 50, instanceCount: count / 2)
            }
        }
        encoder.endEncoding()
        if still { cachedRest = (walk,identity) }
        return target
    }
}
