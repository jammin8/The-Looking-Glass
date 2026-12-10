/// Coarse location for offline solar/lunar calculation.
/// Public builds use a fictional storybook coordinate; personal coordinates belong only in private packages.
public struct CoarseLocation: Sendable, Codable, Equatable {
    public let latitudeDegrees: Double
    public let longitudeDegrees: Double
    public let utcOffsetSeconds: Int64

    /// Fictional temperate woodland cottage default (51.5° N, 0.0° E, UTC+0).
    public static let fictionalStorybookDefault = CoarseLocation(
        latitudeDegrees: 51.5,
        longitudeDegrees: 0.0,
        utcOffsetSeconds: 0
    )

    public init(latitudeDegrees: Double, longitudeDegrees: Double, utcOffsetSeconds: Int64) {
        self.latitudeDegrees = max(-66.0, min(66.0, latitudeDegrees))
        self.longitudeDegrees = longitudeDegrees
        self.utcOffsetSeconds = utcOffsetSeconds
    }
}

public enum DayPhase: String, Sendable, Codable, Equatable, CaseIterable {
    case deepNight
    case dawn
    case morning
    case midday
    case afternoon
    case goldenHour
    case dusk
    case evening
    case night
}

public struct SkySnapshot: Sendable, Codable, Equatable {
    public let dayPhase: DayPhase
    /// Approximate solar elevation in degrees (-90...+90), computed deterministically via polynomial trig.
    public let solarElevationDegrees: Double
    /// 0.0 = new moon, 0.5 = full moon, 1.0 = next new moon.
    public let lunarPhase: Double
    /// 0.0 (dark) ... 1.0 (full moon illuminated).
    public let moonIllumination: Double
    public let sunriseMinutesFromMidnight: Int
    public let sunsetMinutesFromMidnight: Int
}

/// Platform-independent offline astronomy using pure polynomial sine/cosine approximations
/// (avoids glibc vs Darwin libm `sin`/`cos` ULP divergence in decision boundaries).
public enum OfflineAstronomy {
    private static let pi: Double = 3.14159265358979323846
    private static let twoPi: Double = 6.28318530717958647692

    /// Pure polynomial sine accurate to ~1e-6 rad, bit-reproducible across platforms.
    public static func polySin(_ xInput: Double) -> Double {
        var x = xInput.truncatingRemainder(dividingBy: twoPi)
        if x > pi { x -= twoPi }
        if x < -pi { x += twoPi }
        if x > pi * 0.5 { x = pi - x }
        if x < -pi * 0.5 { x = -pi - x }
        let x2 = x * x
        return x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 / 362880.0))))
    }

    public static func polyCos(_ x: Double) -> Double {
        polySin(x + pi * 0.5)
    }

    /// Computes solar elevation, day phase, sunrise/sunset estimates, and lunar phase completely offline.
    public static func evaluate(
        date: CivilDate,
        location: CoarseLocation
    ) -> SkySnapshot {
        let doy = Double(date.dayOfYear)
        // Approximate solar declination in degrees (-23.44 to +23.44)
        let declRad = (-23.44 * pi / 180.0) * polyCos((twoPi / 365.0) * (doy + 10.0))
        let latRad = location.latitudeDegrees * pi / 180.0

        // Half-day length approximation from latitude & declination
        let tanProd = (polySin(latRad) / max(0.05, polyCos(latRad))) * (polySin(declRad) / max(0.05, polyCos(declRad)))
        let clampedCosH = max(-0.95, min(0.95, -tanProd))
        // Polynomial arccos approximation: pi/2 - (x + x^3/6 + 3x^5/40)
        let x = clampedCosH
        let x2 = x * x
        let halfDayRad = (pi * 0.5) - (x + x * x2 / 6.0 + 3.0 * x * x2 * x2 / 40.0)
        let halfDayMinutes = Int((halfDayRad * 180.0 / pi) * 4.0)
        let solarNoonMinutes = 12 * 60
        let sunriseMin = max(180, min(600, solarNoonMinutes - halfDayMinutes))
        let sunsetMin = max(840, min(1320, solarNoonMinutes + halfDayMinutes))

        let localMinutes = Double(date.secondsOfDay) / 60.0
        let hourAngleRad = ((localMinutes - Double(solarNoonMinutes)) / 4.0) * (pi / 180.0)
        let sinElev = polySin(latRad) * polySin(declRad) + polyCos(latRad) * polyCos(declRad) * polyCos(hourAngleRad)
        let clampedSin = max(-1.0, min(1.0, sinElev))
        // Polynomial arcsin approximation in degrees
        let s2 = clampedSin * clampedSin
        let elevRad = clampedSin * (1.0 + s2 * (1.0 / 6.0 + s2 * (3.0 / 40.0 + s2 * (5.0 / 112.0))))
        let elevDeg = max(-90.0, min(90.0, elevRad * 180.0 / pi))

        let minutesNow = date.secondsOfDay / 60
        let phase: DayPhase
        if minutesNow < 300 || minutesNow >= 1380 {
            phase = .deepNight
        } else if minutesNow < sunriseMin - 30 {
            phase = .night
        } else if minutesNow < sunriseMin + 45 {
            phase = .dawn
        } else if minutesNow < 690 {
            phase = .morning
        } else if minutesNow < 840 {
            phase = .midday
        } else if minutesNow < sunsetMin - 60 {
            phase = .afternoon
        } else if minutesNow < sunsetMin + 15 {
            phase = .goldenHour
        } else if minutesNow < sunsetMin + 70 {
            phase = .dusk
        } else if minutesNow < 1320 {
            phase = .evening
        } else {
            phase = .night
        }

        // Synodic lunar cycle anchored to known new moon (2000-01-06 18:14 UTC = unix 947182440)
        let synodicSeconds: Double = 2_551_442.89
        let ts = Double(date.toTimestamp(utcOffsetSeconds: location.utcOffsetSeconds).unixSeconds)
        let elapsed = ts - 947_182_440.0
        var lunarPhase = (elapsed / synodicSeconds).truncatingRemainder(dividingBy: 1.0)
        if lunarPhase < 0 { lunarPhase += 1.0 }
        let illumination = 0.5 * (1.0 - polyCos(lunarPhase * twoPi))

        return SkySnapshot(
            dayPhase: phase,
            solarElevationDegrees: elevDeg,
            lunarPhase: lunarPhase,
            moonIllumination: max(0.0, min(1.0, illumination)),
            sunriseMinutesFromMidnight: sunriseMin,
            sunsetMinutesFromMidnight: sunsetMin
        )
    }
}
