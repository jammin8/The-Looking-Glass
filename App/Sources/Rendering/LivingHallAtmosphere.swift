import Foundation
import PortraitCore
import simd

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

struct MetalCandleEmitterGPU {
    var uv: SIMD2<Float>
    var radiusUV: Float
    var intensity: Float
    var flicker: Float
    var groupId: Int32
    var litWeight: Float
    var lean: Float
}

struct MetalLivingHallFXUniforms {
    var passage = SIMD4<Float>.zero
    var groupFlicker: SIMD4<Float>
    var hearthArchRect: SIMD4<Float>
    var dogBreathPane: SIMD4<Float>
    var reflZoneCenterX: SIMD4<Float>
    var reflZoneWidthX: SIMD4<Float>
    var galaxyCenterAndFlags: SIMD4<Float>
    var seasonOverlayAlpha: Float
    var hearthFireLive: Float
    var summerFirefliesWeight: Float
    var vaultGoldGlint: Float
    var emitterCount: Int32
    var hasGlassOakMask: Int32
    var hasSeasonOverlay: Int32
    var isWinterWeather: Int32
}

@MainActor
final class LivingHallAtmosphereController {
    private var entries: [HallEmittersManifest.EmitterEntry] = []
    private(set) var gpuEmitters: [MetalCandleEmitterGPU] = []
    private var lightGrid = HallLightGrid()
    var candleTiles: [SIMD2<UInt32>] { lightGrid.tiles }

    private func indexCandles() {
        lightGrid = HallLightGrid()
        for (index, light) in gpuEmitters.enumerated() {
            lightGrid.insert(index: index, uv: light.uv, radius: light.radiusUV)
        }
    }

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
                flicker: 0,
                groupId: Int32(clamping: e.groupId),
                litWeight: 1.0,
                lean: 0.0
            )
        }
        indexCandles()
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
        shaderTime: Float,
        elapsedSeconds: Double,
        snapshot: RenderSnapshot,
        resolvedSeason: HallSeasonMode,
        isYuleTreeVisible: Bool = true,
        isPortrait: Bool,
        roamingZone: String,
        breathPhase: Double,
        hasYuleLightGroup: Bool,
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

        func groupPulse(freqA: Double, freqB: Double, phase: Double, amp: Float) -> Float {
            let s = 0.58 * sin(elapsedSeconds * freqA + phase) + 0.42 * sin(elapsedSeconds * freqB + phase * 1.7)
            return 1.0 + Float(s) * amp
        }

        let isWinter = (resolvedSeason == .winterYule)
        let isSummer = (resolvedSeason == .summerGreen)
        let treeVisible = isYuleTreeVisible && (hasSeasonOverlay || hasYuleLightGroup)

        let candleBase = Float(max(0.0, min(1.0, snapshot.lighting.candlelight)))
        let group0 = groupPulse(freqA: 4.9, freqB: 10.7, phase: 0.4, amp: 0.065)
        let group1 = groupPulse(freqA: 4.1, freqB: 9.3, phase: 1.9, amp: 0.050)
        let group2 = groupPulse(freqA: 3.3, freqB: 7.9, phase: 3.2, amp: 0.040)
        let group3 = groupPulse(freqA: 3.7, freqB: 8.5, phase: 4.8, amp: 0.045)

        for i in 0..<gpuEmitters.count {
            let gid = gpuEmitters[i].groupId
            let isYuleTaper = (i < entries.count) ? (entries[i].group == "yule") : (gid == 3)
            if isYuleTaper && !treeVisible {
                gpuEmitters[i].litWeight = 0.0
            } else {
                let staggerThreshold = Float(i) / Float(max(1, gpuEmitters.count)) * 0.45
                let lit = max(0.0, min(1.0, (candleBase - staggerThreshold) / 0.25))
                gpuEmitters[i].litWeight = lit
                guard lit >= 0.02 else { continue }
                let seed = entries[i].phaseSeed
                let scaled = seed * 2.3
                let slow = floor((4.4 + (seed - floor(seed)) * 3.8) * 10) * 0.1
                let fast = floor((9.1 + (scaled - floor(scaled)) * 4.5) * 10) * 0.1
                gpuEmitters[i].flicker = 0.60 * sin(shaderTime * slow + seed)
                    + 0.40 * sin(shaderTime * fast + seed * 1.9)
                gpuEmitters[i].lean = sin(shaderTime * 3.1 + seed) * 0.0007
            }
        }

        let hearthRect = calibratedHearthRect ?? (isPortrait
            ? SIMD4<Float>(0.735, 0.365, 0.088, 0.068)
            : SIMD4<Float>(0.745, 0.375, 0.082, 0.072))

        let hearthFireLive: Float = isSummer ? 0.0 : Float(max(0.0, min(1.0, snapshot.lighting.hearthFire)))

        let outdoorTempC = snapshot.weather.temperatureCelsius ?? (isWinter ? 2.0 : 12.0)
        let isColdEnoughForBreath = outdoorTempC < 7.0
        let atColdWindow = (roamingZone == "window_seat") && isColdEnoughForBreath
        let exhaleProgress = max(0.0, min(1.0, (breathPhase - 0.34) / 0.60))
        let exhalePulse = atColdWindow ? Float(sin(exhaleProgress * .pi)) : 0
        if atColdWindow {
            breathFogEnvelope = max(0, min(1.0, breathFogEnvelope + Float(dt) * (0.28 * exhalePulse) - Float(dt) * 0.045))
        } else {
            breathFogEnvelope = max(0.0, breathFogEnvelope - Float(dt) * 0.055)
        }
        let paneUV = calibratedBreathPaneUV
            ?? projectedBreathPaneUV
            ?? (isPortrait ? SIMD2<Float>(0.205, 0.335) : SIMD2<Float>(0.260, 0.385))

        let reflCenterX = calibratedReflCenterX ?? (isPortrait
            ? SIMD4<Float>(0.18, 0.18, 0.45, 0.73)
            : SIMD4<Float>(0.09, 0.29, 0.50, 0.74))
        let reflWidthX = calibratedReflWidthX ?? (isPortrait
            ? SIMD4<Float>(0.09, 0.09, 0.09, 0.13)
            : SIMD4<Float>(0.08, 0.09, 0.08, 0.13))

        let galaxyCenter = calibratedGalaxyCenterUV ?? (isPortrait
            ? SIMD2<Float>(0.50, 0.875)
            : SIMD2<Float>(0.54, 0.960))

        let snowFalling = (snapshot.weather.kind == .snow && snapshot.weather.intensity > 0.05)

        let dayEpoch = UInt64(max(0, snapshot.timestamp.unixSeconds / 86_400))
        let fireflyNightAllowed = ((dayEpoch &* 2_654_435_761) % 3) == 0
        let isFireflyWindow = (snapshot.sky.dayPhase == .dusk || snapshot.sky.dayPhase == .evening)
        let firefliesW: Float = (isSummer && fireflyNightAllowed && isFireflyWindow) ? 1.0 : 0.0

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
