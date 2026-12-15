import Foundation

public enum CanineSizeClass: String, Sendable, Codable, Equatable, CaseIterable {
    case small
    case medium
    case large
}

public struct CompanionManifest: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let sizeClass: CanineSizeClass
    public let withersHeightMeters: Double
    public let preferredAnchorIDs: [String]
    public let darkCoatSpecularBoost: Double

    public init(
        id: String,
        sizeClass: CanineSizeClass = .medium,
        withersHeightMeters: Double = 0.52,
        preferredAnchorIDs: [String] = ["daybed", "hearth_apron", "window_seat", "persian_rug"],
        darkCoatSpecularBoost: Double = 0.85
    ) {
        self.id = id
        self.sizeClass = sizeClass
        self.withersHeightMeters = max(0.18, min(0.95, withersHeightMeters))
        self.preferredAnchorIDs = preferredAnchorIDs
        self.darkCoatSpecularBoost = max(0.0, min(1.5, darkCoatSpecularBoost))
    }
}

public struct SurfacePresenceTrace: Sendable, Codable, Equatable {
    public let anchorID: String
    public var cushionDent: Double
    public var warmthLevel: Double
    public var lastOccupiedByDogID: String?
    public var lastUpdatedUnixSeconds: Int64

    public init(
        anchorID: String,
        cushionDent: Double = 0.0,
        warmthLevel: Double = 0.0,
        lastOccupiedByDogID: String? = nil,
        lastUpdatedUnixSeconds: Int64 = 0
    ) {
        self.anchorID = anchorID
        self.cushionDent = cushionDent
        self.warmthLevel = warmthLevel
        self.lastOccupiedByDogID = lastOccupiedByDogID
        self.lastUpdatedUnixSeconds = lastUpdatedUnixSeconds
    }
}

public struct CanineMicroCue: Sendable, Codable, Equatable {
    public var directGazeStrength: Double
    public var sighExhalePulse: Double
    public var earSwivelAzimuth: Double

    public static let neutral = CanineMicroCue(directGazeStrength: 0, sighExhalePulse: 0, earSwivelAzimuth: 0)
}

public struct CoordinatedDogState: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public var anchorID: String
    public var positionX: Double
    public var positionY: Double
    public var axialDepthM: Double
    public var isInHall: Bool
    public var isInTransit: Bool
    public var targetAnchorID: String?
    public var microCue: CanineMicroCue
}

public struct MultiDogPresenceCoordinator: Sendable, Codable, Equatable {
    public static let minimumSpacingMeters: Double = 0.60
    public static let maxDogsVisibleInHall: Int = 2

    public let manifests: [CompanionManifest]
    public private(set) var dogs: [CoordinatedDogState]
    public private(set) var traces: [String: SurfacePresenceTrace]
    private var anchorPositions: [String: (x: Double, y: Double, depthM: Double, isCushion: Bool)]

    private enum CodingKeys: String, CodingKey {
        case manifests, dogs, traces
    }

    public init(
        manifests: [CompanionManifest],
        anchorCoordinates: [String: [Double]] = MultiDogPresenceCoordinator.defaultOctagonalAnchors,
        initialTimestamp: PortraitTimestamp = PortraitTimestamp(unixSeconds: 0)
    ) {
        self.manifests = manifests
        var parsed: [String: (x: Double, y: Double, depthM: Double, isCushion: Bool)] = [:]
        for (k, v) in anchorCoordinates where v.count >= 3 {
            let isCush = k.contains("daybed") || k.contains("chaise") || k.contains("chair")
            parsed[k] = (v[0], v[1], v[2], isCush)
        }
        self.anchorPositions = parsed
        self.traces = [:]
        self.dogs = []

        var usedAnchors = Set<String>()
        var inHallCount = 0
        for m in manifests {
            let canEnterHall = inHallCount < Self.maxDogsVisibleInHall
            let chosen = Self.pickInitialAnchor(
                for: m,
                inHall: canEnterHall,
                used: usedAnchors,
                anchors: parsed
            )
            usedAnchors.insert(chosen)
            if canEnterHall { inHallCount += 1 }
            let coords = parsed[chosen] ?? (0.0, 0.0, 5.0, false)
            dogs.append(CoordinatedDogState(
                id: m.id,
                anchorID: chosen,
                positionX: coords.x,
                positionY: coords.y,
                axialDepthM: coords.depthM,
                isInHall: canEnterHall,
                isInTransit: false,
                targetAnchorID: nil,
                microCue: .neutral
            ))
            if canEnterHall {
                traces[chosen] = SurfacePresenceTrace(
                    anchorID: chosen,
                    cushionDent: coords.isCushion ? 0.65 : 0.0,
                    warmthLevel: 0.75,
                    lastOccupiedByDogID: m.id,
                    lastUpdatedUnixSeconds: initialTimestamp.unixSeconds
                )
            }
        }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.manifests = try c.decode([CompanionManifest].self, forKey: .manifests)
        self.dogs = try c.decode([CoordinatedDogState].self, forKey: .dogs)
        self.traces = try c.decode([String: SurfacePresenceTrace].self, forKey: .traces)
        var parsed: [String: (x: Double, y: Double, depthM: Double, isCushion: Bool)] = [:]
        for (k, v) in Self.defaultOctagonalAnchors where v.count >= 3 {
            parsed[k] = (v[0], v[1], v[2], k.contains("daybed") || k.contains("chaise") || k.contains("chair"))
        }
        self.anchorPositions = parsed
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(manifests, forKey: .manifests)
        try c.encode(dogs, forKey: .dogs)
        try c.encode(traces, forKey: .traces)
    }

    public static func == (lhs: MultiDogPresenceCoordinator, rhs: MultiDogPresenceCoordinator) -> Bool {
        lhs.manifests == rhs.manifests && lhs.dogs == rhs.dogs && lhs.traces == rhs.traces
    }

    public static let defaultOctagonalAnchors: [String: [Double]] = [
        "daybed": [0.68, -2.72, 2.55],
        "persian_rug": [-0.55, -1.85, 3.15],
        "window_seat": [-2.65, 2.35, 7.65],
        "hearth_apron": [2.58, 2.57, 8.15],
        "corridor_offstage": [4.60, 19.60, 25.0]
    ]

    private static func pickInitialAnchor(
        for manifest: CompanionManifest,
        inHall: Bool,
        used: Set<String>,
        anchors: [String: (x: Double, y: Double, depthM: Double, isCushion: Bool)]
    ) -> String {
        guard inHall else { return "corridor_offstage" }
        for pref in manifest.preferredAnchorIDs where pref != "corridor_offstage" && !used.contains(pref) && anchors[pref] != nil {
            return pref
        }
        for key in anchors.keys.sorted() where key != "corridor_offstage" && !used.contains(key) {
            return key
        }
        return "persian_rug"
    }

    public mutating func step(at now: PortraitTimestamp, dtSeconds: Double) {
        let dt = max(0.0, min(60.0, dtSeconds))
        let occupiedByAnchor: [String: String] = Dictionary(
            uniqueKeysWithValues: dogs.filter { $0.isInHall && !$0.isInTransit }.map { ($0.anchorID, $0.id) }
        )

        let allAnchorIDs = Set(traces.keys).union(occupiedByAnchor.keys)
        for aid in allAnchorIDs {
            let info = anchorPositions[aid] ?? (0, 0, 5, false)
            var tr = traces[aid] ?? SurfacePresenceTrace(anchorID: aid, lastUpdatedUnixSeconds: now.unixSeconds)
            if let occupant = occupiedByAnchor[aid] {
                if info.isCushion {
                    tr.cushionDent = min(1.0, tr.cushionDent + dt / 20.0)
                }
                tr.warmthLevel = min(1.0, tr.warmthLevel + dt / 45.0)
                tr.lastOccupiedByDogID = occupant
            } else {
                tr.cushionDent *= exp(-dt / 330.0)
                tr.warmthLevel *= exp(-dt / 480.0)
                if tr.cushionDent < 0.004 { tr.cushionDent = 0.0 }
                if tr.warmthLevel < 0.004 { tr.warmthLevel = 0.0 }
            }
            tr.lastUpdatedUnixSeconds = now.unixSeconds
            traces[aid] = tr
        }

        let movingDog = dogs.first { $0.isInHall && $0.isInTransit }
        for i in dogs.indices {
            var cue = CanineMicroCue.neutral
            if let mover = movingDog, mover.id != dogs[i].id, dogs[i].isInHall {
                let dx = mover.positionX - dogs[i].positionX
                cue.earSwivelAzimuth = max(-1.0, min(1.0, dx / 2.5))
            } else if dogs[i].isInHall && !dogs[i].isInTransit {
                let period: Int64 = 420 + Int64(i * 97)
                let phase = Double((now.unixSeconds + Int64(i * 131)) % period)
                if phase >= 0 && phase < 3.6 {
                    let u = phase / 3.6
                    cue.directGazeStrength = sin(u * .pi)
                    cue.sighExhalePulse = u > 0.62 ? sin(((u - 0.62) / 0.38) * .pi) : 0.0
                }
            }
            dogs[i].microCue = cue
        }
    }

    @discardableResult
    public mutating func requestMove(dogID: String, to targetAnchorID: String) -> Bool {
        guard let idx = dogs.firstIndex(where: { $0.id == dogID }),
              let dest = anchorPositions[targetAnchorID] else { return false }

        let anotherInTransit = dogs.contains { $0.id != dogID && $0.isInTransit }
        guard !anotherInTransit else { return false }

        let destIsHall = (targetAnchorID != "corridor_offstage")
        if destIsHall {
            let otherInHallCount = dogs.filter { $0.id != dogID && $0.isInHall }.count
            guard otherInHallCount < Self.maxDogsVisibleInHall else { return false }

            for other in dogs where other.id != dogID && other.isInHall {
                if other.anchorID == targetAnchorID || other.targetAnchorID == targetAnchorID {
                    return false
                }
                let dist = hypot(dest.x - other.positionX, dest.y - other.positionY)
                if dist < Self.minimumSpacingMeters {
                    return false
                }
            }
        }

        dogs[idx].isInTransit = true
        dogs[idx].targetAnchorID = targetAnchorID
        return true
    }

    public mutating func completeMove(dogID: String) {
        guard let idx = dogs.firstIndex(where: { $0.id == dogID }),
              let target = dogs[idx].targetAnchorID,
              let dest = anchorPositions[target] else { return }
        dogs[idx].anchorID = target
        dogs[idx].positionX = dest.x
        dogs[idx].positionY = dest.y
        dogs[idx].axialDepthM = dest.depthM
        dogs[idx].isInHall = (target != "corridor_offstage")
        dogs[idx].isInTransit = false
        dogs[idx].targetAnchorID = nil
    }

    public func recommendedNextAnchor(for dogID: String) -> String? {
        guard let dog = dogs.first(where: { $0.id == dogID }),
              let manifest = manifests.first(where: { $0.id == dogID }) else { return nil }

        var bestID: String? = nil
        var bestScore = -Double.infinity
        for (aid, pos) in anchorPositions where aid != "corridor_offstage" && aid != dog.anchorID {
            let blocked = dogs.contains { other in
                guard other.id != dogID && other.isInHall else { return false }
                if other.anchorID == aid || other.targetAnchorID == aid { return true }
                return hypot(pos.x - other.positionX, pos.y - other.positionY) < Self.minimumSpacingMeters
            }
            if blocked { continue }

            var score = manifest.preferredAnchorIDs.contains(aid) ? 1.0 : 0.4
            if let tr = traces[aid], tr.warmthLevel > 0.15, tr.lastOccupiedByDogID != dogID {
                score += tr.warmthLevel * 1.45
            }
            if score > bestScore {
                bestScore = score
                bestID = aid
            }
        }
        return bestID
    }

    public var depthSortedHallDogs: [CoordinatedDogState] {
        dogs.filter(\.isInHall).sorted { $0.axialDepthM > $1.axialDepthM }
    }
}
