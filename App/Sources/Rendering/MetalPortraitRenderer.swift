import Foundation
import Metal
import MetalKit
import PortraitCore
import PortraitMotion
import QuartzCore
import UIKit

struct MetalRoomUniforms {
    var resolution: SIMD2<Float>
    var timeSeconds: Float
    var fireFlicker: Float
    var windowSun: Float
    var exteriorSky: Float
    var hearthFire: Float
    var candlelight: Float
    var moonlight: Float
    var weatherIntensity: Float
    var weatherKind: Int32
    var spectralIntensity: Float
    var grainStrength: Float
    var blackFloor: Float
    var pad0: Float = 0
    var pad1: Float = 0
}

struct MetalStrokeCardInstance {
    var center: SIMD2<Float>
    var size: SIMD2<Float>
    var angle: Float
    var depth: Float
    var fireResponse: Float
    var windowResponse: Float
    var baseColor: SIMD4<Float>
}

struct RendererTelemetry: Sendable {
    var rollingFrameMs: Double = 0
    var slowCacheRebuilds: Int = 0
    var dogPoseRebuilds: Int = 0
    var activeCardCount: Int = 0
    var targetFPS: Int = 12
    var drawableSize: CGSize = .zero
    var astcSupported: Bool = false
}

/// Thin Metal 2D/2.5D compositor targeting Apple GPU Family 5 (A12 Bionic, Display P3).
/// Implements ADR-001: once-a-minute RGBA16F slow-light room cache, 4x MSAA alpha-to-coverage
/// opaque gouache dog cards, live hearth flicker, single filmic tonemap, and static paper grain.
@MainActor
final class MetalPortraitRenderer {
    let device: any MTLDevice
    private let commandQueue: any MTLCommandQueue
    private let slowRoomPipeline: any MTLRenderPipelineState
    private let dogCardPipeline: any MTLRenderPipelineState
    private let compositePipeline: any MTLRenderPipelineState

    private var slowRoomCache: (any MTLTexture)?
    private var dogMSAATexture: (any MTLTexture)?
    private var dogResolveTexture: (any MTLTexture)?
    private var dogDepthMSAATexture: (any MTLTexture)?
    private var cardBuffer: (any MTLBuffer)?

    private var lastSlowLightKey: String = ""
    private var lastSlowBuildTime: CFTimeInterval = -1000
    private var lastDogPoseBucket: Int64 = -1
    private var lastDrawableSize: CGSize = .zero

    /// Configurable stroke cards per dog for Phase 0A A12 thermal/frame-time benchmarking.
    var cardsPerDog: Int = 1800 {
        didSet { lastDogPoseBucket = -1 }
    }

    private(set) var telemetry = RendererTelemetry()

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.telemetry.astcSupported = device.supportsFamily(.apple5)

        do {
            // 1. Slow-light linear room cache pipeline (RGBA16Float)
            let slowDesc = MTLRenderPipelineDescriptor()
            slowDesc.vertexFunction = library.makeFunction(name: "fullscreenVertex")
            slowDesc.fragmentFunction = library.makeFunction(name: "roomSlowLightFragment")
            slowDesc.colorAttachments[0].pixelFormat = .rgba16Float
            self.slowRoomPipeline = try device.makeRenderPipelineState(descriptor: slowDesc)

            // 2. Live gouache dog stroke cards (4x MSAA + alpha-to-coverage, opaque depth-write)
            let dogDesc = MTLRenderPipelineDescriptor()
            dogDesc.vertexFunction = library.makeFunction(name: "dogGouacheCardVertex")
            dogDesc.fragmentFunction = library.makeFunction(name: "dogGouacheCardFragment")
            dogDesc.rasterSampleCount = 4
            dogDesc.isAlphaToCoverageEnabled = true
            dogDesc.colorAttachments[0].pixelFormat = .rgba16Float
            dogDesc.depthAttachmentPixelFormat = .depth32Float
            self.dogCardPipeline = try device.makeRenderPipelineState(descriptor: dogDesc)

            // 3. Final composite to Display P3 drawable
            let compDesc = MTLRenderPipelineDescriptor()
            compDesc.vertexFunction = library.makeFunction(name: "fullscreenVertex")
            compDesc.fragmentFunction = library.makeFunction(name: "roomFinalCompositeFragment")
            compDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            self.compositePipeline = try device.makeRenderPipelineState(descriptor: compDesc)
        } catch {
            return nil
        }
    }

    func configureLayer(_ layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        layer.maximumDrawableCount = 2
    }

    func rebuildCaches() {
        slowRoomCache = nil
        dogMSAATexture = nil
        dogResolveTexture = nil
        dogDepthMSAATexture = nil
        lastSlowLightKey = ""
        lastDogPoseBucket = -1
    }

    func draw(
        into layer: CAMetalLayer,
        snapshot: RenderSnapshot,
        elapsedSeconds: Double
    ) {
        let startTime = CACurrentMediaTime()
        let size = layer.drawableSize
        guard size.width >= 64, size.height >= 64 else { return }

        ensureRenderTargets(size: size)
        guard let slowCache = slowRoomCache,
              let dogMSAA = dogMSAATexture,
              let dogResolve = dogResolveTexture,
              let dogDepth = dogDepthMSAATexture,
              let drawable = layer.nextDrawable(),
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            return
        }

        let flicker = Float(
            0.5
            + 0.30 * MotionMath.sin(elapsedSeconds * 5.7)
            + 0.20 * MotionMath.sin(elapsedSeconds * 13.1 + 1.4)
        )

        let wKindInt: Int32 = switch snapshot.weather.kind {
        case .clear: 0
        case .partlyCloudy, .overcast, .windy: 1
        case .drizzle, .rain: 2
        case .snow: 3
        case .mist: 4
        }

        var uniforms = MetalRoomUniforms(
            resolution: SIMD2<Float>(Float(size.width), Float(size.height)),
            timeSeconds: Float(elapsedSeconds.truncatingRemainder(dividingBy: 10_000.0)),
            fireFlicker: flicker,
            windowSun: Float(snapshot.lighting.windowSun),
            exteriorSky: Float(snapshot.lighting.exteriorSky),
            hearthFire: Float(snapshot.lighting.hearthFire),
            candlelight: Float(snapshot.lighting.candlelight),
            moonlight: Float(snapshot.lighting.moonlight),
            weatherIntensity: Float(snapshot.weather.intensity),
            weatherKind: wKindInt,
            spectralIntensity: Float(snapshot.spectralIntensity),
            grainStrength: 0.022,
            blackFloor: 0.014
        )

        // Pass 1: Recompose slow-light RGBA16F room cache at most once per minute (or on meaningful light shift)
        let lightKey = String(
            format: "%.2f-%.2f-%.2f-%d",
            uniforms.windowSun, uniforms.exteriorSky, uniforms.moonlight, wKindInt
        )
        let nowMedia = CACurrentMediaTime()
        if lightKey != lastSlowLightKey || (nowMedia - lastSlowBuildTime) >= 60.0 {
            let passDesc = MTLRenderPassDescriptor()
            passDesc.colorAttachments[0].texture = slowCache
            passDesc.colorAttachments[0].loadAction = .dontCare
            passDesc.colorAttachments[0].storeAction = .store
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) {
                enc.setRenderPipelineState(slowRoomPipeline)
                enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
            lastSlowLightKey = lightKey
            lastSlowBuildTime = nowMedia
            telemetry.slowCacheRebuilds += 1
        }

        // Pass 2: Render per-dog cached gouache stroke cards only when quantized "on twos" pose bucket changes
        let poseHz = max(1, snapshot.poseUpdateHz)
        let poseBucket = Int64((elapsedSeconds * Double(poseHz)).rounded(.down))
        if poseBucket != lastDogPoseBucket {
            let cardCount = updateDogCards(snapshot: snapshot, quantizedTime: Double(poseBucket) / Double(poseHz))
            let dogPass = MTLRenderPassDescriptor()
            dogPass.colorAttachments[0].texture = dogMSAA
            dogPass.colorAttachments[0].resolveTexture = dogResolve
            dogPass.colorAttachments[0].loadAction = .clear
            dogPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            dogPass.colorAttachments[0].storeAction = .multisampleResolve
            dogPass.depthAttachment.texture = dogDepth
            dogPass.depthAttachment.loadAction = .clear
            dogPass.depthAttachment.clearDepth = 1.0
            dogPass.depthAttachment.storeAction = .dontCare

            if cardCount > 0, let buf = cardBuffer,
               let enc = cmdBuf.makeRenderCommandEncoder(descriptor: dogPass) {
                enc.setRenderPipelineState(dogCardPipeline)
                enc.setVertexBuffer(buf, offset: 0, index: 0)
                enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: cardCount)
                enc.endEncoding()
            }
            lastDogPoseBucket = poseBucket
            telemetry.dogPoseRebuilds += 1
            telemetry.activeCardCount = cardCount
        }

        // Pass 3: Final composite (slow cache + live hearth fire + window weather + dogs + tonemap + paper grain)
        let finalPass = MTLRenderPassDescriptor()
        finalPass.colorAttachments[0].texture = drawable.texture
        finalPass.colorAttachments[0].loadAction = .dontCare
        finalPass.colorAttachments[0].storeAction = .store

        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: finalPass) {
            enc.setRenderPipelineState(compositePipeline)
            enc.setFragmentTexture(slowCache, index: 0)
            enc.setFragmentTexture(dogResolve, index: 1)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        cmdBuf.present(drawable)
        cmdBuf.commit()

        let frameMs = (CACurrentMediaTime() - startTime) * 1000.0
        telemetry.rollingFrameMs = telemetry.rollingFrameMs == 0
            ? frameMs
            : (telemetry.rollingFrameMs * 0.9 + frameMs * 0.1)
        telemetry.targetFPS = snapshot.targetFPS
        telemetry.drawableSize = size
    }

    private func ensureRenderTargets(size: CGSize) {
        guard size != lastDrawableSize || slowRoomCache == nil else { return }
        lastDrawableSize = size
        let w = Int(size.width)
        let h = Int(size.height)

        let slowDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: w,
            height: h,
            mipmapped: false
        )
        slowDesc.usage = [.renderTarget, .shaderRead]
        slowDesc.storageMode = .private
        slowRoomCache = device.makeTexture(descriptor: slowDesc)

        let dogResolveDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: w,
            height: h,
            mipmapped: false
        )
        dogResolveDesc.usage = [.renderTarget, .shaderRead]
        dogResolveDesc.storageMode = .private
        dogResolveTexture = device.makeTexture(descriptor: dogResolveDesc)

        let msaaDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: w,
            height: h,
            mipmapped: false
        )
        msaaDesc.textureType = .type2DMultisample
        msaaDesc.sampleCount = 4
        msaaDesc.usage = .renderTarget
        msaaDesc.storageMode = .memoryless
        dogMSAATexture = device.makeTexture(descriptor: msaaDesc)

        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: w,
            height: h,
            mipmapped: false
        )
        depthDesc.textureType = .type2DMultisample
        depthDesc.sampleCount = 4
        depthDesc.usage = .renderTarget
        depthDesc.storageMode = .memoryless
        dogDepthMSAATexture = device.makeTexture(descriptor: depthDesc)

        lastSlowLightKey = ""
        lastDogPoseBucket = -1
    }

    /// Generates surface-anchored placeholder gouache stroke cards per visible dog,
    /// exercising the exact 4x MSAA alpha-to-coverage GPU workload we measure in Phase 0A.
    private func updateDogCards(snapshot: RenderSnapshot, quantizedTime: Double) -> Int {
        var instances: [MetalStrokeCardInstance] = []
        let visibleDogs = snapshot.dogs.filter(\.isVisible)
        instances.reserveCapacity(visibleDogs.count * cardsPerDog)

        let demoPalettes: [SIMD3<Float>] = [
            SIMD3<Float>(0.055, 0.052, 0.058), // Glossy warm-obsidian stand-in
            SIMD3<Float>(0.78, 0.76, 0.72),    // Parchment-white speckled stand-in
            SIMD3<Float>(0.36, 0.22, 0.13)     // Warm chestnut storybook stand-in
        ]

        for (idx, dog) in visibleDogs.enumerated() {
            let baseRGB = demoPalettes[idx % demoPalettes.count]
            let breath = Float(MotionMath.sin(quantizedTime * 1.5 + Double(idx) * 2.1) * 0.004)
            let scale = Float(dog.depthScale)
            let center = SIMD2<Float>(Float(dog.position.x), Float(dog.position.y))
            let bodyW: Float = (dog.pose == .sleeping || dog.pose == .lyingAwake ? 0.095 : 0.075) * scale
            let bodyH: Float = (dog.pose == .sleeping || dog.pose == .lyingAwake ? 0.050 : 0.088) * scale
            let depth = Float(max(0.05, min(0.95, 1.0 - Double(dog.zOrder) / 40.0)))

            var rng = SplitMix64(seed: UInt64(idx + 1) &* 0x9E37_79B9_7F4A_7C15)
            for _ in 0..<cardsPerDog {
                let rx = Float(rng.nextUnitDouble() * 2.0 - 1.0)
                let ry = Float(rng.nextUnitDouble() * 2.0 - 1.0)
                // Concentrate strokes inside an organic canine silhouette (torso + raised head/ears)
                let inTorso = (rx * rx + ry * ry) <= 1.0
                let headOffsetX: Float = (dog.facing == .left ? -0.68 : 0.68)
                let hx = (rx - headOffsetX) / 0.42
                let hy = (ry - 0.58) / 0.46
                let inHead = (hx * hx + hy * hy) <= 1.0
                let offsetX = (inTorso || inHead) ? rx : rx * 0.55
                let offsetY = (inTorso || inHead) ? ry : ry * 0.55

                let pos = SIMD2<Float>(
                    center.x + offsetX * bodyW,
                    center.y + offsetY * (bodyH + breath)
                )
                let cardW = (0.0045 + Float(rng.nextUnitDouble()) * 0.0065) * scale
                let cardH = cardW * (0.45 + Float(rng.nextUnitDouble()) * 0.45)
                let angle = Float(rng.nextUnitDouble() * MotionMath.pi)
                let shade = 0.85 + Float(rng.nextUnitDouble()) * 0.30

                // Fire comes from the left hearth; cool sky comes from the right arched window
                let fireResp = max(0.15, min(1.0, 0.75 - offsetX * 0.45))
                let winResp = max(0.15, min(1.0, 0.55 + offsetX * 0.45))

                instances.append(MetalStrokeCardInstance(
                    center: pos,
                    size: SIMD2<Float>(cardW, cardH),
                    angle: angle,
                    depth: depth,
                    fireResponse: fireResp,
                    windowResponse: winResp,
                    baseColor: SIMD4<Float>(baseRGB * shade, 1.0)
                ))
            }
        }

        let byteCount = instances.count * MemoryLayout<MetalStrokeCardInstance>.stride
        if byteCount > 0 {
            if cardBuffer == nil || (cardBuffer?.length ?? 0) < byteCount {
                cardBuffer = device.makeBuffer(length: max(byteCount, 64 * 1024), options: .storageModeShared)
            }
            if let ptr = cardBuffer?.contents() {
                instances.withUnsafeBytes { raw in
                    if let src = raw.baseAddress {
                        ptr.copyMemory(from: src, byteCount: byteCount)
                    }
                }
            }
        }
        return instances.count
    }
}
