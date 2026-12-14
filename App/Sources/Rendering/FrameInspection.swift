#if DEBUG
import Foundation
import CoreGraphics
import ImageIO
import Metal
import QuartzCore

@MainActor
final class FrameInspection {
    private let enabled = ProcessInfo.processInfo.environment["LG_INSPECT_FRAME"] == "1"
    private var captured = false

    func configure(_ layer: CAMetalLayer) {
        layer.framebufferOnly = !enabled
    }

    func capture(_ texture: any MTLTexture, in command: any MTLCommandBuffer, elapsed: Double) {
        guard enabled, !captured, elapsed >= 6 else { return }
        let width = texture.width
        let height = texture.height
        let stride = (width * 4 + 255) & ~255
        let length = stride * height
        guard let buffer = texture.device.makeBuffer(length: length, options: .storageModeShared),
              let encoder = command.makeBlitCommandEncoder() else { return }
        captured = true
        encoder.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                     sourceSize: MTLSize(width: width, height: height, depth: 1), to: buffer,
                     destinationOffset: 0, destinationBytesPerRow: stride, destinationBytesPerImage: length)
        encoder.endEncoding()
        let readback = FrameReadback(buffer: buffer)
        command.addCompletedHandler { result in
            guard result.status == .completed else { return }
            DispatchQueue.global(qos: .utility).async {
                let pixels = Data(bytes: readback.buffer.contents(), count: length)
                let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
                let url = URL.cachesDirectory.appendingPathComponent("hall-inspection.png")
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
