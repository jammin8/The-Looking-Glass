import Foundation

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

        if fm.fileExists(atPath: primaryURL.path),
           (try? decodeAndValidate(from: primaryURL)) != nil,
           let existing = try? Data(contentsOf: primaryURL) {
            try existing.write(to: backupURL, options: .atomic)
        }
        try data.write(to: primaryURL, options: .atomic)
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
