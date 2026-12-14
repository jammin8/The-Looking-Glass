import CPortraitZlib
import Foundation
import Testing
@testable import PortraitCore

@Suite("Offline companion packages", .serialized)
struct PortraitPackageStoreTests {
    private func withStore(_ run: (PortraitPackageStore, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try run(PortraitPackageStore(directoryURL: root.appendingPathComponent("Library")), root.appendingPathComponent("test.lppkg"))
    }

    @Test("An installation survives reopening and extracts only approved companion files")
    func activation() throws {
        try withStore { store, archive in
            #expect(store.activePackage() == nil)
            let ids = ["test-1", "test_2", "test3"]
            try fixture(ids).write(to: archive)
            let package = try store.activate(from: archive)
            try FileManager.default.removeItem(at: archive)
            #expect(package.companions.map(\.id) == ids)
            let reopened = PortraitPackageStore(directoryURL: archive.deletingLastPathComponent().appendingPathComponent("Library"))
            #expect(reopened.activePackage() == package)
            let files = try FileManager.default.contentsOfDirectory(atPath: package.directoryURL.path)
            #expect(Set(files) == ["Dogs", "receipt.json"])
            for companion in package.companions {
                let names = try FileManager.default.contentsOfDirectory(atPath: companion.directoryURL.path)
                #expect(Set(names) == Set(CompanionSprite.poses.map { "\(companion.id)_\($0).png" }))
            }
            try store.reset()
            #expect(reopened.activePackage() == nil)
            #expect(!FileManager.default.fileExists(atPath: package.directoryURL.path))
        }
    }

    @Test("Renderer preflight sees staged sprites and can veto activation without losing the current package")
    func rendererRejection() throws {
        enum Rejection: Error { case notRenderable }
        try withStore { store, archive in
            try fixture(["first"]).write(to: archive)
            let original = try store.activate(from: archive)
            try fixture(["second"]).write(to: archive)
            var staging: URL?
            do {
                _ = try store.activate(from: archive) { candidate in
                    staging = candidate.directoryURL
                    let url = candidate.companions[0].directoryURL.appendingPathComponent("second_rest_loaf.png")
                    #expect(FileManager.default.fileExists(atPath: url.path))
                    throw Rejection.notRenderable
                }
                Issue.record("Renderer rejection should cancel activation")
            } catch Rejection.notRenderable {}
            let removed = try #require(staging)
            #expect(!FileManager.default.fileExists(atPath: removed.path))
            #expect(store.activePackage() == original)
        }
    }

    @Test("Damaged content falls back to the previous installation, then the built-in set")
    func recovery() throws {
        try withStore { store, archive in
            try fixture(["first"]).write(to: archive)
            let first = try store.activate(from: archive)
            try fixture(["second"]).write(to: archive)
            let second = try store.activate(from: archive)
            #expect(store.activePackage() == second)
            let secondURL = second.companions[0].directoryURL.appendingPathComponent("second_rest_loaf.png")
            try Data([1]).write(to: secondURL)
            #expect(store.activePackage() == first)
            try FileManager.default.removeItem(at: first.companions[0].directoryURL)
            #expect(store.activePackage() == nil)
        }
    }

    @Test("Unsafe paths, duplicate IDs, invalid PNGs and partial ZIP records leave the active set intact")
    func rejectedUpdates() throws {
        try withStore { store, archive in
            let valid = try fixture(["original"])
            try valid.write(to: archive)
            let original = try store.activate(from: archive)
            var corrupted = valid
            corrupted[44] ^= 1
            var central = valid
            central[central.count - 10] ^= 1
            let invalid: [Data] = try [
                corrupted, central, valid.dropLast(), fixture(["../../bad"]),
                fixture([String(repeating: "a", count: 513)]), fixture(["one", "ONE"]), fixture([]), fixture(["a", "b", "c", "d"]),
                fixture(["one"], omitLast: true), fixture(["one"], minimumVersion: "1.0.0"),
                fixture(["one"], png: sprite(width: 512)),
                fixture(["one"], png: sprite(filter: 5)),
                fixture(["one"], png: sprite(brokenCRC: true)),
                fixture(["one"], png: sprite(brokenStream: true))
            ]
            for bytes in invalid {
                try bytes.write(to: archive)
                #expect(throws: (any Error).self) { try store.activate(from: archive) }
                #expect(store.activePackage() == original)
            }
        }
    }

    private func fixture(
        _ ids: [String], png: Data? = nil, omitLast: Bool = false, minimumVersion: String = "0.1.0"
    ) throws -> Data {
        let paths = ids.indices.map { "characters/\($0).json" }
        let manifest = PortraitPackageManifest(
            packageID: "fixture", packageVersion: "1", minimumEngineVersion: minimumVersion,
            characterManifestPaths: paths
        )
        let encoder = JSONEncoder()
        var files = [("manifest.json", try encoder.encode(manifest)), ("unused.txt", Data([45]))]
        for path in [manifest.scenePath, manifest.eventsPath, manifest.lightingPath] {
            files.append((path, Data("{}".utf8)))
        }
        let image = try png ?? sprite()
        for (path, id) in zip(paths, ids) {
            files.append((path, try encoder.encode(["id": id, "name": "Fixture"])))
            for pose in CompanionSprite.poses {
                files.append(("Dogs/\(id)/\(id)_\(pose).png", image))
            }
        }
        if omitLast { files.removeLast() }
        var data = Data()
        var directory = Data()
        for (name, payload) in files {
            let offset = data.count
            let path = Data(name.utf8)
            let crc = payload.packageCRC(in: payload.indices)
            var common = Data()
            common.words(20, 0, 0, 0, 0)
            common.dwords(crc, UInt32(payload.count), UInt32(payload.count))
            common.words(UInt16(path.count), 0)
            data.dwords(0x04034B50)
            data.append(common)
            data.append(path)
            data.append(payload)
            directory.dwords(0x02014B50)
            directory.words(20)
            directory.append(common)
            directory.words(0, 0, 0)
            directory.dwords(0, UInt32(offset))
            directory.append(path)
        }
        let start = data.count
        data.append(directory)
        data.dwords(0x06054B50)
        data.words(0, 0, UInt16(files.count), UInt16(files.count))
        data.dwords(UInt32(directory.count), UInt32(start))
        data.words(0)
        return data
    }

    private func sprite(
        width: UInt32 = 1024, filter: UInt8 = 0, brokenCRC: Bool = false, brokenStream: Bool = false
    ) throws -> Data {
        var bytes = Data([137, 80, 78, 71, 13, 10, 26, 10])
        var header = Data()
        header.dwords(width.byteSwapped, UInt32(1024).byteSwapped)
        header.append(contentsOf: [8, 6, 0, 0, 0])
        bytes.chunk("IHDR", header)
        var pixels = [UInt8](repeating: 0, count: 1024 * 4097)
        pixels[0] = filter
        pixels[4] = 255
        var size = compressBound(uLong(pixels.count))
        var output = [UInt8](repeating: 0, count: Int(size))
        let result = compress2(&output, &size, pixels, uLong(pixels.count), 1)
        try #require(result == Z_OK)
        if brokenStream { output[0] ^= 255 }
        bytes.chunk("IDAT", Data(output.prefix(Int(size))))
        bytes.chunk("IEND", Data())
        if brokenCRC { bytes[bytes.count - 1] ^= 1 }
        return bytes
    }
}

private extension Data {
    mutating func words(_ values: UInt16...) {
        for var value in values {
            Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
        }
    }

    mutating func dwords(_ values: UInt32...) {
        for var value in values {
            Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
        }
    }

    mutating func chunk(_ type: String, _ payload: Data) {
        dwords(UInt32(payload.count).byteSwapped)
        let start = count
        append(contentsOf: type.utf8)
        append(payload)
        dwords(packageCRC(in: start..<count).byteSwapped)
    }
}
