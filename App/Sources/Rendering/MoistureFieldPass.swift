import Foundation
import Metal
import simd

struct MetalMoistureStampGPU {
    var centerUV: SIMD2<Float>
    var radiusUV: SIMD2<Float>
    var strength: Float
    var softness: Float
    var pad0: Float
    var pad1: Float
}

struct MetalMoistureFieldUniforms {
    var hearthHeatUV: SIMD2<Float>
    var dtSeconds: Float
    var baseEvapRate: Float
    var edgeErodeGain: Float
    var stampCount: Int32
    var timePhase: Float
    var resetField: Int32
}

@MainActor
final class MoistureFieldPass {
    static let width = 512
    static let height = 256

    private let pipeline: any MTLComputePipelineState
    private var textures: [any MTLTexture]
    private var needsReset = true
    private var drySeconds: Float = 0
    private var readIndex: Int = 0
    private var pendingStamps: [MetalMoistureStampGPU] = []

    var currentTexture: (any MTLTexture)? { needsReset ? nil : textures[readIndex] }

    func reset() {
        needsReset = true
        drySeconds = 0
        pendingStamps.removeAll(keepingCapacity: true)
    }

    init?(device: any MTLDevice, library: any MTLLibrary) {
        guard let fn = library.makeFunction(name: "updateMoistureFieldKernel"),
              let pipe = try? device.makeComputePipelineState(function: fn) else {
            return nil
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r16Float,
            width: Self.width,
            height: Self.height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let t0 = device.makeTexture(descriptor: desc),
              let t1 = device.makeTexture(descriptor: desc) else {
            return nil
        }
        self.pipeline = pipe
        self.textures = [t0, t1]
    }

    func enqueueStamp(centerUV: SIMD2<Float>, radiusUV: SIMD2<Float>, strength: Float, softness: Float = 1.6) {
        guard pendingStamps.count < 16 else { return }
        pendingStamps.append(MetalMoistureStampGPU(
            centerUV: centerUV,
            radiusUV: radiusUV,
            strength: max(0.0, min(1.0, strength)),
            softness: softness,
            pad0: 0,
            pad1: 0
        ))
    }

    func encodeStep(
        commandBuffer: any MTLCommandBuffer,
        dtSeconds: Float,
        hearthHeatUV: SIMD2<Float>,
        timePhase: Float
    ) {
        let clampedDt = max(0.0, min(0.25, dtSeconds))
        let count = min(16, pendingStamps.count)
        if count == 0 && (needsReset || drySeconds >= 120) {
            needsReset = true
            return
        }
        let writeIndex = 1 - readIndex
        var uniforms = MetalMoistureFieldUniforms(
            hearthHeatUV: hearthHeatUV,
            dtSeconds: clampedDt,
            baseEvapRate: 0.016,
            edgeErodeGain: 0.14,
            stampCount: Int32(count),
            timePhase: timePhase,
            resetField: needsReset ? 1 : 0
        )

        guard let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        enc.setComputePipelineState(pipeline)
        enc.setTexture(textures[readIndex], index: 0)
        enc.setTexture(textures[writeIndex], index: 1)
        enc.setBytes(&uniforms, length: MemoryLayout<MetalMoistureFieldUniforms>.stride, index: 0)
        if pendingStamps.isEmpty {
            var empty = SIMD4<UInt64>.zero
            enc.setBytes(&empty, length: MemoryLayout<MetalMoistureStampGPU>.stride, index: 1)
        } else {
            pendingStamps.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    enc.setBytes(base, length: raw.count, index: 1)
                }
            }
            pendingStamps.removeAll(keepingCapacity: true)
        }
        let tg = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: Self.width, height: Self.height, depth: 1)
        enc.dispatchThreads(grid, threadsPerThreadgroup: tg)
        enc.endEncoding()
        drySeconds = count > 0 ? 0 : drySeconds + clampedDt
        needsReset = false
        readIndex = writeIndex
    }
}
