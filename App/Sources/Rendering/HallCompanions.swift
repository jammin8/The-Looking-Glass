import CryptoKit
import Foundation
import Metal
import PortraitCore
import ImageIO

struct CompanionTextures {
    let name: String
    private let frames: [any MTLTexture]

    subscript(_ pose: RoamingDogPose) -> any MTLTexture { frames[pose.rawValue] }

    init(companion: PortraitCompanion, device: any MTLDevice, queue: any MTLCommandQueue, cache: inout [SHA256.Digest: any MTLTexture]) throws {
        name = companion.name
        frames = try ["walk_right_01", "walk_right_02", "walk_right_03", "sit_window", "rest_loaf", "rest_loaf_blink"].map { suffix in
            let url = companion.directoryURL.appendingPathComponent("\(companion.id)_\(suffix).png")
            return try autoreleasepool {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                let key = SHA256.hash(data: data)
                if let existing = cache[key] { return existing }
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                      let texture = MetalPortraitRenderer.uploadStraightSRGBTexture(
                        device: device, commandQueue: queue, cgImage: image, generateMipmaps: false
                      ) else { throw CocoaError(.fileReadCorruptFile) }
                cache[key] = texture
                return texture
            }
        }
    }
}

actor CompanionLibrary {
    static let shared = CompanionLibrary()
    private let store = PortraitPackageStore(directoryURL: URL.applicationSupportDirectory.appendingPathComponent("PortraitPackages"))

    private static func textures(_ installed: InstalledPortraitPackage) throws -> sending [CompanionTextures] {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw CocoaError(.fileReadUnknown)
        }
        var cache = [SHA256.Digest: any MTLTexture]()
        return try installed.companions.map {
            try CompanionTextures(companion: $0, device: device, queue: queue, cache: &cache)
        }
    }

    func load(from url: URL?) throws -> sending [CompanionTextures] {
        #if DEBUG
        if url == nil, ProcessInfo.processInfo.environment["LG_TEST_LIBRARY"] == "1" {
            let scratch = PortraitPackageStore(directoryURL: URL.cachesDirectory.appendingPathComponent("FixtureLibrary"))
            defer { try? scratch.reset() }
            let testURL = URL.cachesDirectory.appendingPathComponent("fixture.lppkg")
            return try scratch.activate(from: testURL, validateBeforeCommit: Self.textures)
        }
        #endif
        if let url {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            return try store.activate(from: url, validateBeforeCommit: Self.textures)
        } else if let saved = store.activePackage() {
            return try Self.textures(saved)
        } else {
            return []
        }
    }

    func reset() throws {
        try store.reset()
    }
}
