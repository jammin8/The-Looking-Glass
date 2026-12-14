import Foundation
import Testing
@testable import PortraitCore

@Suite("PortraitCore Deterministic Engine Tests")
struct PortraitCoreTests {

    @Test("Civil calendar round-trips leap years and epoch boundaries exactly")
    func civilCalendarRoundTrip() {
        let dates: [(Int, Int, Int)] = [
            (1970, 1, 1),
            (2000, 2, 29),
            (2024, 2, 29),
            (2026, 12, 9),
            (2030, 7, 4),
            (2100, 3, 1)
        ]
        for (y, m, d) in dates {
            let days = CivilDate.daysFromCivil(year: y, month: m, day: d)
            let rt = CivilDate.civilFromDays(days)
            #expect(rt.year == y && rt.month == m && rt.day == d)
        }
        let winter = CivilDate(year: 2026, month: 12, day: 9)
        #expect(winter.season(northernHemisphere: true) == .winter)
        #expect(winter.season(northernHemisphere: false) == .summer)
    }

    @Test("ClockSanityGuard blocks 1970/2001 dead-battery clock resets and backward jumps")
    func clockSanityGuardProtectsAlmanac() {
        let checkpoint = PortraitTimestamp(unixSeconds: 1_796_860_800)
        var guardClock = ClockSanityGuard(initialCheckpoint: checkpoint, initialMonotonicSeconds: 100)

        let (resolved1, trusted1) = guardClock.resolve(
            wallClock: PortraitTimestamp(unixSeconds: 0),
            monotonicSeconds: 160
        )
        #expect(trusted1 == false)
        #expect(resolved1.unixSeconds == checkpoint.unixSeconds + 60)

        let recovered = PortraitTimestamp(unixSeconds: checkpoint.unixSeconds + 120)
        let (resolved2, trusted2) = guardClock.resolve(wallClock: recovered, monotonicSeconds: 220)
        #expect(trusted2 == true)
        #expect(resolved2 == recovered)
    }

    @Test("Almanac weather is stateless, coherent, and respects live Wi-Fi override TTL")
    func weatherCoherenceAndLiveOverride() {
        let almanac = Almanac(worldSeed: 42)
        let t0 = PortraitTimestamp(unixSeconds: 1_767_225_600)
        let wA = almanac.weather(at: t0)
        let wB = almanac.weather(at: t0)
        #expect(wA == wB)
        #expect(wA.isLiveOverride == false)

        let live = LiveWeatherSnapshot(condition: .snow, intensity: 0.85, fetchedAt: t0, ttlSeconds: 3600)
        let wLive = almanac.weather(at: t0.adding(seconds: 600), liveOverride: live)
        #expect(wLive.isLiveOverride == true)
        #expect(wLive.kind == .snow)

        let wExpired = almanac.weather(at: t0.adding(seconds: 7200), liveOverride: live)
        #expect(wExpired.isLiveOverride == false)
    }

    @Test("Near-off overnight dim window reduces display brightness during 00:00–06:00")
    func overnightDimWindow() {
        let almanac = Almanac(worldSeed: 7, nightDim: .defaultOvernight)
        let nightDate = CivilDate(year: 2026, month: 12, day: 9, hour: 2, minute: 30)
        let noonDate = CivilDate(year: 2026, month: 12, day: 9, hour: 12, minute: 0)

        let nightSky = OfflineAstronomy.evaluate(date: nightDate, location: .fictionalStorybookDefault)
        let noonSky = OfflineAstronomy.evaluate(date: noonDate, location: .fictionalStorybookDefault)
        let weather = WeatherState(kind: .clear, intensity: 0.1, cloudCover: 0.1, windStrength: 0.1, isLiveOverride: false)

        let nightLight = almanac.lighting(date: nightDate, sky: nightSky, weather: weather)
        let noonLight = almanac.lighting(date: noonDate, sky: noonSky, weather: weather)

        #expect(nightLight.isNightDimWindow == true)
        #expect(nightLight.displayBrightness <= 0.10)
        #expect(nightLight.hearthFire <= 0.30)
        #expect(nightLight.candlelight <= 0.05)
        #expect(noonLight.isNightDimWindow == false)
        #expect(noonLight.displayBrightness > nightLight.displayBrightness)
    }

    @Test("RoomGraph.cottageCornerNook spots project from SceneCamera.cottage within 0.002 and maintain monotonic zOrder")
    func roomGraphCameraProjectionInvariant() {
        let cam = SceneCamera.cottage
        let onScreen = RoomGraph.cottageCornerNook.spots.filter { !$0.isOffscreen }
        for spot in RoomGraph.cottageCornerNook.spots {
            let projected = cam.project(spot.world)
            #expect(abs(spot.position.x - projected.x) <= 0.002)
            #expect(abs(spot.position.y - projected.y) <= 0.002)
            let expectedScale = cam.depthScale(depthM: spot.world.y)
            #expect(abs(spot.depthScale - expectedScale) <= 0.002)
        }
        let sortedByDepth = onScreen.sorted { $0.depthScale < $1.depthScale }
        for i in 1..<sortedByDepth.count {
            #expect(sortedByDepth[i].zOrder >= sortedByDepth[i - 1].zOrder)
        }
    }

    @Test("Rare event opportunity windows enforce gaps, privacy-safe ledger, presence gating, and non-mutating preview")
    func rareEventSchedulerInvariants() {
        let scheduler = RareEventScheduler(worldSeed: 999)
        var ledger = EventConsumptionLedger()

        let w0 = scheduler.window(forBlock: 340)
        let w1 = scheduler.window(forBlock: 341)
        #expect(w1.startDayEpoch - w0.endDayEpoch >= 24)

        let firstNightDate = CivilDate(
            timestamp: PortraitTimestamp(unixSeconds: w0.startDayEpoch * 86_400 + 21 * 3600)
        )
        let resNoPresence = scheduler.evaluate(
            now: firstNightDate.toTimestamp(),
            localDate: firstNightDate,
            sensorsEnabled: true,
            continuousPresenceSeconds: 30,
            ledger: &ledger
        )
        #expect(resNoPresence == nil)
        #expect(ledger.consumedWindowIDs.isEmpty)

        let preview = scheduler.makePreviewEvent(at: firstNightDate.toTimestamp())
        #expect(preview.isPreview == true)
        #expect(ledger.consumedWindowIDs.isEmpty)

        let resPresence = scheduler.evaluate(
            now: firstNightDate.toTimestamp(),
            localDate: firstNightDate,
            sensorsEnabled: true,
            continuousPresenceSeconds: 150,
            ledger: &ledger
        )
        #expect(resPresence != nil)
        #expect(ledger.hasConsumed(w0.windowID))

        let resRepeat = scheduler.evaluate(
            now: firstNightDate.toTimestamp().adding(seconds: 600),
            localDate: firstNightDate,
            sensorsEnabled: true,
            continuousPresenceSeconds: 300,
            ledger: &ledger
        )
        #expect(resRepeat == nil)

        let finalNightDate = CivilDate(
            timestamp: PortraitTimestamp(unixSeconds: w1.endDayEpoch * 86_400 + 23 * 3600)
        )
        let resFallback = scheduler.evaluate(
            now: finalNightDate.toTimestamp(),
            localDate: finalNightDate,
            sensorsEnabled: false,
            continuousPresenceSeconds: 0,
            ledger: &ledger
        )
        #expect(resFallback != nil)
        #expect(ledger.hasConsumed(w1.windowID))
    }

    @Test("Pose transition graph forbids sleeping directly to walking")
    func poseTransitionLegality() {
        #expect(PoseTransitionGraph.isLegalTransition(from: .sleeping, to: .walking) == false)
        #expect(PoseTransitionGraph.isLegalTransition(from: .sleeping, to: .lyingAwake) == true)
        #expect(PoseTransitionGraph.nextLegalStep(from: .sleeping, toward: .walking) == .lyingAwake)
    }

    @Test("WorldEngine golden determinism and zero replay storm across large clock jump")
    func determinismAndResumeReconciliation() {
        let t0 = PortraitTimestamp(unixSeconds: 1_767_225_600)
        var engineA = WorldEngine(worldSeed: 12345, initialWallClock: t0)
        var engineB = WorldEngine(worldSeed: 12345, initialWallClock: t0)

        for step in 1...120 {
            let t = t0.adding(seconds: Int64(step * 60))
            engineA.advance(wallClock: t, monotonicSeconds: Int64(step * 60))
            engineB.advance(wallClock: t, monotonicSeconds: Int64(step * 60))
        }

        #expect(engineA.dogs == engineB.dogs)
        #expect(engineA.reservations == engineB.reservations)
        #expect(engineA.diagnostics == engineB.diagnostics)

        let transitionsBefore = engineA.diagnostics.totalTransitions
        let afterJump = t0.adding(seconds: 120 * 60 + 14 * 86_400)
        engineA.advance(wallClock: afterJump, monotonicSeconds: 120 * 60 + 10)
        #expect(engineA.diagnostics.totalTransitions == transitionsBefore)
        #expect(engineA.diagnostics.illegalTransitionAttempts == 0)
        #expect(!engineA.reservations.hasCapacityViolation(in: engineA.room))
    }

    @Test("WorldStateStore writes atomically and recovers from corrupt primary using last-good backup")
    func atomicPersistenceAndCorruptionRecovery() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("portrait-core-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = WorldStateStore(directoryURL: tmpDir)
        let engine = WorldEngine(worldSeed: 77)
        let state1 = PersistedWorldState(packageID: "demo-portrait", packageVersion: "1.0.0", engine: engine)
        try store.save(state1)

        try store.save(state1)
        if case .loadedPrimary(let loaded) = store.load() {
            #expect(loaded == state1)
        } else {
            Issue.record("Expected loadedPrimary")
        }

        try Data("{corrupt json".utf8).write(to: store.primaryURL)
        if case .recoveredFromBackup(let recovered) = store.load() {
            #expect(recovered == state1)
        } else {
            Issue.record("Expected recoveredFromBackup")
        }
    }

    @Test("PackageValidator rejects path traversal, executable files, and compressed ZIP entries")
    func packageValidationSecurity() throws {
        #expect(throws: PackageValidationError.self) {
            try PackageValidator.validatePath("../etc/passwd")
        }
        #expect(throws: PackageValidationError.self) {
            try PackageValidator.validatePath("shaders/custom.metal")
        }
        try PackageValidator.validatePath("environment/room_day.ktx")

        func makeLocalHeader(path: String, payload: Data, method: UInt16) -> Data {
            var d = Data()
            func appendU16(_ v: UInt16) {
                d.append(UInt8(v & 0xFF))
                d.append(UInt8((v >> 8) & 0xFF))
            }
            func appendU32(_ v: UInt32) {
                d.append(UInt8(v & 0xFF))
                d.append(UInt8((v >> 8) & 0xFF))
                d.append(UInt8((v >> 16) & 0xFF))
                d.append(UInt8((v >> 24) & 0xFF))
            }
            let nameBytes = Data(path.utf8)
            appendU32(0x0403_4B50)
            appendU16(20)
            appendU16(0)
            appendU16(method)
            appendU16(0)
            appendU16(0)
            appendU32(0)
            appendU32(UInt32(payload.count))
            appendU32(UInt32(payload.count))
            appendU16(UInt16(nameBytes.count))
            appendU16(0)
            d.append(nameBytes)
            d.append(payload)
            return d
        }

        let validZip = makeLocalHeader(path: "manifest.json", payload: Data("{}".utf8), method: 0)
        let entries = try PackageValidator.inspectStoreOnlyZip(validZip)
        #expect(entries.count == 1)
        #expect(entries[0].path == "manifest.json")

        for invalid in [Data(), validZip + validZip, validZip + Data([0])] {
            #expect(throws: PackageValidationError.self) {
                _ = try PackageValidator.inspectStoreOnlyZip(invalid)
            }
        }
        let compressedZip = makeLocalHeader(path: "manifest.json", payload: Data("{}".utf8), method: 8)
        #expect(throws: PackageValidationError.self) {
            _ = try PackageValidator.inspectStoreOnlyZip(compressedZip)
        }
    }

    @Test("Resume cancels abandoned routes and reserves each occupied spot")
    func interruptedRoute() throws {
        let start = PortraitTimestamp(unixSeconds: 1_767_268_800)
        var engine = WorldEngine(worldSeed: 12345, initialWallClock: start)
        for step in 1...3600 {
            let time = Int64(step)
            engine.advance(wallClock: start.adding(seconds: time), monotonicSeconds: time)
            if !engine.dogs.contains(where: { $0.targetSpotID != nil }) { continue }
            let later = time + 7200
            engine.reconcileAfterResume(wallClock: start.adding(seconds: later), monotonicSeconds: later)
            for dog in engine.dogs {
                #expect(dog.targetSpotID == nil)
                #expect(engine.reservations.reservedSpot(for: dog.id) == dog.currentSpotID)
            }
            #expect(!engine.reservations.hasCapacityViolation(in: engine.room))
            return
        }
        Issue.record("No route began")
    }

    @Test("Rare preview is visible on the live clock and leaves scheduling alone")
    func previewIsolation() {
        let start = PortraitTimestamp(unixSeconds: 1_767_268_800)
        var engine = WorldEngine(worldSeed: 12345, initialWallClock: start)
        let ledger = engine.ledger
        engine.triggerRareEventPreview(at: start, monotonicSeconds: 0)
        engine.advance(wallClock: start.adding(seconds: 2), monotonicSeconds: 2)
        let snapshot = engine.renderSnapshot(displayTimestampOverride: start.adding(seconds: 3600))
        #expect(snapshot.activeRareEvent?.isPreview == true)
        #expect(snapshot.spectralIntensity > 0)
        #expect(engine.activeRareEvent == nil)
        #expect(engine.ledger == ledger)
    }

    @Test("Time preview override leaves live ClockSanityGuard untouched and restore(from:) preserves state")
    func timePreviewAndStateRestore() {
        let t0 = PortraitTimestamp(unixSeconds: 1_767_268_800)
        var engine = WorldEngine(worldSeed: 9001, initialWallClock: t0)
        for step in 1...40 {
            engine.advance(wallClock: t0.adding(seconds: Int64(step * 60)), monotonicSeconds: Int64(step * 60))
        }
        let checkpointBefore = engine.clockGuard.lastTrustedCheckpoint
        let previewSnap = engine.renderSnapshot(displayTimestampOverride: checkpointBefore.adding(seconds: 12 * 3600))
        #expect(previewSnap.timestamp == checkpointBefore.adding(seconds: 12 * 3600))
        #expect(engine.clockGuard.lastTrustedCheckpoint == checkpointBefore)

        let saved = PersistedWorldState(packageID: "stone-hearth", packageVersion: "0.1.0", engine: engine)
        var restored = WorldEngine(worldSeed: saved.worldSeed, initialWallClock: saved.savedAt)
        restored.restore(from: saved)
        #expect(restored.dogs == engine.dogs)
        #expect(restored.rng == engine.rng)
        #expect(restored.props == engine.props)
        #expect(restored.ledger == engine.ledger)
    }

    @Test("Season calendar maps Jan 16–Feb 29 to winterYule and gates Yule tree to Dec 1–Jan 6")
    func seasonCalendarBoundaries() {
        let auto = HallSeasonMode.autoCalendar
        #expect(auto.resolvedSeason(month: 12, day: 1) == .winterYule)
        #expect(auto.resolvedSeason(month: 1, day: 15) == .winterYule)
        #expect(auto.resolvedSeason(month: 1, day: 16) == .winterYule)
        #expect(auto.resolvedSeason(month: 2, day: 28) == .winterYule)
        #expect(auto.resolvedSeason(month: 2, day: 29) == .winterYule)
        #expect(auto.resolvedSeason(month: 3, day: 1) == .springBlossom)
        #expect(auto.resolvedSeason(month: 6, day: 1) == .summerGreen)
        #expect(auto.resolvedSeason(month: 9, day: 1) == .autumnHarvest)

        #expect(auto.isYuleTreeVisible(month: 12, day: 25) == true)
        #expect(auto.isYuleTreeVisible(month: 1, day: 6) == true)
        #expect(auto.isYuleTreeVisible(month: 1, day: 7) == false)
        #expect(auto.isYuleTreeVisible(month: 2, day: 14) == false)

        let feb14 = PortraitTimestamp(unixSeconds: 1_771_027_200)
        #expect(auto.resolvedSeason(at: feb14, utcOffsetSeconds: 0) == .winterYule)
        #expect(auto.resolvedSeason(at: feb14, utcOffsetSeconds: 0, northernHemisphere: false) == .summerGreen)
    }

    @Test("In-place settings and DST updates preserve dogs, RNG, props, and rare-event ledger")
    func inPlaceSettingsAndDSTPreserveState() {
        let t0 = PortraitTimestamp(unixSeconds: 1_767_268_800)
        var engine = WorldEngine(worldSeed: 4242, initialWallClock: t0)
        for step in 1...25 {
            engine.advance(wallClock: t0.adding(seconds: Int64(step * 60)), monotonicSeconds: Int64(step * 60))
        }
        let dogsBefore = engine.dogs
        let rngBefore = engine.rng
        let propsBefore = engine.props
        let ledgerBefore = engine.ledger

        let oldOffset = engine.almanac.location.utcOffsetSeconds
        engine.updateUtcOffsetSeconds(oldOffset + 3600)
        engine.updateNightDim(NightDimSchedule(
            enabled: false,
            startMinute: 0,
            endMinute: 360,
            nightBrightnessFloor: 0.08,
            dayBrightnessTarget: 0.72
        ))

        #expect(engine.almanac.location.utcOffsetSeconds == oldOffset + 3600)
        #expect(engine.almanac.nightDim.enabled == false)
        #expect(engine.dogs == dogsBefore)
        #expect(engine.rng == rngBefore)
        #expect(engine.props == propsBefore)
        #expect(engine.ledger == ledgerBefore)
    }

    @Test("LiveWeatherSnapshot decodes backward-compatibly with and without temperatureCelsius")
    func liveWeatherTemperatureCompatibility() throws {
        let legacyJSON = """
        {"condition":"snow","intensity":0.8,"fetchedAt":{"unixSeconds":1767268800},"ttlSeconds":10800}
        """
        let decodedLegacy = try JSONDecoder().decode(LiveWeatherSnapshot.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.condition == .snow)
        #expect(decodedLegacy.temperatureCelsius == nil)

        let withTemp = LiveWeatherSnapshot(
            condition: .snow,
            intensity: 0.7,
            fetchedAt: PortraitTimestamp(unixSeconds: 1_767_268_800),
            temperatureCelsius: -2.5
        )
        let roundTripped = try JSONDecoder().decode(LiveWeatherSnapshot.self, from: JSONEncoder().encode(withTemp))
        #expect(roundTripped.temperatureCelsius == -2.5)
    }
}
