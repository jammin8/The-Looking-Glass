import CPortraitZlib
import Foundation

enum PortraitImportError: Error {
    case invalidArchive
    case invalidManifest
    case incompatibleVersion
    case invalidCompanion
    case invalidSprite
    case invalidInstallation
}

extension Data {
    func packageCRC(in range: Range<Int>) -> UInt32 {
        withUnsafeBytes { bytes in
            let start = bytes.bindMemory(to: UInt8.self).baseAddress?.advanced(by: range.lowerBound - startIndex)
            return UInt32(crc32(0, start, UInt32(range.count)))
        }
    }

    fileprivate func word(_ i: Int) -> Int {
        Int(self[i]) | Int(self[i + 1]) << 8
    }

    fileprivate func doubleWord(_ i: Int) -> Int {
        word(i) | word(i + 2) << 16
    }

    fileprivate func networkWord(_ i: Int) -> Int {
        Int(UInt32(doubleWord(i)).byteSwapped)
    }
}

struct PackageArchive {
    private let data: Data
    private let entries: [String: PackageValidator.StoreZipEntry]
    var paths: Set<String> { Set(entries.keys) }

    init(file: URL) throws {
        let bytes = try Data(contentsOf: file, options: .alwaysMapped)
        let local = try PackageValidator.inspectStoreOnlyZip(bytes)
        var offsets: [Int: PackageValidator.StoreZipEntry] = [:]
        var cursor = 0
        for entry in local {
            guard entry.byteLength <= CompanionSprite.maxBytes else {
                throw PortraitImportError.invalidArchive
            }
            let range = entry.dataOffset..<(entry.dataOffset + entry.byteLength)
            guard bytes.doubleWord(cursor + 14) == Int(bytes.packageCRC(in: range)) else {
                throw PortraitImportError.invalidArchive
            }
            offsets[cursor] = entry
            cursor = range.upperBound
        }

        let directory = cursor
        for _ in local {
            guard cursor + 46 <= bytes.count, bytes.doubleWord(cursor) == 0x02014B50,
                  bytes.word(cursor + 34) == 0 else { throw PortraitImportError.invalidArchive }
            let offset = bytes.doubleWord(cursor + 42)
            let name = (cursor + 46)..<(cursor + 46 + bytes.word(cursor + 28))
            let fileType = bytes.word(cursor + 40) & 0xF000
            guard let entry = offsets.removeValue(forKey: offset),
                  name.upperBound <= bytes.count, bytes[name].elementsEqual(entry.path.utf8),
                  fileType == 0 || fileType == 0x8000,
                  bytes.word(cursor + 8) == bytes.word(offset + 6),
                  bytes.word(cursor + 10) == 0,
                  bytes.doubleWord(cursor + 16) == bytes.doubleWord(offset + 14),
                  bytes.doubleWord(cursor + 20) == entry.byteLength,
                  bytes.doubleWord(cursor + 24) == entry.byteLength else { throw PortraitImportError.invalidArchive }
            cursor = name.upperBound + bytes.word(cursor + 30) + bytes.word(cursor + 32)
        }

        guard cursor + 22 <= bytes.count, bytes.doubleWord(cursor) == 0x06054B50,
              bytes.doubleWord(cursor + 4) == 0,
              bytes.word(cursor + 8) == local.count, bytes.word(cursor + 10) == local.count,
              bytes.doubleWord(cursor + 12) == cursor - directory,
              bytes.doubleWord(cursor + 16) == directory,
              cursor + 22 + bytes.word(cursor + 20) == bytes.count else { throw PortraitImportError.invalidArchive }
        self.entries = Dictionary(uniqueKeysWithValues: local.map { ($0.path, $0) })
        self.data = bytes
    }

    func file(_ path: String, maxBytes: Int = 1_048_576) throws -> Data {
        guard let entry = entries[path] else { throw PackageValidationError.missingRequiredEntry(path) }
        guard (1...maxBytes).contains(entry.byteLength) else { throw PortraitImportError.invalidArchive }
        return data.subdata(in: entry.dataOffset..<(entry.dataOffset + entry.byteLength))
    }
}

enum CompanionSprite {
    static let maxBytes = 8 * 1024 * 1024
    static let poses = ["rest_loaf", "rest_loaf_blink", "walk_right_01", "walk_right_02", "walk_right_03", "sit_window"]

    static func validate(_ bytes: Data) throws {
        guard bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
            throw PortraitImportError.invalidSprite
        }
        var cursor = 8
        var compressed = Data()
        var chunkCount = 0
        while cursor + 12 <= bytes.count {
            chunkCount += 1
            let length = bytes.networkWord(cursor)
            let end = cursor + 8 + length
            guard chunkCount <= 1024, end + 4 <= bytes.count,
                  bytes.networkWord(end) == Int(bytes.packageCRC(in: (cursor + 4)..<end)) else {
                throw PortraitImportError.invalidSprite
            }
            let kind = bytes.networkWord(cursor + 4)
            let payload = bytes[(cursor + 8)..<end]
            if cursor == 8 {
                guard kind == 0x49484452, length == 13,
                      bytes.networkWord(cursor + 8) == 1024, bytes.networkWord(cursor + 12) == 1024,
                      payload.suffix(5).elementsEqual([8, 6, 0, 0, 0]) else {
                    throw PortraitImportError.invalidSprite
                }
            } else if kind == 0x49444154 {
                compressed.append(payload)
            } else if kind == 0x49454E44 {
                guard length == 0, end + 4 == bytes.count, !compressed.isEmpty else {
                    throw PortraitImportError.invalidSprite
                }
                try validateScanlines(compressed)
                return
            } else {
                guard compressed.isEmpty, [0x73524742, 0x67414D41, 0x6348524D, 0x70485973].contains(kind),
                      length <= 32 else { throw PortraitImportError.invalidSprite }
            }
            cursor = end + 4
        }
        throw PortraitImportError.invalidSprite
    }

    private static func validateScanlines(_ input: Data) throws {
        let row = 1 + 1024 * 4
        var pixels = [UInt8](repeating: 0, count: row * 1024)
        var outputBytes = uLong(pixels.count)
        var inputBytes = uLong(input.count)
        let status = input.withUnsafeBytes { source in
            uncompress2(&pixels, &outputBytes, source.bindMemory(to: UInt8.self).baseAddress, &inputBytes)
        }
        guard status == Z_OK, outputBytes == pixels.count, inputBytes == input.count,
              stride(from: 0, to: pixels.count, by: row).allSatisfy({ pixels[$0] <= 4 }) else {
            throw PortraitImportError.invalidSprite
        }
    }
}
