import Foundation

public struct PortraitCompanion: Sendable, Equatable {
    public let id: String
    public let name: String
    public let directoryURL: URL
}

public struct InstalledPortraitPackage: Sendable, Equatable {
    public let manifest: PortraitPackageManifest
    public let companions: [PortraitCompanion]
    public let directoryURL: URL
}

public struct PortraitPackageStore: Sendable {
    private struct Descriptor: Codable {
        let id: String
        let name: String

        func validate() throws {
            let valid = id.utf8.allSatisfy { byte in
                (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                    || byte == 45 || byte == 95
            }
            guard valid, (1...64).contains(id.utf8.count), !id.hasPrefix("-"), !id.hasPrefix("_"),
                  (1...64).contains(name.count), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PortraitImportError.invalidCompanion
            }
        }
    }

    private struct Receipt: Codable {
        let manifest: PortraitPackageManifest
        let companions: [Descriptor]
        let checksums: [String: UInt32]

        func installation(at folder: URL) throws -> InstalledPortraitPackage {
            try PortraitPackageStore.validate(companions)
            let members = try companions.map { member in
                let directory = folder.appendingPathComponent("Dogs").appendingPathComponent(member.id)
                for pose in CompanionSprite.poses {
                    let filename = "\(member.id)_\(pose).png"
                    let sprite = directory.appendingPathComponent(filename)
                    try PortraitPackageStore.checkFile(sprite, maxBytes: CompanionSprite.maxBytes)
                    let bytes = try Data(contentsOf: sprite, options: .alwaysMapped)
                    guard bytes.packageCRC(in: bytes.indices) == checksums[filename] else {
                        throw PortraitImportError.invalidInstallation
                    }
                }
                return PortraitCompanion(id: member.id, name: member.name, directoryURL: directory)
            }
            return InstalledPortraitPackage(manifest: manifest, companions: members, directoryURL: folder)
        }
    }

    private static let lock = NSLock()
    private let root: URL
    private var index: URL { root.appendingPathComponent("active.json") }

    public init(directoryURL: URL) {
        root = directoryURL
    }

    public func activePackage() -> InstalledPortraitPackage? {
        Self.lock.withLock { installed()?.package }
    }

    public func reset() throws {
        try Self.lock.withLock {
            if FileManager.default.fileExists(atPath: index.path) {
                try FileManager.default.removeItem(at: index)
            }
            purge(except: [])
        }
    }

    public func activate(from archiveURL: URL) throws -> InstalledPortraitPackage {
        try activate(from: archiveURL) { $0 }
    }

    public func activate<Result>(
        from archiveURL: URL,
        validateBeforeCommit: (InstalledPortraitPackage) throws -> Result
    ) throws -> Result {
        try Self.lock.withLock {
            let manager = FileManager.default
            try Self.checkFile(archiveURL, maxBytes: 160 * 1024 * 1024)
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            let id = UUID()
            let previous = installed()?.id
            let staging = folder(id)
            try manager.createDirectory(at: staging, withIntermediateDirectories: false)
            do {
                let source = staging.appendingPathComponent("source.lppkg")
                try manager.copyItem(at: archiveURL, to: source)
                try Self.checkFile(source, maxBytes: 160 * 1024 * 1024)
                let receipt = try Self.stage(PackageArchive(file: source), in: staging)
                try manager.removeItem(at: source)
                try JSONEncoder().encode(receipt).write(to: staging.appendingPathComponent("receipt.json"), options: .atomic)
                let result = try receipt.installation(at: staging)
                let validated = try validateBeforeCommit(result)
                let keep = [id] + (previous.map { [$0] } ?? [])
                try JSONEncoder().encode(keep).write(to: index, options: .atomic)
                purge(except: keep)
                return validated
            } catch {
                try? manager.removeItem(at: staging)
                throw error
            }
        }
    }

    private func folder(_ id: UUID) -> URL {
        root.appendingPathComponent("package-" + id.uuidString, isDirectory: true)
    }

    private func installed() -> (id: UUID, package: InstalledPortraitPackage)? {
        guard (try? Self.checkFile(index, maxBytes: 1024)) != nil,
              let ids = try? JSONDecoder().decode([UUID].self, from: Data(contentsOf: index)) else { return nil }
        for id in ids.prefix(2) {
            let directory = folder(id)
            let url = directory.appendingPathComponent("receipt.json")
            if (try? Self.checkFile(url, maxBytes: 2_097_152)) != nil,
               let receipt = try? JSONDecoder().decode(Receipt.self, from: Data(contentsOf: url)),
               let active = try? receipt.installation(at: directory) {
                return (id, active)
            }
        }
        return nil
    }

    private func purge(except retained: [UUID]) {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name.hasPrefix("package-") {
            if let id = UUID(uuidString: String(name.dropFirst(8))), !retained.contains(id) {
                try? manager.removeItem(at: folder(id))
            }
        }
    }

    private static func checkFile(_ url: URL, maxBytes: Int) throws {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              (1...maxBytes).contains(size) else { throw PortraitImportError.invalidArchive }
    }

    private static func validate(_ descriptors: [Descriptor]) throws {
        guard (1...3).contains(descriptors.count),
              Set(descriptors.map { $0.id.lowercased() }).count == descriptors.count else {
            throw PortraitImportError.invalidCompanion
        }
        for descriptor in descriptors { try descriptor.validate() }
    }

    private static func stage(_ archive: PackageArchive, in folder: URL) throws -> Receipt {
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(PortraitPackageManifest.self, from: archive.file("manifest.json"))
        try PackageValidator.validateManifest(manifest, presentPaths: archive.paths)
        let parts = manifest.minimumEngineVersion.split(separator: ".", omittingEmptySubsequences: false)
        let version = parts.compactMap { UInt($0) }
        guard parts.count == 3, version.count == 3, ![0, 1, 0].lexicographicallyPrecedes(version) else {
            throw PortraitImportError.incompatibleVersion
        }
        let canvas = manifest.canvas
        let landscape = canvas.width == 2048 && canvas.height == 1536 && canvas.orientation == "landscape"
        let portrait = canvas.width == 1536 && canvas.height == 2048 && canvas.orientation == "portrait"
        guard landscape || portrait, (1...3).contains(manifest.characterManifestPaths.count),
              !manifest.packageVersion.isEmpty else { throw PortraitImportError.invalidManifest }
        for path in [manifest.scenePath, manifest.lightingPath, manifest.eventsPath] {
            guard try JSONSerialization.jsonObject(with: archive.file(path)) is [String: Any] else {
                throw PortraitImportError.invalidManifest
            }
        }
        let descriptors = try manifest.characterManifestPaths.map {
            try decoder.decode(Descriptor.self, from: archive.file($0, maxBytes: 4096))
        }
        try validate(descriptors)
        var checksums: [String: UInt32] = [:]
        for member in descriptors {
            let directory = folder.appendingPathComponent("Dogs").appendingPathComponent(member.id)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for pose in CompanionSprite.poses {
                let filename = "\(member.id)_\(pose).png"
                let file = try archive.file("Dogs/\(member.id)/\(filename)", maxBytes: CompanionSprite.maxBytes)
                try CompanionSprite.validate(file)
                checksums[filename] = file.packageCRC(in: file.indices)
                try file.write(to: directory.appendingPathComponent(filename))
            }
        }
        return Receipt(manifest: manifest, companions: descriptors, checksums: checksums)
    }
}
