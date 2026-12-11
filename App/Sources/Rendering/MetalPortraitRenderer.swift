import Foundation
import Metal
import MetalKit
import PortraitCore
import PortraitMotion
import QuartzCore
import UIKit

struct MetalRoomUniforms {
    var resolution: SIMD2<Float>
    var fireAnchorUV: SIMD2<Float>
    var candleLAnchorUV: SIMD2<Float>
    var candleRAnchorUV: SIMD2<Float>
    var owlAnchorUV: SIMD2<Float>
    var windowCenterUV: SIMD2<Float>
    var heroDogCenterUV: SIMD2<Float>
    var heroDogSizeUV: SIMD2<Float>
    var passPeaks: SIMD4<Float>
    var fireboxRect: SIMD4<Float>
    var fireGlowParams: SIMD4<Float>
    var windowRect: SIMD4<Float>
    var sunbeamDir: SIMD2<Float>
    var dogPoseBlend: Float
    var timeSeconds: Float
    var fireFlicker: Float
    var windowSun: Float
    var exteriorSky: Float
    var hearthFire: Float
    var candlelight: Float
    var moonlight: Float
    var weatherIntensity: Float
    var weatherKind: Int32
    var spectralIntensity: Float
    var grainStrength: Float
    var blackFloor: Float
    var roomStyle: Int32
    var owlVisibility: Float
    var dogBreathPhase: Float
    var dogAttention: Float
    var dogBlinkAmount: Float
    var hasHeroDogSprite: Int32
    var pad0: Float
    var pad1: Float
    var pad2: Float
}

private struct RoomPassManifest: Decodable {
    var style: String?
    var orientation: String?
    var peaks: [String: Float]?
    var anchors: [String: [Float]]?
}

private struct PaintedRoomManifest: Decodable {
    var mode: String?
    var style: String?
    var orientation: String?
    var hasFire: Bool?
    var fireboxCenter: [Float]?
    var fireboxHalfSize: [Float]?
    var fireGlowCenter: [Float]?
    var fireGlowRadius: Float?
    var windowCenter: [Float]?
    var windowHalfSize: [Float]?
    var sunbeamDir: [Float]?
}

struct MetalRoamUniforms {
    var footUV: SIMD2<Float>
    var spriteSizeUV: SIMD2<Float>
    var lightmapUV: SIMD2<Float>
    var castShadowDirUV: SIMD2<Float>
    var warmIrradiance: SIMD4<Float>
    var coolIrradiance: SIMD4<Float>
    var daybedPatchWeight: Float
    var spriteWeight: Float
    var dogDepthM: Float
    var depthMinM: Float
    var depthMaxM: Float
    var elevationM: Float
    var poseCrossfade: Float
    var flipX: Float
    var isActive: Int32
    var skipDepthOcc: Float
    var stridePhase: Float
    var hasSpatialProbes: Int32
    var supportElevationM: Float
    var depthBiasM: Float
    var padRoam0: Float
    var padRoam1: Float
}

struct MetalStrokeCardInstance {
    var center: SIMD2<Float>
    var size: SIMD2<Float>
    var angle: Float
    var depth: Float
    var fireResponse: Float
    var windowResponse: Float
    var baseColor: SIMD4<Float>
}

/// GPU-aligned 160-byte uniform block for Tier 1 Real-Sky Sidereal Vault Galaxy,
/// Living Sundial 5-group linear compositing, 24 fps Mantaflow fire flipbook, and IPS LCD night toe.
struct MetalSiderealGalaxyUniforms {
    var eqFromHorizCol0: SIMD4<Float>       // xyz = col0 of EQ<-Horiz (LST), w = galaxyPeakLuminance (<= 0.06)
    var eqFromHorizCol1: SIMD4<Float>       // xyz = col1, w = constellationGlint (0..1)
    var eqFromHorizCol2: SIMD4<Float>       // xyz = col2, w = hasMilkyWayTex (0/1)
    var camRightAndTanX: SIMD4<Float>       // xyz = world camera right, w = tanHalfFovX
    var camUpAndTanY: SIMD4<Float>          // xyz = world camera up, w = tanHalfFovY
    var camForwardAndFireFrame: SIMD4<Float>// xyz = world camera forward, w = continuous 24fps fire frame (0..<64)
    var lightGroupGains0: SIMD4<Float>      // x=sky, y=key, z=hearth, w=candles
    var lightGroupExposures0: SIMD4<Float>  // x=skyExp, y=keyExp, z=hearthExp, w=candlesExp
    var keyTintAndYuleGain: SIMD4<Float>    // xyz = Living Sundial keyTint RGB, w = yuleGain * yuleExp
    var fireFlagsAndToe: SIMD4<Float>       // x=hasLightGroups, y=hasFireFlipbook, z=fireExpScale, w=lcdNightToeLinear
    var displayWhitePoint: SIMD4<Float>     // xyz = ambient warm white-point linear multiplier, w unused
}

/// GPU-aligned 32-byte J2000 bright star record for smooth Gaussian PSF vault stars.
struct MetalStarGPU {
    var eqDirAndFlux: SIMD4<Float>
    var rgbAndStarCount: SIMD4<Float>
}

private struct LightGroupsManifest: Decodable {
    let exposureScales: [String: Float]?
}

private struct FireFlipbookManifest: Decodable {
    let fps: Double?
    let frameCount: Int?
    let exposureScale: Float?
    let luminanceCurve: [Float]?
}

struct RendererTelemetry: Sendable {
    var rollingFrameMs: Double = 0
    var rollingGPUMs: Double = 0
    var slowCacheRebuilds: Int = 0
    var dogPoseRebuilds: Int = 0
    var activeCardCount: Int = 0
    var targetFPS: Int = 12
    var drawableSize: CGSize = .zero
    var astcSupported: Bool = false
    var usingBakedRoomTextures: Bool = false
    var activeRoomStyle: RoomStyleID = .enchantedStoneHearth
    var activeSeason: HallSeasonMode = .winterYule
    var has3DRoaming: Bool = false
    var roamingZone: String = "daybed"
}

/// Thin Metal 2D/2.5D compositor targeting Apple GPU Family 5 (A12 Bionic, Display P3).
/// Supports BOTH real baked 2048x1536 linear light-pass room textures (from Blender / .lppkg)
/// and procedural fallback, plus 4x MSAA alpha-to-coverage dog layers, live fire flicker,
/// extended Reinhard tonemapping with warm Ink Umber floor, and static paper grain.
@MainActor
final class MetalPortraitRenderer {
    let device: any MTLDevice
    private let commandQueue: any MTLCommandQueue
    private let textureLoader: MTKTextureLoader
    private let slowRoomPipeline: any MTLRenderPipelineState
    private let bakedRoomPipeline: any MTLRenderPipelineState
    private let oilPaintingPipeline: any MTLRenderPipelineState
    private let dogCardPipeline: any MTLRenderPipelineState
    private let compositePipeline: any MTLRenderPipelineState

    // Cohesive Oil-Painting multi-state plates (0-drift day/dusk/night + in-situ dog/blink/sleep patches)
    private var oilPlateDayTex: (any MTLTexture)?
    private var oilPlateDuskTex: (any MTLTexture)?
    private var oilPlateNightTex: (any MTLTexture)?
    private var oilDogAwakePatchTex: (any MTLTexture)?
    private var oilDogBlinkPatchTex: (any MTLTexture)?
    private var oilDogAsleepPatchTex: (any MTLTexture)?
    // True 1:1 3D Winter Hall depth occlusion, oak floor reflection mask, spatial lightmap, and NavMesh roamer
    private var sceneDepth16Tex: (any MTLTexture)?
    private var sceneBaseDepth16Tex: (any MTLTexture)?
    private var sceneWinterDepth16Tex: (any MTLTexture)?
    private var sceneFloorMaskTex: (any MTLTexture)?
    private var sceneLightmapTex: (any MTLTexture)?
    private var maskGlassOakVaultTex: (any MTLTexture)?
    private var seasonWinterOverlayTex: (any MTLTexture)?
    private var oilPlateHearthDuskTex: (any MTLTexture)?
    private var oilPlateSummerDuskTex: (any MTLTexture)?
    // Tier 1 Real-Sky Milky Way equirect, 24fps Mantaflow fire flipbook, and 5-group linear light layers
    private var milkyWayEquirectTex: (any MTLTexture)?
    private var fireFlipbookTex: (any MTLTexture)?
    private var fireFlipbookFPS: Double = 24.0
    private var fireFlipbookFrames: Int = 64
    private var fireFlipbookExposure: Float = 1.0
    private var fireLuminanceCurve: [Float] = []
    private var lgSkyTex: (any MTLTexture)?
    private var lgKeyTex: (any MTLTexture)?
    private var lgHearthTex: (any MTLTexture)?
    private var lgCandlesTex: (any MTLTexture)?
    private var lgYuleTex: (any MTLTexture)?
    private var lgExposures = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
    private var lgYuleExposure: Float = 1.0
    private var starBuffer: (any MTLBuffer)?
    private var starCount: Int = 0
    private var moistureFieldPass: MoistureFieldPass?
    private var rituals = LivingRitualsController()
    private var lastDrawElapsedSeconds: Double? = nil
    private let atmosphere = LivingHallAtmosphereController()
    private var emitterBuffer: (any MTLBuffer)?
    private var roamer3D: WinterHall3DRoamer?
    private var hasSpatialLightProbes: Bool = false
    private var roamingWalk1Tex: (any MTLTexture)?
    private var roamingWalk2Tex: (any MTLTexture)?
    private var roamingWalk3Tex: (any MTLTexture)?
    private var roamingSitWindowTex: (any MTLTexture)?
    private var roamingRestSphinxTex: (any MTLTexture)?
    private var roamingRestAsleepTex: (any MTLTexture)?
    private var usingOilPaintingMode: Bool = false
    private var oilFireboxRect = SIMD4<Float>(0.375, 0.355, 0.075, 0.115)
    private var oilFireGlowParams = SIMD4<Float>(0.40, 0.42, 0.48, 1.0)
    private var oilWindowRect = SIMD4<Float>(0.87, 0.62, 0.11, 0.28)
    private var oilSunbeamDir = SIMD2<Float>(-0.72, -0.68)
    private var smoothedSleepBlend: Float = 0.0

    private var slowRoomCache: (any MTLTexture)?
    private var dogMSAATexture: (any MTLTexture)?
    private var dogResolveTexture: (any MTLTexture)?
    private var dogDepthMSAATexture: (any MTLTexture)?
    private var cardBuffer: (any MTLBuffer)?

    // Optional baked 2048x1536 room light passes loaded from app bundle or imported .lppkg
    private var bakedSunTex: (any MTLTexture)?
    private var bakedSkyTex: (any MTLTexture)?
    private var bakedFireTex: (any MTLTexture)?
    private var bakedCandleTex: (any MTLTexture)?
    private var bakedWindowMaskTex: (any MTLTexture)?
    private var heroDogLoafTex: (any MTLTexture)?
    private var heroDogLoafBlinkTex: (any MTLTexture)?
    private var heroDogSphinxTex: (any MTLTexture)?
    private var heroDogAsleepTex: (any MTLTexture)?
    private var fallbackBlackTex: (any MTLTexture)?
    private var fallbackClearTex: (any MTLTexture)?
    private var paperToothTex: (any MTLTexture)?
    private var hasLoggedFirstFrame = false
    private var lastCardCount: Int = 0
    static var lastInitError: String? = nil

    // Decoded from pass_manifest.json for the active room & orientation
    private var activePassPeaks = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
    private var fireAnchorUV = SIMD2<Float>(0.195, 0.365)
    private var candleLAnchorUV = SIMD2<Float>(0.135, 0.78)
    private var candleRAnchorUV = SIMD2<Float>(0.285, 0.78)
    private var owlAnchorUV = SIMD2<Float>(0.643, 0.578)
    private var windowCenterUV = SIMD2<Float>(0.73, 0.68)
    private var chairSeatAnchorUV = SIMD2<Float>(0.45, 0.44)
    private var hearthRugAnchorUV = SIMD2<Float>(0.37, 0.24)

    private var lastSlowLightKey: String = ""
    private var lastSlowBuildTime: CFTimeInterval = -1000
    private var lastDogPoseBucket: Int64 = -1
    private var lastDrawableSize: CGSize = .zero
    private var loadedOrientationIsPortrait: Bool? = nil
    private var pendingAsyncLoadOrientation: Bool? = nil
    private var asyncLoadGeneration: Int = 0

    var roomStyle: RoomStyleID = .candlelitWinterHall {
        didSet {
            if roomStyle != oldValue {
                telemetry.activeRoomStyle = roomStyle
                loadBakedRoomTexturesIfAvailable(for: roomStyle, isPortrait: loadedOrientationIsPortrait ?? false)
                lastSlowLightKey = ""
            }
        }
    }

    var seasonMode: HallSeasonMode = .autoCalendar

    /// Placeholder dot-cloud stress test is OFF by default so the room painting reads cleanly
    /// until the real sculpted spotted-dog mesh lands (toggleable in Phase 0A diagnostics).
    var cardsPerDog: Int = 0 {
        didSet { lastDogPoseBucket = -1 }
    }

    private(set) var telemetry = RendererTelemetry()

    init?() {
        Self.lastInitError = nil
        guard let device = MTLCreateSystemDefaultDevice() else {
            Self.lastInitError = "MTLCreateSystemDefaultDevice() returned nil"
            print("[LookingGlass] ERROR: \(Self.lastInitError!)")
            return nil
        }
        guard let queue = device.makeCommandQueue() else {
            Self.lastInitError = "device.makeCommandQueue() returned nil"
            print("[LookingGlass] ERROR: \(Self.lastInitError!)")
            return nil
        }
        guard let library = device.makeDefaultLibrary() else {
            Self.lastInitError = "device.makeDefaultLibrary() returned nil (default.metallib missing)"
            print("[LookingGlass] ERROR: \(Self.lastInitError!)")
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.textureLoader = MTKTextureLoader(device: device)
        self.telemetry.astcSupported = device.supportsFamily(.apple5)

        do {
            let slowDesc = MTLRenderPipelineDescriptor()
            slowDesc.vertexFunction = library.makeFunction(name: "fullscreenVertex")
            slowDesc.fragmentFunction = library.makeFunction(name: "roomSlowLightFragment")
            slowDesc.colorAttachments[0].pixelFormat = .rgba16Float
            self.slowRoomPipeline = try device.makeRenderPipelineState(descriptor: slowDesc)

            let bakedDesc = MTLRenderPipelineDescriptor()
            bakedDesc.vertexFunction = library.makeFunction(name: "fullscreenVertex")
            bakedDesc.fragmentFunction = library.makeFunction(name: "roomBakedLightFragment")
            bakedDesc.colorAttachments[0].pixelFormat = .rgba16Float
            self.bakedRoomPipeline = try device.makeRenderPipelineState(descriptor: bakedDesc)

            let dogDesc = MTLRenderPipelineDescriptor()
            dogDesc.vertexFunction = library.makeFunction(name: "dogGouacheCardVertex")
            dogDesc.fragmentFunction = library.makeFunction(name: "dogGouacheCardFragment")
            dogDesc.rasterSampleCount = 4
            dogDesc.isAlphaToCoverageEnabled = true
            dogDesc.colorAttachments[0].pixelFormat = .rgba16Float
            dogDesc.depthAttachmentPixelFormat = .depth32Float
            self.dogCardPipeline = try device.makeRenderPipelineState(descriptor: dogDesc)

            let compDesc = MTLRenderPipelineDescriptor()
            compDesc.vertexFunction = library.makeFunction(name: "fullscreenVertex")
            compDesc.fragmentFunction = library.makeFunction(name: "roomFinalCompositeFragment")
            compDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            self.compositePipeline = try device.makeRenderPipelineState(descriptor: compDesc)

            let oilDesc = MTLRenderPipelineDescriptor()
            oilDesc.vertexFunction = library.makeFunction(name: "fullscreenVertex")
            oilDesc.fragmentFunction = library.makeFunction(name: "roomOilPaintingFragment")
            oilDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
            self.oilPaintingPipeline = try device.makeRenderPipelineState(descriptor: oilDesc)
        } catch {
            Self.lastInitError = "Pipeline creation failed: \(error)"
            print("[LookingGlass] ERROR: \(Self.lastInitError!)")
            return nil
        }

        self.fallbackBlackTex = Self.make1x1Texture(device: device, rgba: [0, 0, 0, 255])
        self.fallbackClearTex = Self.make1x1Texture(device: device, rgba: [0, 0, 0, 0])
        self.paperToothTex = Self.makeColdPressPaperTexture(device: device, size: 512)
        self.moistureFieldPass = MoistureFieldPass(device: device, library: library)
        self.buildStarCatalogueBuffer()
        print("[LookingGlass] Metal init OK on \(device.name), apple5=\(telemetry.astcSupported)")
        loadBakedRoomTexturesIfAvailable(for: roomStyle, isPortrait: false)
        loadHeroDogSpriteIfAvailable()
    }

    private func buildStarCatalogueBuffer() {
        let stars = SiderealSky.brightStars
        var gpuStars: [MetalStarGPU] = []
        gpuStars.reserveCapacity(stars.count)
        let countF = Float(stars.count)
        for st in stars {
            let v = st.equatorialUnitVector
            let c = st.linearRGB
            // Compress wide Sirius-to-mag-3 dynamic range gently into 0.25..1.5 PSF energy
            let flux = Float(min(1.6, max(0.18, pow(st.relativeFlux, 0.36))))
            gpuStars.append(MetalStarGPU(
                eqDirAndFlux: SIMD4<Float>(Float(v.x), Float(v.y), Float(v.z), flux),
                rgbAndStarCount: SIMD4<Float>(Float(c.r), Float(c.g), Float(c.b), countF)
            ))
        }
        starCount = gpuStars.count
        let byteLen = max(MemoryLayout<MetalStarGPU>.stride, gpuStars.count * MemoryLayout<MetalStarGPU>.stride)
        if let buf = device.makeBuffer(length: byteLen, options: .storageModeShared) {
            gpuStars.withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    buf.contents().copyMemory(from: src, byteCount: raw.count)
                }
            }
            starBuffer = buf
        }
    }

    func configureLayer(_ layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.maximumDrawableCount = 2 // Saves 12 MiB unified RAM on A12 with tear-free 12-24 FPS pacing
        // Tag sRGB until Tier 1 calibrated Rec.709->Display P3 matrix is baked so Cycles sRGB renders don't oversaturate.
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    func rebuildCaches() {
        slowRoomCache = nil
        dogMSAATexture = nil
        dogResolveTexture = nil
        dogDepthMSAATexture = nil
        lastSlowLightKey = ""
        lastDogPoseBucket = -1
    }

    func loadBakedRoomTexturesIfAvailable(for style: RoomStyleID, isPortrait: Bool) {
        let styleFolder: String = switch style {
        case .enchantedStoneHearth: "Rooms/stone-hearth"
        case .botanicalConservatory: "Rooms/botanical-conservatory"
        case .sunlitStorybookCottage: "Rooms/sunlit-cottage"
        case .candlelitWinterHall: "Rooms/winter-hall"
        }
        let baseFolder = styleFolder
        let orientSubdir = isPortrait ? "\(baseFolder)/portrait" : "\(baseFolder)/landscape"
        loadedOrientationIsPortrait = isPortrait

        let opts: [MTKTextureLoader.Option: Any] = [
            .SRGB: true,
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)
        ]

        // 1. Prefer Fable's Cohesive Oil-Painting multi-state plates (plate_day / plate_dusk / plate_night)
        let hasOilOrient = Self.bundledImageURL("plate_dusk", subdirectory: orientSubdir) != nil
        let hasOilBase = Self.bundledImageURL("plate_dusk", subdirectory: baseFolder) != nil
        let hasOilFallbackLandscape = Self.bundledImageURL("plate_dusk", subdirectory: "\(baseFolder)/landscape") != nil
        if hasOilOrient || hasOilBase || hasOilFallbackLandscape {
            let oilDir = hasOilOrient ? orientSubdir : (hasOilBase ? baseFolder : "\(baseFolder)/landscape")
            func loadOilRGB(_ name: String) -> (any MTLTexture)? {
                guard let url = Self.bundledImageURL(name, subdirectory: oilDir) else { return nil }
                return try? textureLoader.newTexture(URL: url, options: opts)
            }
            func loadOilStraightRGBA(_ name: String) -> (any MTLTexture)? {
                // ASTC .ktx patches keep straight alpha and load directly at a quarter of RGBA8 memory.
                if let ktx = Bundle.main.url(forResource: name, withExtension: "ktx", subdirectory: oilDir),
                   let tex = try? textureLoader.newTexture(URL: ktx, options: opts) {
                    return tex
                }
                guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: oilDir),
                      let img = UIImage(contentsOfFile: url.path)?.cgImage else { return nil }
                return Self.uploadStraightSRGBTexture(device: device, commandQueue: commandQueue, cgImage: img, generateMipmaps: false)
            }

            oilPlateDayTex = loadOilRGB("plate_day")
            oilPlateDuskTex = loadOilRGB("plate_dusk")
            oilPlateNightTex = loadOilRGB("plate_night")
            oilPlateHearthDuskTex = loadOilRGB("plate_dusk_hearth")
            oilPlateSummerDuskTex = loadOilRGB("plate_dusk_summer")
            oilDogAwakePatchTex = loadOilStraightRGBA("dog_chair_patch")
            oilDogBlinkPatchTex = loadOilStraightRGBA("dog_chair_blink_patch") ?? loadOilStraightRGBA("dog_blink_patch")
            oilDogAsleepPatchTex = loadOilStraightRGBA("dog_asleep_patch")
            seasonWinterOverlayTex = loadOilStraightRGBA("season_winter_yule_tree_overlay")

            // Optional Tier 1 Real-Sky Milky Way equirectangular map, 24fps Mantaflow fire flipbook, & 5 light groups
            func loadSharedRGB(_ name: String) -> (any MTLTexture)? {
                for sub in [oilDir, baseFolder] {
                    if let url = Self.bundledImageURL(name, subdirectory: sub),
                       let tex = try? textureLoader.newTexture(URL: url, options: opts) {
                        return tex
                    }
                }
                return nil
            }
            milkyWayEquirectTex = loadSharedRGB("milky_way_equirect")
            fireFlipbookTex = loadSharedRGB("hearth_fire_flipbook")
            fireLuminanceCurve = []
            fireFlipbookFPS = 24.0
            fireFlipbookFrames = 64
            fireFlipbookExposure = 1.0
            for sub in [oilDir, baseFolder] {
                if let fURL = Bundle.main.url(forResource: "hearth_fire_luminance", withExtension: "json", subdirectory: sub),
                   let fData = try? Data(contentsOf: fURL),
                   let fm = try? JSONDecoder().decode(FireFlipbookManifest.self, from: fData) {
                    fireFlipbookFPS = fm.fps ?? 24.0
                    fireFlipbookFrames = max(1, fm.frameCount ?? 64)
                    fireFlipbookExposure = fm.exposureScale ?? 1.0
                    fireLuminanceCurve = fm.luminanceCurve ?? []
                    break
                }
            }
            lgSkyTex = loadOilRGB("lg_sky")
            lgKeyTex = loadOilRGB("lg_key")
            lgHearthTex = loadOilRGB("lg_hearth")
            lgCandlesTex = loadOilRGB("lg_candles")
            lgYuleTex = loadOilRGB("lg_yule")
            lgExposures = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
            lgYuleExposure = 1.0
            if let lgURL = Bundle.main.url(forResource: "light_groups_manifest", withExtension: "json", subdirectory: oilDir),
               let lgData = try? Data(contentsOf: lgURL),
               let lgm = try? JSONDecoder().decode(LightGroupsManifest.self, from: lgData),
               let sc = lgm.exposureScales {
                lgExposures = SIMD4<Float>(
                    sc["sky"] ?? 1.0,
                    sc["key"] ?? 1.0,
                    sc["hearth"] ?? 1.0,
                    sc["candles"] ?? 1.0
                )
                lgYuleExposure = sc["yule"] ?? 1.0
            }

            var linearMaskOpts = opts
            linearMaskOpts[.SRGB] = false
            if let maskURL = Self.bundledImageURL("mask_glass_oak_vault", subdirectory: oilDir) {
                maskGlassOakVaultTex = try? textureLoader.newTexture(URL: maskURL, options: linearMaskOpts)
            } else {
                maskGlassOakVaultTex = nil
            }
            if let emitURL = Bundle.main.url(forResource: "candle_emitters", withExtension: "json", subdirectory: oilDir) {
                _ = atmosphere.load(from: emitURL)
            } else {
                atmosphere.clear()
            }

            // Decode painted_manifest.json anchors for restrained fire/sunbeam/window atmosphere
            oilFireboxRect = SIMD4<Float>(0.375, 0.355, 0.075, 0.115)
            oilFireGlowParams = SIMD4<Float>(0.40, 0.42, 0.48, (style == .enchantedStoneHearth) ? 1.0 : 0.0)
            oilWindowRect = SIMD4<Float>(0.87, 0.62, 0.11, 0.28)
            oilSunbeamDir = SIMD2<Float>(-0.72, -0.68)
            if let url = Bundle.main.url(forResource: "painted_manifest", withExtension: "json", subdirectory: oilDir),
               let data = try? Data(contentsOf: url),
               let m = try? JSONDecoder().decode(PaintedRoomManifest.self, from: data) {
                let fc = m.fireboxCenter ?? [0.375, 0.355]
                let fh = m.fireboxHalfSize ?? [0.075, 0.115]
                oilFireboxRect = SIMD4<Float>(fc[0], fc[1], fh[0], fh[1])
                let gc = m.fireGlowCenter ?? [0.40, 0.42]
                let gr = m.fireGlowRadius ?? 0.48
                oilFireGlowParams = SIMD4<Float>(gc[0], gc[1], gr, (m.hasFire ?? false) ? 1.0 : 0.0)
                let wc = m.windowCenter ?? [0.87, 0.62]
                let wh = m.windowHalfSize ?? [0.11, 0.28]
                oilWindowRect = SIMD4<Float>(wc[0], wc[1], wh[0], wh[1])
                if let sd = m.sunbeamDir, sd.count >= 2 {
                    oilSunbeamDir = SIMD2<Float>(sd[0], sd[1])
                }
            }

            usingOilPaintingMode = (oilPlateDuskTex != nil)
            if usingOilPaintingMode {
                // Preserve roaming zone/route across Landscape <-> Portrait orientation switches!
                let preservedNavState = (style == .candlelitWinterHall) ? roamer3D?.exportNavigationState() : nil
                sceneDepth16Tex = nil
                sceneBaseDepth16Tex = nil
                sceneWinterDepth16Tex = nil
                sceneFloorMaskTex = nil
                sceneLightmapTex = nil
                roamer3D = nil
                let sceneResource = Bundle.main.url(forResource: "base_scene", withExtension: "json", subdirectory: oilDir)
                    ?? Bundle.main.url(forResource: "winter_hall_scene", withExtension: "json", subdirectory: oilDir)
                let depthResource = Bundle.main.url(forResource: "winter_hall_depth16", withExtension: "png", subdirectory: oilDir)
                let baseDepthResource = Bundle.main.url(forResource: "base_depth16", withExtension: "png", subdirectory: oilDir)
                let winterDepthResource = Bundle.main.url(forResource: "season_winter_depth16", withExtension: "png", subdirectory: oilDir)
                if let sceneURL = sceneResource,
                   let data = try? Data(contentsOf: sceneURL),
                   let meta = try? JSONDecoder().decode(Room3DSceneMetadata.self, from: data),
                   let primaryDepthURL = winterDepthResource ?? depthResource ?? baseDepthResource,
                   let primaryDepthTex = Self.uploadGrayscale16DepthTexture(device: device, url: primaryDepthURL) {
                    var linearOpts = opts
                    linearOpts[.SRGB] = false
                    sceneWinterDepth16Tex = primaryDepthTex
                    if let baseURL = baseDepthResource,
                       let baseTex = Self.uploadGrayscale16DepthTexture(device: device, url: baseURL) {
                        sceneBaseDepth16Tex = baseTex
                    } else {
                        sceneBaseDepth16Tex = primaryDepthTex
                    }
                    sceneDepth16Tex = primaryDepthTex
                    if let floorURL = Bundle.main.url(forResource: "base_floor_mask", withExtension: "png", subdirectory: oilDir)
                        ?? Bundle.main.url(forResource: "winter_hall_floor_mask", withExtension: "png", subdirectory: oilDir) {
                        sceneFloorMaskTex = try? textureLoader.newTexture(URL: floorURL, options: linearOpts)
                    }
                    if let lmURL = Bundle.main.url(forResource: "winter_hall_lightmap", withExtension: "png", subdirectory: oilDir) {
                        sceneLightmapTex = try? textureLoader.newTexture(URL: lmURL, options: opts)
                    }
                    var loadedProbes: SpatialLightProbeGrid? = nil
                    if let probeURL = Bundle.main.url(forResource: "spatial_light_probes", withExtension: "json", subdirectory: oilDir),
                       let probeData = try? Data(contentsOf: probeURL),
                       let probes = try? JSONDecoder().decode(SpatialLightProbeGrid.self, from: probeData) {
                        loadedProbes = probes
                    }
                    hasSpatialLightProbes = (loadedProbes != nil)
                    roamer3D = WinterHall3DRoamer(
                        scene: meta,
                        lightProbes: loadedProbes,
                        hasDaybedPatch: (oilDogAwakePatchTex != nil),
                        restoring: preservedNavState
                    )
                    print("[LookingGlass] Loaded 1:1 3D roaming scene '\(oilDir)': depth=\(primaryDepthTex.width)x\(primaryDepthTex.height) baseDepth=\(sceneBaseDepth16Tex != nil) floorMask=\(sceneFloorMaskTex != nil) glassMask=\(maskGlassOakVaultTex != nil) probes=\(hasSpatialLightProbes) emitters=\(atmosphere.gpuEmitters.count) nodes=\(meta.walkableNavMesh.nodes.count)")
                }
                telemetry.has3DRoaming = (roamer3D != nil)
                if roamer3D == nil {
                    telemetry.roamingZone = "static"
                }

                // Release legacy Cycles room passes & unused 24 MiB slowRoomCache to keep A12 RAM ultra-low
                slowRoomCache = nil; dogMSAATexture = nil; dogResolveTexture = nil; dogDepthMSAATexture = nil
                bakedSunTex = nil; bakedSkyTex = nil; bakedFireTex = nil; bakedCandleTex = nil; bakedWindowMaskTex = nil
                telemetry.usingBakedRoomTextures = true
                print("[LookingGlass] Loaded cohesive oil-painting room '\(oilDir)': day=\(oilPlateDayTex != nil) dusk=\(oilPlateDuskTex != nil) night=\(oilPlateNightTex != nil) dogPatch=\(oilDogAwakePatchTex != nil) blinkPatch=\(oilDogBlinkPatchTex != nil) asleepPatch=\(oilDogAsleepPatchTex != nil) 3d=\(roamer3D != nil)")
                lastSlowLightKey = ""
                return
            }
        }

        usingOilPaintingMode = false
        oilPlateDayTex = nil; oilPlateDuskTex = nil; oilPlateNightTex = nil
        oilPlateHearthDuskTex = nil; oilPlateSummerDuskTex = nil
        oilDogAwakePatchTex = nil; oilDogBlinkPatchTex = nil; oilDogAsleepPatchTex = nil
        sceneDepth16Tex = nil; sceneBaseDepth16Tex = nil; sceneWinterDepth16Tex = nil
        sceneFloorMaskTex = nil; sceneLightmapTex = nil; maskGlassOakVaultTex = nil; seasonWinterOverlayTex = nil
        atmosphere.clear()
        roamer3D = nil
        telemetry.has3DRoaming = false
        telemetry.roamingZone = "static"

        // 2. Legacy baked-pass fallback (when oil-painting plates are not yet present)
        let hasOrientDir = Bundle.main.url(forResource: "room_sky", withExtension: "png", subdirectory: orientSubdir) != nil
            || Bundle.main.url(forResource: "room_sky", withExtension: "ktx", subdirectory: orientSubdir) != nil
        let chosenDir = hasOrientDir ? orientSubdir : baseFolder

        func loadTex(_ name: String, srgb: Bool = true) -> (any MTLTexture)? {
            var localOpts = opts
            localOpts[.SRGB] = srgb
            for ext in ["ktx", "png"] {
                if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: chosenDir) {
                    if let tex = try? textureLoader.newTexture(URL: url, options: localOpts) {
                        return tex
                    }
                }
            }
            return nil
        }

        bakedSunTex = loadTex("room_sun")
        bakedSkyTex = loadTex("room_sky")
        bakedFireTex = loadTex("room_fire")
        bakedCandleTex = loadTex("room_candle")
        bakedWindowMaskTex = loadTex("mask_window", srgb: false)

        // Reset defaults, then override with exact camera-projected peaks & anchors from pass_manifest.json
        activePassPeaks = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
        fireAnchorUV = SIMD2<Float>(0.195, 0.365)
        candleLAnchorUV = SIMD2<Float>(0.135, 0.78)
        candleRAnchorUV = SIMD2<Float>(0.285, 0.78)
        owlAnchorUV = SIMD2<Float>(0.643, 0.578)
        windowCenterUV = SIMD2<Float>(0.73, 0.68)
        chairSeatAnchorUV = SIMD2<Float>(0.45, 0.36)

        if let url = Bundle.main.url(forResource: "pass_manifest", withExtension: "json", subdirectory: chosenDir),
           let data = try? Data(contentsOf: url),
           let manifest = try? JSONDecoder().decode(RoomPassManifest.self, from: data) {
            if let p = manifest.peaks {
                activePassPeaks = SIMD4<Float>(
                    max(0.1, p["sun"] ?? 1.0),
                    max(0.1, p["sky"] ?? 1.0),
                    max(0.1, p["fire"] ?? 1.0),
                    max(0.1, p["candle"] ?? 1.0)
                )
            }
            func anchor(_ key: String, fallback: SIMD2<Float>) -> SIMD2<Float> {
                if let arr = manifest.anchors?[key], arr.count >= 2 {
                    return SIMD2<Float>(arr[0], arr[1])
                }
                return fallback
            }
            fireAnchorUV = anchor("fire_uv", fallback: fireAnchorUV)
            candleLAnchorUV = anchor("candle_l_uv", fallback: candleLAnchorUV)
            candleRAnchorUV = anchor("candle_r_uv", fallback: candleRAnchorUV)
            owlAnchorUV = anchor("owl_uv", fallback: owlAnchorUV)
            windowCenterUV = anchor("window_center_uv", fallback: windowCenterUV)
            chairSeatAnchorUV = anchor("chair_seat_uv", fallback: chairSeatAnchorUV)
            hearthRugAnchorUV = anchor("hearth_rug_uv", fallback: hearthRugAnchorUV)
        }

        telemetry.usingBakedRoomTextures = (bakedSkyTex != nil && bakedFireTex != nil)
        print("[LookingGlass] Loaded room '\(orientSubdir)': baked=\(telemetry.usingBakedRoomTextures) sun=\(bakedSunTex != nil) sky=\(bakedSkyTex != nil) fire=\(bakedFireTex != nil) candle=\(bakedCandleTex != nil) mask=\(bakedWindowMaskTex != nil) peaks=\(activePassPeaks)")
        lastSlowLightKey = ""
    }

    func loadHeroDogSpriteIfAvailable() {
        // Prefer Thunder's photo-derived sprite set when the private build bundles it; otherwise fall
        // back to the painted spotted set. Pick one folder for every pose so markings never mix.
        let thunderBundled = Bundle.main.url(forResource: "thunder_rest_loaf", withExtension: "png", subdirectory: "Dogs/thunder") != nil
        let dogFolders = thunderBundled ? ["Dogs/thunder"] : ["Dogs/spotted", "Dogs"]
        func loadPremultiplied(_ names: [String]) -> (any MTLTexture)? {
            for sub in dogFolders {
                for name in names {
                    guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: sub),
                          let img = UIImage(contentsOfFile: url.path)?.cgImage else { continue }
                    if let tex = Self.uploadStraightSRGBTexture(device: device, commandQueue: commandQueue, cgImage: img, generateMipmaps: true) {
                        return tex
                    }
                }
            }
            return nil
        }

        if thunderBundled {
            // Thunder's loaf (from his real chair photo) is his honest resting pose; his photo set has no
            // true sphinx or curled sleep, so rests use the loaf and sleep uses the eyes-closed loaf.
            heroDogLoafTex = loadPremultiplied(["thunder_rest_loaf"])
            heroDogLoafBlinkTex = loadPremultiplied(["thunder_rest_loaf_blink"])
            heroDogSphinxTex = heroDogLoafTex
            heroDogAsleepTex = heroDogLoafBlinkTex
            roamingWalk1Tex = loadPremultiplied(["thunder_walk_right_01"])
            roamingWalk2Tex = loadPremultiplied(["thunder_walk_right_02"])
            roamingWalk3Tex = loadPremultiplied(["thunder_walk_right_03"])
            roamingSitWindowTex = loadPremultiplied(["thunder_sit_window"])
            roamingRestSphinxTex = heroDogSphinxTex
            roamingRestAsleepTex = heroDogAsleepTex
        } else {
            heroDogLoafTex = loadPremultiplied(["spotted_loaf_chair_sprite", "spotted_rest_loaf", "loaf_chair_sprite"])
            heroDogLoafBlinkTex = loadPremultiplied(["spotted_loaf_chair_blink_sprite", "spotted_rest_loaf_blink", "loaf_chair_blink_sprite"])
            heroDogSphinxTex = loadPremultiplied(["spotted_hearth_sphinx_sprite", "spotted_rest_sphinx", "hearth_sphinx_sprite"])
            heroDogAsleepTex = loadPremultiplied(["spotted_asleep_sprite", "spotted_rest_asleep", "asleep_sprite"])

            roamingWalk1Tex = loadPremultiplied(["spotted_walk_right_01"])
            roamingWalk2Tex = loadPremultiplied(["spotted_walk_right_02"])
            roamingWalk3Tex = loadPremultiplied(["spotted_walk_right_03"])
            roamingSitWindowTex = loadPremultiplied(["spotted_sit_window"])
            // Deduplicate shared resting poses instead of decoding identical PNGs twice into VRAM
            roamingRestSphinxTex = heroDogSphinxTex ?? loadPremultiplied(["spotted_rest_sphinx", "spotted_hearth_sphinx_sprite"])
            roamingRestAsleepTex = heroDogAsleepTex ?? loadPremultiplied(["spotted_rest_asleep", "spotted_asleep_sprite"])
        }
        print("[LookingGlass] Loaded mipmapped hero dog sprites (\(thunderBundled ? "thunder" : "spotted")): loaf=\(heroDogLoafTex != nil) walk=\(roamingWalk1Tex != nil && roamingWalk2Tex != nil && roamingWalk3Tex != nil) sitWin=\(roamingSitWindowTex != nil) sphinx=\(roamingRestSphinxTex != nil) asleep=\(roamingRestAsleepTex != nil)")
    }

    private func scheduleAsyncOrientationReload(for style: RoomStyleID, isPortrait: Bool) {
        guard pendingAsyncLoadOrientation != isPortrait else { return }
        pendingAsyncLoadOrientation = isPortrait
        asyncLoadGeneration &+= 1
        let gen = asyncLoadGeneration
        let targetStyle = style
        // Offload PNG/EXR orientation switch off the synchronous draw() path to prevent frame hitches on rotation.
        Task.detached(priority: .userInitiated) { [weak self] in
            // Yield off the current draw turn so the previous orientation presents cleanly before texture swap.
            await Task.yield()
            await MainActor.run { [weak self] in
                guard let self, self.asyncLoadGeneration == gen else { return }
                self.pendingAsyncLoadOrientation = nil
                if self.loadedOrientationIsPortrait != isPortrait {
                    self.loadBakedRoomTexturesIfAvailable(for: targetStyle, isPortrait: isPortrait)
                }
            }
        }
    }

    func handleTapToRoam(normalizedX: Double, normalizedYBottomUp: Double) {
        roamer3D?.commandRoamToTap(normalizedUV: SIMD2<Float>(Float(normalizedX), Float(normalizedYBottomUp)))
    }

    func triggerNextRoamZone() {
        roamer3D?.triggerNextRoamNow()
    }

    private func textureForRoamingPose(_ pose: RoamingDogPose) -> (any MTLTexture)? {
        switch pose {
        case .walk1: return roamingWalk1Tex ?? roamingWalk2Tex
        case .walk2: return roamingWalk2Tex ?? roamingWalk1Tex
        case .walk3: return roamingWalk3Tex ?? roamingWalk1Tex
        case .sitWindow: return roamingSitWindowTex ?? roamingWalk2Tex
        case .restSphinx: return roamingRestSphinxTex ?? heroDogSphinxTex ?? roamingWalk2Tex
        case .restAsleep: return roamingRestAsleepTex ?? heroDogAsleepTex ?? roamingRestSphinxTex
        }
    }

    /// Linear RGB white-point multiplier supplied by the session's AmbientDisplaySlewState.
    var displayWhitePoint = SIMD3<Float>(1, 1, 1)

    func draw(
        into layer: CAMetalLayer,
        snapshot: RenderSnapshot,
        elapsedSeconds: Double
    ) {
        let startTime = CACurrentMediaTime()
        let size = layer.drawableSize
        guard size.width >= 64, size.height >= 64 else { return }

        let isPortrait = size.height > size.width
        if loadedOrientationIsPortrait == nil {
            loadBakedRoomTexturesIfAvailable(for: roomStyle, isPortrait: isPortrait)
        } else if loadedOrientationIsPortrait != isPortrait {
            scheduleAsyncOrientationReload(for: roomStyle, isPortrait: isPortrait)
        }

        guard let fallback = fallbackBlackTex,
              let clearTex = fallbackClearTex,
              let drawable = layer.nextDrawable(),
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            return
        }

        let flicker = Float(
            0.5
            + 0.30 * MotionMath.sin(elapsedSeconds * 5.7)
            + 0.20 * MotionMath.sin(elapsedSeconds * 13.1 + 1.4)
        )

        let wKindInt: Int32 = switch snapshot.weather.kind {
        case .clear: 0
        case .partlyCloudy, .overcast, .windy: 1
        case .drizzle, .rain: 2
        case .snow: 3
        case .mist: 4
        }

        // Fable: defer snowy owl while focusing on the hero spotted dog so attention never splits
        let owlVis: Float = 0.0

        // Select active spotted-dog pose & room anchor from PortraitCore simulation
        let aspect = Float(size.width / max(1.0, size.height))
        let firstDog = snapshot.dogs.first
        let firstDogPose = firstDog?.pose
        let isSleeping = (firstDogPose == .sleeping)
        let isOnHearthRug = (firstDog?.spotID.contains("hearth") == true || firstDog?.spotID.contains("rug") == true)

        let activeDogTex: (any MTLTexture)?
        let activeBlinkTex: (any MTLTexture)?
        let baseAnchor: SIMD2<Float>
        let dogHeightUV: Float
        if isSleeping, let asleep = heroDogAsleepTex {
            activeDogTex = asleep
            activeBlinkTex = nil
            baseAnchor = chairSeatAnchorUV
            dogHeightUV = isPortrait ? 0.165 : 0.240
        } else if isOnHearthRug, let sphinx = heroDogSphinxTex {
            activeDogTex = sphinx
            activeBlinkTex = nil
            baseAnchor = hearthRugAnchorUV
            dogHeightUV = isPortrait ? 0.195 : 0.285
        } else {
            activeDogTex = heroDogLoafTex ?? heroDogSphinxTex ?? heroDogAsleepTex
            activeBlinkTex = heroDogLoafBlinkTex
            baseAnchor = chairSeatAnchorUV
            dogHeightUV = isPortrait ? 0.175 : 0.260
        }

        let dogWidthUV: Float = dogHeightUV / max(0.5, aspect)
        let dogCenter = SIMD2<Float>(baseAnchor.x, baseAnchor.y + dogHeightUV * 0.22)
        let firstDogAttention: Float = (firstDogPose == .watchingWindow || firstDogPose == .sniffing || firstDogPose == .sitting || firstDogPose == .playing) ? 1.0 : 0.0

        // Fable: natural 4-9s irregular blink cadence with occasional double-blink (~120 ms crossfade)
        let blinkCycle = elapsedSeconds.truncatingRemainder(dividingBy: 6.4)
        let blink1 = max(0.0, 1.0 - abs(blinkCycle - 5.20) / 0.09)
        let isDoubleCycle = Int(elapsedSeconds / 6.4) % 3 == 0
        let blink2 = isDoubleCycle ? max(0.0, 1.0 - abs(blinkCycle - 5.52) / 0.09) : 0.0
        let blinkAmt = Float(min(1.0, max(blink1, blink2)))
        let breathRate: Double = isSleeping ? 1.57 : 2.51 // 0.25 Hz asleep, 0.40 Hz awake

        // Smooth calm crossfade between awake & curled-asleep poses (~2.5s transition, zero rubber squish!)
        let targetSleep: Float = isSleeping ? 1.0 : 0.0
        smoothedSleepBlend += (targetSleep - smoothedSleepBlend) * 0.04

        let styleIndex: Int32 = switch roomStyle {
        case .enchantedStoneHearth: 0
        case .botanicalConservatory: 1
        case .sunlitStorybookCottage: 2
        case .candlelitWinterHall: 3
        }

        // Exact 2000*pi (6283.1853s) wrap aligns with all 0.1 rad/s shader oscillators for C-infinity continuity
        // and sub-millisecond Float32 precision over 24/7 operation; pad0 carries continuous galaxy spin angle.
        let twoPiThousand = 2.0 * Double.pi * 1000.0
        let wrappedTime = Float(elapsedSeconds.truncatingRemainder(dividingBy: twoPiThousand))
        let galaxySpinRad = Float((elapsedSeconds * 0.028).truncatingRemainder(dividingBy: 2.0 * Double.pi))
        let slowDriftPhase = Float(elapsedSeconds.truncatingRemainder(dividingBy: 1000.0))

        var uniforms = MetalRoomUniforms(
            resolution: SIMD2<Float>(Float(size.width), Float(size.height)),
            fireAnchorUV: fireAnchorUV,
            candleLAnchorUV: candleLAnchorUV,
            candleRAnchorUV: candleRAnchorUV,
            owlAnchorUV: owlAnchorUV,
            windowCenterUV: windowCenterUV,
            heroDogCenterUV: dogCenter,
            heroDogSizeUV: SIMD2<Float>(dogWidthUV, dogHeightUV),
            passPeaks: activePassPeaks,
            fireboxRect: oilFireboxRect,
            fireGlowParams: oilFireGlowParams,
            windowRect: oilWindowRect,
            sunbeamDir: oilSunbeamDir,
            dogPoseBlend: smoothedSleepBlend,
            timeSeconds: wrappedTime,
            fireFlicker: flicker,
            windowSun: Float(snapshot.lighting.windowSun),
            exteriorSky: Float(snapshot.lighting.exteriorSky),
            hearthFire: Float(snapshot.lighting.hearthFire),
            candlelight: Float(snapshot.lighting.candlelight),
            moonlight: Float(snapshot.lighting.moonlight),
            weatherIntensity: Float(snapshot.weather.intensity),
            weatherKind: wKindInt,
            spectralIntensity: Float(snapshot.spectralIntensity),
            grainStrength: 0.008,
            blackFloor: 0.012,
            roomStyle: styleIndex,
            owlVisibility: owlVis,
            dogBreathPhase: Float((elapsedSeconds * breathRate).truncatingRemainder(dividingBy: 2.0 * Double.pi)),
            dogAttention: firstDogAttention,
            dogBlinkAmount: blinkAmt,
            hasHeroDogSprite: activeDogTex != nil ? 1 : 0,
            pad0: galaxySpinRad,
            pad1: slowDriftPhase,
            pad2: 0
        )

        // Fast 1-pass museum oil-painting path (zero drift, zero UV squish, + 1:1 3D roaming + Living Hall FX!)
        if usingOilPaintingMode, let defaultDuskTex = oilPlateDuskTex {
            let utcOffset = Int64(TimeZone.current.secondsFromGMT())
            let resolvedSeason = seasonMode.resolvedSeason(at: snapshot.timestamp, utcOffsetSeconds: utcOffset)
            let localSimDate = CivilDate(timestamp: snapshot.timestamp, utcOffsetSeconds: utcOffset)
            let showYuleTree = seasonMode.isYuleTreeVisible(month: localSimDate.month, day: localSimDate.day)
            telemetry.activeSeason = resolvedSeason

            // Select permanent carved-stone-fireplace base when seasonal hearth plates are present!
            let activeBaseDusk: any MTLTexture
            let activeBaseDay: any MTLTexture
            let activeBaseNight: any MTLTexture
            if resolvedSeason == .summerGreen, let summerTex = oilPlateSummerDuskTex {
                activeBaseDusk = summerTex
                activeBaseDay = summerTex
                activeBaseNight = summerTex
            } else if let hearthTex = oilPlateHearthDuskTex {
                activeBaseDusk = hearthTex
                activeBaseDay = (resolvedSeason == .winterYule) ? (oilPlateDayTex ?? hearthTex) : hearthTex
                activeBaseNight = (resolvedSeason == .winterYule) ? (oilPlateNightTex ?? hearthTex) : hearthTex
            } else {
                activeBaseDusk = defaultDuskTex
                activeBaseDay = oilPlateDayTex ?? defaultDuskTex
                activeBaseNight = oilPlateNightTex ?? defaultDuskTex
            }

            // Use cleared-corner depth map when the Yule tree is removed so dogs roam freely to the fireplace!
            let activeDepthTex = showYuleTree
                ? (sceneWinterDepth16Tex ?? sceneDepth16Tex)
                : (sceneBaseDepth16Tex ?? sceneDepth16Tex)

            var roamUniforms = MetalRoamUniforms(
                footUV: SIMD2<Float>(0.5, 0.35),
                spriteSizeUV: SIMD2<Float>(0.18, 0.24),
                lightmapUV: SIMD2<Float>(0.5, 0.5),
                castShadowDirUV: SIMD2<Float>(-0.04, -0.015),
                warmIrradiance: SIMD4<Float>(0.55, 0.34, 0.16, 0.45),
                coolIrradiance: SIMD4<Float>(0.08, 0.12, 0.24, 0.65),
                daybedPatchWeight: 1.0,
                spriteWeight: 0.0,
                dogDepthM: 5.0,
                depthMinM: 0.1,
                depthMaxM: 30.0,
                elevationM: 0.0,
                poseCrossfade: 0.0,
                flipX: 0.0,
                isActive: 0,
                skipDepthOcc: 0.0,
                stridePhase: 0.0,
                hasSpatialProbes: 0,
                supportElevationM: 0.0,
                depthBiasM: 0.0,
                padRoam0: 0.0,
                padRoam1: 0.0
            )
            var roamTexA: any MTLTexture = clearTex
            var roamTexB: any MTLTexture = clearTex
            var projectedBreathUV: SIMD2<Float>? = nil

            var chaiseCushionUV = SIMD2<Float>(0.68, 0.24)
            if let roamer = roamer3D, let depthTex = activeDepthTex, roamingWalk1Tex != nil {
                let rState = roamer.update(
                    elapsedSeconds: elapsedSeconds,
                    isNightSleep: isSleeping,
                    drawableAspect: aspect
                )
                projectedBreathUV = roamer.projectedWindowBreathPaneUV()
                chaiseCushionUV = rState.chaiseCushionUV
                roamUniforms = MetalRoamUniforms(
                    footUV: rState.footUV,
                    spriteSizeUV: rState.spriteSizeUV,
                    lightmapUV: rState.lightmapUV,
                    castShadowDirUV: rState.castShadowDirUV,
                    warmIrradiance: rState.warmIrradiance,
                    coolIrradiance: rState.coolIrradiance,
                    daybedPatchWeight: rState.daybedPatchWeight,
                    spriteWeight: rState.spriteWeight,
                    dogDepthM: rState.axialDepthM,
                    depthMinM: roamer.sceneMetadata.depthMinM,
                    depthMaxM: roamer.sceneMetadata.depthMaxM,
                    elevationM: rState.elevationM,
                    poseCrossfade: rState.poseCrossfade,
                    flipX: rState.flipX ? 1.0 : 0.0,
                    isActive: 1,
                    skipDepthOcc: rState.skipDepthOcclusion ? 1.0 : 0.0,
                    stridePhase: rState.stridePhase,
                    hasSpatialProbes: hasSpatialLightProbes ? 1 : 0,
                    supportElevationM: rState.supportElevationM,
                    depthBiasM: rState.depthBiasM,
                    padRoam0: rState.restBreathWeight,
                    padRoam1: rState.chaiseCushionDent
                )
                roamTexA = textureForRoamingPose(rState.pose) ?? clearTex
                roamTexB = textureForRoamingPose(rState.nextPose) ?? roamTexA
                telemetry.has3DRoaming = true
                telemetry.roamingZone = rState.currentZone
                _ = depthTex
            } else {
                telemetry.has3DRoaming = false
                telemetry.roamingZone = "static"
            }

            var livingFX = atmosphere.update(
                elapsedSeconds: elapsedSeconds,
                snapshot: snapshot,
                resolvedSeason: resolvedSeason,
                isYuleTreeVisible: showYuleTree,
                isPortrait: isPortrait,
                roamingZone: telemetry.roamingZone,
                projectedBreathPaneUV: projectedBreathUV,
                hasGlassOakMask: maskGlassOakVaultTex != nil,
                hasSeasonOverlay: seasonWinterOverlayTex != nil && oilPlateHearthDuskTex != nil
            )

            // Tier 3 Live Rituals & Shared 512x256 R8 Evaporating Moisture Field step
            let frameDt: Double
            if let prev = lastDrawElapsedSeconds {
                frameDt = max(0.0, min(0.25, elapsedSeconds - prev))
            } else {
                frameDt = 1.0 / 30.0
            }
            lastDrawElapsedSeconds = elapsedSeconds

            let hk = rituals.evaluateHousekeeping(localDate: localSimDate)
            rituals.observeSeasonAndHousekeeping(season: resolvedSeason, housekeeping: hk)
            if hk.phase == .mopGliding {
                moistureFieldPass?.enqueueStamp(
                    centerUV: SIMD2<Float>(Float(hk.actorUVX), Float(hk.actorUVY)),
                    radiusUV: SIMD2<Float>(0.045, 0.025),
                    strength: 0.65,
                    softness: 1.4
                )
            }
            if livingFX.dogBreathPane.z > 0.02 && livingFX.dogBreathPane.w > 0.55 {
                moistureFieldPass?.enqueueStamp(
                    centerUV: SIMD2<Float>(livingFX.dogBreathPane.x, livingFX.dogBreathPane.y),
                    radiusUV: SIMD2<Float>(0.032, 0.044),
                    strength: 0.35 * livingFX.dogBreathPane.w,
                    softness: 1.7
                )
            }
            let noseSnap = rituals.evaluateNosePrint(at: snapshot.timestamp)
            if noseSnap.frontGlassFog > 0.05 {
                moistureFieldPass?.enqueueStamp(
                    centerUV: SIMD2<Float>(0.50, 0.34),
                    radiusUV: SIMD2<Float>(0.085, 0.095),
                    strength: Float(noseSnap.frontGlassFog) * 0.48,
                    softness: 1.5
                )
            }
            livingFX.galaxyCenterAndFlags.z = Float(noseSnap.nosePrintOpacity)
            // Pass projected chaise cushion UV via pad1/pad2 so rebounding velvet cushion dent lands pixel-locked!
            uniforms.pad2 = chaiseCushionUV.x
            // Store chaise cushion Y cleanly inside unused lightmap/roam packing? Wait: pass via fireAnchorUV when in oil mode!
            uniforms.fireAnchorUV = chaiseCushionUV

            moistureFieldPass?.encodeStep(
                commandBuffer: cmdBuf,
                dtSeconds: Float(frameDt),
                hearthHeatUV: SIMD2<Float>(livingFX.hearthArchRect.x, livingFX.hearthArchRect.y),
                timePhase: slowDriftPhase
            )

            // Upload live calibrated candle emitter buffer (<= 56 * 32B = 1.8 KiB!)
            let emitterBytes = max(1, atmosphere.gpuEmitters.count) * MemoryLayout<MetalCandleEmitterGPU>.stride
            if emitterBuffer == nil || (emitterBuffer?.length ?? 0) < emitterBytes {
                emitterBuffer = device.makeBuffer(length: max(emitterBytes, 64 * MemoryLayout<MetalCandleEmitterGPU>.stride), options: .storageModeShared)
            }
            if !atmosphere.gpuEmitters.isEmpty, let ePtr = emitterBuffer?.contents() {
                atmosphere.gpuEmitters.withUnsafeBytes { raw in
                    if let src = raw.baseAddress {
                        ePtr.copyMemory(from: src, byteCount: raw.count)
                    }
                }
            }

            // Tier 1 Real-Sky Sidereal Vault Galaxy + Living Sundial Ephemeris + 24fps Mantaflow Fire Uniforms
            let simLocation = CoarseLocation(
                latitudeDegrees: CoarseLocation.fictionalStorybookDefault.latitudeDegrees,
                longitudeDegrees: CoarseLocation.fictionalStorybookDefault.longitudeDegrees,
                utcOffsetSeconds: utcOffset
            )
            let sundial = SiderealSky.evaluateSundial(
                timestamp: snapshot.timestamp,
                location: simLocation,
                candlelight: snapshot.lighting.candlelight,
                cloudCover: snapshot.weather.cloudCover
            )
            let eqMat = SiderealSky.equatorialFromHorizontalMatrix(timestamp: snapshot.timestamp, location: simLocation)
            // Extract camera world basis & FOV tangents from baked Blender view/projection matrices
            var camRight = SIMD3<Float>(1, 0, 0)
            var camUp = SIMD3<Float>(0, 0, 1)
            var camForward = SIMD3<Float>(0, 1, 0)
            var tanHalfX: Float = isPortrait ? 0.56 : 0.78
            var tanHalfY: Float = isPortrait ? 0.75 : 0.58
            if let roamer = roamer3D {
                let vm = roamer.sceneMetadata.simdViewMatrix
                let pm = roamer.sceneMetadata.simdProjectionMatrix
                // Rows 0, 1, -2 of view matrix give camera Right, Up, Forward in world space
                camRight = simd_normalize(SIMD3<Float>(vm.columns.0.x, vm.columns.1.x, vm.columns.2.x))
                camUp = simd_normalize(SIMD3<Float>(vm.columns.0.y, vm.columns.1.y, vm.columns.2.y))
                camForward = simd_normalize(SIMD3<Float>(-vm.columns.0.z, -vm.columns.1.z, -vm.columns.2.z))
                if abs(pm.columns.0.x) > 0.1 { tanHalfX = 1.0 / abs(pm.columns.0.x) }
                if abs(pm.columns.1.y) > 0.1 { tanHalfY = 1.0 / abs(pm.columns.1.y) }
            }
            let fireContFrame = Float((elapsedSeconds * fireFlipbookFPS).truncatingRemainder(dividingBy: Double(max(1, fireFlipbookFrames))))
            let fireIdx = Int(fireContFrame) % max(1, fireLuminanceCurve.count)
            let firePhaseGain: Float = fireLuminanceCurve.isEmpty ? livingFX.groupFlicker.w : fireLuminanceCurve[fireIdx]
            let hasLightGroups = (lgSkyTex != nil && lgKeyTex != nil && lgHearthTex != nil && lgCandlesTex != nil)
            let hasFireFlip = (fireFlipbookTex != nil)
            let yuleLiveGain: Float = showYuleTree ? Float(snapshot.lighting.candlelight) : 0.0

            var siderealUniforms = MetalSiderealGalaxyUniforms(
                eqFromHorizCol0: SIMD4<Float>(Float(eqMat[0]), Float(eqMat[3]), Float(eqMat[6]), Float(sundial.galaxyPeakLuminance)),
                eqFromHorizCol1: SIMD4<Float>(Float(eqMat[1]), Float(eqMat[4]), Float(eqMat[7]), Float(sundial.constellationGlint)),
                eqFromHorizCol2: SIMD4<Float>(Float(eqMat[2]), Float(eqMat[5]), Float(eqMat[8]), milkyWayEquirectTex != nil ? 1.0 : 0.0),
                camRightAndTanX: SIMD4<Float>(camRight.x, camRight.y, camRight.z, tanHalfX),
                camUpAndTanY: SIMD4<Float>(camUp.x, camUp.y, camUp.z, tanHalfY),
                camForwardAndFireFrame: SIMD4<Float>(camForward.x, camForward.y, camForward.z, fireContFrame),
                lightGroupGains0: SIMD4<Float>(
                    Float(snapshot.lighting.exteriorSky),
                    Float(sundial.keyGain),
                    livingFX.hearthFireLive * firePhaseGain,
                    Float(snapshot.lighting.candlelight)
                ),
                lightGroupExposures0: lgExposures,
                keyTintAndYuleGain: SIMD4<Float>(
                    Float(sundial.keyTintR),
                    Float(sundial.keyTintG),
                    Float(sundial.keyTintB),
                    yuleLiveGain * lgYuleExposure
                ),
                fireFlagsAndToe: SIMD4<Float>(
                    hasLightGroups ? 1.0 : 0.0,
                    hasFireFlip ? 1.0 : 0.0,
                    fireFlipbookExposure,
                    0.0036 // 12/255 sRGB IPS LCD night toe
                ),
                displayWhitePoint: SIMD4<Float>(displayWhitePoint, 0.0)
            )

            let finalPass = MTLRenderPassDescriptor()
            finalPass.colorAttachments[0].texture = drawable.texture
            finalPass.colorAttachments[0].loadAction = .clear
            finalPass.colorAttachments[0].clearColor = MTLClearColor(red: 0.02, green: 0.015, blue: 0.012, alpha: 1.0)
            finalPass.colorAttachments[0].storeAction = .store
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: finalPass) {
                enc.setRenderPipelineState(oilPaintingPipeline)
                enc.setFragmentTexture(activeBaseDay, index: 0)
                enc.setFragmentTexture(activeBaseDusk, index: 1)
                enc.setFragmentTexture(activeBaseNight, index: 2)
                enc.setFragmentTexture(oilDogAwakePatchTex ?? clearTex, index: 3)
                enc.setFragmentTexture(oilDogBlinkPatchTex ?? clearTex, index: 4)
                enc.setFragmentTexture(oilDogAsleepPatchTex ?? clearTex, index: 5)
                enc.setFragmentTexture(paperToothTex ?? fallback, index: 6)
                enc.setFragmentTexture(activeDepthTex ?? fallback, index: 7)
                enc.setFragmentTexture(sceneFloorMaskTex ?? fallback, index: 8)
                enc.setFragmentTexture(sceneLightmapTex ?? fallback, index: 9)
                enc.setFragmentTexture(roamTexA, index: 10)
                enc.setFragmentTexture(roamTexB, index: 11)
                enc.setFragmentTexture(maskGlassOakVaultTex ?? fallback, index: 12)
                enc.setFragmentTexture(seasonWinterOverlayTex ?? clearTex, index: 13)
                enc.setFragmentTexture(milkyWayEquirectTex ?? fallback, index: 14)
                enc.setFragmentTexture(fireFlipbookTex ?? fallback, index: 15)
                enc.setFragmentTexture(lgSkyTex ?? fallback, index: 16)
                enc.setFragmentTexture(lgKeyTex ?? fallback, index: 17)
                enc.setFragmentTexture(lgHearthTex ?? fallback, index: 18)
                enc.setFragmentTexture(lgCandlesTex ?? fallback, index: 19)
                enc.setFragmentTexture(lgYuleTex ?? fallback, index: 20)
                enc.setFragmentTexture(moistureFieldPass?.currentTexture ?? fallback, index: 21)
                enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
                enc.setFragmentBytes(&roamUniforms, length: MemoryLayout<MetalRoamUniforms>.stride, index: 1)
                enc.setFragmentBytes(&livingFX, length: MemoryLayout<MetalLivingHallFXUniforms>.stride, index: 2)
                if let eBuf = emitterBuffer {
                    enc.setFragmentBuffer(eBuf, offset: 0, index: 3)
                }
                enc.setFragmentBytes(&siderealUniforms, length: MemoryLayout<MetalSiderealGalaxyUniforms>.stride, index: 4)
                if let sBuf = starBuffer {
                    enc.setFragmentBuffer(sBuf, offset: 0, index: 5)
                }
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
            if !hasLoggedFirstFrame {
                hasLoggedFirstFrame = true
                print("[LookingGlass] First LIVING-HALL frame submitted: drawable=\(Int(size.width))x\(Int(size.height)) season=\(resolvedSeason.rawValue) 3dRoam=\(roamUniforms.isActive) emitters=\(livingFX.emitterCount) glassMask=\(livingFX.hasGlassOakMask) seasonOverlay=\(livingFX.hasSeasonOverlay) fxStride=\(MemoryLayout<MetalLivingHallFXUniforms>.stride)")
            }
            cmdBuf.addCompletedHandler { [weak self] completed in
                let gpuMs = (completed.gpuEndTime - completed.gpuStartTime) * 1000.0
                guard gpuMs > 0 && gpuMs < 500 else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.telemetry.rollingGPUMs = self.telemetry.rollingGPUMs == 0
                        ? gpuMs
                        : (self.telemetry.rollingGPUMs * 0.9 + gpuMs * 0.1)
                }
            }
            cmdBuf.present(drawable)
            cmdBuf.commit()
            let frameMs = (CACurrentMediaTime() - startTime) * 1000.0
            telemetry.rollingFrameMs = telemetry.rollingFrameMs == 0 ? frameMs : (telemetry.rollingFrameMs * 0.9 + frameMs * 0.1)
            telemetry.targetFPS = snapshot.targetFPS
            telemetry.drawableSize = size
            return
        }

        ensureRenderTargets(size: size, needsDogCards: cardsPerDog > 0)
        guard let slowCache = slowRoomCache else { return }

        let lightKey = String(
            format: "%d-%.2f-%.2f-%.2f-%.2f-%d-%d",
            uniforms.roomStyle, uniforms.windowSun, uniforms.exteriorSky, uniforms.moonlight, uniforms.candlelight, wKindInt, telemetry.usingBakedRoomTextures ? 1 : 0
        )
        let nowMedia = CACurrentMediaTime()
        if lightKey != lastSlowLightKey || (nowMedia - lastSlowBuildTime) >= 60.0 {
            let passDesc = MTLRenderPassDescriptor()
            passDesc.colorAttachments[0].texture = slowCache
            passDesc.colorAttachments[0].loadAction = .dontCare
            passDesc.colorAttachments[0].storeAction = .store
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) {
                if telemetry.usingBakedRoomTextures {
                    enc.setRenderPipelineState(bakedRoomPipeline)
                    enc.setFragmentTexture(bakedSunTex ?? fallback, index: 0)
                    enc.setFragmentTexture(bakedSkyTex ?? fallback, index: 1)
                    enc.setFragmentTexture(bakedCandleTex ?? fallback, index: 2)
                    enc.setFragmentTexture(bakedWindowMaskTex ?? fallback, index: 3)
                } else {
                    enc.setRenderPipelineState(slowRoomPipeline)
                }
                enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
            lastSlowLightKey = lightKey
            lastSlowBuildTime = nowMedia
            telemetry.slowCacheRebuilds += 1
        }

        let poseHz = max(1, snapshot.poseUpdateHz)
        let poseBucket = Int64((elapsedSeconds * Double(poseHz)).rounded(.down))
        if cardsPerDog > 0, poseBucket != lastDogPoseBucket,
           let dogMSAA = dogMSAATexture,
           let dogResolve = dogResolveTexture,
           let dogDepth = dogDepthMSAATexture {
            let cardCount = updateDogCards(snapshot: snapshot, quantizedTime: Double(poseBucket) / Double(poseHz))
            let dogPass = MTLRenderPassDescriptor()
            dogPass.colorAttachments[0].texture = dogMSAA
            dogPass.colorAttachments[0].resolveTexture = dogResolve
            dogPass.colorAttachments[0].loadAction = .clear
            dogPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            dogPass.colorAttachments[0].storeAction = .multisampleResolve
            dogPass.depthAttachment.texture = dogDepth
            dogPass.depthAttachment.loadAction = .clear
            dogPass.depthAttachment.clearDepth = 1.0
            dogPass.depthAttachment.storeAction = .dontCare

            if cardCount > 0, let buf = cardBuffer,
               let enc = cmdBuf.makeRenderCommandEncoder(descriptor: dogPass) {
                enc.setRenderPipelineState(dogCardPipeline)
                enc.setVertexBuffer(buf, offset: 0, index: 0)
                enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: cardCount)
                enc.endEncoding()
            }
            lastCardCount = cardCount
            lastDogPoseBucket = poseBucket
            telemetry.dogPoseRebuilds += 1
            telemetry.activeCardCount = cardCount
        } else if cardsPerDog == 0 {
            lastCardCount = 0
            telemetry.activeCardCount = 0
        }

        let finalPass = MTLRenderPassDescriptor()
        finalPass.colorAttachments[0].texture = drawable.texture
        finalPass.colorAttachments[0].loadAction = .clear
        finalPass.colorAttachments[0].clearColor = MTLClearColor(red: 0.02, green: 0.015, blue: 0.012, alpha: 1.0)
        finalPass.colorAttachments[0].storeAction = .store

        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: finalPass) {
            enc.setRenderPipelineState(compositePipeline)
            enc.setFragmentTexture(slowCache, index: 0)
            // CRITICAL: never sample uncleared dogResolve when cardsPerDog == 0 (bind transparent clearTex!)
            let activeCardTex = (lastCardCount > 0 ? dogResolveTexture : nil) ?? clearTex
            enc.setFragmentTexture(activeCardTex, index: 1)
            enc.setFragmentTexture(bakedFireTex ?? fallback, index: 2)
            enc.setFragmentTexture(bakedWindowMaskTex ?? fallback, index: 3)
            enc.setFragmentTexture(paperToothTex ?? fallback, index: 4)
            enc.setFragmentTexture(activeDogTex ?? clearTex, index: 5)
            enc.setFragmentTexture(activeBlinkTex ?? clearTex, index: 6)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        if !hasLoggedFirstFrame {
            hasLoggedFirstFrame = true
            print("[LookingGlass] First frame submitted: drawable=\(Int(size.width))x\(Int(size.height)) baked=\(telemetry.usingBakedRoomTextures) heroDog=\(uniforms.hasHeroDogSprite) sun=\(uniforms.windowSun) sky=\(uniforms.exteriorSky) fire=\(uniforms.hearthFire) candle=\(uniforms.candlelight) moon=\(uniforms.moonlight) stride=\(MemoryLayout<MetalRoomUniforms>.stride)")
        }

        cmdBuf.addCompletedHandler { [weak self] completed in
            let gpuMs = (completed.gpuEndTime - completed.gpuStartTime) * 1000.0
            guard gpuMs > 0 && gpuMs < 500 else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.telemetry.rollingGPUMs = self.telemetry.rollingGPUMs == 0
                    ? gpuMs
                    : (self.telemetry.rollingGPUMs * 0.9 + gpuMs * 0.1)
            }
        }

        cmdBuf.present(drawable)
        cmdBuf.commit()

        let frameMs = (CACurrentMediaTime() - startTime) * 1000.0
        telemetry.rollingFrameMs = telemetry.rollingFrameMs == 0
            ? frameMs
            : (telemetry.rollingFrameMs * 0.9 + frameMs * 0.1)
        telemetry.targetFPS = snapshot.targetFPS
        telemetry.drawableSize = size
    }

    private func ensureRenderTargets(size: CGSize, needsDogCards: Bool) {
        let sizeChanged = (size != lastDrawableSize)
        if sizeChanged || slowRoomCache == nil {
            lastDrawableSize = size
            let w = Int(size.width)
            let h = Int(size.height)

            let slowDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
            slowDesc.usage = [.renderTarget, .shaderRead]
            slowDesc.storageMode = .private
            slowRoomCache = device.makeTexture(descriptor: slowDesc)

            // Release old card targets on resize; reallocate lazily only if cardsPerDog > 0 (saves ~24 MiB VRAM!)
            dogResolveTexture = nil
            dogMSAATexture = nil
            dogDepthMSAATexture = nil
            lastSlowLightKey = ""
            lastDogPoseBucket = -1
        }

        if needsDogCards && (dogResolveTexture == nil || dogMSAATexture == nil || dogDepthMSAATexture == nil) {
            let w = Int(size.width)
            let h = Int(size.height)

            let dogResolveDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
            dogResolveDesc.usage = [.renderTarget, .shaderRead]
            dogResolveDesc.storageMode = .private
            dogResolveTexture = device.makeTexture(descriptor: dogResolveDesc)

            let msaaDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
            msaaDesc.textureType = .type2DMultisample
            msaaDesc.sampleCount = 4
            msaaDesc.usage = .renderTarget
            msaaDesc.storageMode = .memoryless
            dogMSAATexture = device.makeTexture(descriptor: msaaDesc)

            let depthDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            depthDesc.textureType = .type2DMultisample
            depthDesc.sampleCount = 4
            depthDesc.usage = .renderTarget
            depthDesc.storageMode = .memoryless
            dogDepthMSAATexture = device.makeTexture(descriptor: depthDesc)
            lastDogPoseBucket = -1
        } else if !needsDogCards && dogResolveTexture != nil {
            dogResolveTexture = nil
            dogMSAATexture = nil
            dogDepthMSAATexture = nil
        }
    }

    private static func uploadGrayscale16DepthTexture(device: any MTLDevice, url: URL) -> (any MTLTexture)? {
        guard let img = UIImage(contentsOfFile: url.path)?.cgImage else { return nil }
        let w = img.width
        let h = img.height
        guard w > 0, h > 0 else { return nil }
        var buf = [UInt16](repeating: 65535, count: w * h)
        let bytesPerRow = w * MemoryLayout<UInt16>.stride
        let cs = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.none.rawValue
        let drew: Bool = buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 16,
                      bytesPerRow: bytesPerRow,
                      space: cs,
                      bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Unorm, width: w, height: h, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        buf.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: bytesPerRow)
            }
        }
        return tex
    }

    /// Prefers an ASTC 4x4 `.ktx` (made by `make pack` on the Mac with astcenc) over the PNG,
    /// cutting each 1536x2048 layer from 12 MiB to 3 MiB of GPU memory on the A12.
    static func bundledImageURL(_ name: String, subdirectory: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "ktx", subdirectory: subdirectory)
            ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: subdirectory)
    }

    private static func uploadStraightSRGBTexture(
        device: any MTLDevice,
        commandQueue: any MTLCommandQueue,
        cgImage img: CGImage,
        generateMipmaps: Bool = false
    ) -> (any MTLTexture)? {
        let w = img.width
        let h = img.height
        guard w > 0, h > 0 else { return nil }
        let bytesPerRow = w * 4
        var buf = [UInt8](repeating: 0, count: bytesPerRow * h)
        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb,
            width: w,
            height: h,
            mipmapped: generateMipmaps
        )
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }

        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: cs,
                      bitmapInfo: info
                  ) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))

            let basePtr = base.assumingMemoryBound(to: UInt8.self)
            let totalBytes = bytesPerRow * h
            var offset = 0
            while offset < totalBytes {
                let a = Int(basePtr[offset + 3])
                if a > 0 && a < 255 {
                    let half = a >> 1
                    basePtr[offset] = UInt8(min(255, (Int(basePtr[offset]) * 255 + half) / a))
                    basePtr[offset + 1] = UInt8(min(255, (Int(basePtr[offset + 1]) * 255 + half) / a))
                    basePtr[offset + 2] = UInt8(min(255, (Int(basePtr[offset + 2]) * 255 + half) / a))
                }
                offset += 4
            }
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: bytesPerRow)
            return true
        }
        guard ok else { return nil }
        if generateMipmaps && tex.mipmapLevelCount > 1,
           let cmdBuf = commandQueue.makeCommandBuffer(),
           let blit = cmdBuf.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cmdBuf.commit()
        }
        return tex
    }

    private static func make1x1Texture(device: any MTLDevice, rgba: [UInt8]) -> (any MTLTexture)? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: rgba, bytesPerRow: 4)
        return tex
    }

    /// Generates a deterministic 512x512 seamless cold-pressed cotton paper height texture (Fable §0 & §4).
    private static func makeColdPressPaperTexture(device: any MTLDevice, size: Int) -> (any MTLTexture)? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: size, height: size, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }

        var rng = SplitMix64(seed: 0x5041_5045_5235_3132)
        // Base coarse grid (64x64) + fine tooth (512x512) for organic cold-press cotton grain
        let coarseN = 64
        var coarse = [Double](repeating: 0.5, count: coarseN * coarseN)
        for i in 0..<coarse.count {
            coarse[i] = rng.nextUnitDouble()
        }

        var pixels = [UInt8](repeating: 128, count: size * size)
        let scale = Double(coarseN) / Double(size)
        for y in 0..<size {
            let cy = Double(y) * scale
            let y0 = Int(cy) % coarseN
            let y1 = (y0 + 1) % coarseN
            let fy = cy - Double(Int(cy))
            for x in 0..<size {
                let cx = Double(x) * scale
                let x0 = Int(cx) % coarseN
                let x1 = (x0 + 1) % coarseN
                let fx = cx - Double(Int(cx))
                let a = coarse[y0 * coarseN + x0]
                let b = coarse[y0 * coarseN + x1]
                let c = coarse[y1 * coarseN + x0]
                let d = coarse[y1 * coarseN + x1]
                let smooth = (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
                let fiber = rng.nextUnitDouble() * 0.28
                let val = max(0.0, min(1.0, smooth * 0.72 + fiber))
                pixels[y * size + x] = UInt8((val * 255.0).rounded())
            }
        }
        tex.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: pixels, bytesPerRow: size)
        return tex
    }

    private func updateDogCards(snapshot: RenderSnapshot, quantizedTime: Double) -> Int {
        var instances: [MetalStrokeCardInstance] = []
        let visibleDogs = snapshot.dogs.filter(\.isVisible)
        instances.reserveCapacity(visibleDogs.count * cardsPerDog)

        let demoPalettes: [SIMD3<Float>] = [
            SIMD3<Float>(0.025, 0.022, 0.020), // Archetype A: Jet Gloss warm black
            SIMD3<Float>(0.68, 0.65, 0.59),    // Archetype B: Piebald Ticked warm ivory
            SIMD3<Float>(0.36, 0.22, 0.12)     // Neutral Fawn demo
        ]

        for (idx, dog) in visibleDogs.enumerated() {
            let baseRGB = demoPalettes[idx % demoPalettes.count]
            let breath = Float(MotionMath.sin(quantizedTime * 1.5 + Double(idx) * 2.1) * 0.004)
            let scale = Float(dog.depthScale)
            let center = SIMD2<Float>(Float(dog.position.x), Float(dog.position.y))
            let bodyW: Float = (dog.pose == .sleeping || dog.pose == .lyingAwake ? 0.095 : 0.075) * scale
            let bodyH: Float = (dog.pose == .sleeping || dog.pose == .lyingAwake ? 0.050 : 0.088) * scale
            let depth = Float(max(0.05, min(0.95, 1.0 - Double(dog.zOrder) / 40.0)))

            var rng = SplitMix64(seed: UInt64(idx + 1) &* 0x9E37_79B9_7F4A_7C15)
            for _ in 0..<cardsPerDog {
                let rx = Float(rng.nextUnitDouble() * 2.0 - 1.0)
                let ry = Float(rng.nextUnitDouble() * 2.0 - 1.0)
                let inTorso = (rx * rx + ry * ry) <= 1.0
                let headOffsetX: Float = (dog.facing == .left ? -0.68 : 0.68)
                let hx = (rx - headOffsetX) / 0.42
                let hy = (ry - 0.58) / 0.46
                let inHead = (hx * hx + hy * hy) <= 1.0
                let offsetX = (inTorso || inHead) ? rx : rx * 0.55
                let offsetY = (inTorso || inHead) ? ry : ry * 0.55

                let pos = SIMD2<Float>(
                    center.x + offsetX * bodyW,
                    center.y + offsetY * (bodyH + breath)
                )
                let cardW = (0.0045 + Float(rng.nextUnitDouble()) * 0.0065) * scale
                let cardH = cardW * (0.45 + Float(rng.nextUnitDouble()) * 0.45)
                let angle = Float(rng.nextUnitDouble() * MotionMath.pi)
                let shade = 0.85 + Float(rng.nextUnitDouble()) * 0.30

                let fireResp = max(0.15, min(1.0, 0.75 - offsetX * 0.45))
                let winResp = max(0.15, min(1.0, 0.55 + offsetX * 0.45))

                instances.append(MetalStrokeCardInstance(
                    center: pos,
                    size: SIMD2<Float>(cardW, cardH),
                    angle: angle,
                    depth: depth,
                    fireResponse: fireResp,
                    windowResponse: winResp,
                    baseColor: SIMD4<Float>(baseRGB * shade, 1.0)
                ))
            }
        }

        let byteCount = instances.count * MemoryLayout<MetalStrokeCardInstance>.stride
        if byteCount > 0 {
            if cardBuffer == nil || (cardBuffer?.length ?? 0) < byteCount {
                cardBuffer = device.makeBuffer(length: max(byteCount, 64 * 1024), options: .storageModeShared)
            }
            if let ptr = cardBuffer?.contents() {
                instances.withUnsafeBytes { raw in
                    if let src = raw.baseAddress {
                        ptr.copyMemory(from: src, byteCount: byteCount)
                    }
                }
            }
        }
        return instances.count
    }
}
