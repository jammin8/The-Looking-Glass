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

/// 3D world point in metres (Z-up, +Y into the room, +X screen-right), matching the Blender scene model.
public struct WorldPoint: Sendable, Codable, Equatable {
    public let x: Double
    public let y: Double
    public let z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }
}

/// Single-source-of-truth fixed perspective camera matching `docs/art-bible.md` §1.1.
public struct SceneCamera: Sendable, Codable, Equatable {
    public let heightM: Double
    public let focalMM: Double
    public let sensorWidthMM: Double
    public let sensorHeightMM: Double
    public let horizonY: Double
    public let referenceDepthM: Double

    public static let cottage = SceneCamera(
        heightM: 0.95,
        focalMM: 32.0,
        sensorWidthMM: 36.0,
        sensorHeightMM: 27.0,
        horizonY: 0.62305,
        referenceDepthM: 2.60
    )

    /// Vertical 3:4 framing (1536x2048) emphasizing the tall gothic window and soaring stone hearth hood.
    public static let cottagePortrait = SceneCamera(
        heightM: 0.95,
        focalMM: 26.0,
        sensorWidthMM: 27.0,
        sensorHeightMM: 36.0,
        horizonY: 0.565,
        referenceDepthM: 2.85
    )

    public init(
        heightM: Double,
        focalMM: Double,
        sensorWidthMM: Double,
        sensorHeightMM: Double,
        horizonY: Double,
        referenceDepthM: Double
    ) {
        self.heightM = heightM
        self.focalMM = focalMM
        self.sensorWidthMM = sensorWidthMM
        self.sensorHeightMM = sensorHeightMM
        self.horizonY = horizonY
        self.referenceDepthM = referenceDepthM
    }

    public func project(_ w: WorldPoint) -> ScenePoint {
        let safeY = max(0.25, w.y)
        let sx = 0.5 + (w.x / safeY) * (focalMM / sensorWidthMM)
        let sy = horizonY + ((w.z - heightM) / safeY) * (focalMM / sensorHeightMM)
        return ScenePoint(x: sx, y: sy)
    }

    public func depthScale(depthM: Double) -> Double {
        referenceDepthM / max(0.25, depthM)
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
    public let world: WorldPoint
    public let position: ScenePoint
    /// Depth scale factor (`referenceDepthM / world.y`; foreground = 1.0, window seat = 0.605).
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
        world: WorldPoint,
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
        self.world = world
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

    /// Camera-verified intimate corner nook layout (`docs/art-bible.md` §1.6).
    /// Every `(position, depthScale)` projects from `world` via `SceneCamera.cottage`.
    public static let cottageCornerNook = RoomGraph(spots: [
        RoomSpot(
            id: "hearth_rug_left",
            label: "Hearth Rug (Fireside)",
            world: WorldPoint(x: -1.15, y: 3.05, z: 0.0),
            position: ScenePoint(x: 0.165, y: 0.254),
            depthScale: 0.852,
            zOrder: 20,
            defaultFacing: .towardHearth,
            capacity: 2,
            allowedActivities: [.sleep, .rest, .warmByFire, .play],
            neighborIDs: ["hearth_rug_center", "armchair_cushion", "foreground_welcome"]
        ),
        RoomSpot(
            id: "hearth_rug_center",
            label: "Woven Rug Center",
            world: WorldPoint(x: -0.58, y: 2.80, z: 0.0),
            position: ScenePoint(x: 0.316, y: 0.221),
            depthScale: 0.929,
            zOrder: 22,
            defaultFacing: .towardViewer,
            capacity: 2,
            allowedActivities: [.rest, .play, .sniff, .sleep],
            neighborIDs: ["hearth_rug_left", "sunlit_floor", "foreground_welcome", "window_seat"]
        ),
        RoomSpot(
            id: "armchair_cushion",
            label: "Burgundy Wingback",
            world: WorldPoint(x: -0.183, y: 3.50, z: 0.48),
            position: ScenePoint(x: 0.454, y: 0.464),
            depthScale: 0.743,
            zOrder: 17,
            defaultFacing: .towardViewer,
            capacity: 1,
            allowedActivities: [.sleep, .rest, .warmByFire],
            neighborIDs: ["hearth_rug_left", "window_seat"]
        ),
        RoomSpot(
            id: "window_seat",
            label: "Arched Window Seat",
            world: WorldPoint(x: 1.09, y: 4.30, z: 0.52),
            position: ScenePoint(x: 0.725, y: 0.505),
            depthScale: 0.605,
            zOrder: 12,
            defaultFacing: .towardWindow,
            capacity: 2,
            allowedActivities: [.watchWindow, .rest, .sleep],
            neighborIDs: ["hearth_rug_center", "sunlit_floor", "armchair_cushion", "doorway_threshold"]
        ),
        RoomSpot(
            id: "sunlit_floor",
            label: "Sunlit Floorboards",
            world: WorldPoint(x: 0.80, y: 3.25, z: 0.0),
            position: ScenePoint(x: 0.719, y: 0.277),
            depthScale: 0.800,
            zOrder: 19,
            defaultFacing: .left,
            capacity: 2,
            allowedActivities: [.rest, .play, .sniff, .watchWindow],
            neighborIDs: ["hearth_rug_center", "window_seat", "foreground_welcome", "doorway_threshold"]
        ),
        RoomSpot(
            id: "foreground_welcome",
            label: "Foreground Hearth Edge",
            world: WorldPoint(x: 0.0, y: 2.60, z: 0.0),
            position: ScenePoint(x: 0.500, y: 0.190),
            depthScale: 1.000,
            zOrder: 26,
            defaultFacing: .towardViewer,
            capacity: 2,
            allowedActivities: [.foregroundGreet, .rest, .sniff],
            neighborIDs: ["hearth_rug_left", "hearth_rug_center", "sunlit_floor"]
        ),
        RoomSpot(
            id: "doorway_threshold",
            label: "Cottage Archway",
            world: WorldPoint(x: 1.45, y: 3.70, z: 0.0),
            position: ScenePoint(x: 0.848, y: 0.319),
            depthScale: 0.703,
            zOrder: 16,
            defaultFacing: .left,
            capacity: 1,
            allowedActivities: [.sniff, .rest],
            neighborIDs: ["window_seat", "sunlit_floor", "garden_offscreen"]
        ),
        RoomSpot(
            id: "garden_offscreen",
            label: "Beyond the Archway",
            world: WorldPoint(x: 2.45, y: 3.70, z: 0.0),
            position: ScenePoint(x: 1.089, y: 0.319),
            depthScale: 0.703,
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
