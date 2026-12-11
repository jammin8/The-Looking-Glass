import Foundation
import Testing
@testable import PortraitCore

@Suite("LivingRituals: Housekeeping, Lamplighter, Storms & Weekly Nose Print")
struct LivingRitualsTests {

    @Test("Housekeeping empties corridor recess, includes Sunday-only duster, and clears pine needles")
    func housekeepingAndSeasonalNeedles() {
        var ctrl = LivingRitualsController(worldSeed: 12345)
        // Transition out of Winter Yule leaves 3 fallen pine needles
        let idleSnap = HousekeepingSnapshot(phase: .idle, phaseProgress: 0, recessToolsVisible: true, actorUVX: 0.5, actorUVY: 0.5, emitCanineTailThumpCue: false)
        ctrl.observeSeasonAndHousekeeping(season: .winterYule, housekeeping: idleSnap)
        ctrl.observeSeasonAndHousekeeping(season: .springBlossom, housekeeping: idleSnap)
        #expect(ctrl.fallenPineNeedlesCount == 3)

        // Find active housekeeping second on a Sunday (2026-03-01 is a Sunday)
        var sawBesom = false
        var sawMop = false
        var sawDuster = false
        for sec in (9 * 3600 + 45 * 60)...(10 * 3600 + 45 * 60) {
            let h = sec / 3600
            let m = (sec % 3600) / 60
            let s = sec % 60
            let d = CivilDate(year: 2026, month: 3, day: 1, hour: h, minute: m, second: s)
            #expect(d.dayOfWeek == 0)
            let snap = ctrl.evaluateHousekeeping(localDate: d)
            if snap.phase == .besomSweeping {
                sawBesom = true
                #expect(snap.recessToolsVisible == false)
                ctrl.observeSeasonAndHousekeeping(season: .springBlossom, housekeeping: snap)
            } else if snap.phase == .mopGliding {
                sawMop = true
                #expect(snap.recessToolsVisible == false)
            } else if snap.phase == .dusterSundayOnly {
                sawDuster = true
                #expect(snap.recessToolsVisible == false)
            }
        }
        #expect(sawBesom && sawMop && sawDuster)
        // Besom swept away the 3 changeover pine needles!
        #expect(ctrl.fallenPineNeedlesCount == 0)

        // On Monday (2026-03-02), feather duster never appears
        var sawMondayDuster = false
        for sec in (9 * 3600 + 45 * 60)...(10 * 3600 + 45 * 60) {
            let d = CivilDate(year: 2026, month: 3, day: 2, hour: sec / 3600, minute: (sec % 3600) / 60, second: sec % 60)
            if ctrl.evaluateHousekeeping(localDate: d).phase == .dusterSundayOnly {
                sawMondayDuster = true
            }
        }
        #expect(sawMondayDuster == false)
    }

    @Test("Lamplighter pauses 2s at arch with dog tail thump and cascades chamber candles over 8 min")
    func lamplighterSequence() {
        let ctrl = LivingRitualsController(worldSeed: 777)
        let duskSec = 17 * 3600 + 30 * 60
        let atArch = CivilDate(year: 2026, month: 12, day: 10, hour: 17, minute: 30, second: 43)
        let snap = ctrl.evaluateLamplighter(localDate: atArch, civilDuskSecondsOfDay: duskSec)
        #expect(snap.phase == .archThresholdPause)
        #expect(snap.emitCanineTailThumpCue == true)
        #expect(abs(snap.corridorSpanT - 0.50) < 1e-6)

        // 9 minutes later, chamber candles are 100% lit
        let afterCascade = CivilDate(year: 2026, month: 12, day: 10, hour: 17, minute: 39, second: 30)
        let done = ctrl.evaluateLamplighter(localDate: afterCascade, civilDuskSecondsOfDay: duskSec)
        #expect(done.phase == .idle)
        #expect(done.chamberCandleCascade == 1.0)
    }

    @Test("Weekly cold-day Nose Print requires < 7 C, respects 7-day cooldown, and shrinks fog before print dries")
    func weeklyColdDayNosePrint() {
        var ctrl = LivingRitualsController(worldSeed: 99)
        let t0 = PortraitTimestamp(unixSeconds: 1_767_268_800)

        // Warm day rejected
        #expect(ctrl.triggerNosePrintIfEligible(at: t0, outdoorTempCelsius: 14.0, absenceSeconds: 3600) == false)
        // Cold day after absence accepted
        #expect(ctrl.triggerNosePrintIfEligible(at: t0, outdoorTempCelsius: 2.5, absenceSeconds: 3600) == true)
        // Second trigger within 7 days blocked
        #expect(ctrl.triggerNosePrintIfEligible(at: t0.adding(seconds: 86_400), outdoorTempCelsius: 1.0, absenceSeconds: 3600) == false)

        let bloom = ctrl.evaluateNosePrint(at: t0.adding(seconds: 7))
        #expect(bloom.phase == .breathFogBloom)
        #expect(bloom.frontGlassFog > 0.5)

        let linger = ctrl.evaluateNosePrint(at: t0.adding(seconds: 40))
        #expect(linger.phase == .nosePrintLingering)
        #expect(linger.frontGlassFog == 0.0)
        #expect(linger.nosePrintOpacity > 0.5)

        let dried = ctrl.evaluateNosePrint(at: t0.adding(seconds: 95))
        #expect(dried.phase == .idle)
        #expect(dried.nosePrintOpacity == 0.0)
    }

    @Test("Thunderstorm lightning enforces >= 40s cooldown")
    func lightningCooldownEnforced() {
        var ctrl = LivingRitualsController(worldSeed: 55)
        var flashTimes: [Int64] = []
        for s in Int64(0)..<Int64(400) {
            let f = ctrl.evaluateLightningFlash(at: PortraitTimestamp(unixSeconds: s), subSecondFraction: 0.0, isStormActive: true)
            if f > 0.99 {
                flashTimes.append(s)
            }
        }
        for i in 1..<flashTimes.count {
            #expect(flashTimes[i] - flashTimes[i - 1] >= LivingRitualsController.minLightningIntervalSeconds)
        }
    }
}
