/// Legal character pose/activity states.
/// Transitions are strictly checked by `PoseTransitionGraph` so characters never teleport or hard-cut.
public enum PoseState: String, Sendable, Codable, Equatable, CaseIterable, Hashable {
    case sleeping
    case lyingAwake
    case sitting
    case standing
    case walking
    case stretching
    case yawning
    case sniffing
    case watchingWindow
    case playing
    case offscreen
}

/// Authoritative legal transition graph (A03 / A04 invariant).
public enum PoseTransitionGraph {
    public static func allowedNextStates(from state: PoseState) -> [PoseState] {
        switch state {
        case .sleeping:
            return [.sleeping, .lyingAwake]
        case .lyingAwake:
            return [.lyingAwake, .sleeping, .yawning, .sitting, .standing]
        case .yawning:
            return [.lyingAwake, .sitting, .standing]
        case .sitting:
            return [.sitting, .lyingAwake, .yawning, .standing, .watchingWindow]
        case .watchingWindow:
            return [.watchingWindow, .sitting, .standing]
        case .standing:
            return [.standing, .sitting, .lyingAwake, .stretching, .sniffing, .walking, .playing, .watchingWindow, .offscreen]
        case .stretching:
            return [.standing, .walking, .lyingAwake]
        case .sniffing:
            return [.sniffing, .standing, .walking, .playing]
        case .walking:
            return [.walking, .standing, .offscreen]
        case .playing:
            return [.playing, .standing, .sniffing]
        case .offscreen:
            return [.offscreen, .walking, .standing]
        }
    }

    public static func isLegalTransition(from: PoseState, to: PoseState) -> Bool {
        allowedNextStates(from: from).contains(to)
    }

    /// Returns the immediate next legal step toward a desired target pose (multi-step safe).
    public static func nextLegalStep(from current: PoseState, toward goal: PoseState) -> PoseState {
        if isLegalTransition(from: current, to: goal) {
            return goal
        }
        switch current {
        case .sleeping:
            return .lyingAwake
        case .lyingAwake:
            return .standing
        case .yawning:
            return .standing
        case .sitting, .watchingWindow:
            return .standing
        case .stretching, .sniffing, .playing:
            return .standing
        case .walking:
            return .standing
        case .offscreen:
            return .walking
        case .standing:
            return goal == .sleeping ? .lyingAwake : .standing
        }
    }
}

public struct DogTemperament: Sendable, Codable, Equatable {
    public let curiosity: Double    // 0.0...1.0
    public let sociability: Double  // 0.0...1.0
    public let playfulness: Double  // 0.0...1.0
    public let restfulness: Double  // 0.0...1.0

    public init(curiosity: Double, sociability: Double, playfulness: Double, restfulness: Double) {
        self.curiosity = max(0.0, min(1.0, curiosity))
        self.sociability = max(0.0, min(1.0, sociability))
        self.playfulness = max(0.0, min(1.0, playfulness))
        self.restfulness = max(0.0, min(1.0, restfulness))
    }
}

public struct DogProfile: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let assetID: String
    public let temperament: DogTemperament
    public let preferredSpotIDs: [String]
    public let walkSpeedUnitsPerSecond: Double

    public init(
        id: String,
        displayName: String,
        assetID: String,
        temperament: DogTemperament,
        preferredSpotIDs: [String],
        walkSpeedUnitsPerSecond: Double = 0.085
    ) {
        self.id = id
        self.displayName = displayName
        self.assetID = assetID
        self.temperament = temperament
        self.preferredSpotIDs = preferredSpotIDs
        self.walkSpeedUnitsPerSecond = walkSpeedUnitsPerSecond
    }

    /// Neutral, original placeholder demo dogs for the public repository & App Store demo portrait.
    public static let demoTrio: [DogProfile] = [
        DogProfile(
            id: "demo-dog-1",
            displayName: "Bramble",
            assetID: "demo-terrier",
            temperament: DogTemperament(curiosity: 0.80, sociability: 0.72, playfulness: 0.78, restfulness: 0.45),
            preferredSpotIDs: ["window_seat", "sunlit_floor", "foreground_welcome"]
        ),
        DogProfile(
            id: "demo-dog-2",
            displayName: "Clover",
            assetID: "demo-spaniel",
            temperament: DogTemperament(curiosity: 0.55, sociability: 0.85, playfulness: 0.50, restfulness: 0.75),
            preferredSpotIDs: ["hearth_rug_left", "armchair_cushion", "hearth_rug_center"]
        ),
        DogProfile(
            id: "demo-dog-3",
            displayName: "Thistle",
            assetID: "demo-hound",
            temperament: DogTemperament(curiosity: 0.65, sociability: 0.60, playfulness: 0.42, restfulness: 0.82),
            preferredSpotIDs: ["hearth_rug_center", "hearth_rug_left", "doorway_threshold"]
        )
    ]
}

public struct DogState: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public var currentSpotID: String
    public var targetSpotID: String?
    public var pathRemaining: [String]
    public var pose: PoseState
    public var desiredPose: PoseState
    public var facing: FacingDirection
    public var energy: Double // 0.0 (sleepy) ... 1.0 (fresh)
    public var socialNeed: Double // 0.0 ... 1.0
    public var nextDecisionTime: PortraitTimestamp
    public var enteredPoseAt: PortraitTimestamp
    public var offscreenSince: PortraitTimestamp?
    /// Optional subtle look-at bias toward viewer [-1...1], fades back to 0 automatically.
    public var viewerGlanceBias: Double
    public var viewerGlanceUntil: PortraitTimestamp?
    public var recentPoses: [PoseState]

    public init(
        id: String,
        currentSpotID: String,
        pose: PoseState,
        facing: FacingDirection,
        energy: Double,
        socialNeed: Double,
        now: PortraitTimestamp,
        nextDecisionDelaySeconds: Int64
    ) {
        self.id = id
        self.currentSpotID = currentSpotID
        self.targetSpotID = nil
        self.pathRemaining = []
        self.pose = pose
        self.desiredPose = pose
        self.facing = facing
        self.energy = energy
        self.socialNeed = socialNeed
        self.nextDecisionTime = now.adding(seconds: nextDecisionDelaySeconds)
        self.enteredPoseAt = now
        self.offscreenSince = (pose == .offscreen) ? now : nil
        self.viewerGlanceBias = 0.0
        self.viewerGlanceUntil = nil
        self.recentPoses = [pose]
    }
}

/// Small bounded persisted state for lived-in room traces (aftermath, blanket, toy).
public struct PropsState: Sendable, Codable, Equatable {
    public var hearthBlanketRumpled: Bool
    public var toySpotID: String
    public var activeAftermathTrace: AftermathTraceKind?
    public var aftermathExpiresAt: PortraitTimestamp?
    public var morningGreetingDoneDayEpoch: Int64?

    public init(
        hearthBlanketRumpled: Bool = false,
        toySpotID: String = "hearth_rug_center",
        activeAftermathTrace: AftermathTraceKind? = nil,
        aftermathExpiresAt: PortraitTimestamp? = nil,
        morningGreetingDoneDayEpoch: Int64? = nil
    ) {
        self.hearthBlanketRumpled = hearthBlanketRumpled
        self.toySpotID = toySpotID
        self.activeAftermathTrace = activeAftermathTrace
        self.aftermathExpiresAt = aftermathExpiresAt
        self.morningGreetingDoneDayEpoch = morningGreetingDoneDayEpoch
    }
}

public enum ThermalLevel: Int, Sendable, Codable, Equatable, Comparable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public static func < (lhs: ThermalLevel, rhs: ThermalLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Complete, pure render draw-list description emitted by `WorldEngine` for the Metal compositor.
public struct RenderSnapshot: Sendable, Codable, Equatable {
    public struct DogRenderItem: Sendable, Codable, Equatable {
        public let dogID: String
        public let assetID: String
        public let spotID: String
        public let position: ScenePoint
        public let depthScale: Double
        public let zOrder: Int
        public let pose: PoseState
        public let facing: FacingDirection
        public let viewerGlanceBias: Double
        public let isVisible: Bool
    }

    public let timestamp: PortraitTimestamp
    public let season: Season
    public let sky: SkySnapshot
    public let weather: WeatherState
    public let lighting: LightingWeights
    public let mantelClockTrusted: Bool
    public let targetFPS: Int
    public let poseUpdateHz: Int
    public let dogs: [DogRenderItem]
    public let props: PropsState
    public let activeRareEvent: ActiveRareEvent?
    public let spectralIntensity: Double
}

/// Non-sensitive aggregate counters used for diagnostics and A04/A08 verification.
public struct SimulationDiagnostics: Sendable, Codable, Equatable {
    public var totalTransitions: Int = 0
    public var illegalTransitionAttempts: Int = 0
    public var socialInteractionsAccepted: Int = 0
    public var sensorReactionsTriggered: Int = 0
    public var rareEventsFired: Int = 0
    public var poseCounts: [String: Int] = [:]

    public init() {}

    public mutating func recordPose(_ pose: PoseState) {
        totalTransitions += 1
        poseCounts[pose.rawValue, default: 0] += 1
    }
}

/// Pure, interruptible discrete-event world simulation engine.
/// Evaluates decisions only at `nextDecisionTime` or upon an accepted `WorldObservation`.
public struct WorldEngine: Sendable {
    public let worldSeed: UInt64
    public private(set) var room: RoomGraph
    public let profiles: [DogProfile]
    public private(set) var almanac: Almanac
    public let rareScheduler: RareEventScheduler
    public let maxOffscreenSeconds: Int64

    public private(set) var rng: SplitMix64
    public private(set) var clockGuard: ClockSanityGuard
    public private(set) var dogs: [DogState]
    public private(set) var reservations: SpotReservationTable
    public private(set) var props: PropsState
    public private(set) var ledger: EventConsumptionLedger
    public private(set) var debouncer: ObservationDebouncer
    public private(set) var activeRareEvent: ActiveRareEvent?
    public private(set) var liveWeather: LiveWeatherSnapshot?
    public private(set) var diagnostics: SimulationDiagnostics

    public private(set) var continuousPresenceSeconds: Int64
    public private(set) var lastPresenceMonotonicSeconds: Int64?

    public init(
        worldSeed: UInt64 = 0x5448_454C_474C_4153,
        room: RoomGraph = .cottageCornerNook,
        profiles: [DogProfile] = DogProfile.demoTrio,
        location: CoarseLocation = .fictionalStorybookDefault,
        nightDim: NightDimSchedule = .defaultOvernight,
        initialWallClock: PortraitTimestamp = PortraitTimestamp(unixSeconds: 1_765_324_800), // 2025-12-10 00:00Z
        initialMonotonicSeconds: Int64 = 0,
        maxEnabledTier: SensorPrivacyTier = .tier1AmbientAndKnock,
        maxOffscreenSeconds: Int64 = 1800
    ) {
        self.worldSeed = worldSeed
        self.room = room
        self.profiles = profiles
        self.almanac = Almanac(worldSeed: worldSeed, location: location, nightDim: nightDim)
        self.rareScheduler = RareEventScheduler(worldSeed: worldSeed)
        self.maxOffscreenSeconds = maxOffscreenSeconds

        var rng = SplitMix64(seed: worldSeed ^ 0xA5A5_5A5A_1234_5678)
        let guardClock = ClockSanityGuard(
            initialCheckpoint: initialWallClock,
            initialMonotonicSeconds: initialMonotonicSeconds
        )
        let now = guardClock.lastTrustedCheckpoint

        var reservations = SpotReservationTable()
        var initialDogs: [DogState] = []
        let fallbackSpotID = room.spots.first?.id ?? "hearth_rug_center"

        for (idx, profile) in profiles.enumerated() {
            var chosenSpotID = fallbackSpotID
            for pref in profile.preferredSpotIDs {
                if reservations.canReserve(spotID: pref, for: profile.id, in: room) {
                    chosenSpotID = pref
                    break
                }
            }
            if !reservations.reserve(spotID: chosenSpotID, for: profile.id, in: room) {
                for spot in room.spots where reservations.canReserve(spotID: spot.id, for: profile.id, in: room) {
                    chosenSpotID = spot.id
                    reservations.reserve(spotID: chosenSpotID, for: profile.id, in: room)
                    break
                }
            }
            let spot = room.spot(id: chosenSpotID)
            let initialPose: PoseState = (idx % 2 == 0) ? .lyingAwake : .sleeping
            let stagger = Int64(25 + idx * 40 + rng.nextInt(in: 0...45))
            let dog = DogState(
                id: profile.id,
                currentSpotID: chosenSpotID,
                pose: initialPose,
                facing: spot?.defaultFacing ?? .towardViewer,
                energy: 0.45 + 0.15 * Double(idx),
                socialNeed: 0.35 + 0.1 * Double(idx),
                now: now,
                nextDecisionDelaySeconds: stagger
            )
            initialDogs.append(dog)
        }

        self.rng = rng
        self.clockGuard = guardClock
        self.dogs = initialDogs
        self.reservations = reservations
        self.props = PropsState()
        self.ledger = EventConsumptionLedger()
        self.debouncer = ObservationDebouncer(maxEnabledTier: maxEnabledTier)
        self.activeRareEvent = nil
        self.liveWeather = nil
        self.diagnostics = SimulationDiagnostics()
        self.continuousPresenceSeconds = 0
        self.lastPresenceMonotonicSeconds = nil
    }

    /// Earliest timestamp when any dog needs its next discrete-event evaluation.
    public var nextScheduledDecisionTime: PortraitTimestamp {
        dogs.map(\.nextDecisionTime).min() ?? clockGuard.lastTrustedCheckpoint.adding(seconds: 60)
    }

    public mutating func setLiveWeather(_ snapshot: LiveWeatherSnapshot?) {
        liveWeather = snapshot
    }

    public mutating func setMaxSensorTier(_ tier: SensorPrivacyTier) {
        debouncer.maxEnabledTier = tier
    }

    /// Updates coarse location (including DST UTC offset) in place without resetting dogs,
    /// props, RNG state, or the rare-event consumption ledger.
    public mutating func updateLocation(_ location: CoarseLocation) {
        almanac = Almanac(worldSeed: worldSeed, location: location, nightDim: almanac.nightDim)
    }

    /// Updates the UTC timezone offset in place (e.g., across a Daylight Saving Time transition)
    /// while preserving all simulated entity and ledger state.
    public mutating func updateUtcOffsetSeconds(_ utcOffsetSeconds: Int64) {
        let updated = CoarseLocation(
            latitudeDegrees: almanac.location.latitudeDegrees,
            longitudeDegrees: almanac.location.longitudeDegrees,
            utcOffsetSeconds: utcOffsetSeconds
        )
        updateLocation(updated)
    }

    /// Updates the overnight dimming schedule in place without wiping world state.
    public mutating func updateNightDim(_ nightDim: NightDimSchedule) {
        almanac = Almanac(worldSeed: worldSeed, location: almanac.location, nightDim: nightDim)
    }

    /// Updates the room navigation graph in place while preserving dogs, props, RNG, and ledger.
    public mutating func updateRoomGraph(_ newRoom: RoomGraph) {
        room = newRoom
        let fallbackSpot = newRoom.spots.first?.id ?? "hearth_rug_center"
        for i in dogs.indices {
            if newRoom.spot(id: dogs[i].currentSpotID) == nil {
                dogs[i].currentSpotID = fallbackSpot
                dogs[i].targetSpotID = nil
                dogs[i].pathRemaining = []
            }
        }
    }

    /// Developer / owner preview of the rare manifestation. Never mutates `ledger` or normal history.
    public mutating func triggerRareEventPreview(at wallClock: PortraitTimestamp, monotonicSeconds: Int64) {
        let (now, _) = clockGuard.resolve(wallClock: wallClock, monotonicSeconds: monotonicSeconds)
        activeRareEvent = rareScheduler.makePreviewEvent(at: now)
    }

    /// Injects a real or synthetic sensor observation, pre-empting dog decision timers if accepted.
    @discardableResult
    public mutating func ingest(
        observation: WorldObservation,
        wallClock: PortraitTimestamp
    ) -> Bool {
        let (now, _) = clockGuard.resolve(wallClock: wallClock, monotonicSeconds: observation.monotonicSeconds)
        guard debouncer.accept(observation) else { return false }

        // Update continuous presence tracker (transient only; never persisted)
        if observation.kind == .personApproach || observation.kind == .personLinger || observation.kind == .motionPassBy {
            if let last = lastPresenceMonotonicSeconds, observation.monotonicSeconds - last <= 45 {
                continuousPresenceSeconds += max(0, observation.monotonicSeconds - last)
            } else {
                continuousPresenceSeconds = 10
            }
            lastPresenceMonotonicSeconds = observation.monotonicSeconds
        }

        let localDate = CivilDate(timestamp: now, utcOffsetSeconds: almanac.location.utcOffsetSeconds)

        // Subtle probabilistic reaction: never synchronize all 3 dogs.
        var reactedCount = 0
        for i in dogs.indices {
            guard reactedCount < 2 else { break }
            let profile = profiles[i]
            let dog = dogs[i]
            if dog.pose == .offscreen { continue }

            // Sleeping dogs mostly keep sleeping unless a knock/approach wakes a curious dog
            let wakeChance: Double
            switch observation.kind {
            case .touchTap, .frameKnock:
                wakeChance = dog.pose == .sleeping ? (0.25 * profile.temperament.curiosity) : (0.70 * profile.temperament.curiosity + 0.15)
            case .personApproach, .personLinger:
                wakeChance = dog.pose == .sleeping ? (0.20 * profile.temperament.sociability) : (0.65 * profile.temperament.sociability + 0.15)
            case .motionPassBy, .acousticTransient:
                wakeChance = dog.pose == .sleeping ? 0.08 : (0.45 * profile.temperament.curiosity)
            case .roomLightsOn:
                wakeChance = dog.pose == .sleeping ? 0.15 : 0.40
            case .roomLightsOff:
                wakeChance = dog.pose == .sleeping ? 0.0 : 0.35
            }

            guard rng.nextUnitDouble() < wakeChance else { continue }
            reactedCount += 1
            diagnostics.sensorReactionsTriggered += 1

            // Morning greeting delight: first presence of the day triggers a stretch or warm approach
            let isMorningGreeting = (localDate.hour >= 6 && localDate.hour <= 11)
                && props.morningGreetingDoneDayEpoch != localDate.daysSinceEpoch
                && (observation.kind == .personApproach || observation.kind == .motionPassBy)

            if isMorningGreeting {
                props.morningGreetingDoneDayEpoch = localDate.daysSinceEpoch
                dogs[i].desiredPose = .stretching
                dogs[i].viewerGlanceBias = observation.coarseHorizontalZone
                dogs[i].viewerGlanceUntil = now.adding(seconds: 25)
                dogs[i].nextDecisionTime = now.adding(seconds: 1) // 0.5–2s responsive reaction
            } else if observation.kind == .roomLightsOff {
                dogs[i].viewerGlanceBias = 0.0
                dogs[i].viewerGlanceUntil = now.adding(seconds: 6)
                dogs[i].desiredPose = .lyingAwake
                dogs[i].nextDecisionTime = now.adding(seconds: 1)
            } else {
                dogs[i].viewerGlanceBias = observation.coarseHorizontalZone
                dogs[i].viewerGlanceUntil = now.adding(seconds: 12)
                if dogs[i].pose == .sleeping {
                    dogs[i].desiredPose = .lyingAwake
                    dogs[i].nextDecisionTime = now.adding(seconds: 1)
                } else if observation.kind == .personApproach,
                          profile.temperament.sociability > 0.6,
                          reservations.canReserve(spotID: "foreground_welcome", for: dog.id, in: room),
                          let path = room.shortestPath(from: dog.currentSpotID, to: "foreground_welcome"),
                          path.count > 1 {
                    reservations.reserve(spotID: "foreground_welcome", for: dog.id, in: room)
                    dogs[i].targetSpotID = "foreground_welcome"
                    dogs[i].pathRemaining = Array(path.dropFirst())
                    dogs[i].desiredPose = .walking
                    dogs[i].nextDecisionTime = now.adding(seconds: 1)
                }
            }
        }
        return true
    }

    /// Handles large offline gaps or reboots cleanly without a replay storm (spec §8.2 / A05).
    /// Resamples plausible resting states from time-of-day priors rather than simulating thousands of missed events.
    public mutating func reconcileAfterResume(
        wallClock: PortraitTimestamp,
        monotonicSeconds: Int64
    ) {
        let prev = clockGuard.lastTrustedCheckpoint
        let (now, _) = clockGuard.resolve(wallClock: wallClock, monotonicSeconds: monotonicSeconds)
        let gap = now.unixSeconds - prev.unixSeconds
        guard gap > 1800 else {
            advanceResolved(now: now, monotonicSeconds: monotonicSeconds)
            return
        }
        reconcileResolved(now: now)
    }

    private mutating func reconcileResolved(now: PortraitTimestamp) {
        // Clear stale active rare event and expired aftermath traces
        if let active = activeRareEvent, !active.isActive(at: now) {
            activeRareEvent = nil
        }
        if let expires = props.aftermathExpiresAt, now >= expires {
            props.activeAftermathTrace = nil
            props.aftermathExpiresAt = nil
        }

        let localDate = CivilDate(timestamp: now, utcOffsetSeconds: almanac.location.utcOffsetSeconds)
        let isNight = localDate.hour < 7 || localDate.hour >= 22

        for i in dogs.indices {
            dogs[i].targetSpotID = nil
            dogs[i].pathRemaining = []
            if dogs[i].pose == .offscreen {
                // Bring any long-offscreen dog safely back to a valid visible spot
                if let fallback = findAvailableVisibleSpot(for: profiles[i]) {
                    reservations.reserve(spotID: fallback, for: dogs[i].id, in: room)
                    dogs[i].currentSpotID = fallback
                    dogs[i].offscreenSince = nil
                }
            }
            let settledPose: PoseState = isNight ? .sleeping : (i % 2 == 0 ? .lyingAwake : .sitting)
            dogs[i].pose = settledPose
            dogs[i].desiredPose = settledPose
            dogs[i].enteredPoseAt = now
            dogs[i].energy = isNight ? 0.35 : 0.72
            dogs[i].nextDecisionTime = now.adding(seconds: Int64(20 + i * 35 + rng.nextInt(in: 0...40)))
        }
    }

    /// Advances the discrete-event world to `wallClock`. Safe to call at 1 Hz or in big jumps.
    public mutating func advance(
        wallClock: PortraitTimestamp,
        monotonicSeconds: Int64
    ) {
        let prev = clockGuard.lastTrustedCheckpoint
        let (now, _) = clockGuard.resolve(wallClock: wallClock, monotonicSeconds: monotonicSeconds)

        // If a large wall-clock jump happened (e.g., > 30 min suspend), reconcile cleanly instead of replay storm
        if now.unixSeconds - prev.unixSeconds > 1800 {
            reconcileResolved(now: now)
            return
        }
        advanceResolved(now: now, monotonicSeconds: monotonicSeconds)
    }

    private mutating func advanceResolved(
        now: PortraitTimestamp,
        monotonicSeconds: Int64
    ) {

        // Decay presence if no recent sensor pulse
        if let last = lastPresenceMonotonicSeconds, monotonicSeconds - last > 60 {
            continuousPresenceSeconds = 0
            lastPresenceMonotonicSeconds = nil
        }

        // Expire finished rare event or morning aftermath trace
        if let active = activeRareEvent, !active.isActive(at: now) {
            activeRareEvent = nil
        }
        if let expires = props.aftermathExpiresAt, now >= expires {
            props.activeAftermathTrace = nil
            props.aftermathExpiresAt = nil
        }

        let localDate = CivilDate(timestamp: now, utcOffsetSeconds: almanac.location.utcOffsetSeconds)

        // Evaluate rare event opportunity window
        if activeRareEvent == nil {
            let sensorsActive = debouncer.maxEnabledTier >= .tier2Microphone
            if let triggered = rareScheduler.evaluate(
                now: now,
                localDate: localDate,
                sensorsEnabled: sensorsActive,
                continuousPresenceSeconds: continuousPresenceSeconds,
                ledger: &ledger
            ) {
                activeRareEvent = triggered.event
                diagnostics.rareEventsFired += 1
                // Aftermath lingers until ~09:00 the next morning
                let morningExpiry = PortraitTimestamp(
                    unixSeconds: (localDate.daysSinceEpoch + (localDate.hour >= 12 ? 1 : 0)) * 86_400
                        + 9 * 3600
                        - almanac.location.utcOffsetSeconds
                )
                props.activeAftermathTrace = triggered.aftermathTrace
                props.aftermathExpiresAt = max(now.adding(seconds: 3600), morningExpiry)
            }
        }

        // Process dogs whose `nextDecisionTime <= now`
        for i in dogs.indices {
            if let until = dogs[i].viewerGlanceUntil, now >= until {
                dogs[i].viewerGlanceBias = 0.0
                dogs[i].viewerGlanceUntil = nil
            }
            if dogs[i].nextDecisionTime <= now {
                stepDog(index: i, now: now, localDate: localDate)
            }
        }
    }

    private mutating func stepDog(index: Int, now: PortraitTimestamp, localDate: CivilDate) {
        let profile = profiles[index]
        var dog = dogs[index]

        // Update physiological needs based on dwell time
        let dwell = max(1, now.unixSeconds - dog.enteredPoseAt.unixSeconds)
        let dwellMinutes = Double(dwell) / 60.0
        switch dog.pose {
        case .sleeping:
            dog.energy = min(1.0, dog.energy + 0.045 * dwellMinutes)
        case .lyingAwake, .sitting, .watchingWindow:
            dog.energy = min(1.0, dog.energy + 0.012 * dwellMinutes)
        case .walking, .playing:
            dog.energy = max(0.05, dog.energy - 0.06 * dwellMinutes)
        default:
            dog.energy = max(0.05, dog.energy - 0.01 * dwellMinutes)
        }
        dog.socialNeed = min(1.0, dog.socialNeed + 0.015 * dwellMinutes)

        // 1. Enforce maximum offscreen absence
        if dog.pose == .offscreen, let since = dog.offscreenSince,
           now.unixSeconds - since.unixSeconds >= maxOffscreenSeconds {
            if let returnSpot = findAvailableVisibleSpot(for: profile),
               let path = room.shortestPath(from: dog.currentSpotID, to: returnSpot),
               path.count > 1 {
                reservations.reserve(spotID: returnSpot, for: dog.id, in: room)
                dog.targetSpotID = returnSpot
                dog.pathRemaining = Array(path.dropFirst())
                dog.desiredPose = .walking
            }
        }

        // 2. If currently walking along a path, advance one hop
        if dog.pose == .walking, !dog.pathRemaining.isEmpty {
            let nextHop = dog.pathRemaining.removeFirst()
            let prevPos = room.spot(id: dog.currentSpotID)?.position ?? ScenePoint(x: 0.5, y: 0.3)
            let nextPos = room.spot(id: nextHop)?.position ?? prevPos
            dog.facing = nextPos.x >= prevPos.x ? .right : .left
            dog.currentSpotID = nextHop

            if dog.pathRemaining.isEmpty {
                let arrivedSpot = room.spot(id: nextHop)
                dog.targetSpotID = nil
                if arrivedSpot?.isOffscreen == true {
                    applyTransition(&dog, to: .offscreen, at: now)
                    dog.desiredPose = .offscreen
                    dog.offscreenSince = now
                    dog.nextDecisionTime = now.adding(seconds: Int64(rng.nextInt(in: 240...720)))
                } else {
                    dog.offscreenSince = nil
                    applyTransition(&dog, to: .standing, at: now)
                    dog.facing = arrivedSpot?.defaultFacing ?? dog.facing
                    dog.desiredPose = chooseArrivalPose(for: profile, spot: arrivedSpot, localDate: localDate, energy: dog.energy)
                    dog.nextDecisionTime = now.adding(seconds: Int64(rng.nextInt(in: 8...22)))
                }
                dogs[index] = dog
                return
            } else {
                let hopDist = max(0.12, prevPos.distance(to: nextPos))
                let hopSec = max(3, Int64(hopDist / max(0.02, profile.walkSpeedUnitsPerSecond)))
                dog.nextDecisionTime = now.adding(seconds: hopSec)
                dogs[index] = dog
                return
            }
        }

        // 3. If mid-transition toward `desiredPose`, take the next legal step
        if dog.pose != dog.desiredPose {
            let step = PoseTransitionGraph.nextLegalStep(from: dog.pose, toward: dog.desiredPose)
            applyTransition(&dog, to: step, at: now)
            let stepDelay: Int64 = (step == .walking) ? 5 : Int64(rng.nextInt(in: 4...12))
            dog.nextDecisionTime = now.adding(seconds: stepDelay)
            dogs[index] = dog
            return
        }

        // 4. Choose a fresh utility-scored intent
        let isNight = localDate.hour < 6 || localDate.hour >= 22
        let isDawnOrMorning = localDate.hour >= 6 && localDate.hour < 11

        // Attempt a social proposal with another awake dog if sociable & energetic
        if !isNight && dog.pose != .offscreen && dog.energy > 0.45 && dog.socialNeed > 0.55 {
            if let partnerIdx = findSocialPartner(for: index, now: now) {
                let partnerProfile = profiles[partnerIdx]
                let acceptProb = 0.35 + 0.50 * partnerProfile.temperament.sociability
                if rng.nextUnitDouble() < acceptProb {
                    // Propose shared play or resting near companion
                    let sharedSpotID = dogs[partnerIdx].currentSpotID
                    if reservations.canReserve(spotID: sharedSpotID, for: dog.id, in: room),
                       let path = room.shortestPath(from: dog.currentSpotID, to: sharedSpotID) {
                        reservations.reserve(spotID: sharedSpotID, for: dog.id, in: room)
                        dog.socialNeed = 0.1
                        dogs[partnerIdx].socialNeed = 0.1
                        diagnostics.socialInteractionsAccepted += 1
                        if path.count > 1 {
                            dog.targetSpotID = sharedSpotID
                            dog.pathRemaining = Array(path.dropFirst())
                            dog.desiredPose = .walking
                            dog.nextDecisionTime = now.adding(seconds: 4)
                        } else {
                            let socialPose: PoseState = (profile.temperament.playfulness > 0.55 && partnerProfile.temperament.playfulness > 0.45) ? .playing : .lyingAwake
                            dog.desiredPose = socialPose
                            dogs[partnerIdx].desiredPose = socialPose
                            dogs[partnerIdx].nextDecisionTime = now.adding(seconds: 6)
                            props.toySpotID = sharedSpotID
                            dog.nextDecisionTime = now.adding(seconds: 6)
                        }
                        dogs[index] = dog
                        return
                    }
                }
            }
        }

        // Score candidate activities for this dog
        let roll = rng.nextUnitDouble()
        let sleepWeight = isNight ? 0.78 : (1.0 - dog.energy) * (0.45 + 0.35 * profile.temperament.restfulness)
        let relocateWeight = isNight ? 0.08 : (0.28 + 0.25 * profile.temperament.curiosity)

        if dog.pose == .offscreen {
            // Return from archway
            if let target = findAvailableVisibleSpot(for: profile),
               let path = room.shortestPath(from: dog.currentSpotID, to: target),
               path.count > 1 {
                reservations.reserve(spotID: target, for: dog.id, in: room)
                dog.targetSpotID = target
                dog.pathRemaining = Array(path.dropFirst())
                dog.desiredPose = .walking
                dog.nextDecisionTime = now.adding(seconds: 6)
            } else {
                dog.nextDecisionTime = now.adding(seconds: 60)
            }
        } else if roll < sleepWeight {
            dog.desiredPose = .sleeping
            if dog.currentSpotID == "hearth_rug_left" || dog.currentSpotID == "hearth_rug_center" {
                props.hearthBlanketRumpled = true
            }
            let nextStep = PoseTransitionGraph.nextLegalStep(from: dog.pose, toward: .sleeping)
            applyTransition(&dog, to: nextStep, at: now)
            dog.nextDecisionTime = now.adding(seconds: Int64(rng.nextInt(in: 180...660)))
        } else if roll < sleepWeight + relocateWeight {
            if let dest = chooseNextSpot(for: profile, currentSpotID: dog.currentSpotID, allowOffscreen: !isNight),
               let path = room.shortestPath(from: dog.currentSpotID, to: dest),
               path.count > 1 {
                reservations.reserve(spotID: dest, for: dog.id, in: room)
                dog.targetSpotID = dest
                dog.pathRemaining = Array(path.dropFirst())
                dog.desiredPose = .walking
                let nextStep = PoseTransitionGraph.nextLegalStep(from: dog.pose, toward: .walking)
                applyTransition(&dog, to: nextStep, at: now)
                dog.nextDecisionTime = now.adding(seconds: 5)
            } else {
                dog.desiredPose = .sitting
                dog.nextDecisionTime = now.adding(seconds: Int64(rng.nextInt(in: 45...150)))
            }
        } else {
            // In-place expressive action (stretch, yawn, watch window, sniff, sit)
            let spot = room.spot(id: dog.currentSpotID)
            let targetPose: PoseState
            if spot?.allowedActivities.contains(.watchWindow) == true && rng.nextUnitDouble() < 0.55 {
                targetPose = .watchingWindow
            } else if isDawnOrMorning && dog.pose == .lyingAwake && rng.nextUnitDouble() < 0.45 {
                targetPose = .stretching
            } else if dog.pose == .lyingAwake && rng.nextUnitDouble() < 0.35 {
                targetPose = .yawning
            } else if rng.nextUnitDouble() < 0.35 {
                targetPose = .sniffing
            } else {
                targetPose = .sitting
            }
            dog.desiredPose = targetPose
            let nextStep = PoseTransitionGraph.nextLegalStep(from: dog.pose, toward: targetPose)
            applyTransition(&dog, to: nextStep, at: now)
            dog.nextDecisionTime = now.adding(seconds: Int64(rng.nextInt(in: 45...180)))
        }

        dogs[index] = dog
    }

    private mutating func applyTransition(_ dog: inout DogState, to nextPose: PoseState, at now: PortraitTimestamp) {
        guard PoseTransitionGraph.isLegalTransition(from: dog.pose, to: nextPose) else {
            diagnostics.illegalTransitionAttempts += 1
            return
        }
        dog.pose = nextPose
        dog.enteredPoseAt = now
        dog.recentPoses.append(nextPose)
        if dog.recentPoses.count > 12 {
            dog.recentPoses.removeFirst(dog.recentPoses.count - 12)
        }
        diagnostics.recordPose(nextPose)
    }

    private func findSocialPartner(for index: Int, now: PortraitTimestamp) -> Int? {
        for j in dogs.indices where j != index {
            let other = dogs[j]
            if other.pose != .sleeping && other.pose != .offscreen && other.targetSpotID == nil {
                return j
            }
        }
        return nil
    }

    private mutating func chooseArrivalPose(
        for profile: DogProfile,
        spot: RoomSpot?,
        localDate: CivilDate,
        energy: Double
    ) -> PoseState {
        if spot?.allowedActivities.contains(.watchWindow) == true && localDate.hour >= 7 && localDate.hour <= 20 {
            return .watchingWindow
        }
        if energy < 0.45 {
            return .lyingAwake
        }
        return rng.nextUnitDouble() < 0.5 ? .sitting : .lyingAwake
    }

    private mutating func findAvailableVisibleSpot(for profile: DogProfile) -> String? {
        for pref in profile.preferredSpotIDs {
            if let s = room.spot(id: pref), !s.isOffscreen, reservations.canReserve(spotID: pref, for: profile.id, in: room) {
                return pref
            }
        }
        for s in room.spots where !s.isOffscreen && reservations.canReserve(spotID: s.id, for: profile.id, in: room) {
            return s.id
        }
        return nil
    }

    private mutating func chooseNextSpot(
        for profile: DogProfile,
        currentSpotID: String,
        allowOffscreen: Bool
    ) -> String? {
        let offscreenOrHeadingCount = dogs.filter { dog in
            if dog.pose == .offscreen { return true }
            if let target = dog.targetSpotID, room.spot(id: target)?.isOffscreen == true { return true }
            if let reserved = reservations.reservedSpot(for: dog.id), room.spot(id: reserved)?.isOffscreen == true { return true }
            return false
        }.count
        var candidates: [RoomSpot] = []
        for spot in room.spots {
            if spot.id == currentSpotID { continue }
            if spot.isOffscreen && (!allowOffscreen || offscreenOrHeadingCount >= max(1, dogs.count - 1)) {
                // Always keep at least 1 dog visible in the painting (accounting for dogs en route offscreen)
                continue
            }
            if reservations.canReserve(spotID: spot.id, for: profile.id, in: room) {
                candidates.append(spot)
            }
        }
        guard !candidates.isEmpty else { return nil }

        // Weight preferred spots higher
        var weights: [Double] = []
        var total = 0.0
        for spot in candidates {
            var w = 1.0
            if profile.preferredSpotIDs.contains(spot.id) { w += 2.2 }
            if spot.isOffscreen { w = 0.35 }
            weights.append(w)
            total += w
        }

        var pick = rng.nextUnitDouble() * total
        for (idx, w) in weights.enumerated() {
            pick -= w
            if pick <= 0 {
                return candidates[idx].id
            }
        }
        return candidates.last?.id
    }

    /// Restores persisted world entities (dogs, reservations, props, RNG, rare-event ledger)
    /// before `reconcileAfterResume` fast-forwards across offline downtime.
    public mutating func restore(from persisted: PersistedWorldState) {
        self.rng = persisted.rng
        if persisted.dogs.count == self.profiles.count {
            self.dogs = persisted.dogs
            self.reservations = persisted.reservations
        }
        self.props = persisted.props
        self.ledger = persisted.ledger
    }

    /// Emits a pure render draw-list snapshot for the Metal compositor & thermal/FPS governor.
    /// `displayTimestampOverride` previews lighting/sky at another time without mutating `clockGuard`.
    public func renderSnapshot(
        thermalLevel: ThermalLevel = .nominal,
        isOnExternalPower: Bool = true,
        displayTimestampOverride: PortraitTimestamp? = nil
    ) -> RenderSnapshot {
        let now = displayTimestampOverride ?? clockGuard.lastTrustedCheckpoint
        let localDate = CivilDate(timestamp: now, utcOffsetSeconds: almanac.location.utcOffsetSeconds)
        let season = localDate.season(northernHemisphere: almanac.location.latitudeDegrees >= 0)
        let sky = OfflineAstronomy.evaluate(date: localDate, location: almanac.location)
        let weather = almanac.weather(at: now, liveOverride: liveWeather)
        let lighting = almanac.lighting(
            date: localDate,
            sky: sky,
            weather: weather,
            isOnExternalPower: isOnExternalPower
        )

        let anyActiveMotion = dogs.contains {
            $0.pose == .walking || $0.pose == .playing || $0.pose == .stretching
        } || activeRareEvent != nil

        let targetFPS: Int
        let poseUpdateHz: Int
        switch thermalLevel {
        case .critical:
            targetFPS = 6
            poseUpdateHz = 6
        case .serious:
            targetFPS = 10
            poseUpdateHz = 10
        case .fair:
            targetFPS = anyActiveMotion ? 20 : 12
            poseUpdateHz = 12
        case .nominal:
            if lighting.isNightDimWindow && !anyActiveMotion {
                targetFPS = 10
                poseUpdateHz = 10
            } else {
                targetFPS = anyActiveMotion ? 30 : 12
                poseUpdateHz = 12 // "On twos" storybook cadence
            }
        }

        let dogItems: [RenderSnapshot.DogRenderItem] = zip(profiles, dogs).map { profile, dog in
            let spot = room.spot(id: dog.currentSpotID)
            return RenderSnapshot.DogRenderItem(
                dogID: dog.id,
                assetID: profile.assetID,
                spotID: dog.currentSpotID,
                position: spot?.position ?? ScenePoint(x: 0.5, y: 0.3),
                depthScale: spot?.depthScale ?? 0.9,
                zOrder: spot?.zOrder ?? 20,
                pose: dog.pose,
                facing: dog.facing,
                viewerGlanceBias: dog.viewerGlanceBias,
                isVisible: dog.pose != .offscreen
            )
        }

        let spectral: Double
        if let rare = activeRareEvent, rare.isActive(at: now) {
            let p = rare.progress(at: now)
            // Gentle bell-shaped luminous envelope (fade in -> glow -> fade out)
            spectral = OfflineAstronomy.polySin(p * 3.14159265358979323846)
        } else {
            spectral = 0.0
        }

        return RenderSnapshot(
            timestamp: now,
            season: season,
            sky: sky,
            weather: weather,
            lighting: lighting,
            mantelClockTrusted: clockGuard.isClockTrusted,
            targetFPS: targetFPS,
            poseUpdateHz: poseUpdateHz,
            dogs: dogItems,
            props: props,
            activeRareEvent: activeRareEvent,
            spectralIntensity: spectral
        )
    }
}
