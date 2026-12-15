import Foundation

public struct PortraitPackageManifest: Sendable, Codable, Equatable {
    public static let supportedSchemaVersion = 1

    public struct CanvasSpec: Sendable, Codable, Equatable {
        public let width: Int
        public let height: Int
        public let orientation: String

        public init(width: Int, height: Int, orientation: String) {
            self.width = width
            self.height = height
            self.orientation = orientation
        }
    }

    public let schemaVersion: Int
    public let packageID: String
    public let packageVersion: String
    public let minimumEngineVersion: String
    public let canvas: CanvasSpec
    public let scenePath: String
    public let characterManifestPaths: [String]
    public let lightingPath: String
    public let eventsPath: String

    public init(
        schemaVersion: Int = PortraitPackageManifest.supportedSchemaVersion,
        packageID: String,
        packageVersion: String,
        minimumEngineVersion: String,
        canvas: CanvasSpec = CanvasSpec(width: 2048, height: 1536, orientation: "landscape"),
        scenePath: String = "environment/scene.json",
        characterManifestPaths: [String],
        lightingPath: String = "lighting/curves.json",
        eventsPath: String = "behavior/events.json"
    ) {
        self.schemaVersion = schemaVersion
        self.packageID = packageID
        self.packageVersion = packageVersion
        self.minimumEngineVersion = minimumEngineVersion
        self.canvas = canvas
        self.scenePath = scenePath
        self.characterManifestPaths = characterManifestPaths
        self.lightingPath = lightingPath
        self.eventsPath = eventsPath
    }
}

public enum PackageValidationError: Error, Sendable, Equatable {
    case unsupportedSchemaVersion(Int)
    case invalidPackageID
    case canvasOutOfBounds(width: Int, height: Int)
    case unsafeRelativePath(String)
    case forbiddenFileExtension(String)
    case missingRequiredEntry(String)
    case tooManyEntries(Int)
    case archiveTooLarge(UInt64)
    case compressedEntryNotAllowed(path: String, method: UInt16)
    case malformedZipHeader
}

public enum PackageValidator {
    public static let maxEntries = 2048
    public static let maxTotalBytes: UInt64 = 5 * 1024 * 1024 * 1024
    public static let maxCanvasDimension = 4096

    public static let forbiddenExtensions: Set<String> = [
        "metal", "metallib", "dylib", "so", "framework", "sh", "py", "js", "lua", "swift", "exe", "app"
    ]

    public static func validatePath(_ path: String) throws {
        if path.isEmpty || path.hasPrefix("/") || path.contains("\\") || path.contains("\0") {
            throw PackageValidationError.unsafeRelativePath(path)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        for part in components {
            if part == ".." || part == "." || part.isEmpty {
                throw PackageValidationError.unsafeRelativePath(path)
            }
        }
        if let dotIdx = path.lastIndex(of: ".") {
            let ext = String(path[path.index(after: dotIdx)...]).lowercased()
            if forbiddenExtensions.contains(ext) {
                throw PackageValidationError.forbiddenFileExtension(path)
            }
        }
    }

    public static func validateManifest(
        _ manifest: PortraitPackageManifest,
        presentPaths: Set<String>
    ) throws {
        guard manifest.schemaVersion == PortraitPackageManifest.supportedSchemaVersion else {
            throw PackageValidationError.unsupportedSchemaVersion(manifest.schemaVersion)
        }
        guard !manifest.packageID.isEmpty, manifest.packageID.count <= 64 else {
            throw PackageValidationError.invalidPackageID
        }
        guard manifest.canvas.width > 0,
              manifest.canvas.height > 0,
              manifest.canvas.width <= maxCanvasDimension,
              manifest.canvas.height <= maxCanvasDimension else {
            throw PackageValidationError.canvasOutOfBounds(width: manifest.canvas.width, height: manifest.canvas.height)
        }

        let required = [manifest.scenePath, manifest.lightingPath, manifest.eventsPath] + manifest.characterManifestPaths
        for path in required {
            try validatePath(path)
            if !presentPaths.contains(path) {
                throw PackageValidationError.missingRequiredEntry(path)
            }
        }
    }

    public struct StoreZipEntry: Sendable, Equatable {
        public let path: String
        public let dataOffset: Int
        public let byteLength: Int
    }

    public static func inspectStoreOnlyZip(_ data: Data) throws -> [StoreZipEntry] {
        var entries: [StoreZipEntry] = []
        var cursor = 0
        var totalSize: UInt64 = 0
        guard data.count <= maxTotalBytes else { throw PackageValidationError.archiveTooLarge(UInt64(data.count)) }
        var paths = Set<String>()
        let bytes = data.startIndex == 0 ? data : Data(data)

        while cursor + 4 <= bytes.count {
            let sig = readUInt32LE(bytes, at: cursor)
            if sig == 0x0201_4B50 || sig == 0x0605_4B50 {
                break
            }
            guard sig == 0x0403_4B50 else {
                throw PackageValidationError.malformedZipHeader
            }
            guard cursor + 30 <= bytes.count else {
                throw PackageValidationError.malformedZipHeader
            }

            let flags = readUInt16LE(bytes, at: cursor + 6)
            guard flags & ~UInt16(0x0800) == 0 else { throw PackageValidationError.malformedZipHeader }
            let method = readUInt16LE(bytes, at: cursor + 8)
            let compSize = readUInt32LE(bytes, at: cursor + 18)
            let uncompSize = readUInt32LE(bytes, at: cursor + 22)
            let nameLen = Int(readUInt16LE(bytes, at: cursor + 26))
            let extraLen = Int(readUInt16LE(bytes, at: cursor + 28))

            let nameStart = cursor + 30
            let nameEnd = nameStart + nameLen
            let dataStart = nameEnd + extraLen
            let dataEnd = dataStart + Int(compSize)

            guard (1...512).contains(nameLen), nameEnd <= bytes.count, dataEnd <= bytes.count else {
                throw PackageValidationError.malformedZipHeader
            }
            guard let path = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8) else {
                throw PackageValidationError.malformedZipHeader
            }

            if method != 0 || compSize != uncompSize {
                throw PackageValidationError.compressedEntryNotAllowed(path: path, method: method)
            }

            try validatePath(path)

            guard paths.insert(path.lowercased()).inserted else { throw PackageValidationError.unsafeRelativePath(path) }
            entries.append(StoreZipEntry(path: path, dataOffset: dataStart, byteLength: Int(compSize)))
            if entries.count > maxEntries {
                throw PackageValidationError.tooManyEntries(entries.count)
            }
            totalSize += UInt64(compSize)
            if totalSize > maxTotalBytes {
                throw PackageValidationError.archiveTooLarge(totalSize)
            }

            cursor = dataEnd
        }

        guard !entries.isEmpty, cursor == bytes.count || cursor + 4 <= bytes.count else {
            throw PackageValidationError.malformedZipHeader
        }
        return entries
    }

    private static func readUInt16LE(_ bytes: Data, at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: Data, at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
