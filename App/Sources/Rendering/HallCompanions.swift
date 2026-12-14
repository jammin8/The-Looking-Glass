import Foundation
import Metal
import PortraitCore
import ImageIO

struct CompanionTextures {
    let name: String
    private let frames: [any MTLTexture]

    subscript(_ pose: RoamingDogPose) -> any MTLTexture { frames[pose.rawValue] }

    init(companion: PortraitCompanion, device: any MTLDevice, queue: any MTLCommandQueue) throws {
        name = companion.name
        frames = try ["walk_right_01", "walk_right_02", "walk_right_03", "sit_window", "rest_loaf", "rest_loaf_blink"].map { suffix in
            let url = companion.directoryURL.appendingPathComponent("\(companion.id)_\(suffix).png")
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let texture = MetalPortraitRenderer.uploadStraightSRGBTexture(
                    device: device, commandQueue: queue, cgImage: image, generateMipmaps: false
                  ) else { throw CocoaError(.fileReadCorruptFile) }
            return texture
        }
    }
}

actor CompanionLibrary {
    static let shared = CompanionLibrary()
    private let store = PortraitPackageStore(directoryURL: URL.applicationSupportDirectory.appendingPathComponent("PortraitPackages"))

    func load(from url: URL?) throws -> sending [CompanionTextures] {
        func textures(_ installed: InstalledPortraitPackage) throws -> sending [CompanionTextures] {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
                throw CocoaError(.fileReadUnknown)
            }
            return try installed.companions.map { try CompanionTextures(companion: $0, device: device, queue: queue) }
        }
        var result: [CompanionTextures] = []
        #if DEBUG
        if url == nil, ProcessInfo.processInfo.environment["LG_TEST_LIBRARY"] == "1" {
            let scratch = PortraitPackageStore(directoryURL: URL.cachesDirectory.appendingPathComponent("FixtureLibrary"))
            defer { try? scratch.reset() }
            let testURL = URL.cachesDirectory.appendingPathComponent("fixture.lppkg")
            return try textures(scratch.activate(from: testURL))
        }
        #endif
        if let url {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            _ = try store.activate(from: url) { installed in
                result = try textures(installed)
            }
        } else if let saved = store.activePackage() {
            return try textures(saved)
        } else {
            return []
        }
        return result
    }

    func reset() throws {
        try store.reset()
    }
}
