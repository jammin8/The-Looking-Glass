/// Normalized 2D scene point in the fixed 4:3 intimate corner nook composition.
/// `x`: 0.0 (left) ... 1.0 (right); `y`: 0.0 (bottom/foreground) ... 1.0 (top/background).
public struct ScenePoint: Sendable, Codable, Equatable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: ScenePoint) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

public enum FacingDirection: String, Sendable, Codable, Equatable {
    case left
    case right
    case towardViewer
    case towardWindow
    case towardHearth
}

public enum SpotActivityTag: String, Sendable, Codable, Equatable, Hashable {
    case rest
    case sleep
    case watchWindow
    case warmByFire
    case play
    case sniff
    case offscreenSanctuary
    case foregroundGreet
}

public struct RoomSpot: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let position: ScenePoint
    /// Depth scale factor (foreground ~1.0, mid-room ~0.82, window seat ~0.76).
    public let depthScale: Double
    public let zOrder: Int
    public let defaultFacing: FacingDirection
    public let capacity: Int
    public let allowedActivities: [SpotActivityTag]
    public let neighborIDs: [String]
    public let isOffscreen: Bool

    public init(
        id: String,
        label: String,
        position: ScenePoint,
        depthScale: Double,
        zOrder: Int,
        defaultFacing: FacingDirection,
        capacity: Int,
        allowedActivities: [SpotActivityTag],
        neighborIDs: [String],
        isOffscreen: Bool = false
    ) {
        self.id = id
        self.label = label
        self.position = position
        self.depthScale = depthScale
        self.zOrder = zOrder
        self.defaultFacing = defaultFacing
        self.capacity = capacity
        self.allowedActivities = allowedActivities
        self.neighborIDs = neighborIDs
        self.isOffscreen = isOffscreen
    }
}

/// Fixed navigation graph for the intimate English cottage corner nook.
/// Includes hearth rug, fireside cushion, deep arched window seat, sunlit floorboards,
/// foreground welcome patch, and an archway doorway exit so off-screen dogs "go somewhere."
public struct RoomGraph: Sendable, Codable, Equatable {
    public let spots: [RoomSpot]

    public init(spots: [RoomSpot]) {
        self.spots = spots
    }

    public func spot(id: String) -> RoomSpot? {
        spots.first { $0.id == id }
    }

    /// Breadth-first shortest path between two spots. Deterministic ordering via `neighborIDs` array order.
    public func shortestPath(from startID: String, to goalID: String) -> [String]? {
        if startID == goalID { return [startID] }
        guard spot(id: startID) != nil, spot(id: goalID) != nil else { return nil }

        var visited: [String] = [startID]
        var queue: [[String]] = [[startID]]
        var head = 0

        while head < queue.count {
            let path = queue[head]
            head += 1
            guard let currentID = path.last, let current = spot(id: currentID) else { continue }
            for nextID in current.neighborIDs {
                if nextID == goalID {
                    return path + [nextID]
                }
                if !visited.contains(nextID) {
                    visited.append(nextID)
                    queue.append(path + [nextID])
                }
            }
        }
        return nil
    }

    /// Default intimate corner nook layout respecting 10–15% mat-safe margins on a 6.3×4.7" display.
    public static let cottageCornerNook = RoomGraph(spots: [
        RoomSpot(
            id: "hearth_rug_left",
            label: "Hearth Rug (Fireside)",
            position: ScenePoint(x: 0.28, y: 0.30),
            depthScale: 0.94,
            zOrder: 20,
            defaultFacing: .towardHearth,
            capacity: 2,
            allowedActivities: [.sleep, .rest, .warmByFire, .play],
            neighborIDs: ["hearth_rug_center", "armchair_cushion", "foreground_welcome"]
        ),
        RoomSpot(
            id: "hearth_rug_center",
            label: "Woven Rug Center",
            position: ScenePoint(x: 0.46, y: 0.27),
            depthScale: 0.96,
            zOrder: 22,
            defaultFacing: .towardViewer,
            capacity: 2,
            allowedActivities: [.rest, .play, .sniff, .sleep],
            neighborIDs: ["hearth_rug_left", "sunlit_floor", "foreground_welcome", "window_seat"]
        ),
        RoomSpot(
            id: "armchair_cushion",
            label: "Fireside Cushion",
            position: ScenePoint(x: 0.20, y: 0.44),
            depthScale: 0.84,
            zOrder: 14,
            defaultFacing: .right,
            capacity: 1,
            allowedActivities: [.sleep, .rest, .warmByFire],
            neighborIDs: ["hearth_rug_left", "window_seat"]
        ),
        RoomSpot(
            id: "window_seat",
            label: "Arched Window Seat",
            position: ScenePoint(x: 0.72, y: 0.46),
            depthScale: 0.80,
            zOrder: 12,
            defaultFacing: .towardWindow,
            capacity: 2,
            allowedActivities: [.watchWindow, .rest, .sleep],
            neighborIDs: ["hearth_rug_center", "sunlit_floor", "armchair_cushion", "doorway_threshold"]
        ),
        RoomSpot(
            id: "sunlit_floor",
            label: "Sunlit Floorboards",
            position: ScenePoint(x: 0.66, y: 0.29),
            depthScale: 0.92,
            zOrder: 21,
            defaultFacing: .left,
            capacity: 2,
            allowedActivities: [.rest, .play, .sniff, .watchWindow],
            neighborIDs: ["hearth_rug_center", "window_seat", "foreground_welcome", "doorway_threshold"]
        ),
        RoomSpot(
            id: "foreground_welcome",
            label: "Foreground Hearth Edge",
            position: ScenePoint(x: 0.50, y: 0.19),
            depthScale: 1.0,
            zOrder: 26,
            defaultFacing: .towardViewer,
            capacity: 2,
            allowedActivities: [.foregroundGreet, .rest, .sniff],
            neighborIDs: ["hearth_rug_left", "hearth_rug_center", "sunlit_floor"]
        ),
        RoomSpot(
            id: "doorway_threshold",
            label: "Cottage Archway",
            position: ScenePoint(x: 0.86, y: 0.36),
            depthScale: 0.85,
            zOrder: 16,
            defaultFacing: .left,
            capacity: 1,
            allowedActivities: [.sniff, .rest],
            neighborIDs: ["window_seat", "sunlit_floor", "garden_offscreen"]
        ),
        RoomSpot(
            id: "garden_offscreen",
            label: "Beyond the Archway",
            position: ScenePoint(x: 1.08, y: 0.38),
            depthScale: 0.82,
            zOrder: 10,
            defaultFacing: .left,
            capacity: 2,
            allowedActivities: [.offscreenSanctuary],
            neighborIDs: ["doorway_threshold"],
            isOffscreen: true
        )
    ])
}

/// Tracks spot occupancy & destination reservations so dogs never overlap illegally.
public struct SpotReservationTable: Sendable, Codable, Equatable {
    /// Ordered array of `(dogID, spotID)` pairs for deterministic serialization (no unordered Dict iteration).
    public struct Entry: Sendable, Codable, Equatable {
        public let dogID: String
        public let spotID: String

        public init(dogID: String, spotID: String) {
            self.dogID = dogID
            self.spotID = spotID
        }
    }

    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public func occupants(of spotID: String) -> [String] {
        entries.filter { $0.spotID == spotID }.map(\.dogID)
    }

    public func reservedSpot(for dogID: String) -> String? {
        entries.first { $0.dogID == dogID }?.spotID
    }

    public func canReserve(spotID: String, for dogID: String, in graph: RoomGraph) -> Bool {
        guard let spot = graph.spot(id: spotID) else { return false }
        let current = occupants(of: spotID)
        if current.contains(dogID) { return true }
        return current.count < spot.capacity
    }

    @discardableResult
    public mutating func reserve(spotID: String, for dogID: String, in graph: RoomGraph) -> Bool {
        guard canReserve(spotID: spotID, for: dogID, in: graph) else { return false }
        entries.removeAll { $0.dogID == dogID }
        entries.append(Entry(dogID: dogID, spotID: spotID))
        return true
    }

    public mutating func release(dogID: String) {
        entries.removeAll { $0.dogID == dogID }
    }

    /// Validates that no spot exceeds its declared capacity.
    public func hasCapacityViolation(in graph: RoomGraph) -> Bool {
        for spot in graph.spots {
            if occupants(of: spot.id).count > spot.capacity {
                return true
            }
        }
        return false
    }
}
