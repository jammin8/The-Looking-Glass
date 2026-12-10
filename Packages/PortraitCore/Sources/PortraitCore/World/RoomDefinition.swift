/// Supported physical frame orientations for the 4:3 / 3:4 iPad display.
public enum FrameOrientationMode: String, Sendable, Codable, Equatable, CaseIterable {
    case autoFollowDevice
    case landscape4x3
    case portrait3x4
}

/// Declarative room definition allowing the app to host multiple selectable storybook sanctuaries
/// without duplicating dog rigs or motion assets.
public enum RoomStyleID: String, Sendable, Codable, Equatable, CaseIterable {
    /// Warm carved limestone hearth, burgundy velvet wingback, walnut shelves, cool twilight lancet window.
    case enchantedStoneHearth
    /// Airy cream lime-plaster cottage nook, honey oak, sunlit botanical window, cream sheepskin rug.
    case sunlitStorybookCottage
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
            subtitle: "Carved limestone fireplace, cream sheepskin rug, burgundy velvet wingback, and a tall leaded lancet window looking out over misty hills."
        ),
        RoomDefinition(
            id: "sunlit-cottage",
            style: .sunlitStorybookCottage,
            title: "Sunlit Storybook Cottage",
            subtitle: "Warm parchment plaster, honey oak boards, sunlit botanical window seat, and airy storybook warmth all day long."
        )
    ]

    public static func room(for style: RoomStyleID) -> RoomDefinition {
        builtInRooms.first { $0.style == style } ?? builtInRooms[0]
    }
}
