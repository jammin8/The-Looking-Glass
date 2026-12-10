import Foundation

/// Schema-versioned persisted world checkpoint. Contains ONLY fictional world state,
/// never raw sensor data, presence logs, or household timelines.
public struct PersistedWorldState: Sendable, Codable, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let packageID: String
    public let packageVersion: String
    public let worldSeed: UInt64
    public let savedAt: PortraitTimestamp
    public let rng: SplitMix64
    public let dogs: [DogState]
    public let reservations: SpotReservationTable
    public let props: PropsState
    public let ledger: EventConsumptionLedger

    public init(
        schemaVersion: Int = PersistedWorldState.currentSchemaVersion,
        packageID: String,
        packageVersion: String,
        engine: WorldEngine
    ) {
        self.schemaVersion = schemaVersion
        self.packageID = packageID
        self.packageVersion = packageVersion
        self.worldSeed = engine.worldSeed
        self.savedAt = engine.clockGuard.lastTrustedCheckpoint
        self.rng = engine.rng
        self.dogs = engine.dogs
        self.reservations = engine.reservations
        self.props = engine.props
        self.ledger = engine.ledger
    }
}

public enum StateLoadResult: Sendable, Equatable {
    case loadedPrimary(PersistedWorldState)
    case recoveredFromBackup(PersistedWorldState)
    case missingOrCorrupt
}

/// Atomic file persistence with a maintained `last-good` backup checkpoint.
public struct WorldStateStore: Sendable {
    public let primaryURL: URL
    public let backupURL: URL

    public init(directoryURL: URL) {
        self.primaryURL = directoryURL.appendingPathComponent("world-state.json")
        self.backupURL = directoryURL.appendingPathComponent("world-state.last-good.json")
    }

    public func save(_ state: PersistedWorldState) throws {
        let fm = FileManager.default
        let dir = primaryURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)

        // Preserve existing valid primary as last-good backup before swapping
        if fm.fileExists(atPath: primaryURL.path),
           (try? decodeAndValidate(from: primaryURL)) != nil,
           let existing = try? Data(contentsOf: primaryURL) {
            let backupTmp = dir.appendingPathComponent("world-state.backup.tmp")
            try existing.write(to: backupTmp, options: [.atomic])
            if fm.fileExists(atPath: backupURL.path) {
                try fm.removeItem(at: backupURL)
            }
            try fm.moveItem(at: backupTmp, to: backupURL)
        }

        let tmpURL = dir.appendingPathComponent("world-state.tmp")
        try data.write(to: tmpURL, options: [.atomic])
        if fm.fileExists(atPath: primaryURL.path) {
            try fm.removeItem(at: primaryURL)
        }
        try fm.moveItem(at: tmpURL, to: primaryURL)
    }

    public func load() -> StateLoadResult {
        if let primary = try? decodeAndValidate(from: primaryURL) {
            return .loadedPrimary(primary)
        }
        if let backup = try? decodeAndValidate(from: backupURL) {
            return .recoveredFromBackup(backup)
        }
        return .missingOrCorrupt
    }

    private func decodeAndValidate(from url: URL) throws -> PersistedWorldState {
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(PersistedWorldState.self, from: data)
        guard decoded.schemaVersion == PersistedWorldState.currentSchemaVersion else {
            throw NSError(domain: "PortraitCore.StateStore", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Unsupported schema version \(decoded.schemaVersion)"
            ])
        }
        return decoded
    }
}
