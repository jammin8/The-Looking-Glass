import Foundation
import Metal
import PortraitCore
import PortraitMotion

struct WindowUniforms {
    var atmosphere: SIMD4<Float>
    var illumination: SIMD4<Float>
    var windowDrift: SIMD4<Float>
    var movement: SIMD4<Float>
    var events: SIMD4<Float>
    var painted: UInt32 = 0
}

@MainActor
final class WindowPass {
    private let pipeline: any MTLRenderPipelineState
    private let depthState: any MTLDepthStencilState
    private let target: any MTLTexture
    private let depth: any MTLTexture
    private var mesh: (any MTLBuffer)?
    private var room = -1
    private var painted = false
    private var worldCount = 0
    private var birdCount = 0
    private var lastTime = -1.0
    private var lastStamp: Int64 = -1

    init?(device: any MTLDevice, library: any MTLLibrary) {
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "exteriorVertex")
        desc.fragmentFunction = library.makeFunction(name: "exteriorFragment")
        desc.colorAttachments[0].pixelFormat = .rgba8Unorm_srgb
        desc.depthAttachmentPixelFormat = .depth16Unorm
        let state = MTLDepthStencilDescriptor()
        state.depthCompareFunction = .lessEqual
        state.isDepthWriteEnabled = true
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 448, height: 768, mipmapped: false)
        spec.usage = [.renderTarget, .shaderRead]
        spec.storageMode = .private
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc),
              let depthState = device.makeDepthStencilState(descriptor: state),
              let target = device.makeTexture(descriptor: spec) else { return nil }
        spec.usage = .renderTarget
        spec.storageMode = .memoryless
        spec.pixelFormat = .depth16Unorm
        guard let depth = device.makeTexture(descriptor: spec) else { return nil }
        self.pipeline = pipeline
        self.depthState = depthState
        self.target = target
        self.depth = depth
    }

    func encode(room id: Int, atlas: any MTLTexture, uniforms: WindowUniforms, elapsed: Double, timestamp: Int64,
                visit: WindowVisit, command: any MTLCommandBuffer) -> (any MTLTexture)? {
        let available = atlas.width >= 512 && atlas.width == atlas.height * 2
        if room != id || painted != available || mesh == nil {
            var points: [SIMD4<Float>] = [SIMD4<Float>(-1,-1,0,-1), .zero, SIMD4(3,-1,0,-1), .zero, SIMD4(-1,3,0,-1), .zero]
            points += WindowWorld(room: id, painted: available).vertices
            let sill = SIMD4<Float>(0.42,0.31,0.24,1)
            let a = SIMD4<Float>(-1,1.30,1.25,6), b = SIMD4<Float>(1,1.30,1.25,6)
            let c = SIMD4<Float>(1,1.30,1.79,6), d = SIMD4<Float>(-1,1.30,1.79,6)
            points += [a,sill,b,sill,c,sill,a,sill,c,sill,d,sill]
            worldCount = points.count / 2
            points += PerchingBird(room: id).vertices
            birdCount = points.count / 2 - worldCount
            mesh = points.withUnsafeBytes { data in
                target.device.makeBuffer(bytes: data.baseAddress!, length: data.count, options: .storageModeShared)
            }
            guard mesh != nil else { return nil }
            room = id
            painted = available
            lastTime = -1
        }
        guard let mesh else { return nil }
        if lastStamp == timestamp && elapsed - lastTime < (visit.flying ? 0.028 : 0.079) { return target }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var params = uniforms
        params.painted = painted ? 1 : 0
        encoder.setFragmentTexture(atlas, index: 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBuffer(mesh, offset: 0, index: 0)
        encoder.setVertexBytes(&params, length: MemoryLayout<WindowUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&params, length: MemoryLayout<WindowUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: worldCount + (visit.visible ? birdCount : 0))
        encoder.endEncoding()
        lastTime = elapsed
        lastStamp = timestamp
        return target
    }
}
