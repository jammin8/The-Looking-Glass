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
}

/// Serialized main-actor session owner connecting `WorldEngine`, atomic persistence,
/// sensor observations, thermal/brightness governance, and Phase 0A diagnostics.
@MainActor
final class PortraitSessionController {
    private var engine: WorldEngine
    private let store: WorldStateStore
    let sensors: SensorManager

    private let bootMonotonic = ProcessInfo.processInfo.systemUptime
    private var lastSaveUptime: TimeInterval = 0
    private var lastTickUptime: TimeInterval = 0

    /// Optional owner/developer time-of-day preview offset (hours); 0.0 = live device local time.
    var previewHourOffset: Double = 0.0

    /// Watermark threshold (MiB) triggering a soft GPU cache rebuild instead of scheduled exit.
    private let memoryWatermarkMiB: Double = 360.0
    var onSoftRebuildRequested: (() -> Void)?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let stateDir = appSupport.appendingPathComponent("LivingPortraitState", isDirectory: true)
        self.store = WorldStateStore(directoryURL: stateDir)

        let nowSec = Int64(Date().timeIntervalSince1970)
        let tzOffset = Int64(TimeZone.current.secondsFromGMT())
        let loc = CoarseLocation(
            latitudeDegrees: CoarseLocation.fictionalStorybookDefault.latitudeDegrees,
            longitudeDegrees: CoarseLocation.fictionalStorybookDefault.longitudeDegrees,
            utcOffsetSeconds: tzOffset
        )

        var newEngine = WorldEngine(
            location: loc,
            nightDim: .defaultOvernight,
            initialWallClock: PortraitTimestamp(unixSeconds: nowSec),
            initialMonotonicSeconds: 0,
            maxEnabledTier: .tier1AmbientAndKnock
        )

        // Restore persisted world checkpoint if present & valid
        switch store.load() {
        case .loadedPrimary(let persisted), .recoveredFromBackup(let persisted):
            newEngine = WorldEngine(
                worldSeed: persisted.worldSeed,
                location: loc,
                nightDim: .defaultOvernight,
                initialWallClock: persisted.savedAt,
                initialMonotonicSeconds: 0,
                maxEnabledTier: .tier1AmbientAndKnock
            )
            newEngine.reconcileAfterResume(
                wallClock: PortraitTimestamp(unixSeconds: nowSec),
                monotonicSeconds: 0
            )
        case .missingOrCorrupt:
            break
        }

        self.engine = newEngine
        self.sensors = SensorManager()

        self.sensors.onObservation = { [weak self] obs in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let now = self.effectiveWallClock()
                self.engine.ingest(observation: obs, wallClock: now)
            }
        }
    }

    func start(screen: UIScreen?) {
        sensors.updateDeviceMetrics(screen: screen)
        sensors.setTier(.tier1AmbientAndKnock)
        saveCheckpoint()
    }

    func handleWillResignOrBackground() {
        saveCheckpoint()
    }

    func handleDidBecomeActive(screen: UIScreen?) {
        let now = effectiveWallClock()
        engine.reconcileAfterResume(wallClock: now, monotonicSeconds: monotonicSecondsNow())
        sensors.updateDeviceMetrics(screen: screen)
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
        engine.ingest(observation: obs, wallClock: effectiveWallClock())
    }

    func triggerRarePreview() {
        engine.triggerRareEventPreview(at: effectiveWallClock(), monotonicSeconds: monotonicSecondsNow())
    }

    func stepIfNeeded(screen: UIScreen?) -> RenderSnapshot {
        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime - lastTickUptime >= 0.5 {
            lastTickUptime = uptime
            engine.advance(wallClock: effectiveWallClock(), monotonicSeconds: monotonicSecondsNow())
            sensors.updateDeviceMetrics(screen: screen)

            let mem = Self.residentMemoryMiB()
            if mem > memoryWatermarkMiB {
                onSoftRebuildRequested?()
            }
        }

        // Atomic state checkpoint every 2 minutes (never per frame)
        if uptime - lastSaveUptime >= 120.0 {
            saveCheckpoint()
        }

        let thermal = currentThermalLevel()
        let onPower = sensors.telemetry.isOnExternalPower
        let snap = engine.renderSnapshot(thermalLevel: thermal, isOnExternalPower: onPower)

        // Apply gentle brightness governance only when night dim window is active
        if snap.lighting.isNightDimWindow, let screen {
            let desired = CGFloat(snap.lighting.displayBrightness)
            if abs(screen.brightness - desired) > 0.04 {
                screen.brightness = desired
            }
        }

        return snap
    }

    func makeDiagnostics(rendererTelemetry: RendererTelemetry) -> ProbeDiagnosticsSnapshot {
        let thermal = currentThermalLevel()
        let snap = engine.renderSnapshot(thermalLevel: thermal, isOnExternalPower: sensors.telemetry.isOnExternalPower)
        return ProbeDiagnosticsSnapshot(
            thermalState: thermal,
            residentMemoryMiB: Self.residentMemoryMiB(),
            renderer: rendererTelemetry,
            sensor: sensors.telemetry,
            worldSnapshot: snap,
            clockTrusted: snap.mantelClockTrusted,
            timeOffsetHours: previewHourOffset
        )
    }

    func saveCheckpoint() {
        lastSaveUptime = ProcessInfo.processInfo.systemUptime
        let state = PersistedWorldState(
            packageID: "demo-portrait",
            packageVersion: "0.1.0",
            engine: engine
        )
        try? store.save(state)
    }

    private func effectiveWallClock() -> PortraitTimestamp {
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
