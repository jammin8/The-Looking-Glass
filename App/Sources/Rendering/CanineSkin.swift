import Foundation
import Metal
import PortraitMotion
import simd

final class CanineSkin {
    private typealias V = SIMD3<Float>
    private let vertices: any MTLBuffer
    private let indices: any MTLBuffer
    private let indexCount: Int
    private let pipeline: any MTLRenderPipelineState
    private let origins: [V]
    private let ends: [V]
    private var reclining: Float = 0
    private var padCenters = Array(repeating: SIMD4<Float>.zero, count: 4)
    private var transforms = Array(repeating: matrix_identity_float4x4, count: 40)

    init?(device: any MTLDevice, library: any MTLLibrary) {
        guard let url = Bundle.main.url(forResource: "Canine", withExtension: "skin"),
              let data = try? Data(contentsOf: url), data.count >= 976 else { return nil }
        func word(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
        }
        let count = Int(word(8))
        indexCount = Int(word(12))
        let triangles = 976 + count * 20
        guard word(0) == 0x314E4B53, word(4) == 40, (1...65535).contains(count),
              indexCount > 0, indexCount % 3 == 0, triangles + indexCount * 2 == data.count else { return nil }
        func vector(_ offset: Int) -> V {
            V(Float(bitPattern: word(offset)), Float(bitPattern: word(offset+4)), Float(bitPattern: word(offset+8)))
        }
        origins = (0..<40).map { vector(16 + $0 * 24) }
        ends = (0..<40).map { vector(28 + $0 * 24) }
        func buffer(_ offset: Int, _ size: Int) -> (any MTLBuffer)? {
            data.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return nil }
                return device.makeBuffer(bytes: base.advanced(by: offset), length: size, options: .storageModeShared)
            }
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "skinVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "skinPigment")
        descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm_srgb
        descriptor.depthAttachmentPixelFormat = .depth16Unorm
        guard let vertices = buffer(976, count * 20), let indices = buffer(triangles, indexCount * 2),
              let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.vertices = vertices
        self.indices = indices
        self.pipeline = pipeline
    }

    private func place(_ i: Int, _ center: V, _ rotation: simd_quatf, _ scale: Float) {
        let axes = simd_float3x3(rotation) * scale
        transforms[i] = simd_float4x4(columns: (SIMD4(axes.columns.0,0), SIMD4(axes.columns.1,0),
            SIMD4(axes.columns.2,0), SIMD4(center - axes * origins[i],1)))
    }

    private func span(_ i: Int, _ a: V, _ b: V, _ width: Float) {
        let axis = ends[i] - origins[i]
        let direction = b - a
        let unit = simd_normalize(axis)
        let length = simd_length(direction)
        let target = length > 0.0001 ? direction / length : unit
        let turn = simd_quatf(from: unit, to: target)
        let axial = target * (length / simd_length(axis) - width)
        let x = turn.act(V(width,0,0)) + axial * unit.x
        let y = turn.act(V(0,width,0)) + axial * unit.y
        let z = turn.act(V(0,0,width)) + axial * unit.z
        let shift = a - simd_float3x3(columns: (x,y,z)) * origins[i]
        transforms[i] = simd_float4x4(columns: (SIMD4(x,0), SIMD4(y,0), SIMD4(z,0), SIMD4(shift,1)))
    }

    func pose(_ walk: WalkProjection, tail: TailSpine, attention: Float, ear: Float) {
        let p = walk.pose
        let folded = walk.onBed ? 1 - CanineMotion.ease((p.rise - 0.33) / 0.53) : 0
        reclining = (1 - CanineMotion.ease((p.shoulder - 0.155) / 0.145)) * (1 - CanineMotion.ease((p.rise - 0.27) / 0.53))
        let seated = p.sit
        let brace = !p.windowSit ? p.chestReach : 0
        let headLead = walk.onBed ? p.headLead : 0
        let foreShift = !p.windowSit ? p.supportShift(hind: false) + p.restShift : 0
        let rearShift = !p.windowSit ? p.supportShift(hind: true) - 0.42 * p.restShift : 0
        let interest = attention * (1 - CanineMotion.ease(p.rise / 0.45))
        let glance = interest * ear
        let bend = -walk.motion.look * (1 - folded) + 0.13 * glance
        let pelvis = V(-0.214 + brace * 0.43 + 0.045 * reclining + 0.075 * seated,p.hip + 0.027 + reclining * 0.002,p.pelvisShift + rearShift)
        let chest = V(0.087 + brace,p.shoulder + 0.034 + reclining * 0.001,p.ribShift + foreShift)
        let waist = (pelvis + chest) * 0.5 + V(0, p.stride.lumbar - (p.stride.pelvis+p.stride.chest)*0.42, p.stride.spinalBend - bend * 0.018)
        let back = pelvis + (waist - pelvis) * 0.66 + V(0,0.012 + seated * 0.032,0)
        let ribs = chest + (waist - chest) * 0.66 + V(0,0.004 + seated * 0.037,0)
        let neck = chest + V(0.082,0.032 + 0.034 * folded,bend * 0.016)
        let skull = V(0.260 + brace + 0.012 * headLead + p.stride.extensionForward - 0.039 * folded,
                      p.head + 0.036 + 0.019 * headLead + folded * 0.065 + interest * 0.017,p.neckShift + 0.48 * foreShift + 0.054 * bend)
        let throat = (neck + skull) * 0.5 + V(0.009,0,0)
        span(1,pelvis,back,0.99 + 0.21 * reclining + 0.14 * seated)
        span(2,back,ribs,0.95 + 0.21 * reclining)
        span(3,ribs,chest,0.98 + 0.16 * reclining)
        span(4,chest,neck,0.98)
        place(5,chest + V(0.052,-0.027,0),simd_quatf(angle: 0, axis: V(0,1,0)),0.94 + reclining * 0.18)
        span(6,neck,throat,0.96)
        span(7,throat,skull,0.95)
        let faceHold: Float = walk.onBed ? 1 - CanineMotion.ease((p.rise - 0.14) / 0.62) : 0
        let yaw = (-walk.motion.look + p.stride.headTurn) * (1-faceHold) + faceHold * 1.23 + 0.14 * glance
        let turn = simd_quatf(angle: -yaw, axis: V(0,1,0))
        let pitch = simd_quatf(angle: p.gaze - folded * 0.095 + headLead * 0.068 + 0.067 * interest, axis: V(0,0,1))
        let roll = -0.068 * bend - 0.95 * foreShift + 0.052 * glance
        let face = turn * pitch * simd_quatf(angle: roll, axis: V(1,0,0))
        let size = 1.16 + 0.13 * folded
        place(8, skull, face, size)
        transforms[9] = transforms[8]
        for i in [10,13] {
            let side: Float = i == 10 ? -1 : 1
            let listen = max(0,side * yaw) * 0.09
            let tip = 0.04 * p.drive * sin(2*p.phase - 0.9 + 0.2 * side)
            let angle = side * (-0.068 + listen + (1 - p.rise) * max(0,ear * side) * 0.28)
            let pivot = skull + face.act((origins[i] - origins[8]) * size)
            let base = face * simd_quatf(angle: angle, axis: V(1,0,0))
            let length = size * 0.76
            place(i,pivot,base,length)
            let hinge = pivot + base.act((origins[i+1] - origins[i]) * length)
            place(i+1, hinge, base * simd_quatf(angle: tip, axis: V(0,0,1)), length)
            transforms[i+2] = transforms[8]
        }
        let root = pelvis + V(-0.032,0.02 - folded * 0.049,0)
        let scale = 0.83 - 0.56 * folded + 0.10 * p.sit
        let flick = simd_quatf(angle: -0.38 * p.tailLift, axis: V(0,0,1))
        for i in 0..<4 {
            let a = root + flick.act(tail.points[6*i]) * scale
            let b = root + flick.act(tail.points[6*i+6]) * scale
            span(26+i,a,b,0.97 - folded * 0.31)
        }
    }

    func leg(_ index: Int, anchor: SIMD3<Float>, knee: SIMD3<Float>, wrist: SIMD3<Float>,
             paw: SIMD3<Float>, pitch: Float) {
        let hind = index == 0 || index == 2
        let i = (hind ? 30 : 16) + (index >= 2 ? 5 : 0)
        let top = anchor + (hind ? V(0,0.045,-anchor.z*0.24) : V(-0.064,0.09,-anchor.z*0.18))
        let elbow = hind ? knee : knee + (anchor - knee) * 0.35
        span(i,top,anchor,0.95)
        span(i+1,anchor,elbow,0.94)
        span(i+2,elbow,wrist,(hind ? 1.13 : 1.20) + 0.09 * reclining)
        span(i+3,wrist,paw,(hind ? 1.16 : 1.27) + 0.12 * reclining)
        let rotation = simd_quatf(angle: pitch, axis: V(0,0,1))
        place(i+4,paw,rotation,1.06)
        let center = paw + rotation.act((ends[i+4] - origins[i+4]) * 0.38)
        padCenters[index] = SIMD4(center,0)
    }

    func draw(_ encoder: any MTLRenderCommandEncoder, closure: Float) {
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        transforms.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                encoder.setVertexBytes(base, length: bytes.count, index: 3)
            }
        }
        padCenters.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                encoder.setVertexBytes(base, length: bytes.count, index: 5)
            }
        }
        var lid = SIMD2(closure,reclining)
        encoder.setVertexBytes(&lid, length: MemoryLayout<SIMD2<Float>>.stride, index: 4)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint16,
                                      indexBuffer: indices, indexBufferOffset: 0)
    }
}
