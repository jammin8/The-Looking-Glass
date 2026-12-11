import Foundation
import Metal
import simd

/// GPU-aligned 32-byte stamp injected into the shared 512x256 R8Unorm evaporating moisture field.
struct MetalMoistureStampGPU {
    var centerUV: SIMD2<Float>
    var radiusUV: SIMD2<Float>
    var strength: Float
    var softness: Float
    var pad0: Float
    var pad1: Float
}

/// GPU-aligned 32-byte compute uniforms matching `MoistureFieldUniforms` in `MoistureField.metal`.
struct MetalMoistureFieldUniforms {
    var hearthHeatUV: SIMD2<Float>
    var dtSeconds: Float
    var baseEvapRate: Float
    var edgeErodeGain: Float
    var stampCount: Int32
    var timePhase: Float
    var pad0: Float
}

/// Manages the shared double-buffered 512x256 R8Unorm evaporating moisture field (0.25 MiB total VRAM).
/// Unifies mid-morning wet-oak mop trails (drying 2.2x faster near the hearth), cold-pane canine breath fog,
/// and the weekly cold-day "Nose Print on the Looking Glass" front-glass condensation beat.
@MainActor
final class MoistureFieldPass {
    static let width = 512
    static let height = 256

    private let pipeline: any MTLComputePipelineState
    private var textures: [any MTLTexture]
    private var stampBuffer: (any MTLBuffer)?
    private var readIndex: Int = 0
    private var pendingStamps: [MetalMoistureStampGPU] = []

    var currentTexture: any MTLTexture { textures[readIndex] }

    init?(device: any MTLDevice, library: any MTLLibrary) {
        guard let fn = library.makeFunction(name: "updateMoistureFieldKernel"),
              let pipe = try? device.makeComputePipelineState(function: fn) else {
            return nil
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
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
        self.stampBuffer = device.makeBuffer(
            length: 16 * MemoryLayout<MetalMoistureStampGPU>.stride,
            options: .storageModeShared
        )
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
        if count > 0, let ptr = stampBuffer?.contents() {
            pendingStamps.prefix(count).withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    ptr.copyMemory(from: src, byteCount: raw.count)
                }
            }
        }
        pendingStamps.removeAll(keepingCapacity: true)

        let writeIndex = 1 - readIndex
        var uniforms = MetalMoistureFieldUniforms(
            hearthHeatUV: hearthHeatUV,
            dtSeconds: clampedDt,
            baseEvapRate: 0.016,
            edgeErodeGain: 0.14,
            stampCount: Int32(count),
            timePhase: timePhase,
            pad0: 0
        )

        guard let enc = commandBuffer.makeComputeCommandEncoder() else { return }
        enc.setComputePipelineState(pipeline)
        enc.setTexture(textures[readIndex], index: 0)
        enc.setTexture(textures[writeIndex], index: 1)
        enc.setBytes(&uniforms, length: MemoryLayout<MetalMoistureFieldUniforms>.stride, index: 0)
        if let sBuf = stampBuffer {
            enc.setBuffer(sBuf, offset: 0, index: 1)
        }
        let tg = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: Self.width, height: Self.height, depth: 1)
        enc.dispatchThreads(grid, threadsPerThreadgroup: tg)
        enc.endEncoding()
        readIndex = writeIndex
    }
}
