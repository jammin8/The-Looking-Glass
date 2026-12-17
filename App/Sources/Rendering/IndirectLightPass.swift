import Foundation
import Metal
import simd

@MainActor
final class IndirectLightPass {
    private let pipeline: any MTLRenderPipelineState
    private var target: (any MTLTexture)?
    private var previous: SIMD4<Float>?
    private var lastTime = -Double.infinity

    init?(device: any MTLDevice, library: any MTLLibrary) {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullscreenVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "indirectLight")
        descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm_srgb
        guard let compiled = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        pipeline = compiled
    }

    func reset() {
        target = nil
        previous = nil
        lastTime = -.infinity
    }

    func encode(key: any MTLTexture, hearth: any MTLTexture, candles: any MTLTexture,
                sky: MetalSiderealGalaxyUniforms, elapsed: Double, command: any MTLCommandBuffer) -> (any MTLTexture)? {
        if target == nil {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb,
                width: max(8,key.width / 2), height: max(8,key.height / 2), mipmapped: false)
            desc.usage = [.shaderRead,.renderTarget]
            desc.storageMode = .private
            target = key.device.makeTexture(descriptor: desc)
        }
        guard let target else { return nil }
        let tint = sky.keyTintAndYuleGain
        let gains = sky.lightGroupGains0
        let daylight = SIMD3(tint.x,tint.y,tint.z) * gains.y
        var weights = SIMD4(daylight,gains.z)
        if let previous, elapsed >= lastTime {
            let change = simd_reduce_max(simd_abs(weights - previous))
            if abs(gains.w - lastCandle) < 0.001 && (change < 0.001 || (elapsed - lastTime < 0.079 && change < 0.08)) {
                return target
            }
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(key,index: 0)
        encoder.setFragmentTexture(hearth,index: 1)
        encoder.setFragmentTexture(candles,index: 2)
        var candle = gains.w
        encoder.setFragmentBytes(&weights,length: MemoryLayout<SIMD4<Float>>.stride,index: 0)
        encoder.setFragmentBytes(&candle,length: MemoryLayout<Float>.stride,index: 1)
        encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 3)
        encoder.endEncoding()
        previous = weights
        lastCandle = candle
        lastTime = elapsed
        return target
    }

    private var lastCandle: Float = 0
}
