import Darwin
import Foundation
import PortraitCore
import UIKit

struct ProbeDiagnosticsSnapshot: Sendable {
    var thermalState: ThermalLevel
    var residentMemoryMiB: Double
    var renderer: RendererTelemetry
    var sensor: SensorTelemetry
    var worldSnapshot: RenderSnapshot
    var clockTrusted: Bool
    var timeOffsetHours: Double
    var weatherStatus: String
}

/// Serialized main-actor session owner connecting `WorldEngine`, atomic persistence,
/// sensor observations, coarse location/weather, multi-room preferences, and Phase 0A diagnostics.
@MainActor
final class PortraitSessionController {
    private var engine: WorldEngine
    private let store: WorldStateStore
    let sensors: SensorManager
    let weatherService: LocalWeatherService

    private let bootMonotonic = ProcessInfo.processInfo.systemUptime
    private var lastSaveUptime: TimeInterval = 0
    private var lastTickUptime: TimeInterval = 0
    private var lastSoftRebuildUptime: TimeInterval = -1000
    private var lastFootprintLogUptime: TimeInterval = -1000
    private var hasCheckedInitialBrightness = false
    private var displaySlew: AmbientDisplaySlewState?
    private var lastDisplaySlewUptime: TimeInterval = 0
    private var lastAppliedBrightness: CGFloat = -1

    /// Warm white-point multiplier for the renderer; neutral when night-dim is off.
    private(set) var displayWhitePoint = SIMD3<Float>(1, 1, 1)

    var previewHourOffset: Double = 0.0
    var selectedRoomStyle: RoomStyleID {
        didSet {
            UserDefaults.standard.set(selectedRoomStyle.rawValue, forKey: Self.roomStyleKey)
        }
    }
    var orientationMode: FrameOrientationMode {
        didSet {
            UserDefaults.standard.set(orientationMode.rawValue, forKey: Self.orientationModeKey)
        }
    }
    var selectedSeasonMode: HallSeasonMode {
        didSet {
            UserDefaults.standard.set(selectedSeasonMode.rawValue, forKey: Self.seasonModeKey)
        }
    }
    var nightDimEnabled: Bool {
        didSet {
            UserDefaults.standard.set(nightDimEnabled, forKey: Self.nightDimKey)
            applySettingsInPlace()
        }
    }
    var hasCompletedOnboarding: Bool {
        get { UserDefaults.standard.bool(forKey: Self.onboardingDoneKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.onboardingDoneKey) }
    }
    var giftModeArmed: Bool = false

    private let memoryWatermarkMiB: Double = 220.0
    var onSoftRebuildRequested: (() -> Void)?

    private static let roomStyleKey = "lg_selected_room_style_v2"
    private static let orientationModeKey = "lg_orientation_mode"
    private static let seasonModeKey = "lg_hall_season_mode_v1"
    private static let nightDimKey = "lg_night_dim_enabled"
    private static let onboardingDoneKey = "lg_onboarding_done"
    private static let sensorTierKey = "lg_sensor_tier"

    private var savedSensorTier: SensorPrivacyTier
    private var savedPreLaunchBrightness: CGFloat?
    private weak var activeScreen: UIScreen?

    init() {
        let defaults = UserDefaults.standard
        let savedStyle = defaults.string(forKey: Self.roomStyleKey).flatMap(RoomStyleID.init(rawValue:))
        self.selectedRoomStyle = savedStyle ?? .candlelitWinterHall
        let savedOrient = defaults.string(forKey: Self.orientationModeKey).flatMap(FrameOrientationMode.init(rawValue:))
        self.orientationMode = savedOrient ?? .autoFollowDevice
        let savedSeason = defaults.string(forKey: Self.seasonModeKey).flatMap(HallSeasonMode.init(rawValue:))
        self.selectedSeasonMode = savedSeason ?? .autoCalendar
        self.nightDimEnabled = defaults.object(forKey: Self.nightDimKey) as? Bool ?? true
        let rawTier = defaults.object(forKey: Self.sensorTierKey) as? Int
        self.savedSensorTier = rawTier.flatMap(SensorPrivacyTier.init(rawValue:)) ?? .tier1AmbientAndKnock

        self.weatherService = LocalWeatherService()
        self.sensors = SensorManager()

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let stateDir = appSupport.appendingPathComponent("LivingPortraitState", isDirectory: true)
        self.store = WorldStateStore(directoryURL: stateDir)

        let nowSec = Int64(Date().timeIntervalSince1970)
        let loc = weatherService.lastKnownLocation
        let dimSched = NightDimSchedule(
            enabled: defaults.object(forKey: Self.nightDimKey) as? Bool ?? true,
            startMinute: 0,
            endMinute: 360,
            nightBrightnessFloor: 0.08,
            dayBrightnessTarget: 0.72
        )

        var newEngine = WorldEngine(
            location: loc,
            nightDim: dimSched,
            initialWallClock: PortraitTimestamp(unixSeconds: nowSec),
            initialMonotonicSeconds: 0,
            maxEnabledTier: savedSensorTier
        )

        switch store.load() {
        case .loadedPrimary(let persisted), .recoveredFromBackup(let persisted):
            newEngine = WorldEngine(
                worldSeed: persisted.worldSeed,
                location: loc,
                nightDim: dimSched,
                initialWallClock: persisted.savedAt,
                initialMonotonicSeconds: 0,
                maxEnabledTier: savedSensorTier
            )
            newEngine.restore(from: persisted)
            newEngine.reconcileAfterResume(
                wallClock: PortraitTimestamp(unixSeconds: nowSec),
                monotonicSeconds: 0
            )
        case .missingOrCorrupt:
            break
        }

        self.engine = newEngine

        self.sensors.onObservation = { [weak self] obs in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let now = self.realWallClock()
                self.engine.ingest(observation: obs, wallClock: now)
            }
        }

        self.weatherService.onLocationUpdated = { [weak self] updatedLocation in
            self?.engine.updateLocation(updatedLocation)
        }
    }

    func start(screen: UIScreen?) {
        activeScreen = screen
        if savedPreLaunchBrightness == nil, let screen {
            savedPreLaunchBrightness = screen.brightness
        }
        weatherService.refreshTimeZoneOffset()
        sensors.updateDeviceMetrics(screen: screen)
        sensors.setTier(savedSensorTier)
        saveCheckpoint()
        refreshLiveWeatherAsync()
    }

    func updateLocation(_ loc: CoarseLocation) {
        engine.updateLocation(loc)
        refreshLiveWeatherAsync()
    }

    func setSensorTier(_ tier: SensorPrivacyTier) {
        savedSensorTier = tier
        UserDefaults.standard.set(tier.rawValue, forKey: Self.sensorTierKey)
        engine.setMaxSensorTier(tier)
        sensors.setTier(tier)
    }

    func armGiftModeFirstMeeting() {
        giftModeArmed = true
        // Wake dogs to foreground-ready attentive state on first touch/presence
        let obs = WorldObservation(
            kind: .personApproach,
            tier: .tier0Touch,
            monotonicSeconds: monotonicSecondsNow(),
            confidence: 1.0,
            intensity: 0.9
        )
        engine.ingest(observation: obs, wallClock: realWallClock())
    }

    func handleWillResignOrBackground() {
        saveCheckpoint()
        if let original = savedPreLaunchBrightness, let screen = activeScreen {
            screen.brightness = original
        }
    }

    func handleDidBecomeActive(screen: UIScreen?) {
        if let screen {
            activeScreen = screen
            savedPreLaunchBrightness = screen.brightness
        }
        weatherService.refreshTimeZoneOffset()
        let now = realWallClock()
        engine.reconcileAfterResume(wallClock: now, monotonicSeconds: monotonicSecondsNow())
        sensors.updateDeviceMetrics(screen: screen)
        refreshLiveWeatherAsync()
    }

    func handleTouchTap(normalizedX: Double) {
        let obs = WorldObservation(
            kind: .touchTap,
            tier: .tier0Touch,
            monotonicSeconds: monotonicSecondsNow(),
            confidence: 1.0,
            intensity: 0.7,
            coarseHorizontalZone: normalizedX * 2.0 - 1.0
        )
        engine.ingest(observation: obs, wallClock: realWallClock())
    }

    func triggerRarePreview() {
        engine.triggerRareEventPreview(at: realWallClock(), monotonicSeconds: monotonicSecondsNow())
    }

    func stepIfNeeded(screen: UIScreen?) -> RenderSnapshot {
        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime - lastTickUptime >= 0.5 {
            lastTickUptime = uptime
            engine.advance(wallClock: realWallClock(), monotonicSeconds: monotonicSecondsNow())
            sensors.updateDeviceMetrics(screen: screen)

            let mem = Self.residentMemoryMiB()
            if uptime - lastFootprintLogUptime >= 60.0 {
                lastFootprintLogUptime = uptime
                print(String(format: "[LookingGlass] footprint=%.1f MiB thermal=%@", mem, String(describing: currentThermalLevel())))
            }
            if mem > memoryWatermarkMiB && (uptime - lastSoftRebuildUptime) >= 60.0 {
                lastSoftRebuildUptime = uptime
                onSoftRebuildRequested?()
            }
        }

        if uptime - lastSaveUptime >= 120.0 {
            saveCheckpoint()
            refreshLiveWeatherAsync()
        }

        let thermal = currentThermalLevel()
        let onPower = sensors.telemetry.isOnExternalPower
        let previewOverride = previewWallClockOverride()
        let snap = engine.renderSnapshot(
            thermalLevel: thermal,
            isOnExternalPower: onPower,
            displayTimestampOverride: previewOverride
        )

        // Drive physical screen brightness exclusively from the real wall clock at all hours,
        // so the time-preview slider never mutates hardware backlight and daytime never sticks at 06:00.
        if nightDimEnabled, let screen {
            let realLighting: LightingWeights
            if previewOverride == nil {
                realLighting = snap.lighting
            } else {
                realLighting = engine.renderSnapshot(
                    thermalLevel: thermal,
                    isOnExternalPower: onPower,
                    displayTimestampOverride: nil
                ).lighting
            }
            // Slew brightness and white point with a 45 s exponential filter instead of stepping the
            // backlight, so dawn/dusk transitions are invisible on a wall-hung 24/7 frame.
            let target = realLighting.displayBrightness
            var slew = displaySlew ?? AmbientDisplaySlewState(
                initialBrightness: target,
                initialWhitePointKelvin: AmbientDisplaySlewState.targetDisplayState(
                    ambientEV: nil, almanacTargetBrightness: target, isNightDimWindow: false
                ).whitePointKelvin
            )
            let dt = displaySlew == nil ? 0 : uptime - lastDisplaySlewUptime
            slew.step(dtSeconds: dt, ambientEV: nil, almanacTargetBrightness: target, isNightDimWindow: false)
            displaySlew = slew
            lastDisplaySlewUptime = uptime
            let wp = slew.whitePointLinearMultiplier
            displayWhitePoint = SIMD3<Float>(Float(wp.r), Float(wp.g), Float(wp.b))

            let desired = CGFloat(slew.currentBrightness)
            // 0.004 steps are below perceptual threshold yet keep UIScreen writes to a few per minute.
            if !hasCheckedInitialBrightness || abs(lastAppliedBrightness - desired) > 0.004 {
                screen.brightness = desired
                lastAppliedBrightness = desired
            }
            hasCheckedInitialBrightness = true
        }

        if !nightDimEnabled {
            displayWhitePoint = SIMD3<Float>(1, 1, 1)
            displaySlew = nil
        }

        return snap
    }

    func makeDiagnostics(rendererTelemetry: RendererTelemetry) -> ProbeDiagnosticsSnapshot {
        let thermal = currentThermalLevel()
        let snap = engine.renderSnapshot(
            thermalLevel: thermal,
            isOnExternalPower: sensors.telemetry.isOnExternalPower,
            displayTimestampOverride: previewWallClockOverride()
        )
        return ProbeDiagnosticsSnapshot(
            thermalState: thermal,
            residentMemoryMiB: Self.residentMemoryMiB(),
            renderer: rendererTelemetry,
            sensor: sensors.telemetry,
            worldSnapshot: snap,
            clockTrusted: snap.mantelClockTrusted,
            timeOffsetHours: previewHourOffset,
            weatherStatus: weatherService.lastStatusSummary
        )
    }

    func saveCheckpoint() {
        lastSaveUptime = ProcessInfo.processInfo.systemUptime
        let state = PersistedWorldState(
            packageID: selectedRoomStyle.rawValue,
            packageVersion: "0.1.0",
            engine: engine
        )
        try? store.save(state)
    }

    private func applySettingsInPlace() {
        let dimSched = NightDimSchedule(
            enabled: nightDimEnabled,
            startMinute: 0,
            endMinute: 360,
            nightBrightnessFloor: 0.08,
            dayBrightnessTarget: 0.72
        )
        engine.updateNightDim(dimSched)
        engine.updateLocation(weatherService.lastKnownLocation)
        engine.updateRoomGraph(RoomDefinition.room(for: selectedRoomStyle).graph)
        engine.setMaxSensorTier(sensors.telemetry.activeTier)
    }

    private func refreshLiveWeatherAsync() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let live = await self.weatherService.fetchWeatherIfDue() {
                self.engine.setLiveWeather(live)
            }
        }
    }

    private func realWallClock() -> PortraitTimestamp {
        PortraitTimestamp(unixSeconds: Int64(Date().timeIntervalSince1970))
    }

    private func previewWallClockOverride() -> PortraitTimestamp? {
        guard abs(previewHourOffset) > 0.01 else { return nil }
        let base = Int64(Date().timeIntervalSince1970)
        let offset = Int64((previewHourOffset * 3600.0).rounded())
        return PortraitTimestamp(unixSeconds: base + offset)
    }

    private func monotonicSecondsNow() -> Int64 {
        Int64(max(0, ProcessInfo.processInfo.systemUptime - bootMonotonic))
    }

    private func currentThermalLevel() -> ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .fair
        }
    }

    static func residentMemoryMiB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }
}
