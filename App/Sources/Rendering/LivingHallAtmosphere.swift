import Foundation
import PortraitCore
import simd

/// Decoded pixel-calibrated candle & reflection metadata from `candle_emitters.json`.
struct HallEmittersManifest: Decodable, Sendable {
    struct EmitterEntry: Decodable, Sendable {
        let id: String
        let groupId: Int
        let group: String
        let uv: [Float]
        let radiusUV: Float
        let intensity: Float
        let phaseSeed: Float
    }

    struct ReflectionZoneEntry: Decodable, Sendable {
        let id: String
        let groupId: Int
        let group: String
        let centerUV: [Float]
        let halfSizeUV: [Float]
        let tint: [Float]
    }

    let orientation: String
    let width: Int
    let height: Int
    let emitterCount: Int
    let hearthArchRect: [Float]?
    let breathPaneUV: [Float]?
    let galaxyCenterUV: [Float]?
    let emitters: [EmitterEntry]
    let reflectionZones: [ReflectionZoneEntry]?
}

/// GPU-aligned 32-byte candle emitter record matching `CandleEmitterGPU` in `PortraitShaders.metal`.
struct MetalCandleEmitterGPU {
    var uv: SIMD2<Float>
    var radiusUV: Float
    var intensity: Float
    var phaseSeed: Float
    var groupId: Int32
    var litWeight: Float
    var pad0: Float
}

/// GPU-aligned 128-byte living hall atmosphere & fluid-FX uniform block matching `LivingHallFXUniforms`.
struct MetalLivingHallFXUniforms {
    /// Per-group live candle flicker multipliers: x=buffet, y=table, z=corridor, w=tree_or_hearth
    var groupFlicker: SIMD4<Float>
    /// Carved Gothic stone fireplace firebox (centerU, centerV, halfW, halfH) in bottom-left Metal UV
    var hearthArchRect: SIMD4<Float>
    /// Dog winter breath condensation on cold Gothic glass: (paneU, paneV, fogAmount 0..1, exhalePhase 0..1)
    var dogBreathPane: SIMD4<Float>
    /// Baked per-orientation oak floor reflection zone X centers (buffet, table, corridor, hearth/right)
    var reflZoneCenterX: SIMD4<Float>
    /// Baked per-orientation oak floor reflection zone X half-widths
    var reflZoneWidthX: SIMD4<Float>
    /// Per-orientation night vault galaxy center UV (x, y), unused z, and w=1.0 when live/Almanac snow is falling
    var galaxyCenterAndFlags: SIMD4<Float>
    /// Seasonal & lighting controls
    var seasonOverlayAlpha: Float      // 1.0 in Winter Yule (tree up), 0.0 when tree is taken down revealing carved fireplace
    var hearthFireLive: Float          // 0..1 calibrated directly from Almanac hearthFire (obeys banked embers & summer)
    var summerFirefliesWeight: Float   // 0..1 warm 2400K fireflies on ~1-in-3 calm summer dusk evenings
    var vaultGoldGlint: Float          // 0..1 night-only subtle celestial vault glow
    var emitterCount: Int32            // Number of active calibrated emitters in buffer(3) (0..56)
    var hasGlassOakMask: Int32         // 1 when lossless mask_glass_oak_vault.png is bound at texture(12)
    var hasSeasonOverlay: Int32        // 1 when seasonal tree overlay is bound at texture(13)
    var isWinterWeather: Int32         // 1 when exterior temperature supports snow/frost & dog window-breath fog
}

/// Evaluates deterministic, low-frequency physical flicker for every calibrated candle group,
/// winter window dog-breath condensation cycles, and rare warm-gold summer dusk firefly presence.
@MainActor
final class LivingHallAtmosphereController {
    private var entries: [HallEmittersManifest.EmitterEntry] = []
    private(set) var gpuEmitters: [MetalCandleEmitterGPU] = []
    private var calibratedHearthRect: SIMD4<Float>? = nil
    private var calibratedBreathPaneUV: SIMD2<Float>? = nil
    private var calibratedGalaxyCenterUV: SIMD2<Float>? = nil
    private var calibratedReflCenterX: SIMD4<Float>? = nil
    private var calibratedReflWidthX: SIMD4<Float>? = nil
    private var breathFogEnvelope: Float = 0.0
    private var lastUpdateSeconds: Double? = nil

    func load(from url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(HallEmittersManifest.self, from: data) else {
            entries = []
            gpuEmitters = []
            calibratedHearthRect = nil
            calibratedBreathPaneUV = nil
            calibratedGalaxyCenterUV = nil
            calibratedReflCenterX = nil
            calibratedReflWidthX = nil
            return false
        }
        if let hr = manifest.hearthArchRect, hr.count == 4 {
            calibratedHearthRect = SIMD4<Float>(hr[0], hr[1], hr[2], hr[3])
        } else {
            calibratedHearthRect = nil
        }
        if let bp = manifest.breathPaneUV, bp.count >= 2 {
            calibratedBreathPaneUV = SIMD2<Float>(bp[0], bp[1])
        } else {
            calibratedBreathPaneUV = nil
        }
        if let gc = manifest.galaxyCenterUV, gc.count >= 2 {
            calibratedGalaxyCenterUV = SIMD2<Float>(gc[0], gc[1])
        } else {
            calibratedGalaxyCenterUV = nil
        }
        if let zones = manifest.reflectionZones, !zones.isEmpty {
            var centers = SIMD4<Float>(0.18, 0.35, 0.50, 0.73)
            var widths = SIMD4<Float>(0.10, 0.10, 0.09, 0.13)
            for z in zones {
                guard z.centerUV.count >= 1, z.halfSizeUV.count >= 1 else { continue }
                let idx = max(0, min(3, z.groupId))
                centers[idx] = z.centerUV[0]
                widths[idx] = max(0.05, z.halfSizeUV[0])
            }
            calibratedReflCenterX = centers
            calibratedReflWidthX = widths
        } else {
            calibratedReflCenterX = nil
            calibratedReflWidthX = nil
        }
        entries = Array(manifest.emitters.prefix(56))
        gpuEmitters = entries.map { e in
            let u = e.uv.count >= 2 ? e.uv[0] : 0.5
            let v = e.uv.count >= 2 ? e.uv[1] : 0.5
            return MetalCandleEmitterGPU(
                uv: SIMD2<Float>(u, v),
                radiusUV: e.radiusUV,
                intensity: e.intensity,
                phaseSeed: e.phaseSeed,
                groupId: Int32(e.groupId),
                litWeight: 1.0,
                pad0: 0.0
            )
        }
        return !gpuEmitters.isEmpty
    }

    func clear() {
        entries = []
        gpuEmitters = []
        calibratedHearthRect = nil
        calibratedBreathPaneUV = nil
        calibratedGalaxyCenterUV = nil
        calibratedReflCenterX = nil
        calibratedReflWidthX = nil
        breathFogEnvelope = 0.0
    }

    func update(
        elapsedSeconds: Double,
        snapshot: RenderSnapshot,
        resolvedSeason: HallSeasonMode,
        isYuleTreeVisible: Bool = true,
        isPortrait: Bool,
        roamingZone: String,
        projectedBreathPaneUV: SIMD2<Float>? = nil,
        hasGlassOakMask: Bool,
        hasSeasonOverlay: Bool
    ) -> MetalLivingHallFXUniforms {
        let dt: Double
        if let prev = lastUpdateSeconds {
            dt = max(0.0, min(0.25, elapsedSeconds - prev))
        } else {
            dt = 0.0
        }
        lastUpdateSeconds = elapsedSeconds

        // Smooth continuous low-frequency organic beeswax flicker per candle group (no 10 Hz stutter!)
        func groupPulse(freqA: Double, freqB: Double, phase: Double, amp: Float) -> Float {
            let s = 0.58 * sin(elapsedSeconds * freqA + phase) + 0.42 * sin(elapsedSeconds * freqB + phase * 1.7)
            return 1.0 + Float(s) * amp
        }

        let isWinter = (resolvedSeason == .winterYule)
        let isSummer = (resolvedSeason == .summerGreen)
        let treeVisible = isYuleTreeVisible && hasSeasonOverlay

        // Candle intensity tracks real dusk/evening ritual: low/unlit in bright noon, rich at twilight/evening!
        let candleBase = Float(max(0.0, min(1.0, snapshot.lighting.candlelight)))
        let group0 = groupPulse(freqA: 4.9, freqB: 10.7, phase: 0.4, amp: 0.065) // Buffet pair (±6.5%)
        let group1 = groupPulse(freqA: 4.1, freqB: 9.3, phase: 1.9, amp: 0.050)  // Dining candelabra (±5%)
        let group2 = groupPulse(freqA: 3.3, freqB: 7.9, phase: 3.2, amp: 0.040)  // Corridor sconces (±4%)
        let group3 = groupPulse(freqA: 3.7, freqB: 8.5, phase: 4.8, amp: 0.045)  // Pine tree / hearth sconces (±4.5%)

        // Update per-emitter lit weights (hide Yule pine candle emitters when tree is removed in non-winter;
        // keep permanent NE hearth iron lanterns always lit!)
        for i in 0..<gpuEmitters.count {
            let gid = gpuEmitters[i].groupId
            let isYuleTaper = (i < entries.count) ? (entries[i].group == "yule") : (gid == 3)
            if isYuleTaper && !treeVisible {
                gpuEmitters[i].litWeight = 0.0
            } else {
                // Staggered sequential dusk lighting across emitters using deterministic index ramp
                let staggerThreshold = Float(i) / Float(max(1, gpuEmitters.count)) * 0.45
                let lit = max(0.0, min(1.0, (candleBase - staggerThreshold) / 0.25))
                gpuEmitters[i].litWeight = lit
            }
        }

        // Monumental NE baronial stone fireplace opening anchor (loaded from baked scene emitters or calibrated fallback)
        let hearthRect = calibratedHearthRect ?? (isPortrait
            ? SIMD4<Float>(0.735, 0.365, 0.088, 0.068)
            : SIMD4<Float>(0.745, 0.375, 0.082, 0.072))

        // Respect Almanac hearthFire directly (banked embers 0.27 at 3 am, low fire unplugged, 0.0 in summer!)
        let hearthFireLive: Float = isSummer ? 0.0 : Float(max(0.0, min(1.0, snapshot.lighting.hearthFire)))

        // Dog winter breath condensation on the cold Gothic leaded window ONLY when outdoor temp < 7°C!
        let outdoorTempC = snapshot.weather.temperatureCelsius ?? (isWinter ? 2.0 : 12.0)
        let isColdEnoughForBreath = outdoorTempC < 7.0
        let atColdWindow = (roamingZone == "window_seat") && isColdEnoughForBreath
        let breathCycle = Float(elapsedSeconds.truncatingRemainder(dividingBy: 3.2) / 3.2) // ~0.31 Hz calm breathing
        let exhalePulse = max(0.0, sin(breathCycle * .pi * 2.0))
        if atColdWindow {
            // Blooms gently on each exhale, evaporates smoothly over ~22s
            breathFogEnvelope = min(1.0, breathFogEnvelope + Float(dt) * (0.28 * exhalePulse) - Float(dt) * 0.045)
        } else {
            breathFogEnvelope = max(0.0, breathFogEnvelope - Float(dt) * 0.055)
        }
        let paneUV = calibratedBreathPaneUV
            ?? projectedBreathPaneUV
            ?? (isPortrait ? SIMD2<Float>(0.205, 0.335) : SIMD2<Float>(0.260, 0.385))

        // Calibrated v4 oak floor reflection bands (baked from emitters or v4 orientation defaults)
        let reflCenterX = calibratedReflCenterX ?? (isPortrait
            ? SIMD4<Float>(0.18, 0.18, 0.45, 0.73)
            : SIMD4<Float>(0.09, 0.29, 0.50, 0.74))
        let reflWidthX = calibratedReflWidthX ?? (isPortrait
            ? SIMD4<Float>(0.09, 0.09, 0.09, 0.13)
            : SIMD4<Float>(0.08, 0.09, 0.08, 0.13))

        // Per-orientation vault galaxy center (portrait dome vs. landscape off-center high dome)
        let galaxyCenter = calibratedGalaxyCenterUV ?? (isPortrait
            ? SIMD2<Float>(0.50, 0.875)
            : SIMD2<Float>(0.54, 0.960))

        // Gate snow strictly on actual wintry precipitation (never snowing under clear sunny sky!)
        let snowFalling = (snapshot.weather.kind == .snow && snapshot.weather.intensity > 0.05)

        // Rare warm-gold summer dusk fireflies: ~1 evening in 3 during dusk/evening only (never dusk-to-dawn every night!)
        let dayEpoch = UInt64(max(0, snapshot.timestamp.unixSeconds / 86_400))
        let fireflyNightAllowed = ((dayEpoch &* 2_654_435_761) % 3) == 0
        let isFireflyWindow = (snapshot.sky.dayPhase == .dusk || snapshot.sky.dayPhase == .evening)
        let firefliesW: Float = (isSummer && fireflyNightAllowed && isFireflyWindow) ? 1.0 : 0.0

        // Night-only floating holographic spiral galaxy drifting softly inside the real stone Gothic vault dome
        // (strictly 0.0 during daylight so pure carved limestone vaulting shines unobstructed!)
        let vaultGlint: Float
        switch snapshot.sky.dayPhase {
        case .deepNight, .night:
            vaultGlint = 1.0
        case .evening:
            vaultGlint = 0.65
        case .dusk:
            vaultGlint = 0.28
        default:
            vaultGlint = 0.0
        }

        return MetalLivingHallFXUniforms(
            groupFlicker: SIMD4<Float>(group0, group1, group2, group3),
            hearthArchRect: hearthRect,
            dogBreathPane: SIMD4<Float>(paneUV.x, paneUV.y, breathFogEnvelope, exhalePulse),
            reflZoneCenterX: reflCenterX,
            reflZoneWidthX: reflWidthX,
            galaxyCenterAndFlags: SIMD4<Float>(galaxyCenter.x, galaxyCenter.y, 0.0, snowFalling ? 1.0 : 0.0),
            seasonOverlayAlpha: treeVisible ? 1.0 : 0.0,
            hearthFireLive: hearthFireLive,
            summerFirefliesWeight: firefliesW,
            vaultGoldGlint: vaultGlint,
            emitterCount: Int32(gpuEmitters.count),
            hasGlassOakMask: hasGlassOakMask ? 1 : 0,
            hasSeasonOverlay: hasSeasonOverlay ? 1 : 0,
            isWinterWeather: isColdEnoughForBreath ? 1 : 0
        )
    }
}
