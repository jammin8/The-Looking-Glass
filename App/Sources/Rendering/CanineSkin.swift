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
        let pelvis = V(-0.214,p.hip + 0.027 + folded * 0.013,p.pelvisShift)
        let chest = V(0.087,p.shoulder + 0.034 + folded * 0.02,p.ribShift)
        let waist = (pelvis + chest) * 0.5 + V(0, p.stride.lumbar - (p.stride.pelvis+p.stride.chest)*0.42, p.stride.spinalBend)
        let back = (pelvis + waist) * 0.5
        let ribs = (waist + chest) * 0.5
        let neck = chest + V(0.082,0.032 + 0.034 * folded,0)
        let skull = V(0.256 + p.stride.extensionForward - 0.034 * folded,
                      p.head + 0.05 + folded * (0.077 + attention * 0.016),p.neckShift)
        let throat = (neck + skull) * 0.5 + V(0.009,0,0)
        span(1,pelvis,back,0.96)
        span(2,back,ribs,0.95)
        span(3,ribs,chest,0.98)
        span(4,chest,neck,0.98)
        transforms[5] = transforms[4]
        span(6,neck,throat,0.96)
        span(7,throat,skull,0.95)
        let yaw = (-walk.motion.look + p.stride.headTurn) * (1-folded) + folded * 1.23
        let turn = simd_quatf(angle: -yaw, axis: V(0,1,0))
        let pitch = simd_quatf(angle: p.gaze - folded * 0.095, axis: V(0,0,1))
        let face = turn * pitch
        let size = 1.04 + 0.075 * folded
        place(8, skull, face, size)
        transforms[9] = transforms[8]
        for i in [10,13] {
            let side: Float = i == 10 ? -1 : 1
            let listen = max(0,side * yaw) * 0.09
            let tip = 0.04 * p.drive * sin(2*p.phase - 0.9 + 0.2 * side)
            let angle = side * (0.045 + listen + folded * max(0,ear * side) * 0.28)
            let pivot = skull + face.act((origins[i] - origins[8]) * size)
            let base = face * simd_quatf(angle: angle, axis: V(1,0,0))
            place(i,pivot,base,size)
            let hinge = pivot + base.act((origins[i+1] - origins[i]) * size)
            place(i+1, hinge, base * simd_quatf(angle: tip, axis: V(0,0,1)), size)
            transforms[i+2] = transforms[8]
        }
        let root = pelvis + V(-0.032,0.02,0)
        let scale = 0.83 - 0.56 * folded
        for i in 0..<4 {
            let a = root + tail.points[6*i] * scale
            let b = root + tail.points[6*i+6] * scale
            span(26+i,a,b,0.97 - folded * 0.31)
        }
    }

    func leg(_ index: Int, anchor: SIMD3<Float>, knee: SIMD3<Float>, wrist: SIMD3<Float>,
             paw: SIMD3<Float>, pitch: Float) {
        let hind = index == 0 || index == 2
        let i = (hind ? 30 : 16) + (index >= 2 ? 5 : 0)
        let top = anchor + (hind ? V(0,0.045,-anchor.z*0.24) : V(-0.064,0.09,-anchor.z*0.18))
        let elbow = hind ? knee : knee + (anchor - knee) * 0.19
        let pad = paw + V(0,0.008,0)
        span(i,top,anchor,0.95)
        span(i+1,anchor,elbow,0.94)
        span(i+2,elbow,wrist,0.91)
        span(i+3,wrist,pad,0.9)
        place(i+4,pad,simd_quatf(angle: pitch, axis: V(0,0,1)),0.92)
    }

    func draw(_ encoder: any MTLRenderCommandEncoder, closure: Float) {
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        transforms.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                encoder.setVertexBytes(base, length: bytes.count, index: 3)
            }
        }
        var lid = closure
        encoder.setVertexBytes(&lid, length: MemoryLayout<Float>.size, index: 4)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint16,
                                      indexBuffer: indices, indexBufferOffset: 0)
    }
}
