import Metal
import PortraitMotion

struct WalkProjection {
    let distance: Double
    let forward: SIMD2<Double>
    let depthSeparation: Double
    let origin: SIMD2<Double>
    let scale: SIMD2<Double>
}

@MainActor
final class WalkingPass {
    private let pipeline: any MTLRenderPipelineState
    private let target: any MTLTexture
    private var contacts = [PawContact](repeating: PawContact(), count: 4)
    private var joints = [SIMD4<Float>](repeating: .zero, count: 9)

    init?(device: any MTLDevice, library: any MTLLibrary) {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullscreenVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "articulatedWalk")
        descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm_srgb
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 768, height: 768, mipmapped: false)
        spec.usage = [.renderTarget, .shaderRead]
        spec.storageMode = .private
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor),
              let texture = device.makeTexture(descriptor: spec) else { return nil }
        self.pipeline = pipeline
        target = texture
    }

    func resetContacts() {
        for i in contacts.indices { contacts[i] = PawContact() }
    }

    func contains(_ texture: any MTLTexture) -> Bool {
        texture === target
    }

    func encode(_ walk: WalkProjection, coat: any MTLTexture, command: any MTLCommandBuffer) -> (any MTLTexture)? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        for (i, limb) in [LimbID.rearLeft, .frontLeft, .rearRight, .frontRight].enumerated() {
            let nominal = WalkingLimb(limb, distance: walk.distance, forward: walk.forward, depthSeparation: walk.depthSeparation)
            let delta = contacts[i].correction(for: nominal, origin: walk.origin, scale: walk.scale)
            let leg = delta == .zero ? nominal : WalkingLimb(limb, distance: walk.distance, forward: walk.forward, correction: delta, depthSeparation: walk.depthSeparation)
            joints[2 * i] = SIMD4(Float(leg.root.z), Float(leg.root.y), Float(leg.joint.z), Float(leg.joint.y))
            joints[2 * i + 1] = SIMD4(Float(leg.ankle.z), Float(leg.ankle.y), Float(leg.paw.z), Float(leg.paw.y))
            joints[8][i] = Float(leg.roll)
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(coat, index: 0)
        joints.withUnsafeBytes { raw in
            if let address = raw.baseAddress { encoder.setFragmentBytes(address, length: raw.count, index: 0) }
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return target
    }
}
