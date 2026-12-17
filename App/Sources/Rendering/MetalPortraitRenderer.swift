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
    var cloudAndWind: SIMD2<Float>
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
    var dogBreathAmount: Float
    var dogAttention: Float
    var dogBlinkAmount: Float
    var hasHeroDogSprite: Int32
    var oilFinish: Float
    var pad1: Float
    var dogEarMotion: Float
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
    var contactMotion = SIMD4<Float>.zero
    var eyeCenters = SIMD4<Float>.zero
    var surfaceMotion = SIMD4<Float>.zero
    var paintedCoat: Int32 = 0
    var bodyPressure: Float = 0
    var pawX = SIMD4<Float>.zero
    var pawY = SIMD4<Float>.zero
    var pressure = SIMD4<Float>.zero
    var shadowExtent = SIMD2<Float>.zero

    mutating func boundShadow() {
        let spread = 1 + max(0,elevationM - supportElevationM) * 0.8
        let cast = SIMD2(abs(castShadowDirUV.x),abs(castShadowDirUV.y))
        let width = max(spriteSizeUV.x * 0.48,cast.x * 0.85)
        let height = max(spriteSizeUV.y * 0.055,cast.y * 0.90)
        let ambient = spriteSizeUV * SIMD2<Float>(1.44,0.26) * spread
        let reach = cast * 0.52 + SIMD2(width,height) * 2.4
        shadowExtent = SIMD2(max(ambient.x,reach.x),max(ambient.y,reach.y) + 0.06 * spriteSizeUV.y)
    }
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

struct MetalSiderealGalaxyUniforms {
    var eqFromHorizCol0: SIMD4<Float>
    var eqFromHorizCol1: SIMD4<Float>
    var eqFromHorizCol2: SIMD4<Float>
    var camRightAndTanX: SIMD4<Float>
    var camUpAndTanY: SIMD4<Float>
    var camForwardAndFireFrame: SIMD4<Float>
    var lightGroupGains0: SIMD4<Float>
    var lightGroupExposures0: SIMD4<Float>
    var keyTintAndYuleGain: SIMD4<Float>
    var fireFlagsAndToe: SIMD4<Float>
    var displayWhitePoint: SIMD4<Float>
    var solarPath: SIMD4<Float>
    var interiorSource: SIMD4<Float>
    var windowDrift: SIMD4<Float>
}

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

@MainActor
final class MetalPortraitRenderer {
    private static let sRGBTextureOptions: [MTKTextureLoader.Option: Any] = [
        .SRGB: true,
        .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
        .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue)
    ]

    let device: any MTLDevice
    private let commandQueue: any MTLCommandQueue
    private let textureLoader: MTKTextureLoader
    private let slowRoomPipeline: any MTLRenderPipelineState
    private let bakedRoomPipeline: any MTLRenderPipelineState
    private let oilPaintingPipeline: any MTLRenderPipelineState
    private let soloHallPipeline: (any MTLRenderPipelineState)?
    private let dogCardPipeline: any MTLRenderPipelineState
    private let compositePipeline: any MTLRenderPipelineState

    private var ordinaryHallTex: (any MTLTexture)?
    private var oilGroundTex: (any MTLTexture)?
    private var oilPlateDayTex: (any MTLTexture)?
    private var oilPlateDuskTex: (any MTLTexture)?
    private var oilPlateNightTex: (any MTLTexture)?
    private var oilDogAwakePatchTex: (any MTLTexture)?
    private var oilDogBlinkPatchTex: (any MTLTexture)?
    private var oilDogAsleepPatchTex: (any MTLTexture)?
    private var sceneDepth16Tex: (any MTLTexture)?
    private var sceneBaseDepth16Tex: (any MTLTexture)?
    private var sceneWinterDepth16Tex: (any MTLTexture)?
    private var sceneFloorMaskTex: (any MTLTexture)?
    private var sceneLightmapTex: (any MTLTexture)?
    private var maskGlassOakVaultTex: (any MTLTexture)?
    private var seasonWinterOverlayTex: (any MTLTexture)?
    private var hasHearthPlate = false
    private var oilPlateHearthDuskTex: (any MTLTexture)?
    private var oilPlateSummerDuskTex: (any MTLTexture)?
    private var milkyWayEquirectTex: (any MTLTexture)?
    private var fireFlipbookTex: (any MTLTexture)?
    private var fireFlipbookFPS: Double = 24.0
    private var fireFlipbookExposure: Float = 1.0
    private var fireLuminanceCurve: [Float] = []
    private var indirectLight: IndirectLightPass?
    private var paintedTree = false
    private var lgSkyTex: (any MTLTexture)?
    private var lgKeyTex: (any MTLTexture)?
    private var lgHearthTex: (any MTLTexture)?
    private var lgCandlesTex: (any MTLTexture)?
    private var lgYuleTex: (any MTLTexture)?
    private var hasLightGroups: Bool {
        (oilGroundTex != nil || (lgSkyTex?.width ?? 0) > 4) && lgKeyTex != nil && lgHearthTex != nil && lgCandlesTex != nil
    }
    private var lgExposures = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
    private var lgYuleExposure: Float = 1.0
    private struct SkyKey: Equatable {
        let time: PortraitTimestamp
        let location: CoarseLocation
        let candlelight: Double
        let clouds: Double
    }

    private var cachedSky: (SkyKey, LivingSundialState, [Double])?

    private func projectedSky(_ key: SkyKey) -> (LivingSundialState, [Double]) {
        if let cachedSky, cachedSky.0 == key { return (cachedSky.1, cachedSky.2) }
        let lighting = SiderealSky.evaluateSundial(timestamp: key.time, location: key.location,
                                                   candlelight: key.candlelight, cloudCover: key.clouds)
        let matrix = SiderealSky.equatorialFromHorizontalMatrix(timestamp: key.time, location: key.location)
        cachedSky = (key, lighting, matrix)
        return (lighting, matrix)
    }

    private var starBuffer: (any MTLBuffer)?
    private var starDirections: [SIMD3<Float>] = []
    private var starGrid = HallLightGrid()
    private var starGridKey: SkyKey?

    private func updateStarGrid(key: SkyKey, uniforms: MetalSiderealGalaxyUniforms) {
        guard key != starGridKey, starBuffer != nil else { return }
        starGridKey = key
        starGrid = HallLightGrid()
        func xyz(_ v: SIMD4<Float>) -> SIMD3<Float> { SIMD3(v.x, v.y, v.z) }
        let matrix = simd_float3x3(columns: (xyz(uniforms.eqFromHorizCol0), xyz(uniforms.eqFromHorizCol1), xyz(uniforms.eqFromHorizCol2)))
        let right = matrix * xyz(uniforms.camRightAndTanX)
        let up = matrix * xyz(uniforms.camUpAndTanY)
        let forward = matrix * xyz(uniforms.camForwardAndFireFrame)
        let tangents = SIMD2(uniforms.camRightAndTanX.w, uniforms.camUpAndTanY.w)
        for (index, direction) in starDirections.enumerated() {
            let camera = SIMD3(simd_dot(direction, right), simd_dot(direction, up), simd_dot(direction, forward))
            starGrid.insertStar(index: index, camera: camera, tangents: tangents)
        }
    }
    private var moistureFieldPass: MoistureFieldPass?
    private var rituals = LivingRitualsController()
    private var lastDrawElapsedSeconds: Double? = nil
    private let atmosphere = LivingHallAtmosphereController()
    private var roamer3D: WinterHall3DRoamer?
    var hallMotion: Bool? {
        guard let roamer3D else { return nil }
        return flyingBird || inviteBird || roamer3D.isWalking || roamer3D.settling || guestRoamer?.isWalking == true || queuedTap != nil || queuedNext
    }
    private var lastWelcomeTime: Double = 0
    private var lastRitualCue = false
    private var guestRoamer: WinterHall3DRoamer?
    private var companions: [CompanionTextures] = []
    private var guestBehavior = DogBehaviorScheduler(seed: 0x524F_5645_52)
    private var guestIndex = 1
    private var lastGuestWalk: Double?
    private var guestReturning = false
    private var queuedTap: SIMD2<Float>?
    private var queuedNext = false
    var onFrameCompleted: (() -> Void)?
    private(set) var loadingCompanions = false
    var companionNames: [String] { companions.map(\.name) }

    func changeCompanions(from url: URL? = nil, reset: Bool = false) async throws {
        guard !loadingCompanions else { throw CocoaError(.fileWriteUnknown) }
        loadingCompanions = true
        defer { loadingCompanions = false }
        if reset {
            try await CompanionLibrary.shared.reset()
            companions = []
            loadHeroDogSpriteIfAvailable()
        } else {
            let loaded = try await CompanionLibrary.shared.load(from: url)
            guard let lead = loaded.first else { return }
            paintedThunder = false
            companions = loaded
            usesLoafBlink = true
            heroDogLoafTex = lead[.restSphinx]
            heroDogLoafBlinkTex = lead[.restAsleep]
            heroDogSphinxTex = heroDogLoafTex
            heroDogAsleepTex = heroDogLoafBlinkTex
            roamingWalk1Tex = lead[.walk1]
            roamingWalk2Tex = lead[.walk2]
            roamingWalk3Tex = lead[.walk3]
            roamingSitWindowTex = lead[.sitWindow]
            roamingRestSphinxTex = heroDogLoafTex
            roamingRestAsleepTex = heroDogAsleepTex
        }
        guestIndex = 1
        guestReturning = false
        lastGuestWalk = nil
        guestBehavior = DogBehaviorScheduler(seed: 0x524F_5645_52)
        behavior = DogBehaviorScheduler(seed: 0x5448_554E_4445_52)
        guestRoamer = nil
        roamer3D = nil
        loadedOrientationIsPortrait = nil
        queuedTap = nil
        queuedNext = false
        print("[LookingGlass] Companion library ready count=\(companions.count)")
    }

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
    private var smoothedSleepBlend: Float = 0.0
    private var behavior = DogBehaviorScheduler(seed: 0x5448_554E_4445_52)
    private var manualMove = false
    private var walkingPass: WalkingPass?
    private var windowPass: WindowPass?
    private var windowLandscapes: (any MTLTexture)?
    private var inviteBird = false
    private var birdStart: Double?
    private var windowEpoch: Double?
    private var flyingBird = false
    private var daylightDrift = WindowLightDrift()
    private var millAngle: Float = 0
    private var usesLoafBlink = false
    private var paintedThunder = false
    var pendingDogCue: Cue?

    private var slowRoomCache: (any MTLTexture)?
    private var dogMSAATexture: (any MTLTexture)?
    private var dogResolveTexture: (any MTLTexture)?
    private var dogDepthMSAATexture: (any MTLTexture)?
    private var cardBuffer: (any MTLBuffer)?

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
    var roomStyle: RoomStyleID = .candlelitWinterHall {
        didSet {
            if roomStyle != oldValue {
                loadedOrientationIsPortrait = nil
                roamer3D = nil
                guestRoamer = nil
                guestReturning = false
                inviteBird = false
                flyingBird = false
                birdStart = nil
                queuedTap = nil
                queuedNext = false
            }
        }
    }

    var seasonMode: HallSeasonMode = .autoCalendar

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
            compDesc.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            self.compositePipeline = try device.makeRenderPipelineState(descriptor: compDesc)

            let oilDesc = MTLRenderPipelineDescriptor()
            oilDesc.vertexFunction = library.makeFunction(name: "paintedRoomVertex")
            func hallFunction(supportsGuest: Bool) throws -> any MTLFunction {
                let constants = MTLFunctionConstantValues()
                var value = supportsGuest
                constants.setConstantValue(&value, type: .bool, index: 0)
                return try library.makeFunction(name: "roomOilPaintingFragment", constantValues: constants)
            }
            oilDesc.fragmentFunction = try hallFunction(supportsGuest: true)
            oilDesc.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            self.oilPaintingPipeline = try device.makeRenderPipelineState(descriptor: oilDesc)
            if let solo = try? hallFunction(supportsGuest: false) {
                oilDesc.fragmentFunction = solo
                self.soloHallPipeline = try? device.makeRenderPipelineState(descriptor: oilDesc)
            } else {
                self.soloHallPipeline = nil
            }
        } catch {
            Self.lastInitError = "Pipeline creation failed: \(error)"
            print("[LookingGlass] ERROR: \(Self.lastInitError!)")
            return nil
        }

        self.fallbackBlackTex = Self.make1x1Texture(device: device, rgba: [0, 0, 0, 255])
        self.fallbackClearTex = Self.make1x1Texture(device: device, rgba: [0, 0, 0, 0])
        self.paperToothTex = Self.makeColdPressPaperTexture(device: device, size: 512)
        self.moistureFieldPass = MoistureFieldPass(device: device, library: library)
        self.indirectLight = IndirectLightPass(device: device, library: library)
        self.windowPass = WindowPass(device: device, library: library)
        self.walkingPass = WalkingPass(device: device, library: library)
        self.buildStarCatalogueBuffer()
        print("[LookingGlass] Metal init OK on \(device.name), apple5=\(telemetry.astcSupported)")
        loadHeroDogSpriteIfAvailable()
    }

    private func buildStarCatalogueBuffer() {
        let stars = SiderealSky.brightStars.prefix(56)
        var gpuStars: [MetalStarGPU] = []
        gpuStars.reserveCapacity(stars.count)
        let countF = Float(stars.count)
        for st in stars {
            let v = st.equatorialUnitVector
            starDirections.append(SIMD3(Float(v.x), Float(v.y), Float(v.z)))
            let c = st.linearRGB
            let flux = Float(min(1.6, max(0.18, pow(st.relativeFlux, 0.36))))
            gpuStars.append(MetalStarGPU(
                eqDirAndFlux: SIMD4<Float>(Float(v.x), Float(v.y), Float(v.z), flux),
                rgbAndStarCount: SIMD4<Float>(Float(c.r), Float(c.g), Float(c.b), countF)
            ))
        }
        guard !gpuStars.isEmpty else { return }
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

    #if DEBUG
    private let inspection = FrameInspection()
    #endif

    func configureLayer(_ layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm_srgb
        #if DEBUG
        inspection.configure(layer)
        #else
        layer.framebufferOnly = true
        #endif
        layer.isOpaque = true
        layer.maximumDrawableCount = 3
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
        telemetry.activeRoomStyle = style
        loadedOrientationIsPortrait = isPortrait
        indirectLight?.reset()
        moistureFieldPass?.reset()
        atmosphere.clear()
        starGridKey = nil
        hasLoggedFirstFrame = false

        let opts = Self.sRGBTextureOptions

        func loadRoomImage(_ name: String, from folder: String, srgb: Bool = true) -> (any MTLTexture)? {
            var options = opts
            options[.SRGB] = srgb
            for ext in ["ktx", "png"] {
                if let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: folder),
                   let texture = try? textureLoader.newTexture(URL: url, options: options) {
                    return texture
                }
            }
            return nil
        }

        let hasOilOrient = Self.bundledImageURL("plate_dusk", subdirectory: orientSubdir) != nil
            || Self.bundledImageURL("oil_ground", subdirectory: orientSubdir) != nil
        let hasOilBase = Self.bundledImageURL("plate_dusk", subdirectory: baseFolder) != nil
        let hasOilFallbackLandscape = Self.bundledImageURL("plate_dusk", subdirectory: "\(baseFolder)/landscape") != nil
        if hasOilOrient || hasOilBase || hasOilFallbackLandscape {
            let oilDir = hasOilOrient ? orientSubdir : (hasOilBase ? baseFolder : "\(baseFolder)/landscape")
            func loadOilRGB(_ name: String) -> (any MTLTexture)? {
                loadRoomImage(name, from: oilDir)
            }
            func loadOilStraightRGBA(_ name: String) -> (any MTLTexture)? {
                loadBundledStraightRGBA(name, subdirectory: oilDir)
            }

            oilGroundTex = heroDogLoafTex != nil && (roamingWalk1Tex != nil || paintedThunder) ? loadOilRGB("oil_ground") : nil
            if oilGroundTex != nil && windowLandscapes == nil {
                windowLandscapes = loadRoomImage("window_landscapes", from: "Rooms")
                print("[LookingGlass] Painted window terrain loaded=\(windowLandscapes != nil)")
            }
            ordinaryHallTex = style == .candlelitWinterHall && oilGroundTex != nil ? loadOilRGB("oil_hall") : nil
            lgSkyTex = oilGroundTex == nil ? loadOilRGB("lg_sky") : nil
            lgKeyTex = loadOilRGB("lg_key")
            lgHearthTex = loadOilRGB("lg_hearth")
            lgCandlesTex = loadOilRGB("lg_candles")
            lgYuleTex = oilGroundTex == nil ? loadOilRGB("lg_yule") : nil
            paintedTree = oilGroundTex != nil && Self.bundledImageURL("lg_yule", subdirectory: oilDir) != nil
            oilPlateDayTex = oilGroundTex != nil || hasLightGroups ? nil : loadOilRGB("plate_day")
            oilPlateDuskTex = oilGroundTex != nil || hasLightGroups ? nil : loadOilRGB("plate_dusk")
            oilPlateNightTex = oilGroundTex != nil || hasLightGroups ? nil : loadOilRGB("plate_night")
            oilPlateHearthDuskTex = oilGroundTex != nil || hasLightGroups ? nil : loadOilRGB("plate_dusk_hearth")
            hasHearthPlate = hasLightGroups ? Self.bundledImageURL("plate_dusk_hearth", subdirectory: oilDir) != nil : oilPlateHearthDuskTex != nil
            oilPlateSummerDuskTex = oilGroundTex != nil || hasLightGroups ? nil : loadOilRGB("plate_dusk_summer")
            let separateDog = oilGroundTex != nil || (style == .candlelitWinterHall && (paintedThunder || !companions.isEmpty))
            oilDogAwakePatchTex = separateDog ? nil : loadOilStraightRGBA("dog_chair_patch")
            oilDogBlinkPatchTex = separateDog ? nil : loadOilStraightRGBA("dog_chair_blink_patch") ?? loadOilStraightRGBA("dog_blink_patch")
            oilDogAsleepPatchTex = separateDog ? nil : loadOilStraightRGBA("dog_asleep_patch")
            seasonWinterOverlayTex = oilGroundTex != nil ? nil : loadOilStraightRGBA("season_winter_yule_tree_overlay")

            func loadSharedRGB(_ name: String) -> (any MTLTexture)? {
                for sub in [oilDir, baseFolder] {
                    if let tex = loadRoomImage(name, from: sub) {
                        return tex
                    }
                }
                return nil
            }
            milkyWayEquirectTex = loadSharedRGB("milky_way_equirect")
            fireFlipbookTex = loadSharedRGB("hearth_fire_flipbook")
            fireLuminanceCurve = []
            fireFlipbookFPS = 24.0
            fireFlipbookExposure = 1.0
            for sub in [oilDir, baseFolder] {
                if let fURL = Bundle.main.url(forResource: "hearth_fire_luminance", withExtension: "json", subdirectory: sub),
                   let fData = try? Data(contentsOf: fURL),
                   let fm = try? JSONDecoder().decode(FireFlipbookManifest.self, from: fData),
                   (fm.frameCount ?? 64) == 64,
                   (1.0...120.0).contains(fm.fps ?? 24.0),
                   (fm.exposureScale ?? 1.0) > 0 {
                    fireFlipbookFPS = fm.fps ?? 24.0
                    fireFlipbookExposure = fm.exposureScale ?? 1.0
                    if let curve = fm.luminanceCurve, curve.count == 64 {
                        fireLuminanceCurve = curve
                    }
                    break
                }
            }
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

            maskGlassOakVaultTex = loadRoomImage("mask_glass_oak_vault", from: oilDir, srgb: false)
            if let emitURL = Bundle.main.url(forResource: "candle_emitters", withExtension: "json", subdirectory: oilDir) {
                _ = atmosphere.load(from: emitURL)
            } else {
                atmosphere.clear()
            }

            oilFireboxRect = SIMD4<Float>(0.375, 0.355, 0.075, 0.115)
            oilFireGlowParams = SIMD4<Float>(0.40, 0.42, 0.48, (style == .enchantedStoneHearth) ? 1.0 : 0.0)
            oilWindowRect = SIMD4<Float>(0.87, 0.62, 0.11, 0.28)
            if let url = Bundle.main.url(forResource: "painted_manifest", withExtension: "json", subdirectory: oilDir),
               let data = try? Data(contentsOf: url),
               let m = try? JSONDecoder().decode(PaintedRoomManifest.self, from: data),
               [m.fireboxCenter, m.fireboxHalfSize, m.fireGlowCenter, m.windowCenter, m.windowHalfSize]
                    .allSatisfy({ ($0?.count ?? 2) >= 2 }) {
                let fc = m.fireboxCenter ?? [0.375, 0.355]
                let fh = m.fireboxHalfSize ?? [0.075, 0.115]
                oilFireboxRect = SIMD4<Float>(fc[0], fc[1], fh[0], fh[1])
                let gc = m.fireGlowCenter ?? [0.40, 0.42]
                let gr = m.fireGlowRadius ?? 0.48
                oilFireGlowParams = SIMD4<Float>(gc[0], gc[1], gr, (m.hasFire ?? false) ? 1.0 : 0.0)
                let wc = m.windowCenter ?? [0.87, 0.62]
                let wh = m.windowHalfSize ?? [0.11, 0.28]
                oilWindowRect = SIMD4<Float>(wc[0], wc[1], wh[0], wh[1])
            }

            if oilGroundTex != nil {
                switch style {
                case .enchantedStoneHearth:
                    oilWindowRect = isPortrait ? SIMD4(0.837, 0.696, 0.128, 0.216) : SIMD4(0.873, 0.75, 0.096, 0.225)
                    oilFireboxRect = isPortrait ? SIMD4(0.109, 0.365, 0.101, 0.085) : SIMD4(0.165, 0.385, 0.074, 0.106)
                case .botanicalConservatory:
                    oilWindowRect = isPortrait ? SIMD4(0.536, 0.55, 0.102, 0.136) : SIMD4(0.567, 0.735, 0.085, 0.18)
                case .sunlitStorybookCottage:
                    oilWindowRect = isPortrait ? SIMD4(0.240, 0.74, 0.203, 0.205) : SIMD4(0.174, 0.714, 0.142, 0.222)
                case .candlelitWinterHall:
                    oilWindowRect = isPortrait ? SIMD4(0.161, 0.551, 0.081, 0.165) : SIMD4(0.269, 0.62, 0.065, 0.245)
                }
            }
            usingOilPaintingMode = oilGroundTex != nil || hasLightGroups || oilPlateDuskTex != nil
            if usingOilPaintingMode {
                let guestState = guestRoamer?.exportNavigationState()
                guestRoamer = nil
                let preservedNavState = roamer3D?.exportNavigationState()
                hasSpatialLightProbes = false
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
                    if let baseURL = baseDepthResource, baseURL != primaryDepthURL,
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
                    if companions.count > 1 {
                        guestRoamer = WinterHall3DRoamer(scene: meta, lightProbes: loadedProbes, hasDaybedPatch: false,
                                                        initialZone: "persian_rug", restoring: guestState)
                        roamer3D?.reservedZone = guestRoamer?.destination
                    }
                    print("[LookingGlass] Loaded 1:1 3D roaming scene '\(oilDir)': depth=\(primaryDepthTex.width)x\(primaryDepthTex.height) baseDepth=\(sceneBaseDepth16Tex != nil) floorMask=\(sceneFloorMaskTex != nil) glassMask=\(maskGlassOakVaultTex != nil) probes=\(hasSpatialLightProbes) emitters=\(atmosphere.gpuEmitters.count) nodes=\(meta.walkableNavMesh.nodes.count)")
                }
                if oilGroundTex != nil, let meta = Room3DSceneMetadata.painted(style: style, portrait: isPortrait) {
                    roamer3D = WinterHall3DRoamer(scene: meta, hasDaybedPatch: false, restoring: preservedNavState)
                }
                telemetry.has3DRoaming = (roamer3D != nil)
                if roamer3D == nil {
                    telemetry.roamingZone = "static"
                }

                slowRoomCache = nil; dogMSAATexture = nil; dogResolveTexture = nil; dogDepthMSAATexture = nil
                bakedSunTex = nil; bakedSkyTex = nil; bakedFireTex = nil; bakedCandleTex = nil; bakedWindowMaskTex = nil
                telemetry.usingBakedRoomTextures = true
                print("[LookingGlass] Loaded cohesive oil-painting room '\(oilDir)': day=\(oilPlateDayTex != nil) dusk=\(oilPlateDuskTex != nil) night=\(oilPlateNightTex != nil) dogPatch=\(oilDogAwakePatchTex != nil) blinkPatch=\(oilDogBlinkPatchTex != nil) asleepPatch=\(oilDogAsleepPatchTex != nil) 3d=\(roamer3D != nil)")
                lastSlowLightKey = ""
                return
            }
        }

        usingOilPaintingMode = false
        lgSkyTex = nil
        lgKeyTex = nil
        lgHearthTex = nil
        lgCandlesTex = nil
        lgYuleTex = nil
        paintedTree = false
        milkyWayEquirectTex = nil
        fireFlipbookTex = nil
        fireLuminanceCurve = []
        oilGroundTex = nil
        ordinaryHallTex = nil
        oilPlateDayTex = nil; oilPlateDuskTex = nil; oilPlateNightTex = nil
        oilPlateHearthDuskTex = nil; oilPlateSummerDuskTex = nil
        oilDogAwakePatchTex = nil; oilDogBlinkPatchTex = nil; oilDogAsleepPatchTex = nil
        sceneDepth16Tex = nil; sceneBaseDepth16Tex = nil; sceneWinterDepth16Tex = nil
        sceneFloorMaskTex = nil; sceneLightmapTex = nil; maskGlassOakVaultTex = nil; seasonWinterOverlayTex = nil
        atmosphere.clear()
        roamer3D = nil
        telemetry.has3DRoaming = false
        telemetry.roamingZone = "static"

        let hasOrientDir = Bundle.main.url(forResource: "room_sky", withExtension: "png", subdirectory: orientSubdir) != nil
            || Bundle.main.url(forResource: "room_sky", withExtension: "ktx", subdirectory: orientSubdir) != nil
        let chosenDir = hasOrientDir ? orientSubdir : baseFolder

        func loadTex(_ name: String, srgb: Bool = true) -> (any MTLTexture)? {
            loadRoomImage(name, from: chosenDir, srgb: srgb)
        }

        bakedSunTex = loadTex("room_sun")
        bakedSkyTex = loadTex("room_sky")
        bakedFireTex = loadTex("room_fire")
        bakedCandleTex = loadTex("room_candle")
        bakedWindowMaskTex = loadTex("mask_window", srgb: false)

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
        let thunderBundled = Self.bundledImageURL("thunder_rest_loaf", subdirectory: "Dogs/thunder") != nil
        let dogFolders = thunderBundled ? ["Dogs/thunder"] : ["Dogs/spotted", "Dogs"]
        func loadSprite(_ names: [String]) -> (any MTLTexture)? {
            for sub in dogFolders {
                for name in names {
                    if let tex = loadBundledStraightRGBA(name, subdirectory: sub, generatePNGMipmaps: true) {
                        return tex
                    }
                }
            }
            return nil
        }

        paintedThunder = false
        usesLoafBlink = thunderBundled
        if thunderBundled {
            for finish in ["impasto", "oil"] {
                guard let rest = loadSprite(["thunder_\(finish)_rest"]),
                      let blink = loadSprite(["thunder_\(finish)_blink"]),
                      let coat = loadSprite(["thunder_\(finish)_coat"]),
                      rest.width == rest.height, rest.width == blink.width, rest.height == blink.height,
                      coat.width == coat.height else { continue }
                paintedThunder = true
                heroDogLoafTex = rest
                heroDogLoafBlinkTex = blink
                roamingWalk2Tex = coat
                break
            }
            if !paintedThunder {
                heroDogLoafTex = loadSprite(["thunder_rest_loaf"])
                heroDogLoafBlinkTex = loadSprite(["thunder_rest_loaf_blink"])
                roamingWalk2Tex = loadSprite(["thunder_walk_right_02"])
            }
            heroDogSphinxTex = heroDogLoafTex
            heroDogAsleepTex = heroDogLoafBlinkTex
            roamingWalk1Tex = paintedThunder ? nil : loadSprite(["thunder_walk_right_01"])
            roamingWalk3Tex = paintedThunder ? nil : loadSprite(["thunder_walk_right_03"])
            roamingSitWindowTex = paintedThunder ? nil : loadSprite(["thunder_sit_window"])
            roamingRestSphinxTex = heroDogSphinxTex
            roamingRestAsleepTex = heroDogAsleepTex
        } else {
            heroDogLoafTex = loadSprite(["spotted_loaf_chair_sprite", "spotted_rest_loaf", "loaf_chair_sprite"])
            heroDogLoafBlinkTex = loadSprite(["spotted_loaf_chair_blink_sprite", "spotted_rest_loaf_blink", "loaf_chair_blink_sprite"])
            heroDogSphinxTex = loadSprite(["spotted_hearth_sphinx_sprite", "spotted_rest_sphinx", "hearth_sphinx_sprite"])
            heroDogAsleepTex = loadSprite(["spotted_asleep_sprite", "spotted_rest_asleep", "asleep_sprite"])

            roamingWalk1Tex = loadSprite(["spotted_walk_right_01"])
            roamingWalk2Tex = loadSprite(["spotted_walk_right_02"])
            roamingWalk3Tex = loadSprite(["spotted_walk_right_03"])
            roamingSitWindowTex = loadSprite(["spotted_sit_window"])
            roamingRestSphinxTex = heroDogSphinxTex ?? loadSprite(["spotted_rest_sphinx", "spotted_hearth_sphinx_sprite"])
            roamingRestAsleepTex = heroDogAsleepTex ?? loadSprite(["spotted_rest_asleep", "spotted_asleep_sprite"])
        }
        print("[LookingGlass] Loaded hero dog sprites painted=\(paintedThunder) (\(thunderBundled ? "thunder" : "spotted")): loaf=\(heroDogLoafTex != nil) walk=\(roamingWalk1Tex != nil && roamingWalk2Tex != nil && roamingWalk3Tex != nil) sitWin=\(roamingSitWindowTex != nil) sphinx=\(roamingRestSphinxTex != nil) asleep=\(roamingRestAsleepTex != nil)")
    }

    func welcomeViewer() {
        guard roomStyle == .candlelitWinterHall else { return triggerNextRoamZone() }
        queuedTap = SIMD2<Float>(0.38, 0.23)
        queuedNext = false
    }

    func handleTapToRoam(normalizedX: Double, normalizedYBottomUp: Double) {
        if oilGroundTex != nil, windowPass != nil,
           abs(Float(normalizedX) - oilWindowRect.x) < oilWindowRect.z,
           abs(Float(normalizedYBottomUp) - oilWindowRect.y) < oilWindowRect.w {
            inviteBird = true
            return
        }
        queuedTap = SIMD2<Float>(Float(normalizedX), Float(normalizedYBottomUp))
        queuedNext = false
    }

    func triggerNextRoamZone() {
        queuedTap = nil
        queuedNext = true
    }

    private func textureForRoamingPose(_ pose: RoamingDogPose) -> (any MTLTexture)? {
        if paintedThunder {
            func fallback(_ name: String) -> (any MTLTexture)? {
                loadBundledStraightRGBA(name, subdirectory: "Dogs/thunder", generatePNGMipmaps: true) ?? roamingWalk2Tex
            }
            switch pose {
            case .walk1 where roamingWalk1Tex == nil: roamingWalk1Tex = fallback("thunder_walk_right_01")
            case .walk3 where roamingWalk3Tex == nil: roamingWalk3Tex = fallback("thunder_walk_right_03")
            case .sitWindow where roamingSitWindowTex == nil: roamingSitWindowTex = fallback("thunder_sit_window")
            default: break
            }
        }
        switch pose {
        case .walk1: return roamingWalk1Tex ?? roamingWalk2Tex
        case .walk2: return roamingWalk2Tex ?? roamingWalk1Tex
        case .walk3: return roamingWalk3Tex ?? roamingWalk1Tex
        case .sitWindow: return roamingSitWindowTex ?? roamingWalk2Tex
        case .restSphinx: return roamingRestSphinxTex ?? heroDogSphinxTex ?? roamingWalk2Tex
        case .restAsleep: return roamingRestAsleepTex ?? heroDogAsleepTex ?? roamingRestSphinxTex
        }
    }

    private var restingCanvas = RestingCanvas()
    var showingControls = false
    var oilAtRest = UserDefaults.standard.object(forKey: "lg_oil_at_rest") as? Bool ?? true {
        didSet { UserDefaults.standard.set(oilAtRest, forKey: "lg_oil_at_rest") }
    }

    var displayWhitePoint = SIMD3<Float>(1, 1, 1)

    func draw(
        into layer: CAMetalLayer,
        snapshot: RenderSnapshot,
        liveTime: PortraitTimestamp,
        simLocation: CoarseLocation,
        elapsedSeconds: Double,
        displayTimestamp: CFTimeInterval
    ) {
        let startTime = CACurrentMediaTime()
        let size = layer.drawableSize
        guard size.width >= 64, size.height >= 64 else { return }

        let isPortrait = size.height > size.width
        if loadedOrientationIsPortrait != isPortrait {
            loadBakedRoomTexturesIfAvailable(for: roomStyle, isPortrait: isPortrait)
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
        case .partlyCloudy: 1
        case .overcast: 5
        case .windy: 6
        case .drizzle, .rain: 2
        case .snow: 3
        case .mist: 4
        }

        let owlVis: Float = 0.0

        let aspect = Float(size.width / max(1.0, size.height))
        let firstDog = snapshot.dogs.first
        let firstDogPose = firstDog?.pose
        let utcOffset = simLocation.utcOffsetSeconds
        let localSimDate = CivilDate(timestamp: snapshot.timestamp, utcOffsetSeconds: utcOffset)
        #if DEBUG
        if let destination = inspection.jumpDestination(at: elapsedSeconds) {
            manualMove = true
            roamer3D?.navigate(to: destination)
        } else if inspection.needsWalk(at: elapsedSeconds) {
            triggerNextRoamZone()
        }
        #endif
        if guestRoamer?.isWalking != true, let roamer3D, queuedTap != nil || queuedNext {
            manualMove = true
            if let queuedTap {
                roamer3D.commandRoamToTap(normalizedUV: queuedTap)
            } else {
                roamer3D.triggerNextRoamNow()
            }
            queuedTap = nil
            queuedNext = false
        }
        behavior.restSurface = roamer3D?.restSurface ?? .floor
        let liveDate = liveTime == snapshot.timestamp ? localSimDate : CivilDate(timestamp: liveTime, utcOffsetSeconds: utcOffset)
        let dog = behavior.step(now: elapsedSeconds, localHour: Double(liveDate.secondsOfDay) / 3600,
                                cue: pendingDogCue, manualMove: manualMove)
        let guestCue = pendingDogCue
        pendingDogCue = nil
        manualMove = false
        let isSleeping = roamer3D == nil ? firstDogPose == .sleeping : dog.state.isAsleep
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
        let blinkAmt = Float(roamer3D == nil ? (dog.event == .blink ? dog.eventAmount : 0) : dog.eyelidClosure)
        let earMotion = Float(max(dog.earFlick, dog.earAttention)) * (dog.earSide == .left ? -1 : 1)
        let targetSleep: Float = isSleeping ? 1.0 : 0.0
        let frameDt = max(0, min(0.25, elapsedSeconds - (lastDrawElapsedSeconds ?? elapsedSeconds)))
        lastDrawElapsedSeconds = elapsedSeconds
        smoothedSleepBlend += (targetSleep - smoothedSleepBlend) * Float(1 - exp(-0.49 * frameDt))

        let styleIndex: Int32 = switch roomStyle {
        case .enchantedStoneHearth: 0
        case .botanicalConservatory: 1
        case .sunlitStorybookCottage: 2
        case .candlelitWinterHall: 3
        }

        let twoPiThousand = 2.0 * Double.pi * 1000.0
        let wrappedTime = Float(elapsedSeconds.truncatingRemainder(dividingBy: twoPiThousand))
        let motion = hallMotion ?? snapshot.dogs.contains { $0.pose == .walking || $0.pose == .playing || $0.pose == .stretching }
        let oilFinish = restingCanvas.update(
            at: elapsedSeconds,
            active: showingControls || motion || guestCue != nil || snapshot.activeRareEvent != nil,
            enabled: oilAtRest, reduceMotion: UIAccessibility.isReduceMotionEnabled
        )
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
            cloudAndWind: SIMD2(Float(snapshot.weather.cloudCover), Float(snapshot.weather.windStrength)),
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
            dogBreathAmount: Float(dog.breathAmount * dog.breathAmplitude),
            dogAttention: Float(dog.headLift + dog.remTwitch * 0.3),
            dogBlinkAmount: blinkAmt,
            hasHeroDogSprite: activeDogTex != nil ? 1 : 0,
            oilFinish: oilFinish,
            pad1: slowDriftPhase,
            dogEarMotion: earMotion
        )

        if usingOilPaintingMode {
            let resolvedSeason = seasonMode.resolvedSeason(at: snapshot.timestamp, utcOffsetSeconds: utcOffset, northernHemisphere: simLocation.latitudeDegrees >= 0)
            let showYuleTree = seasonMode.isYuleTreeVisible(month: localSimDate.month, day: localSimDate.day)
            let paintedBase = showYuleTree ? oilGroundTex : (ordinaryHallTex ?? oilGroundTex)
            let defaultDuskTex = paintedBase ?? oilPlateDuskTex ?? fallback
            telemetry.activeSeason = resolvedSeason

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
            var guestUniforms = roamUniforms
            var guestWindowPhase: Double?
            var guestA: any MTLTexture = clearTex
            var guestB: any MTLTexture = clearTex
            var projectedBreathUV: SIMD2<Float>? = nil

            var chaiseCushionUV = SIMD2<Float>(0.68, 0.24)
            if let roamer = roamer3D, roamingWalk1Tex != nil || paintedThunder {
                let rState = roamer.update(
                    elapsedSeconds: elapsedSeconds,
                    behavior: dog,
                    drawableAspect: aspect,
                    allowDeparture: guestRoamer?.isWalking != true,
                    continuousCoat: companions.isEmpty && paintedThunder && usesLoafBlink && walkingPass != nil && oilGroundTex != nil
                )
                projectedBreathUV = roamer.projectedWindowBreathPaneUV()
                chaiseCushionUV = rState.chaiseCushionUV
                func makeUniforms(_ rState: RoamingDogRenderState) -> MetalRoamUniforms {
                    MetalRoamUniforms(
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
                        padRoam1: rState.chaiseCushionDent,
                        contactMotion: rState.contactMotion,
                        surfaceMotion: SIMD4<Float>(rState.shadowOffsetX, rState.cushionLoad, 0, 0)
                    )
                }
                roamUniforms = makeUniforms(rState)
                if let guest = guestRoamer, companions.indices.contains(guestIndex) {
                    var frame = guestBehavior.step(now: elapsedSeconds, localHour: Double(liveDate.secondsOfDay) / 3600, cue: guestCue)
                    guest.reservedZone = roamer.destination
                    if !roamer.isWalking && !guest.isWalking {
                        if guestReturning && guest.zone == "corridor_east_branch" {
                            guestIndex = guestIndex == 1 ? 2 : 1
                            guestReturning = false
                            guestBehavior = DogBehaviorScheduler(seed: UInt64(guestIndex) ^ elapsedSeconds.bitPattern)
                            frame = guestBehavior.step(now: elapsedSeconds, localHour: Double(liveDate.secondsOfDay) / 3600)
                            guest.navigate(to: roamer.zone == "persian_rug" ? "hearth_apron" : "persian_rug")
                        } else if frame.movement == .walk && lastGuestWalk != frame.stateStartedAt {
                            lastGuestWalk = frame.stateStartedAt
                            if companions.count == 3 {
                                guest.navigate(to: "corridor_east_branch")
                                guestReturning = guest.isWalking
                            } else {
                                let choices = ["persian_rug", "hearth_apron", "south_of_chair"]
                                if let target = choices.first(where: { $0 != roamer.zone && $0 != guest.zone }) {
                                    guest.navigate(to: target)
                                }
                            }
                        }
                    }
                    roamer.reservedZone = guest.destination
                    let state = guest.update(elapsedSeconds: elapsedSeconds, behavior: frame, drawableAspect: aspect, allowDeparture: false)
                    guestUniforms = makeUniforms(state)
                    guestUniforms.padRoam0 *= Float(frame.breathAmount * frame.breathAmplitude)
                    let textures = companions[guestIndex]
                    guestA = textures[state.pose]
                    guestB = textures[state.nextPose]
                    if state.pose == .restSphinx || state.pose == .restAsleep {
                        guestA = textures[.restSphinx]
                        guestB = textures[.restAsleep]
                        guestUniforms.poseCrossfade = Float(frame.eyelidClosure)
                    }
                    if state.currentZone == "window_seat" && state.restBreathWeight > 0.9 {
                        projectedBreathUV = guest.projectedWindowBreathPaneUV()
                        guestWindowPhase = frame.breathPhase
                    }
                }
                if companions.isEmpty, usesLoafBlink, let walk = rState.walkProjection,
                   let coat = roamingWalk2Tex, let walkingPass, let pose = walkingPass.encode(walk, coat: coat, portrait: heroDogLoafTex, portraitHeight: rState.spriteSizeUV.y, painted: paintedThunder,
                   blink: heroDogLoafBlinkTex, closure: blinkAmt, attention: uniforms.dogAttention,
                   earMotion: uniforms.dogEarMotion, command: cmdBuf) {
                    roamTexA = pose
                    roamTexB = pose
                    roamUniforms.paintedCoat = paintedThunder ? 1 : 0
                    roamUniforms.flipX = -1
                    roamUniforms.eyeCenters = .zero
                    roamUniforms.spriteSizeUV = SIMD2(walk.framing.z, walk.framing.w)
                    roamUniforms.contactMotion = SIMD4(0, 0, 0, rState.contactMotion.w)
                    roamUniforms.poseCrossfade = 0
                    if paintedThunder {
                        roamUniforms.bodyPressure = walk.motion.foldedWeight * walk.load
                        for i in 0..<4 {
                            let mark = walkingPass.impression(i)
                            roamUniforms.pawX[i] = mark.x
                            roamUniforms.pawY[i] = mark.y
                            roamUniforms.pressure[i] = mark.z
                        }
                    }
                } else {
                    roamTexA = textureForRoamingPose(rState.pose) ?? clearTex
                    roamTexB = textureForRoamingPose(rState.nextPose) ?? roamTexA
                    if usesLoafBlink, rState.pose == .restSphinx || rState.pose == .restAsleep,
                       let awake = heroDogLoafTex,
                       let blink = heroDogLoafBlinkTex {
                        roamTexA = awake
                        roamTexB = blink
                        roamUniforms.poseCrossfade = blinkAmt
                        if companions.isEmpty {
                            roamUniforms.surfaceMotion.z = uniforms.dogAttention
                            roamUniforms.surfaceMotion.w = uniforms.dogEarMotion
                            roamUniforms.paintedCoat = paintedThunder ? 1 : 0
                            roamUniforms.eyeCenters = paintedThunder
                                ? SIMD4<Float>(839, 576, 994, 568) / 1254
                                : SIMD4<Float>(684, 469, 805, 466) / 1024
                        }
                    }
                }
                telemetry.has3DRoaming = true
                telemetry.roamingZone = rState.currentZone
            } else {
                telemetry.has3DRoaming = false
                telemetry.roamingZone = "static"
            }

            var livingFX = atmosphere.update(
                shaderTime: wrappedTime,
                elapsedSeconds: elapsedSeconds,
                snapshot: snapshot,
                resolvedSeason: resolvedSeason,
                isYuleTreeVisible: showYuleTree,
                isPortrait: isPortrait,
                withinBreathReach: oilGroundTex == nil && (guestWindowPhase != nil || (roamUniforms.padRoam0 > 0.9 && telemetry.roamingZone == "window_seat")),
                breathPhase: guestWindowPhase ?? dog.breathPhase,
                hasYuleLightGroup: hasLightGroups && (paintedTree || lgYuleTex != nil),
                projectedBreathPaneUV: projectedBreathUV,
                hasGlassOakMask: maskGlassOakVaultTex != nil,
                hasSeasonOverlay: seasonWinterOverlayTex != nil && hasHearthPlate
            )

            switch roomStyle {
            case .candlelitWinterHall:
                uniforms.hearthFire = livingFX.hearthFireLive
            case .enchantedStoneHearth:
                livingFX.hearthFireLive = uniforms.hearthFire
            case .botanicalConservatory, .sunlitStorybookCottage:
                uniforms.hearthFire = 0
                livingFX.hearthFireLive = 0
                uniforms.fireGlowParams.w = 0
            }
            if roomStyle != .candlelitWinterHall {
                livingFX.summerFirefliesWeight = 0
            }

            let hk = rituals.evaluateHousekeeping(localDate: liveDate)
            if let roamer3D, liveTime == snapshot.timestamp {
                let lamp = rituals.evaluateLamplighter(localDate: liveDate, civilDuskSecondsOfDay: (snapshot.sky.sunsetMinutesFromMidnight + 15) * 60)
                if lamp.phase != .idle, let point = roamer3D.corridorLight(at: lamp.corridorSpanT) {
                    let envelope = Float(sin(.pi * lamp.corridorSpanT))
                    livingFX.passage.x = point.x
                    livingFX.passage.y = point.y
                    livingFX.passage.z = lamp.isShadowOnlyNight ? -envelope : envelope
                }
                let cue = lamp.emitCanineTailThumpCue || hk.emitCanineTailThumpCue
                if cue && !lastRitualCue { pendingDogCue = .mildSound }
                lastRitualCue = cue
                if guestCue == .warmFamiliar {
                    let temperature = snapshot.weather.temperatureCelsius ?? (resolvedSeason == .winterYule ? 2 : 12)
                    rituals.triggerNosePrintIfEligible(at: liveTime, outdoorTempCelsius: temperature,
                                                       absenceSeconds: Int64(max(0, elapsedSeconds - lastWelcomeTime)))
                    lastWelcomeTime = elapsedSeconds
                }
                let storm = snapshot.weather.kind == .rain && snapshot.weather.intensity >= 0.8
                if storm && !UIAccessibility.isReduceMotionEnabled && !snapshot.lighting.isNightDimWindow {
                    livingFX.passage.w = Float(rituals.evaluateLightningFlash(at: liveTime, subSecondFraction: Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1), isStormActive: true))
                }
            }
            rituals.observeSeasonAndHousekeeping(season: seasonMode.resolvedSeason(at: liveTime, utcOffsetSeconds: utcOffset, northernHemisphere: simLocation.latitudeDegrees >= 0), housekeeping: hk)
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
            let noseSnap = rituals.evaluateNosePrint(at: liveTime)
            if noseSnap.frontGlassFog > 0.05 {
                moistureFieldPass?.enqueueStamp(
                    centerUV: SIMD2<Float>(0.50, 0.34),
                    radiusUV: SIMD2<Float>(0.085, 0.095),
                    strength: Float(noseSnap.frontGlassFog) * 0.48,
                    softness: 1.5
                )
            }
            livingFX.galaxyCenterAndFlags.z = Float(noseSnap.nosePrintOpacity)
            uniforms.fireAnchorUV = chaiseCushionUV

            moistureFieldPass?.encodeStep(
                commandBuffer: cmdBuf,
                dtSeconds: Float(frameDt),
                hearthHeatUV: SIMD2<Float>(livingFX.hearthArchRect.x, livingFX.hearthArchRect.y),
                timePhase: slowDriftPhase
            )

            let skyKey = SkyKey(time: snapshot.timestamp, location: simLocation, candlelight: snapshot.lighting.candlelight, clouds: snapshot.weather.cloudCover)
            let (sundial, eqMat) = projectedSky(skyKey)
            var camRight = SIMD3<Float>(1, 0, 0)
            var camUp = SIMD3<Float>(0, 0, 1)
            var camForward = SIMD3<Float>(0, 1, 0)
            var tanHalfX: Float = isPortrait ? 0.56 : 0.78
            var tanHalfY: Float = isPortrait ? 0.75 : 0.58
            if let roamer = roamer3D {
                let vm = roamer.sceneMetadata.simdViewMatrix
                let pm = roamer.sceneMetadata.simdProjectionMatrix
                camRight = simd_normalize(SIMD3<Float>(vm.columns.0.x, vm.columns.1.x, vm.columns.2.x))
                camUp = simd_normalize(SIMD3<Float>(vm.columns.0.y, vm.columns.1.y, vm.columns.2.y))
                camForward = simd_normalize(SIMD3<Float>(-vm.columns.0.z, -vm.columns.1.z, -vm.columns.2.z))
                if abs(pm.columns.0.x) > 0.1 { tanHalfX = 1.0 / abs(pm.columns.0.x) }
                if abs(pm.columns.1.y) > 0.1 { tanHalfY = 1.0 / abs(pm.columns.1.y) }
            }
            let fireContFrame = Float((max(0, elapsedSeconds) * fireFlipbookFPS).truncatingRemainder(dividingBy: 64))
            let firePhaseGain: Float
            if fireLuminanceCurve.isEmpty {
                firePhaseGain = livingFX.groupFlicker.w
            } else {
                let frame = Int(fireContFrame)
                let a = fireLuminanceCurve[frame % fireLuminanceCurve.count]
                let b = fireLuminanceCurve[(frame + 1) % fireLuminanceCurve.count]
                firePhaseGain = a + (b - a) * (fireContFrame - Float(frame))
            }
            livingFX.hearthPulse = min(1, max(-1, (firePhaseGain - 1) * 2.5))
            if roomStyle == .enchantedStoneHearth {
                livingFX.hearthPulse = flicker * 2 - 1
            }
            let reduced = UIAccessibility.isReduceMotionEnabled
            let drift = daylightDrift.advance(seconds: frameDt, wind: uniforms.cloudAndWind.y, reduced: reduced)
            let coefficients = WindowLightDrift.coefficients(drift)
            let light = PaintedLight(room: roomStyle, portrait: isPortrait, windowX: oilWindowRect.x,
                                     sundial: sundial, weather: snapshot.weather, candle: uniforms.candlelight,
                                     fire: uniforms.hearthFire * (1 + 0.09 * livingFX.hearthPulse))
            if oilGroundTex != nil {
                func illuminate(_ dog: inout MetalRoamUniforms) {
                    guard dog.isActive != 0 else { return }
                    let incident = light.incident(at: dog.footUV.x, width: dog.spriteSizeUV.x,
                                                  height: dog.spriteSizeUV.y, cushion: dog.supportElevationM > 0.01,
                                                  passage: light.passage(at: dog.footUV, window: oilWindowRect, drift: drift))
                    dog.hasSpatialProbes = 2
                    dog.warmIrradiance = SIMD4(incident.left, incident.strength)
                    dog.coolIrradiance = SIMD4(incident.right, 0)
                    dog.castShadowDirUV = incident.cast
                }
                illuminate(&roamUniforms)
                illuminate(&guestUniforms)
            }
            roamUniforms.boundShadow()
            guestUniforms.boundShadow()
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
                    0.0036
                ),
                displayWhitePoint: SIMD4<Float>(displayWhitePoint, oilGroundTex == nil ? 0 : 1),
                solarPath: light.sky,
                interiorSource: light.lamp,
                windowDrift: coefficients
            )

            var exterior: (any MTLTexture)?
            if oilGroundTex != nil, let windowPass {
                #if DEBUG
                if inspection.previewBird && birdStart == nil { birdStart = 2 }
                #endif
                if inviteBird {
                    if elapsedSeconds - (birdStart ?? -20) >= 13 { birdStart = elapsedSeconds }
                    inviteBird = false
                }
                let rain = snapshot.weather.kind == .rain || snapshot.weather.kind == .drizzle
                let localTime = Double(snapshot.timestamp.unixSeconds + utcOffset)
                let origin = localTime - elapsedSeconds
                if abs((windowEpoch ?? .infinity) - origin) > 1.5 { windowEpoch = origin }
                let seconds = elapsedSeconds + (windowEpoch ?? origin)
                let visit = WindowVisit(room: Int(styleIndex), seconds: seconds, requested: birdStart.map { elapsedSeconds - $0 },
                                        sun: Float(sundial.solarAltitudeDeg), wet: rain || snapshot.weather.kind == .snow, reduced: reduced)
                flyingBird = visit.flying
                if !reduced { millAngle = (millAngle + Float(frameDt) * (0.09 + 0.67 * uniforms.cloudAndWind.y)).truncatingRemainder(dividingBy: 2 * .pi) }
                let exposure = min(1, max(0, (Float(sundial.solarAltitudeDeg) + 10) / 26))
                let halfWidth = oilWindowRect.z * aspect / (2 * oilWindowRect.w)
                let perch: Float = switch roomStyle {
                case .enchantedStoneHearth: isPortrait ? 0 : -0.44
                case .botanicalConservatory: 0.03
                case .sunlitStorybookCottage: 0.18
                case .candlelitWinterHall: isPortrait ? 0 : -0.39
                }
                let params = WindowUniforms(
                    atmosphere: SIMD4(exposure, uniforms.cloudAndWind.x, uniforms.cloudAndWind.y, wKindInt == 3 ? uniforms.weatherIntensity : 0),
                    illumination: light.sky,
                    windowDrift: coefficients,
                    movement: SIMD4(reduced ? 0 : wrappedTime, halfWidth, millAngle, perch * halfWidth * 1.6),
                    events: SIMD4(visit.elapsed, visit.secret, Float(styleIndex), wKindInt == 4 ? uniforms.weatherIntensity : 0))
                exterior = windowPass.encode(room: Int(styleIndex), atlas: windowLandscapes ?? clearTex, uniforms: params, elapsed: elapsedSeconds,
                                             timestamp: snapshot.timestamp.unixSeconds, visit: visit, command: cmdBuf)
            }
            var reflected: (any MTLTexture)?
            if oilGroundTex != nil, let key = lgKeyTex, let hearth = lgHearthTex, let candles = lgCandlesTex {
                reflected = indirectLight?.encode(key: key, hearth: hearth, candles: candles,
                                                  sky: siderealUniforms, elapsed: elapsedSeconds, command: cmdBuf)
                if reflected != nil { siderealUniforms.fireFlagsAndToe.x = 2 }
            }
            let finalPass = MTLRenderPassDescriptor()
            finalPass.colorAttachments[0].texture = drawable.texture
            finalPass.colorAttachments[0].loadAction = .dontCare
            finalPass.colorAttachments[0].storeAction = .store
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: finalPass) {
                let soloRig = guestUniforms.isActive == 0 && oilGroundTex != nil && roamUniforms.hasSpatialProbes == 2 &&
                    roamUniforms.flipX < -0.5 && roamUniforms.daybedPatchWeight == 0 && roamUniforms.poseCrossfade == 0
                enc.setRenderPipelineState(soloRig ? (soloHallPipeline ?? oilPaintingPipeline) : oilPaintingPipeline)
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
                enc.setFragmentTexture(reflected ?? lgSkyTex ?? fallback, index: 16)
                enc.setFragmentTexture(lgKeyTex ?? fallback, index: 17)
                enc.setFragmentTexture(lgHearthTex ?? fallback, index: 18)
                enc.setFragmentTexture(lgCandlesTex ?? fallback, index: 19)
                enc.setFragmentTexture(lgYuleTex ?? fallback, index: 20)
                enc.setFragmentTexture(moistureFieldPass?.currentTexture ?? fallback, index: 21)
                enc.setFragmentTexture(guestA, index: 22)
                enc.setFragmentTexture(guestB, index: 23)
                enc.setFragmentTexture(exterior ?? fallback, index: 24)
                atmosphere.candleTiles.withUnsafeBytes { tiles in
                    if let base = tiles.baseAddress {
                        enc.setFragmentBytes(base, length: tiles.count, index: 7)
                    }
                }
                enc.setFragmentBytes(&guestUniforms, length: MemoryLayout<MetalRoamUniforms>.stride, index: 6)
                enc.setFragmentBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
                enc.setFragmentBytes(&roamUniforms, length: MemoryLayout<MetalRoamUniforms>.stride, index: 1)
                enc.setFragmentBytes(&livingFX, length: MemoryLayout<MetalLivingHallFXUniforms>.stride, index: 2)
                if atmosphere.gpuEmitters.isEmpty {
                    var empty = SIMD4<UInt64>.zero
                    enc.setFragmentBytes(&empty, length: MemoryLayout<MetalCandleEmitterGPU>.stride, index: 3)
                } else {
                    atmosphere.gpuEmitters.withUnsafeBytes { raw in
                        if let base = raw.baseAddress {
                            enc.setFragmentBytes(base, length: raw.count, index: 3)
                        }
                    }
                }
                enc.setFragmentBytes(&siderealUniforms, length: MemoryLayout<MetalSiderealGalaxyUniforms>.stride, index: 4)
                if sundial.galaxyPeakLuminance > 0.002 || livingFX.vaultGoldGlint > 0 {
                    updateStarGrid(key: skyKey, uniforms: siderealUniforms)
                }
                starGrid.tiles.withUnsafeBytes { bytes in
                    if let base = bytes.baseAddress {
                        enc.setFragmentBytes(base, length: bytes.count, index: 8)
                    }
                }
                if let sBuf = starBuffer {
                    enc.setFragmentBuffer(sBuf, offset: 0, index: 5)
                } else {
                    var noStars = MetalStarGPU(eqDirAndFlux: .zero, rgbAndStarCount: .zero)
                    enc.setFragmentBytes(&noStars, length: MemoryLayout<MetalStarGPU>.stride, index: 5)
                }
                var cells: UInt32 = 96
                enc.setVertexBytes(&uniforms, length: MemoryLayout<MetalRoomUniforms>.stride, index: 0)
                enc.setVertexBytes(&siderealUniforms, length: MemoryLayout<MetalSiderealGalaxyUniforms>.stride, index: 1)
                enc.setVertexBytes(&livingFX, length: MemoryLayout<MetalLivingHallFXUniforms>.stride, index: 3)
                enc.setVertexBytes(&cells, length: MemoryLayout<UInt32>.size, index: 2)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 2 * (Int(cells) + 1), instanceCount: Int(cells))
                enc.endEncoding()
            }
            if !hasLoggedFirstFrame {
                hasLoggedFirstFrame = true
                print("[LookingGlass] First LIVING-HALL frame submitted: drawable=\(Int(size.width))x\(Int(size.height)) season=\(resolvedSeason.rawValue) 3dRoam=\(roamUniforms.isActive) groups=\(hasLightGroups) indirect=\(reflected != nil) yule=\(paintedTree || lgYuleTex != nil) flipbook=\(hasFireFlip) emitters=\(livingFX.emitterCount) glassMask=\(livingFX.hasGlassOakMask) seasonOverlay=\(livingFX.hasSeasonOverlay) fxStride=\(MemoryLayout<MetalLivingHallFXUniforms>.stride)")
            }
            #if DEBUG
            inspection.capture(drawable.texture, in: cmdBuf, elapsed: elapsedSeconds, foot: roamUniforms.footUV,
                               size: roamUniforms.spriteSizeUV, walking: walkingPass?.contains(roamTexA) == true)
            #endif
            trackCompletion(cmdBuf, drawable: drawable, targetFPS: snapshot.targetFPS)
            if oilGroundTex != nil && (snapshot.targetFPS <= 12 || snapshot.targetFPS == 30) && displayTimestamp > 0 {
                let leadRefreshes = snapshot.targetFPS == 30 ? 3.5 : 2.5
                let presentationTime = displayTimestamp + leadRefreshes / 60.0
                cmdBuf.present(drawable, atTime: presentationTime)
            } else {
                cmdBuf.present(drawable)
            }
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
        finalPass.colorAttachments[0].loadAction = .dontCare
        finalPass.colorAttachments[0].storeAction = .store

        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: finalPass) {
            enc.setRenderPipelineState(compositePipeline)
            enc.setFragmentTexture(slowCache, index: 0)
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

        trackCompletion(cmdBuf, drawable: drawable, targetFPS: snapshot.targetFPS)

        cmdBuf.present(drawable)
        cmdBuf.commit()

        let frameMs = (CACurrentMediaTime() - startTime) * 1000.0
        telemetry.rollingFrameMs = telemetry.rollingFrameMs == 0
            ? frameMs
            : (telemetry.rollingFrameMs * 0.9 + frameMs * 0.1)
        telemetry.targetFPS = snapshot.targetFPS
        telemetry.drawableSize = size
    }

    private func trackCompletion(_ buffer: any MTLCommandBuffer, drawable: any CAMetalDrawable, targetFPS: Int) {
        #if LG_PROFILE
        let submitted = CACurrentMediaTime()
        FrameBenchmark.shared.observe(drawable, submitted: submitted, targetFPS: targetFPS)
        #endif
        buffer.addCompletedHandler { [weak self] completed in
            guard completed.status == .completed else { return }
            let gpuMs = (completed.gpuEndTime - completed.gpuStartTime) * 1000
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onFrameCompleted?()
                guard gpuMs > 0 && gpuMs < 500 else { return }
                #if LG_PROFILE
                FrameBenchmark.shared.completed(submitted, milliseconds: gpuMs)
                #endif
                self.telemetry.rollingGPUMs = self.telemetry.rollingGPUMs == 0
                    ? gpuMs : self.telemetry.rollingGPUMs * 0.9 + gpuMs * 0.1
            }
        }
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

    static func bundledImageURL(_ name: String, subdirectory: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "ktx", subdirectory: subdirectory)
            ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: subdirectory)
    }

    private func loadBundledStraightRGBA(
        _ name: String,
        subdirectory: String,
        generatePNGMipmaps: Bool = false
    ) -> (any MTLTexture)? {
        guard let url = Self.bundledImageURL(name, subdirectory: subdirectory) else { return nil }
        if url.pathExtension == "ktx",
           let texture = try? textureLoader.newTexture(URL: url, options: Self.sRGBTextureOptions) {
            return texture
        }

        let pngURL = url.pathExtension == "png"
            ? url
            : Bundle.main.url(forResource: name, withExtension: "png", subdirectory: subdirectory)
        guard let pngURL, let image = UIImage(contentsOfFile: pngURL.path)?.cgImage else { return nil }
        return Self.uploadStraightSRGBTexture(
            device: device,
            commandQueue: commandQueue,
            cgImage: image,
            generateMipmaps: generatePNGMipmaps
        )
    }

    nonisolated static func uploadStraightSRGBTexture(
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

    private static func makeColdPressPaperTexture(device: any MTLDevice, size: Int) -> (any MTLTexture)? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }

        var rng = SplitMix64(seed: 0x5041_5045_5235_3132)
        let coarseN = 64
        var coarse = [Double](repeating: 0.5, count: coarseN * coarseN)
        for i in 0..<coarse.count {
            coarse[i] = rng.nextUnitDouble()
        }

        var pixels = [UInt8](repeating: 128, count: size * size * 4)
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
                pixels[4 * (y * size + x)] = UInt8((val * 255.0).rounded())
            }
        }
        func grain(_ x: Int, _ y: Int) -> Float {
            let mask = size - 1
            return Float(pixels[4 * ((y & mask) * size + (x & mask))]) / 255 - 0.5
        }
        func channel(_ value: Float) -> UInt8 {
            UInt8(clamping: Int((value * 255 + 127.5).rounded()))
        }
        for y in 0..<size {
            for x in 0..<size {
                let index = 4 * (y * size + x)
                let bend = Int(grain(x, y) * 4)
                let along = x
                let across = y * 2 + x + bend
                let load = grain(along, across)
                let ridge = grain(along, across + 3)
                pixels[index + 1] = channel(load)
                pixels[index + 2] = channel(ridge * 0.55 - load * 0.25)
                pixels[index + 3] = channel(load - ridge)
            }
        }
        tex.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: pixels, bytesPerRow: size * 4)
        return tex
    }

    private func updateDogCards(snapshot: RenderSnapshot, quantizedTime: Double) -> Int {
        var instances: [MetalStrokeCardInstance] = []
        let visibleDogs = snapshot.dogs.filter(\.isVisible)
        instances.reserveCapacity(visibleDogs.count * cardsPerDog)

        let demoPalettes: [SIMD3<Float>] = [
            SIMD3<Float>(0.025, 0.022, 0.020),
            SIMD3<Float>(0.68, 0.65, 0.59),
            SIMD3<Float>(0.36, 0.22, 0.12)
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

        cardBuffer = instances.withUnsafeBytes { raw -> (any MTLBuffer)? in
            guard !raw.isEmpty, let base = raw.baseAddress else { return nil }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
        guard cardBuffer != nil else { return 0 }
        return instances.count
    }
}
