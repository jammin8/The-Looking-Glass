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

@MainActor
final class PortraitSessionController {
    private struct SnapshotInputs: Equatable {
        let thermal: ThermalLevel
        let powered: Bool
        let moving: Bool?
        let preview: PortraitTimestamp?
    }
    private var cachedFrame: (SnapshotInputs, RenderSnapshot)?
    private var engine: WorldEngine {
        didSet { cachedFrame = nil }
    }
    private(set) var liveAudioSnapshot: RenderSnapshot?
    var liveTime: PortraitTimestamp { engine.clockGuard.lastTrustedCheckpoint }
    private let store: WorldStateStore
    private let soakURL: URL
    private var soak: RenderSoak
    private var isActive = false
    var soakSummary: String { soak.summary }
    let sensors: SensorManager
    let weatherService: LocalWeatherService

    #if DEBUG
    private let inspectSky = ProcessInfo.processInfo.environment["LG_INSPECT_SKY"] == "1"
    #endif
    private let bootMonotonic = ProcessInfo.processInfo.systemUptime
    private var lastSaveUptime: TimeInterval = 0
    private var lastTickUptime: TimeInterval = 0
    private var lastSoftRebuildUptime: TimeInterval = -1000
    private var lastFootprintLogUptime: TimeInterval = -1000
    private let minimumTestBrightness = ProcessInfo.processInfo.environment["LG_MINIMUM_BRIGHTNESS"] == "1"
    private var nextBrightnessCheck: TimeInterval = 0
    private var hasCheckedInitialBrightness = false
    private var displaySlew: AmbientDisplaySlewState?
    private var lastDisplaySlewUptime: TimeInterval = 0
    private var lastAppliedBrightness: CGFloat = -1
    private var deviceNightWindow = false
    private var nextDeviceClockUpdate: TimeInterval = 0

    private(set) var displayWhitePoint = SIMD3<Float>(1, 1, 1)

    var previewHourOffset: Double = 0.0
    var selectedRoomStyle: RoomStyleID {
        didSet {
            UserDefaults.standard.set(selectedRoomStyle.rawValue, forKey: Self.roomStyleKey)
            engine.updateRoomGraph(RoomDefinition.room(for: selectedRoomStyle).graph)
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
            if !nightDimEnabled {
                if !minimumTestBrightness { restoreScreenBrightness() }
                displaySlew = nil
                displayWhitePoint = SIMD3<Float>(1, 1, 1)
            }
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

    var onDogCue: ((Cue) -> Void)?
    private(set) var savedSensorTier: SensorPrivacyTier
    private var savedPreLaunchBrightness: CGFloat?
    private weak var activeScreen: UIScreen?

    init() {
        let defaults = UserDefaults.standard
        let savedStyle = defaults.string(forKey: Self.roomStyleKey).flatMap(RoomStyleID.init(rawValue:))
        #if DEBUG || LG_PROFILE
        let testRoom = ProcessInfo.processInfo.environment["LG_TEST_ROOM"].flatMap(RoomStyleID.init(rawValue:))
        self.selectedRoomStyle = testRoom ?? savedStyle ?? .candlelitWinterHall
        #else
        self.selectedRoomStyle = savedStyle ?? .candlelitWinterHall
        #endif
        let savedOrient = defaults.string(forKey: Self.orientationModeKey).flatMap(FrameOrientationMode.init(rawValue:))
        #if DEBUG
        let testOrientation = ProcessInfo.processInfo.environment["LG_TEST_ORIENTATION"].flatMap(FrameOrientationMode.init(rawValue:))
        self.orientationMode = testOrientation ?? savedOrient ?? .autoFollowDevice
        #else
        self.orientationMode = savedOrient ?? .autoFollowDevice
        #endif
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
        let evidenceURL = stateDir.appendingPathComponent("render-soak.json")
        self.soakURL = evidenceURL
        self.soak = RenderSoak(restoringFrom: evidenceURL)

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

        newEngine.setLiveWeather(weatherService.weatherOverride)
        newEngine.updateRoomGraph(RoomDefinition.room(for: selectedRoomStyle).graph)
        self.engine = newEngine

        self.sensors.onObservation = { [weak self] obs in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let now = self.realWallClock()
                guard self.engine.ingest(observation: obs, wallClock: now) else { return }
                switch obs.kind {
                case .acousticTransient, .frameKnock: self.onDogCue?(.mildSound)
                case .roomLightsOn: self.onDogCue?(.suddenLight)
                case .personApproach: self.onDogCue?(.warmFamiliar)
                default: break
                }
            }
        }

        self.weatherService.onWeatherUpdated = { [weak self] location, snapshot in
            guard let self else { return }
            self.engine.updateLocation(location)
            self.engine.setLiveWeather(snapshot)
        }
    }

    func start(screen: UIScreen?) {
        activeScreen = screen
        if savedPreLaunchBrightness == nil, let screen {
            savedPreLaunchBrightness = screen.brightness
        }
        applyTestBrightness(screen)
        nextDeviceClockUpdate = 0
        sensors.updateDeviceMetrics(screen: screen)
        sensors.setTier(savedSensorTier)
        saveCheckpoint()
        weatherService.refreshIfDue()
    }

    func setSensorTier(_ tier: SensorPrivacyTier) {
        savedSensorTier = tier
        UserDefaults.standard.set(tier.rawValue, forKey: Self.sensorTierKey)
        engine.setMaxSensorTier(tier)
        sensors.setTier(tier)
    }

    func armGiftModeFirstMeeting() {
        giftModeArmed = true
        let obs = WorldObservation(
            kind: .personApproach,
            tier: .tier0Touch,
            monotonicSeconds: monotonicSecondsNow(),
            confidence: 1.0,
            intensity: 0.9
        )
        engine.ingest(observation: obs, wallClock: realWallClock())
    }

    func recordCompletedFrame() {
        guard isActive else { return }
        soak.recordCompletedFrame(at: ProcessInfo.processInfo.systemUptime)
    }

    func handleWillResignOrBackground() {
        guard isActive else { return }
        isActive = false
        NotificationCenter.default.removeObserver(self, name: UIScreen.brightnessDidChangeNotification, object: nil)
        soak.finish()
        saveCheckpoint()
        restoreScreenBrightness()
    }

    private var correctingBrightness = false

    @objc private func screenBrightnessChanged(_ notification: Notification) {
        guard !correctingBrightness, minimumTestBrightness, isActive, let screen = activeScreen,
              screen === (notification.object as? UIScreen), screen.brightness > 0 else { return }
        correctingBrightness = true
        defer { correctingBrightness = false }
        screen.brightness = 0
        nextBrightnessCheck = ProcessInfo.processInfo.systemUptime + 0.15
        lastAppliedBrightness = -1
    }

    private func applyTestBrightness(_ screen: UIScreen?) {
        guard minimumTestBrightness, let screen else { return }
        activeScreen = screen
        if savedPreLaunchBrightness == nil { savedPreLaunchBrightness = screen.brightness }
        let reading = screen.brightness
        if nextBrightnessCheck != 0, ProcessInfo.processInfo.systemUptime >= nextBrightnessCheck,
           lastAppliedBrightness != reading {
            print("[LookingGlass] Test display brightness=\(reading)")
            lastAppliedBrightness = reading
        }
        if reading > 0 { screen.brightness = 0 }
        hasCheckedInitialBrightness = true
        nextBrightnessCheck = ProcessInfo.processInfo.systemUptime + 1
    }

    private func restoreScreenBrightness() {
        if hasCheckedInitialBrightness, let original = savedPreLaunchBrightness, let screen = activeScreen {
            screen.brightness = original
        }
        hasCheckedInitialBrightness = false
        savedPreLaunchBrightness = nil
    }

    func handleDidBecomeActive(screen: UIScreen?) {
        if minimumTestBrightness && !isActive {
            NotificationCenter.default.addObserver(self, selector: #selector(screenBrightnessChanged(_:)),
                                                   name: UIScreen.brightnessDidChangeNotification, object: nil)
        }
        isActive = true
        lastTickUptime = -1
        if let screen {
            activeScreen = screen
            if !hasCheckedInitialBrightness {
                savedPreLaunchBrightness = screen.brightness
            }
        }
        if sensors.telemetry.activeTier != savedSensorTier || savedSensorTier == .tier2Microphone {
            sensors.setTier(savedSensorTier)
        }
        applyTestBrightness(screen)
        nextDeviceClockUpdate = 0
        let now = realWallClock()
        engine.reconcileAfterResume(wallClock: now, monotonicSeconds: monotonicSecondsNow())
        sensors.updateDeviceMetrics(screen: screen)
        weatherService.refreshIfDue()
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

    func stepIfNeeded(screen: UIScreen?, visibleMotion: Bool?) -> RenderSnapshot {
        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime >= nextDeviceClockUpdate {
            nextDeviceClockUpdate = uptime + 30
            let now = Date()
            let offset = Int64(TimeZone.current.secondsFromGMT(for: now))
            let date = CivilDate(timestamp: realWallClock(), utcOffsetSeconds: offset)
            deviceNightWindow = NightDimSchedule.defaultOvernight.isInNightWindow(minutesFromMidnight: date.secondsOfDay / 60)
            weatherService.refreshIfDue()
        }
        if uptime - lastTickUptime >= 0.5 {
            lastTickUptime = uptime
            engine.advance(wallClock: realWallClock(), monotonicSeconds: monotonicSecondsNow())
            sensors.updateDeviceMetrics(screen: screen)

            let mem = Self.residentMemoryMiB()
            if isActive {
                soak.sample(at: uptime, footprintMiB: mem, thermal: currentThermalLevel())
            }
            if uptime - lastFootprintLogUptime >= 60.0 {
                lastFootprintLogUptime = uptime
                print("[LookingGlass] \(soakSummary)")
                print(String(format: "[LookingGlass] footprint=%.1f MiB thermal=%@", mem, String(describing: currentThermalLevel())))
            }
            if mem > memoryWatermarkMiB && (uptime - lastSoftRebuildUptime) >= 60.0 {
                lastSoftRebuildUptime = uptime
                onSoftRebuildRequested?()
            }
        }

        if uptime - lastSaveUptime >= 120.0 {
            saveCheckpoint()
        }

        let thermal = currentThermalLevel()
        let sensor = sensors.telemetry
        let onPower = sensor.isOnExternalPower
        let previewOverride = previewWallClockOverride()
        let inputs = SnapshotInputs(thermal: thermal, powered: onPower, moving: visibleMotion, preview: previewOverride)
        let snap: RenderSnapshot
        if let cachedFrame, cachedFrame.0 == inputs {
            snap = cachedFrame.1
        } else {
            snap = engine.renderSnapshot(thermalLevel: thermal, isOnExternalPower: onPower,
                                         visibleMotion: visibleMotion, displayTimestampOverride: previewOverride)
            liveAudioSnapshot = previewOverride == nil ? nil : engine.renderSnapshot(
                thermalLevel: thermal, isOnExternalPower: onPower
            )
            cachedFrame = (inputs, snap)
        }
        if minimumTestBrightness, uptime >= nextBrightnessCheck { applyTestBrightness(screen) }
        if nightDimEnabled, let screen {
            let realLighting = liveAudioSnapshot?.lighting ?? snap.lighting
            let displayTarget = realLighting.isNightDimWindow && !deviceNightWindow
                ? NightDimSchedule.defaultOvernight.dayBrightnessTarget * (0.45 + 0.55 * realLighting.exteriorSky)
                : realLighting.displayBrightness
            if savedPreLaunchBrightness == nil {
                savedPreLaunchBrightness = screen.brightness
            }
            let ambientEV = sensor.ambientEV(at: uptime)
            let target = AmbientDisplaySlewState.targetDisplayState(
                ambientEV: ambientEV,
                almanacTargetBrightness: displayTarget,
                isNightDimWindow: deviceNightWindow
            )
            var slew = displaySlew ?? AmbientDisplaySlewState(
                initialBrightness: target.brightness,
                initialWhitePointKelvin: target.whitePointKelvin
            )
            let dt = displaySlew == nil ? 0 : uptime - lastDisplaySlewUptime
            slew.step(
                dtSeconds: dt,
                ambientEV: ambientEV,
                almanacTargetBrightness: displayTarget,
                isNightDimWindow: deviceNightWindow
            )
            displaySlew = slew
            lastDisplaySlewUptime = uptime
            let wp = slew.whitePointLinearMultiplier
            displayWhitePoint = SIMD3<Float>(Float(wp.r), Float(wp.g), Float(wp.b))

            let desired = CGFloat(slew.currentBrightness)
            if !minimumTestBrightness && (!hasCheckedInitialBrightness || abs(lastAppliedBrightness - desired) > 0.004) {
                screen.brightness = desired
                lastAppliedBrightness = desired
            }
            hasCheckedInitialBrightness = true
        }

        #if DEBUG
        if inspectSky {
            let stage: (Int, WeatherKind) = switch uptime - bootMonotonic {
            case ..<4.5: (8, .clear)
            case ..<8.5: (12, .clear)
            case ..<12: (16, .rain)
            case ..<15: (19, .snow)
            default: (23, .clear)
            }
            var preview = engine
            preview.setLiveWeather(.manual(stage.1))
            let stamp = CivilDate(year: 2026, month: 3, day: 21, hour: stage.0)
                .toTimestamp(utcOffsetSeconds: weatherService.lastKnownLocation.utcOffsetSeconds)
            return preview.renderSnapshot(thermalLevel: thermal, isOnExternalPower: onPower,
                                          visibleMotion: visibleMotion, displayTimestampOverride: stamp)
        }
        #endif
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
        do {
            try store.save(state)
        } catch {
            print("[LookingGlass] Could not save world checkpoint")
        }
        do {
            try soak.save(to: soakURL)
        } catch {
            print("[LookingGlass] Could not save render metrics")
        }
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
