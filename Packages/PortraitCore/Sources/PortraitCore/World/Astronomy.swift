public struct CoarseLocation: Sendable, Codable, Equatable {
    public let latitudeDegrees: Double
    public let longitudeDegrees: Double
    public let utcOffsetSeconds: Int64

    public static let fictionalStorybookDefault = CoarseLocation(
        latitudeDegrees: 51.5,
        longitudeDegrees: 0.0,
        utcOffsetSeconds: 0
    )

    public init(latitudeDegrees: Double, longitudeDegrees: Double, utcOffsetSeconds: Int64) {
        self.latitudeDegrees = max(-90.0, min(90.0, latitudeDegrees))
        self.longitudeDegrees = max(-180, min(180, longitudeDegrees))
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
    public let solarElevationDegrees: Double
    public let lunarPhase: Double
    public let moonIllumination: Double
    public let sunriseMinutesFromMidnight: Int
    public let sunsetMinutesFromMidnight: Int
}

public enum OfflineAstronomy {
    private static let pi: Double = 3.14159265358979323846
    private static let twoPi: Double = 6.28318530717958647692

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

    private static func inverseCosine(_ value: Double) -> Double {
        let x = min(1, abs(value))
        let factor = 1.5707288 + x * (-0.2121144 + x * (0.0742610 - 0.0187293 * x))
        let radians = (1 - x).squareRoot() * factor
        return value < 0 ? pi - radians : radians
    }

    public static func evaluate(
        date: CivilDate,
        location: CoarseLocation
    ) -> SkySnapshot {
        let doy = Double(date.dayOfYear)
        let declRad = (-23.44 * pi / 180.0) * polyCos((twoPi / 365.0) * (doy + 10.0))
        let latRad = location.latitudeDegrees * pi / 180.0

        let annualAngle = (twoPi / 365) * (doy - 1)
        let annualDrift = 0.001868 * polyCos(annualAngle) - 0.032077 * polySin(annualAngle)
        let semiannualDrift = -0.014615 * polyCos(2 * annualAngle) - 0.040849 * polySin(2 * annualAngle)
        let equationMinutes = 229.18 * (0.000075 + annualDrift + semiannualDrift)
        let meridianMinutes = Double(location.utcOffsetSeconds) / 60 - 4 * location.longitudeDegrees
        let noon = (720 + meridianMinutes - equationMinutes).truncatingRemainder(dividingBy: 1440)
        let solarNoon = noon < 0 ? noon + 1440 : noon
        let transit = polySin(latRad) * polySin(declRad)
        let amplitude = max(0.000001, polyCos(latRad) * polyCos(declRad))
        let riseCosine = (polySin(-0.833 * pi / 180) - transit) / amplitude
        let halfDayMinutes = inverseCosine(riseCosine) * 720 / pi
        let sunriseMin = riseCosine <= -1 ? 0 : max(0, Int((solarNoon - halfDayMinutes).rounded()))
        let sunsetMin = riseCosine <= -1 ? 1439 : min(1439, Int((solarNoon + halfDayMinutes).rounded()))

        let localMinutes = Double(date.secondsOfDay) / 60
        let hourAngleRad = (localMinutes - solarNoon) * pi / 720
        let sinElev = transit + amplitude * polyCos(hourAngleRad)
        let elevDeg = 90 - inverseCosine(sinElev) * 180 / pi

        let phase: DayPhase
        if riseCosine >= 1 {
            phase = elevDeg < -12 ? .deepNight : .night
        } else if riseCosine <= -1 || (elevDeg > 0 && (localMinutes < Double(sunriseMin) || localMinutes > Double(sunsetMin))) {
            if elevDeg < 6 {
                phase = .goldenHour
            } else if abs(localMinutes - solarNoon) < 75 {
                phase = .midday
            } else {
                phase = localMinutes < solarNoon ? .morning : .afternoon
            }
        } else if localMinutes < Double(sunriseMin - 30) || localMinutes >= Double(sunsetMin + 70) {
            if localMinutes < 300 || localMinutes >= 1380 {
                phase = .deepNight
            } else {
                phase = localMinutes >= Double(sunsetMin + 70) && localMinutes < 1320 ? .evening : .night
            }
        } else if localMinutes < Double(sunriseMin + 45) {
            phase = .dawn
        } else if localMinutes >= Double(sunsetMin + 15) {
            phase = .dusk
        } else if localMinutes >= Double(sunsetMin - 60) {
            phase = .goldenHour
        } else if localMinutes < solarNoon - 30 {
            phase = .morning
        } else if localMinutes < solarNoon + 120 {
            phase = .midday
        } else {
            phase = .afternoon
        }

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
