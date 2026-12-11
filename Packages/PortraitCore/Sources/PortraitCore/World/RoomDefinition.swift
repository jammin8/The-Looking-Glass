/// Supported physical frame orientations for the 4:3 / 3:4 iPad display.
public enum FrameOrientationMode: String, Sendable, Codable, Equatable, CaseIterable {
    case autoFollowDevice
    case landscape4x3
    case portrait3x4
}

/// Year-round seasonal redecoration states for the permanent 3D Gothic Hall.
/// Taking the Winter Yule tree down reveals the permanent carved Gothic stone fireplace
/// and opens the hearthside oak floorboards for roaming companions.
public enum HallSeasonMode: String, Sendable, Codable, Equatable, CaseIterable {
    case autoCalendar
    case winterYule
    case springBlossom
    case summerGreen
    case autumnHarvest

    public func resolvedSeason(month: Int, day: Int, northernHemisphere: Bool = true) -> HallSeasonMode {
        guard self == .autoCalendar else { return self }
        if northernHemisphere {
            if month == 12 || month == 1 || month == 2 {
                return .winterYule
            } else if (3...5).contains(month) {
                return .springBlossom
            } else if (6...8).contains(month) {
                return .summerGreen
            }
            return .autumnHarvest
        } else {
            if (6...8).contains(month) {
                return .winterYule
            } else if (9...11).contains(month) {
                return .springBlossom
            } else if month == 12 || month == 1 || month == 2 {
                return .summerGreen
            }
            return .autumnHarvest
        }
    }

    public func resolvedSeason(
        at timestamp: PortraitTimestamp,
        utcOffsetSeconds: Int64 = 0,
        northernHemisphere: Bool = true
    ) -> HallSeasonMode {
        guard self == .autoCalendar else { return self }
        let localDate = CivilDate(timestamp: timestamp, utcOffsetSeconds: utcOffsetSeconds)
        return resolvedSeason(month: localDate.month, day: localDate.day, northernHemisphere: northernHemisphere)
    }

    /// Yule evergreen tree is dressed Dec 1 through Jan 6 (Twelfth Night);
    /// Jan 7 through Feb 29 stays in winter season with bare stone hearth dressing.
    public func isYuleTreeVisible(month: Int, day: Int) -> Bool {
        if self == .winterYule {
            return true
        }
        guard self == .autoCalendar else { return false }
        return month == 12 || (month == 1 && day <= 6)
    }
}

/// Declarative room definition allowing the app to host multiple selectable storybook sanctuaries
/// without duplicating dog rigs or motion assets.
public enum RoomStyleID: String, Sendable, Codable, Equatable, CaseIterable {
    /// Warm carved limestone hearth, burgundy velvet wingback, walnut shelves, cool twilight lancet window.
    case enchantedStoneHearth
    /// Vaulted mossy stone conservatory, climbing ivy, leaded gothic window, apothecary jars & cognac leather chair.
    case botanicalConservatory
    /// Airy cream lime-plaster cottage nook, honey oak, sunlit botanical window, sage floral chair & braided rug.
    case sunlitStorybookCottage
    /// Soaring candlelit stone hall with winter evergreen pines, glowing leaded mullions, celestial fresco & velvet settee.
    case candlelitWinterHall
}

public struct RoomDefinition: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let style: RoomStyleID
    public let title: String
    public let subtitle: String
    public let camera: SceneCamera
    public let graph: RoomGraph
    /// Ensures both dark-coated and light-coated companions have high-contrast hero resting grounds.
    public let hasLightGroundHeroSpot: Bool
    public let supportsSnowyOwlVisitor: Bool
    public let supportsDecemberTree: Bool

    public init(
        id: String,
        style: RoomStyleID,
        title: String,
        subtitle: String,
        camera: SceneCamera = .cottage,
        graph: RoomGraph = .cottageCornerNook,
        hasLightGroundHeroSpot: Bool = true,
        supportsSnowyOwlVisitor: Bool = true,
        supportsDecemberTree: Bool = true
    ) {
        self.id = id
        self.style = style
        self.title = title
        self.subtitle = subtitle
        self.camera = camera
        self.graph = graph
        self.hasLightGroundHeroSpot = hasLightGroundHeroSpot
        self.supportsSnowyOwlVisitor = supportsSnowyOwlVisitor
        self.supportsDecemberTree = supportsDecemberTree
    }

    public static let builtInRooms: [RoomDefinition] = [
        RoomDefinition(
            id: "stone-hearth",
            style: .enchantedStoneHearth,
            title: "Enchanted Stone Hearth",
            subtitle: "Carved limestone fireplace, Persian rug, crimson velvet wingback, walnut shelves, and tall leaded lancet window."
        ),
        RoomDefinition(
            id: "botanical-conservatory",
            style: .botanicalConservatory,
            title: "Botanical Stone Conservatory",
            subtitle: "Soaring vaulted mossy arches, climbing ivy, glowing leaded gothic window, glass terrariums, and cognac-leather chair."
        ),
        RoomDefinition(
            id: "sunlit-cottage",
            style: .sunlitStorybookCottage,
            title: "Sunlit Storybook Cottage",
            subtitle: "Warm limewashed plaster, honey-oak beams, sunlit hollyhock casement window, sage floral chair, and braided wool rug."
        ),
        RoomDefinition(
            id: "winter-hall",
            style: .candlelitWinterHall,
            title: "Candlelit Winter Hall",
            subtitle: "Towering candlelit evergreen pines, soaring winter-lit gothic mullions, celestial stone fresco, and warm oak glow."
        )
    ]

    public static func room(for style: RoomStyleID) -> RoomDefinition {
        builtInRooms.first { $0.style == style } ?? builtInRooms[0]
    }
}
