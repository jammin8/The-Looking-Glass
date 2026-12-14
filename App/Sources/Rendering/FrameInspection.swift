#if DEBUG
import Foundation
import CoreGraphics
import ImageIO
import Metal
import QuartzCore

@MainActor
final class FrameInspection {
    private let enabled = ProcessInfo.processInfo.environment["LG_INSPECT_FRAME"] == "1"
    private let series = ProcessInfo.processInfo.environment["LG_INSPECT_SERIES"] == "1"
    private let gait = ProcessInfo.processInfo.environment["LG_INSPECT_GAIT"] == "1"
    private var index = 0
    private let moments = [6.0, 24.0, 27.12, 27.5, 27.91, 28.55, 29.8]
    private var requestedWalk = false

    func needsWalk(at seconds: Double) -> Bool {
        guard enabled, series || gait, !requestedWalk, seconds >= (gait ? 3 : 27) else { return false }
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
        if gait {
            guard walking, requestedWalk, index < 36 else { return }
            let side = min(width, height, max(384, Int(size.y * Float(height) * 1.2)))
            origin.x = max(0, min(width - side, Int(foot.x * Float(width)) - side / 2))
            origin.y = max(0, min(height - side, Int((1 - foot.y) * Float(height)) - side * 4 / 5))
            width = side
            height = side
            filename = "walk-\(index).png"
        } else {
            guard index < (series ? moments.count : 1), elapsed >= moments[index] else { return }
            filename = series ? "hall-stage-\(index).png" : "hall-inspection.png"
        }
        let stride = (width * 4 + 255) & ~255
        let length = stride * height
        guard let buffer = texture.device.makeBuffer(length: length, options: .storageModeShared),
              let encoder = command.makeBlitCommandEncoder() else { return }
        index += 1
        encoder.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: origin,
                     sourceSize: MTLSize(width: width, height: height, depth: 1), to: buffer,
                     destinationOffset: 0, destinationBytesPerRow: stride, destinationBytesPerImage: length)
        encoder.endEncoding()
        let readback = FrameReadback(buffer: buffer)
        command.addCompletedHandler { [width, height] result in
            guard result.status == .completed else { return }
            DispatchQueue.global(qos: .utility).async {
                let pixels = Data(bytes: readback.buffer.contents(), count: length)
                let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
                let url = URL.cachesDirectory.appendingPathComponent(filename)
                guard let provider = CGDataProvider(data: pixels as CFData),
                      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                      let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                          bytesPerRow: stride, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: flags),
                                          provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                      let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
                CGImageDestinationAddImage(destination, image, nil)
                if CGImageDestinationFinalize(destination) { print("[LookingGlass] Inspection frame ready") }
            }
        }
    }
}

private struct FrameReadback: @unchecked Sendable {
    let buffer: any MTLBuffer
}
#endif
