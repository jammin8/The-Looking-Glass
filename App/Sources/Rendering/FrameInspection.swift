#if DEBUG
import Foundation
import CoreGraphics
import ImageIO
import Metal
import QuartzCore
import MetalPerformanceShaders

@MainActor
final class FrameInspection {
    private let enabled = ProcessInfo.processInfo.environment["LG_INSPECT_FRAME"] == "1"
    private let series = ProcessInfo.processInfo.environment["LG_INSPECT_SERIES"] == "1"
    private let gait = ProcessInfo.processInfo.environment["LG_INSPECT_GAIT"] == "1"
    private let transitions = ProcessInfo.processInfo.environment["LG_INSPECT_TRANSITIONS"] == "1"
    private let sparse = ProcessInfo.processInfo.environment["LG_INSPECT_SPARSE"] == "1"
    private let routeMoments = [
        2.2, 2.98, 3.05, 3.10, 3.15, 3.19, 3.23, 3.28, 3.34, 3.4, 3.5, 3.6,
        4.08, 4.38, 4.78, 5.3, 5.5, 5.6, 5.75, 5.9, 6.1, 6.3, 6.5, 7.0, 7.9,
        9.0, 10.2, 10.9, 11.4, 11.6, 11.8, 12.0, 12.3, 12.5, 12.7, 12.9,
        13.0, 13.2, 13.5, 14.0, 14.8, 15.05, 15.15, 15.25, 15.5, 16.5, 17.6
    ]
    private let route = ProcessInfo.processInfo.environment["LG_INSPECT_ROUTE"] == "1"
    var previewBird: Bool { enabled && route }
    private var reduced: (any MTLTexture)?
    private var scaler: MPSImageBilinearScale?
    private let pending = DispatchSemaphore(value: 4)
    private var index = 0
    private let moments = [6.0, 24.0, 27.12, 27.5, 27.91, 28.55, 29.8]
    private var requestedWalk = false
    private let windowWalk = ProcessInfo.processInfo.environment["LG_INSPECT_WINDOW_WALK"] == "1"
    private let jumping = ProcessInfo.processInfo.environment["LG_INSPECT_JUMP"] == "1"
    private var returning = false

    func jumpDestination(at seconds: Double) -> String? {
        guard enabled, route, jumping || windowWalk else { return nil }
        if !requestedWalk, seconds >= 3 {
            requestedWalk = true
            return windowWalk ? "window_seat" : "persian_rug"
        }
        if requestedWalk, !returning, seconds >= (windowWalk ? 15 : 10) {
            returning = true
            return "daybed"
        }
        return nil
    }

    func needsWalk(at seconds: Double) -> Bool {
        guard enabled, !jumping, series || gait || route, !requestedWalk, seconds >= (gait || route ? 3 : 27) else { return false }
        requestedWalk = true
        return true
    }

    func configure(_ layer: CAMetalLayer) {
        layer.framebufferOnly = !enabled
    }

    func capture(_ texture: any MTLTexture, in command: any MTLCommandBuffer, elapsed: Double, foot: SIMD2<Float>, size: SIMD2<Float>, walking: Bool) {
        guard enabled else { return }
        let filename: String
        var width = texture.width
        var height = texture.height
        var origin = MTLOrigin()
        var source = texture
        let temporarySlot: DispatchSemaphore?
        if route {
            if windowWalk && sparse && elapsed < 2 + Double(index) * 0.25 { return }
            if transitions && !(2.85...4.25).contains(elapsed) && !(13.4...16.3).contains(elapsed) { return }
            if sparse && !transitions && !windowWalk && (index >= routeMoments.count || elapsed < routeMoments[index]) { return }
            guard elapsed >= 2, elapsed < (jumping ? 18 : 27), index < 760, pending.wait(timeout: .now()) == .success else { return }
            temporarySlot = pending
            width /= 2
            height /= 2
            if reduced?.width != width || reduced?.height != height {
                let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
                spec.storageMode = .private
                spec.usage = [.shaderWrite, .shaderRead]
                reduced = texture.device.makeTexture(descriptor: spec)
                scaler = MPSImageBilinearScale(device: texture.device)
            }
            guard let reduced, let scaler else { pending.signal(); return }
            guard let encoded = texture.makeTextureView(pixelFormat: .bgra8Unorm) else {
                pending.signal()
                return
            }
            scaler.encode(commandBuffer: command, sourceTexture: encoded, destinationTexture: reduced)
            source = reduced
            filename = String(format: "route-%08d.jpg", Int(elapsed * 1000))
        } else if gait {
            temporarySlot = nil
            guard walking, requestedWalk, index < 36 else { return }
            let side = min(width, height, max(384, Int(size.y * Float(height) * 1.2)))
            origin.x = max(0, min(width - side, Int(foot.x * Float(width)) - side / 2))
            origin.y = max(0, min(height - side, Int((1 - foot.y) * Float(height)) - side * 4 / 5))
            width = side
            height = side
            filename = "walk-\(index).png"
        } else {
            temporarySlot = nil
            guard index < (series ? moments.count : 1), elapsed >= moments[index] else { return }
            filename = series ? "hall-stage-\(index).png" : "hall-inspection.png"
        }
        let stride = (width * 4 + 255) & ~255
        let length = stride * height
        guard let buffer = texture.device.makeBuffer(length: length, options: .storageModeShared),
              let encoder = command.makeBlitCommandEncoder() else { temporarySlot?.signal(); return }
        index += 1
        encoder.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: origin,
                     sourceSize: MTLSize(width: width, height: height, depth: 1), to: buffer,
                     destinationOffset: 0, destinationBytesPerRow: stride, destinationBytesPerImage: length)
        encoder.endEncoding()
        let readback = FrameReadback(buffer: buffer)
        command.addCompletedHandler { [width, height] result in
            guard result.status == .completed else { temporarySlot?.signal(); return }
            DispatchQueue.global(qos: .utility).async {
                defer { temporarySlot?.signal() }
                let pixels = Data(bytes: readback.buffer.contents(), count: length)
                let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
                let url = URL.cachesDirectory.appendingPathComponent(filename)
                let jpeg = temporarySlot != nil
                guard let provider = CGDataProvider(data: pixels as CFData),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                          bytesPerRow: stride, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: flags),
                                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                      let destination = CGImageDestinationCreateWithURL(url as CFURL, (jpeg ? "public.jpeg" : "public.png") as CFString, 1, nil) else { return }
                CGImageDestinationAddImage(destination, image, jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.90] as CFDictionary : nil)
                if CGImageDestinationFinalize(destination) { print("[LookingGlass] Inspection frame ready") }
            }
        }
    }
}

private struct FrameReadback: @unchecked Sendable {
    let buffer: any MTLBuffer
}
#endif
