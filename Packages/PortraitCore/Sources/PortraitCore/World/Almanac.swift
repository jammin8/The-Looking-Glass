public enum WeatherKind: String, Sendable, Codable, Equatable, CaseIterable {
    case clear
    case partlyCloudy
    case overcast
    case mist
    case drizzle
    case rain
    case snow
    case windy
}

/// Optional real-world weather snapshot supplied by the app shell when Wi-Fi is active.
/// Automatically expires back to the deterministic offline Almanac after `ttlSeconds`.
public struct LiveWeatherSnapshot: Sendable, Codable, Equatable {
    public let condition: WeatherKind
    public let intensity: Double // 0.0...1.0
    public let fetchedAt: PortraitTimestamp
    public let ttlSeconds: Int64
    public let temperatureCelsius: Double?

    public init(
        condition: WeatherKind,
        intensity: Double,
        fetchedAt: PortraitTimestamp,
        ttlSeconds: Int64 = 10_800, // 3 hours
        temperatureCelsius: Double? = nil
    ) {
        self.condition = condition
        self.intensity = max(0.0, min(1.0, intensity))
        self.fetchedAt = fetchedAt
        self.ttlSeconds = ttlSeconds
        self.temperatureCelsius = temperatureCelsius
    }

    public func isFresh(at now: PortraitTimestamp) -> Bool {
        let age = now.unixSeconds - fetchedAt.unixSeconds
        return age >= 0 && age <= ttlSeconds
    }
}

public struct WeatherState: Sendable, Codable, Equatable {
    public let kind: WeatherKind
    public let intensity: Double // 0.0...1.0
    public let cloudCover: Double // 0.0...1.0
    public let windStrength: Double // 0.0...1.0
    public let isLiveOverride: Bool
    public let temperatureCelsius: Double?

    public init(
        kind: WeatherKind,
        intensity: Double,
        cloudCover: Double,
        windStrength: Double,
        isLiveOverride: Bool,
        temperatureCelsius: Double? = nil
    ) {
        self.kind = kind
        self.intensity = intensity
        self.cloudCover = cloudCover
        self.windStrength = windStrength
        self.isLiveOverride = isLiveOverride
        self.temperatureCelsius = temperatureCelsius
    }
}

/// Linear light basis weights consumed by the Metal room compositor and dog light-response pass.
/// Stored as linear intensities; tonemapping happens once in the final shader.
public struct LightingWeights: Sendable, Codable, Equatable {
    public let windowSun: Double
    public let exteriorSky: Double
    public let hearthFire: Double
    public let candlelight: Double
    public let moonlight: Double
    /// Display target brightness [0.05...1.0], honoring the near-off overnight dim window.
    public let displayBrightness: Double
    public let isNightDimWindow: Bool
}

public struct NightDimSchedule: Sendable, Codable, Equatable {
    public let enabled: Bool
    /// Minutes from midnight (e.g. 0 = 00:00).
    public let startMinute: Int
    /// Minutes from midnight (e.g. 360 = 06:00).
    public let endMinute: Int
    /// Faintly readable floor to preserve 24/7 LCD backlight longevity.
    public let nightBrightnessFloor: Double
    public let dayBrightnessTarget: Double

    public static let defaultOvernight = NightDimSchedule(
        enabled: true,
        startMinute: 0,
        endMinute: 360,
        nightBrightnessFloor: 0.08,
        dayBrightnessTarget: 0.72
    )

    public init(
        enabled: Bool,
        startMinute: Int,
        endMinute: Int,
        nightBrightnessFloor: Double,
        dayBrightnessTarget: Double
    ) {
        self.enabled = enabled
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.nightBrightnessFloor = max(0.03, min(0.5, nightBrightnessFloor))
        self.dayBrightnessTarget = max(0.2, min(1.0, dayBrightnessTarget))
    }

    public func isInNightWindow(minutesFromMidnight: Int) -> Bool {
        guard enabled else { return false }
        if startMinute <= endMinute {
            return minutesFromMidnight >= startMinute && minutesFromMidnight < endMinute
        } else {
            return minutesFromMidnight >= startMinute || minutesFromMidnight < endMinute
        }
    }
}

/// Stateless Almanac evaluating continuous-time weather fronts, astronomy, and linear lighting.
public struct Almanac: Sendable {
    public let worldSeed: UInt64
    public let location: CoarseLocation
    public let nightDim: NightDimSchedule

    public init(
        worldSeed: UInt64,
        location: CoarseLocation = .fictionalStorybookDefault,
        nightDim: NightDimSchedule = .defaultOvernight
    ) {
        self.worldSeed = worldSeed
        self.location = location
        self.nightDim = nightDim
    }

    /// Smooth 1D counter-based value noise over continuous time.
    /// Produces coherent multi-day weather fronts rather than daily coin flips.
    public func valueNoise1D(timestampSeconds: Int64, periodSeconds: Int64, domain: UInt64) -> Double {
        let cell = CivilDate.floorDiv(timestampSeconds, periodSeconds)
        let offset = Double(timestampSeconds - cell * periodSeconds) / Double(periodSeconds)
        let u = offset * offset * (3.0 - 2.0 * offset) // smoothstep
        let a = AlmanacHash.unitDouble(seed: worldSeed, domain: domain, counter: cell)
        let b = AlmanacHash.unitDouble(seed: worldSeed, domain: domain, counter: cell + 1)
        return a + (b - a) * u
    }

    public func weather(
        at timestamp: PortraitTimestamp,
        liveOverride: LiveWeatherSnapshot? = nil
    ) -> WeatherState {
        if let live = liveOverride, live.isFresh(at: timestamp) {
            let cloud: Double = switch live.condition {
            case .clear: 0.1
            case .partlyCloudy: 0.45
            case .windy: 0.4
            case .mist: 0.7
            case .overcast: 0.85
            case .drizzle, .rain, .snow: 0.92
            }
            let wind = live.condition == .windy ? max(0.65, live.intensity) : live.intensity * 0.4
            return WeatherState(
                kind: live.condition,
                intensity: live.intensity,
                cloudCover: cloud,
                windStrength: wind,
                isLiveOverride: true,
                temperatureCelsius: live.temperatureCelsius
            )
        }

        let date = CivilDate(timestamp: timestamp, utcOffsetSeconds: location.utcOffsetSeconds)
        let season = date.season(northernHemisphere: location.latitudeDegrees >= 0)

        // Multi-octave continuous fronts: 3-day synoptic front + 12-hour system + 3-hour shower
        let front = valueNoise1D(timestampSeconds: timestamp.unixSeconds, periodSeconds: 259_200, domain: 101)
        let mid = valueNoise1D(timestampSeconds: timestamp.unixSeconds, periodSeconds: 43_200, domain: 102)
        let shower = valueNoise1D(timestampSeconds: timestamp.unixSeconds, periodSeconds: 10_800, domain: 103)
        let wind = valueNoise1D(timestampSeconds: timestamp.unixSeconds, periodSeconds: 21_600, domain: 104)

        let moisture = 0.55 * front + 0.30 * mid + 0.15 * shower
        let cloudCover = max(0.0, min(1.0, 0.65 * front + 0.35 * mid))

        let seasonalWetBias: Double = switch season {
        case .spring: 0.05
        case .summer: -0.08
        case .autumn: 0.06
        case .winter: 0.04
        }
        let adjusted = max(0.0, min(1.0, moisture + seasonalWetBias))

        let kind: WeatherKind
        let intensity: Double
        if adjusted > 0.76 {
            kind = season == .winter ? .snow : .rain
            intensity = min(1.0, (adjusted - 0.76) / 0.24)
        } else if adjusted > 0.64 {
            kind = season == .winter ? .snow : .drizzle
            intensity = min(1.0, (adjusted - 0.64) / 0.16) * 0.6
        } else if adjusted > 0.54 && (date.hour < 9 || date.hour >= 20) {
            kind = .mist
            intensity = 0.45
        } else if wind > 0.78 && adjusted > 0.38 {
            kind = .windy
            intensity = wind
        } else if cloudCover > 0.68 {
            kind = .overcast
            intensity = cloudCover
        } else if cloudCover > 0.35 {
            kind = .partlyCloudy
            intensity = cloudCover
        } else {
            kind = .clear
            intensity = 0.1
        }

        let seasonalBaseTemp: Double = switch season {
        case .winter: kind == .snow ? -1.5 : 3.0
        case .spring: 13.0
        case .summer: 23.0
        case .autumn: 10.0
        }
        let diurnalOffset = (date.hour >= 11 && date.hour <= 17) ? 2.5 : -2.5

        return WeatherState(
            kind: kind,
            intensity: intensity,
            cloudCover: cloudCover,
            windStrength: wind,
            isLiveOverride: false,
            temperatureCelsius: seasonalBaseTemp + diurnalOffset
        )
    }

    public func lighting(
        date: CivilDate,
        sky: SkySnapshot,
        weather: WeatherState,
        isOnExternalPower: Bool = true
    ) -> LightingWeights {
        let sunRaw = max(0.0, min(1.0, (sky.solarElevationDegrees + 4.0) / 38.0))
        let cloudAttenuation = 1.0 - 0.65 * weather.cloudCover
        let windowSun = sunRaw * cloudAttenuation

        let skyRaw = max(0.06, min(1.0, (sky.solarElevationDegrees + 12.0) / 30.0))
        let exteriorSky = skyRaw * (1.0 - 0.3 * weather.cloudCover)

        let mins = date.secondsOfDay / 60
        let inNightDim = nightDim.isInNightWindow(minutesFromMidnight: mins)
        let season = date.season(northernHemisphere: location.latitudeDegrees >= 0)

        // Warm cozy hearth & candlelight come alive during evening, dusk, dawn, or gloomy days.
        // Per docs/art-bible.md §2.6: banked embers overnight (0.27) with candles out (0.04 lamp glow only),
        // and a cold hearth on bright summer afternoons.
        let cozyFactor = max(0.15, min(1.0, 1.0 - windowSun * 0.85 + weather.cloudCover * 0.25))
        let powerScale = isOnExternalPower ? 1.0 : 0.45 // Diegetic low-fire signal when unplugged
        let isWarmSummerDay = (season == .summer && sky.solarElevationDegrees > 22.0 && weather.cloudCover < 0.5)

        let hearthFire: Double
        if inNightDim {
            hearthFire = 0.27 * powerScale
        } else if isWarmSummerDay {
            hearthFire = 0.0
        } else {
            hearthFire = cozyFactor * 0.90 * powerScale
        }

        let candlelight: Double
        if inNightDim {
            candlelight = 0.04 * powerScale
        } else {
            switch sky.dayPhase {
            case .dusk, .evening, .night:
                candlelight = 0.85 * powerScale
            case .deepNight:
                candlelight = 0.04 * powerScale
            case .dawn, .goldenHour:
                candlelight = 0.45 * powerScale
            default:
                candlelight = weather.cloudCover > 0.7 ? 0.25 * powerScale : 0.05
            }
        }

        let isDarkSky = sky.solarElevationDegrees < -2.0
        let moonlight = isDarkSky ? (0.18 + 0.62 * sky.moonIllumination) * (1.0 - 0.55 * weather.cloudCover) : 0.0

        let targetBrightness: Double
        if inNightDim {
            targetBrightness = nightDim.nightBrightnessFloor
        } else {
            let ambientFactor = 0.45 + 0.55 * exteriorSky
            targetBrightness = max(nightDim.nightBrightnessFloor, nightDim.dayBrightnessTarget * ambientFactor)
        }

        return LightingWeights(
            windowSun: windowSun,
            exteriorSky: exteriorSky,
            hearthFire: hearthFire,
            candlelight: candlelight,
            moonlight: moonlight,
            displayBrightness: targetBrightness,
            isNightDimWindow: inNightDim
        )
    }
}
