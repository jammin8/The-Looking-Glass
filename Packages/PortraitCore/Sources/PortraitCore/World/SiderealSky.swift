import Foundation

/// Compact J2000 bright-star catalogue entry for the real-sky vault dome projection.
public struct BrightStar: Sendable, Codable, Equatable {
    public let name: String
    /// Right ascension in degrees (0..<360, J2000).
    public let raDeg: Double
    /// Declination in degrees (-90...90, J2000).
    public let decDeg: Double
    /// Apparent visual magnitude V (smaller = brighter, e.g., Sirius = -1.46).
    public let magnitude: Double
    /// B-V color index (-0.3 blue-white ... +1.8 deep amber-red).
    public let bvIndex: Double

    public init(name: String, raDeg: Double, decDeg: Double, magnitude: Double, bvIndex: Double) {
        self.name = name
        self.raDeg = raDeg
        self.decDeg = decDeg
        self.magnitude = magnitude
        self.bvIndex = bvIndex
    }

    /// Unit direction vector in J2000 equatorial Cartesian coordinates.
    public var equatorialUnitVector: (x: Double, y: Double, z: Double) {
        let ra = raDeg * .pi / 180.0
        let dec = decDeg * .pi / 180.0
        let cd = cos(dec)
        return (cd * cos(ra), cd * sin(ra), sin(dec))
    }

    /// Approximate linear RGB tint derived from B-V stellar color index (Ballesteros / Planckian fit).
    public var linearRGB: (r: Double, g: Double, b: Double) {
        let bv = max(-0.35, min(2.0, bvIndex))
        let tempK = 4600.0 * (1.0 / (0.92 * bv + 1.7) + 1.0 / (0.92 * bv + 0.62))
        return SiderealSky.kelvinToLinearRGB(tempK)
    }

    /// Relative photon flux normalized so V = 0.0 -> 1.0.
    public var relativeFlux: Double {
        pow(10.0, -0.4 * magnitude)
    }
}

/// Named celestial night when faint gold-leaf constellation stick-lines glint softly for 90 s.
public struct ConstellationHighlight: Sendable, Codable, Equatable {
    public let id: String
    public let month: Int
    public let day: Int
    /// Pairs of star names from `SiderealSky.brightStars` defining stick segments.
    public let segments: [[String]]
}

/// Deterministic meteor (shooting star) event active at a specific night timestamp.
public struct MeteorEvent: Sendable, Codable, Equatable {
    public let startUnixSeconds: Int64
    public let durationSeconds: Double
    public let startAzimuthRad: Double
    public let endAzimuthRad: Double
    public let startAltitudeRad: Double
    public let endAltitudeRad: Double
}

/// Living Sundial solar/lunar directional key parameters driving the shared `key` light group.
public struct LivingSundialState: Sendable, Codable, Equatable {
    public let solarAltitudeDeg: Double
    public let solarAzimuthDeg: Double
    public let lunarAltitudeDeg: Double
    public let lunarAzimuthDeg: Double
    public let moonIllumination: Double
    /// Linear tint RGB for the directional `key` light group (2400 K dawn/dusk -> 5600 K noon -> 9500 K moon).
    public let keyTintR: Double
    public let keyTintG: Double
    public let keyTintB: Double
    /// Overall gain scalar for the directional `key` light group.
    public let keyGain: Double
    /// Normalized blending weights across 3 optional baked azimuth pools (morning, noon, afternoon).
    public let azimuthWeights: [Double]
    /// Night-only vault galaxy intensity scalar, strictly capped <= 0.06 peak white luminance.
    public let galaxyPeakLuminance: Double
    /// 0...1 gold-leaf constellation glint intensity (non-zero only during the 90 s window on ~8 named nights).
    public let constellationGlint: Double
    /// Active meteor progress (0...1) or nil when no meteor is crossing.
    public let activeMeteor: MeteorEvent?
    public let meteorProgress: Double
}

/// Pure deterministic sidereal astronomy, real bright-star catalogue, Living Sundial ephemeris,
/// and night-only stone-vault galaxy restraint math (zero UIKit dependency, bit-reproducible).
public enum SiderealSky {
    /// Converts Unix timestamp to Julian Date (UTC).
    public static func julianDate(for timestamp: PortraitTimestamp) -> Double {
        2_440_587.5 + Double(timestamp.unixSeconds) / 86_400.0
    }

    /// Greenwich Mean Sidereal Time in degrees [0, 360) using the IAU 1982 / Meeus formula (< 0.01° error).
    public static func gmstDegrees(for timestamp: PortraitTimestamp) -> Double {
        let jd = julianDate(for: timestamp)
        let d = jd - 2_451_545.0
        let t = d / 36_525.0
        let gmst = 280.46061837
            + 360.98564736629 * d
            + 0.000387933 * t * t
            - (t * t * t) / 38_710_000.0
        let wrapped = gmst.truncatingRemainder(dividingBy: 360.0)
        return wrapped >= 0.0 ? wrapped : wrapped + 360.0
    }

    /// Local Sidereal Time in degrees [0, 360) at observer longitude (east positive).
    public static func localSiderealTimeDegrees(
        for timestamp: PortraitTimestamp,
        longitudeDegrees: Double
    ) -> Double {
        let lst = (gmstDegrees(for: timestamp) + longitudeDegrees).truncatingRemainder(dividingBy: 360.0)
        return lst >= 0.0 ? lst : lst + 360.0
    }

    /// Row-major 3x3 orthogonal matrix transforming Horizontal (East=+X, North=+Y, Zenith=+Z)
    /// unit vectors into J2000 Equatorial Cartesian unit vectors for the viewer's latitude/longitude.
    public static func equatorialFromHorizontalMatrix(
        timestamp: PortraitTimestamp,
        location: CoarseLocation
    ) -> [Double] {
        let phi = location.latitudeDegrees * .pi / 180.0
        let lst = localSiderealTimeDegrees(for: timestamp, longitudeDegrees: location.longitudeDegrees) * .pi / 180.0
        let sp = sin(phi), cp = cos(phi)
        let sl = sin(lst), cl = cos(lst)

        // East unit vector in EQ: (-sin(LST), cos(LST), 0)
        let ex = -sl, ey = cl, ez = 0.0
        // North unit vector in EQ: (-sin(phi)*cos(LST), -sin(phi)*sin(LST), cos(phi))
        let nx = -sp * cl, ny = -sp * sl, nz = cp
        // Zenith unit vector in EQ: (cos(phi)*cos(LST), cos(phi)*sin(LST), sin(phi))
        let zx = cp * cl, zy = cp * sl, zz = sp

        // Columns are E, N, Z -> row-major 3x3:
        return [
            ex, nx, zx,
            ey, ny, zy,
            ez, nz, zz
        ]
    }

    /// Transforms a Horizontal direction (East, North, Up) into J2000 Equatorial (x, y, z).
    public static func horizontalToEquatorial(
        east: Double,
        north: Double,
        up: Double,
        matrix m: [Double]
    ) -> (x: Double, y: Double, z: Double) {
        (
            m[0] * east + m[1] * north + m[2] * up,
            m[3] * east + m[4] * north + m[5] * up,
            m[6] * east + m[7] * north + m[8] * up
        )
    }

    /// Low-precision solar position (altitude & azimuth in degrees, azimuth 0=N, 90=E, 180=S, 270=W).
    public static func solarHorizontalPosition(
        timestamp: PortraitTimestamp,
        location: CoarseLocation
    ) -> (altitudeDeg: Double, azimuthDeg: Double) {
        let n = julianDate(for: timestamp) - 2_451_545.0
        let l = (280.460 + 0.9856474 * n).truncatingRemainder(dividingBy: 360.0)
        let g = (357.528 + 0.9856003 * n) * .pi / 180.0
        let lambda = (l + 1.915 * sin(g) + 0.020 * sin(2.0 * g)) * .pi / 180.0
        let eps = (23.439 - 0.0000004 * n) * .pi / 180.0

        let ra = atan2(cos(eps) * sin(lambda), cos(lambda))
        let dec = asin(max(-1.0, min(1.0, sin(eps) * sin(lambda))))
        return equatorialToAltAz(raRad: ra, decRad: dec, timestamp: timestamp, location: location)
    }

    /// Low-precision lunar position + illuminated fraction [0, 1].
    public static func lunarHorizontalPosition(
        timestamp: PortraitTimestamp,
        location: CoarseLocation
    ) -> (altitudeDeg: Double, azimuthDeg: Double, illumination: Double) {
        let d = julianDate(for: timestamp) - 2_451_545.0
        let l0 = (218.316 + 13.176396 * d) * .pi / 180.0
        let m = (134.963 + 13.064993 * d) * .pi / 180.0
        let f = (93.272 + 13.229350 * d) * .pi / 180.0

        let lon = l0 + (6.289 * .pi / 180.0) * sin(m)
        let lat = (5.128 * .pi / 180.0) * sin(f)
        let eps = 23.4397 * .pi / 180.0

        let ra = atan2(sin(lon) * cos(eps) - tan(lat) * sin(eps), cos(lon))
        let dec = asin(max(-1.0, min(1.0, sin(lat) * cos(eps) + cos(lat) * sin(eps) * sin(lon))))
        let (alt, az) = equatorialToAltAz(raRad: ra, decRad: dec, timestamp: timestamp, location: location)

        // Synodic lunar phase (29.53058867 days from known new moon J2000 epoch 2451550.1)
        let synodic = 29.53058867
        let age = ((julianDate(for: timestamp) - 2_451_550.1) / synodic)
        let phase = age - floor(age)
        let illum = 0.5 * (1.0 - cos(2.0 * .pi * phase))
        return (alt, az, max(0.0, min(1.0, illum)))
    }

    private static func equatorialToAltAz(
        raRad: Double,
        decRad: Double,
        timestamp: PortraitTimestamp,
        location: CoarseLocation
    ) -> (altitudeDeg: Double, azimuthDeg: Double) {
        let lstRad = localSiderealTimeDegrees(for: timestamp, longitudeDegrees: location.longitudeDegrees) * .pi / 180.0
        let ha = lstRad - raRad
        let phi = location.latitudeDegrees * .pi / 180.0

        let sinAlt = sin(decRad) * sin(phi) + cos(decRad) * cos(phi) * cos(ha)
        let alt = asin(max(-1.0, min(1.0, sinAlt)))
        let y = -sin(ha) * cos(decRad)
        let x = sin(decRad) * cos(phi) - cos(decRad) * sin(phi) * cos(ha)
        var az = atan2(y, x) * 180.0 / .pi
        if az < 0.0 { az += 360.0 }
        return (alt * 180.0 / .pi, az)
    }

    /// Evaluates the full Living Sundial & restrained night-only vault galaxy state.
    public static func evaluateSundial(
        timestamp: PortraitTimestamp,
        location: CoarseLocation,
        candlelight: Double,
        cloudCover: Double
    ) -> LivingSundialState {
        let sun = solarHorizontalPosition(timestamp: timestamp, location: location)
        let moon = lunarHorizontalPosition(timestamp: timestamp, location: location)

        // Shared `key` light group smoothly blends golden dawn/dusk (2400 K) -> noon (5600 K) -> moonlight (9500 K)
        let sunActive = max(0.0, min(1.0, (sun.altitudeDeg + 4.0) / 14.0))
        let cloudAtten = 1.0 - 0.65 * max(0.0, min(1.0, cloudCover))
        let sunGain = max(0.0, min(1.0, (sun.altitudeDeg + 3.0) / 36.0)) * cloudAtten
        let moonAltGain = max(0.0, min(1.0, (moon.altitudeDeg + 2.0) / 28.0))
        let moonGain = (1.0 - sunActive) * (0.14 + 0.68 * moon.illumination) * (0.35 + 0.65 * moonAltGain) * (1.0 - 0.55 * cloudCover)

        let sunKelvin = 2400.0 + 3200.0 * max(0.0, min(1.0, sun.altitudeDeg / 38.0))
        let sunTint = kelvinToLinearRGB(sunKelvin)
        let moonTint = kelvinToLinearRGB(9500.0)
        let totalGain = max(1e-4, sunGain + moonGain)
        let wSun = sunGain / totalGain
        let wMoon = moonGain / totalGain
        let keyR = sunTint.r * wSun + moonTint.r * wMoon
        let keyG = sunTint.g * wSun + moonTint.g * wMoon
        let keyB = sunTint.b * wSun + moonTint.b * wMoon

        // Smooth 3-azimuth blending weights (morning ~105°, noon ~180°, afternoon ~255°)
        let az = sunActive > 0.15 ? sun.azimuthDeg : moon.azimuthDeg
        let wMorn = max(0.0, 1.0 - abs(az - 105.0) / 85.0)
        let wNoon = max(0.0, 1.0 - abs(az - 180.0) / 85.0)
        let wAft = max(0.0, 1.0 - abs(az - 255.0) / 85.0)
        let azSum = max(1e-4, wMorn + wNoon + wAft)
        let azWeights = [wMorn / azSum, wNoon / azSum, wAft / azSum]

        // Night-only vault galaxy restraint curve (Round 2 Synthesis):
        // Smooth 20-minute fade after astronomical dusk (sun < -12°, approximated over -10°..-15°),
        // modulated by (1 - candlelight) * (1 - 0.6 * moonIllum), strictly capped at <= 6% white luminance!
        let duskRamp = max(0.0, min(1.0, (-10.0 - sun.altitudeDeg) / 5.0))
        let roomDimFactor = max(0.12, 1.0 - 0.72 * max(0.0, min(1.0, candlelight)))
        let moonFactor = 1.0 - 0.60 * moon.illumination
        let rawGalaxy = duskRamp * roomDimFactor * moonFactor * 0.06
        let galaxyPeak = max(0.0, min(0.06, rawGalaxy))

        // Named-night 90-second gold-leaf constellation trace window (22:15:00 .. 22:16:30 local)
        let localDate = CivilDate(timestamp: timestamp, utcOffsetSeconds: location.utcOffsetSeconds)
        var constellationGlint = 0.0
        if duskRamp > 0.2 {
            let isNamedNight = namedConstellationNights.contains { $0.month == localDate.month && $0.day == localDate.day }
            if isNamedNight {
                let sec = localDate.secondsOfDay
                let winStart = 22 * 3600 + 15 * 60
                let winDur = 90
                if sec >= winStart && sec <= winStart + winDur {
                    let p = Double(sec - winStart) / Double(winDur)
                    constellationGlint = sin(p * .pi)
                }
            }
        }

        // Deterministic shooting star (~1 meteor every 3 nights)
        let (meteor, meteorProg) = evaluateMeteor(timestamp: timestamp, localDate: localDate, duskRamp: duskRamp)

        return LivingSundialState(
            solarAltitudeDeg: sun.altitudeDeg,
            solarAzimuthDeg: sun.azimuthDeg,
            lunarAltitudeDeg: moon.altitudeDeg,
            lunarAzimuthDeg: moon.azimuthDeg,
            moonIllumination: moon.illumination,
            keyTintR: keyR,
            keyTintG: keyG,
            keyTintB: keyB,
            keyGain: min(1.0, sunGain + moonGain),
            azimuthWeights: azWeights,
            galaxyPeakLuminance: galaxyPeak,
            constellationGlint: constellationGlint,
            activeMeteor: meteor,
            meteorProgress: meteorProg
        )
    }

    private static func evaluateMeteor(
        timestamp: PortraitTimestamp,
        localDate: CivilDate,
        duskRamp: Double
    ) -> (MeteorEvent?, Double) {
        guard duskRamp > 0.5 else { return (nil, 0.0) }
        let nightKey = UInt64(bitPattern: localDate.daysSinceEpoch)
        let hash = (nightKey &* 6_364_136_223_846_793_005) &+ 1_442_695_040_888_963_407
        guard (hash % 3) == 0 else { return (nil, 0.0) }

        // Deterministic minute inside 21:30..23:55 local
        let offsetSec = Int(hash % 8700)
        let startSecOfDay = 21 * 3600 + 30 * 60 + offsetSec
        let curSec = localDate.secondsOfDay
        let dur = 1.35
        let dt = Double(curSec - startSecOfDay)
        guard dt >= 0.0 && dt <= dur else { return (nil, 0.0) }

        let az0 = Double((hash >> 16) % 360) * .pi / 180.0
        let ev = MeteorEvent(
            startUnixSeconds: timestamp.unixSeconds - Int64(dt),
            durationSeconds: dur,
            startAzimuthRad: az0,
            endAzimuthRad: az0 + 0.42,
            startAltitudeRad: 1.05,
            endAltitudeRad: 0.62
        )
        return (ev, max(0.0, min(1.0, dt / dur)))
    }

    /// Approximate blackbody Kelvin -> normalized linear RGB tint.
    public static func kelvinToLinearRGB(_ kelvin: Double) -> (r: Double, g: Double, b: Double) {
        let t = max(1200.0, min(20_000.0, kelvin)) / 100.0
        let r: Double
        let g: Double
        let b: Double
        if t <= 66.0 {
            r = 1.0
            g = max(0.0, min(1.0, (99.4708025861 * log(t) - 161.1195681661) / 255.0))
            if t <= 19.0 {
                b = 0.0
            } else {
                b = max(0.0, min(1.0, (138.5177312231 * log(t - 10.0) - 305.0447927307) / 255.0))
            }
        } else {
            r = max(0.0, min(1.0, (329.698727446 * pow(t - 60.0, -0.1332047592)) / 255.0))
            g = max(0.0, min(1.0, (288.1221695283 * pow(t - 60.0, -0.0755148492)) / 255.0))
            b = 1.0
        }
        // Convert sRGB curve to linear light
        func toLin(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return (toLin(r), toLin(g), toLin(b))
    }

    /// 8 named astronomical nights for 90-second gold-leaf constellation glints.
    public static let namedConstellationNights: [ConstellationHighlight] = [
        ConstellationHighlight(
            id: "winter_solstice",
            month: 12,
            day: 21,
            segments: [["Betelgeuse", "Bellatrix"], ["Bellatrix", "Mintaka"], ["Mintaka", "Alnilam"], ["Alnilam", "Alnitak"], ["Betelgeuse", "Alnitak"], ["Alnitak", "Saiph"], ["Mintaka", "Rigel"]]
        ),
        ConstellationHighlight(
            id: "midwinter_hexagon",
            month: 1,
            day: 15,
            segments: [["Sirius", "Procyon"], ["Procyon", "Pollux"], ["Pollux", "Capella"], ["Capella", "Aldebaran"], ["Aldebaran", "Rigel"], ["Rigel", "Sirius"]]
        ),
        ConstellationHighlight(
            id: "vernal_equinox",
            month: 3,
            day: 20,
            segments: [["Dubhe", "Merak"], ["Merak", "Phecda"], ["Phecda", "Megrez"], ["Megrez", "Alioth"], ["Alioth", "Mizar"], ["Mizar", "Alkaid"]]
        ),
        ConstellationHighlight(
            id: "summer_solstice",
            month: 6,
            day: 21,
            segments: [["Vega", "Deneb"], ["Deneb", "Altair"], ["Altair", "Vega"]]
        ),
        ConstellationHighlight(
            id: "perseids_peak",
            month: 8,
            day: 12,
            segments: [["Caph", "Schedar"], ["Schedar", "Gamma Cas"], ["Gamma Cas", "Ruchbah"], ["Ruchbah", "Segin"]]
        ),
        ConstellationHighlight(
            id: "autumn_equinox",
            month: 9,
            day: 22,
            segments: [["Deneb", "Sadr"], ["Sadr", "Albireo"], ["Gienah Cyg", "Sadr"], ["Sadr", "Fawaris"]]
        ),
        ConstellationHighlight(
            id: "orionids_peak",
            month: 10,
            day: 21,
            segments: [["Aldebaran", "Elnath"], ["Betelgeuse", "Alnilam"], ["Alnilam", "Rigel"]]
        ),
        ConstellationHighlight(
            id: "geminids_peak",
            month: 12,
            day: 14,
            segments: [["Castor", "Pollux"], ["Pollux", "Alhena"], ["Castor", "Mebsuta"]]
        )
    ]

    /// Core real-sky J2000 bright-star catalogue (naked-eye anchor stars spanning the full celestial sphere;
    /// deterministic faint background stars supplement up to 300 total PSF stars on GPU).
    public static let brightStars: [BrightStar] = [
        BrightStar(name: "Sirius", raDeg: 101.287, decDeg: -16.716, magnitude: -1.46, bvIndex: 0.00),
        BrightStar(name: "Canopus", raDeg: 95.988, decDeg: -52.696, magnitude: -0.74, bvIndex: 0.15),
        BrightStar(name: "Arcturus", raDeg: 213.915, decDeg: 19.182, magnitude: -0.05, bvIndex: 1.23),
        BrightStar(name: "Vega", raDeg: 279.235, decDeg: 38.784, magnitude: 0.03, bvIndex: 0.00),
        BrightStar(name: "Capella", raDeg: 79.172, decDeg: 45.998, magnitude: 0.08, bvIndex: 0.80),
        BrightStar(name: "Rigel", raDeg: 78.634, decDeg: -8.202, magnitude: 0.13, bvIndex: -0.03),
        BrightStar(name: "Procyon", raDeg: 114.825, decDeg: 5.225, magnitude: 0.34, bvIndex: 0.42),
        BrightStar(name: "Betelgeuse", raDeg: 88.793, decDeg: 7.407, magnitude: 0.42, bvIndex: 1.85),
        BrightStar(name: "Achernar", raDeg: 24.429, decDeg: -57.237, magnitude: 0.46, bvIndex: -0.16),
        BrightStar(name: "Altair", raDeg: 297.696, decDeg: 8.868, magnitude: 0.76, bvIndex: 0.22),
        BrightStar(name: "Aldebaran", raDeg: 68.980, decDeg: 16.509, magnitude: 0.86, bvIndex: 1.54),
        BrightStar(name: "Spica", raDeg: 201.298, decDeg: -11.161, magnitude: 0.97, bvIndex: -0.23),
        BrightStar(name: "Antares", raDeg: 247.352, decDeg: -26.432, magnitude: 0.96, bvIndex: 1.83),
        BrightStar(name: "Pollux", raDeg: 116.329, decDeg: 28.026, magnitude: 1.14, bvIndex: 1.00),
        BrightStar(name: "Fomalhaut", raDeg: 344.413, decDeg: -29.622, magnitude: 1.16, bvIndex: 0.09),
        BrightStar(name: "Deneb", raDeg: 310.358, decDeg: 45.280, magnitude: 1.25, bvIndex: 0.09),
        BrightStar(name: "Regulus", raDeg: 152.093, decDeg: 11.967, magnitude: 1.35, bvIndex: -0.11),
        BrightStar(name: "Adhara", raDeg: 104.656, decDeg: -28.972, magnitude: 1.50, bvIndex: -0.21),
        BrightStar(name: "Castor", raDeg: 113.649, decDeg: 31.888, magnitude: 1.58, bvIndex: 0.03),
        BrightStar(name: "Bellatrix", raDeg: 81.283, decDeg: 6.350, magnitude: 1.64, bvIndex: -0.22),
        BrightStar(name: "Elnath", raDeg: 81.573, decDeg: 28.607, magnitude: 1.65, bvIndex: -0.13),
        BrightStar(name: "Alnilam", raDeg: 84.053, decDeg: -1.202, magnitude: 1.69, bvIndex: -0.18),
        BrightStar(name: "Alnair", raDeg: 332.058, decDeg: -46.961, magnitude: 1.74, bvIndex: -0.13),
        BrightStar(name: "Alioth", raDeg: 193.507, decDeg: 55.960, magnitude: 1.77, bvIndex: -0.02),
        BrightStar(name: "Alnitak", raDeg: 85.190, decDeg: -1.943, magnitude: 1.77, bvIndex: -0.21),
        BrightStar(name: "Dubhe", raDeg: 165.932, decDeg: 61.751, magnitude: 1.79, bvIndex: 1.07),
        BrightStar(name: "Mirfak", raDeg: 51.081, decDeg: 49.861, magnitude: 1.79, bvIndex: 0.48),
        BrightStar(name: "Alkaid", raDeg: 206.885, decDeg: 49.313, magnitude: 1.86, bvIndex: -0.19),
        BrightStar(name: "Menkalinan", raDeg: 89.882, decDeg: 44.947, magnitude: 1.90, bvIndex: 0.03),
        BrightStar(name: "Alhena", raDeg: 99.428, decDeg: 16.399, magnitude: 1.93, bvIndex: 0.00),
        BrightStar(name: "Polaris", raDeg: 37.954, decDeg: 89.264, magnitude: 1.98, bvIndex: 0.60),
        BrightStar(name: "Mirach", raDeg: 17.433, decDeg: 35.621, magnitude: 2.05, bvIndex: 1.58),
        BrightStar(name: "Saiph", raDeg: 86.939, decDeg: -9.670, magnitude: 2.06, bvIndex: -0.18),
        BrightStar(name: "Alpheratz", raDeg: 2.097, decDeg: 29.091, magnitude: 2.06, bvIndex: -0.11),
        BrightStar(name: "Kochab", raDeg: 222.676, decDeg: 74.156, magnitude: 2.08, bvIndex: 1.47),
        BrightStar(name: "Rasalhague", raDeg: 263.734, decDeg: 12.560, magnitude: 2.08, bvIndex: 0.15),
        BrightStar(name: "Algol", raDeg: 47.042, decDeg: 40.956, magnitude: 2.12, bvIndex: -0.05),
        BrightStar(name: "Denebola", raDeg: 177.265, decDeg: 14.572, magnitude: 2.14, bvIndex: 0.09),
        BrightStar(name: "Sadr", raDeg: 305.557, decDeg: 40.257, magnitude: 2.23, bvIndex: 0.67),
        BrightStar(name: "Mintaka", raDeg: 83.002, decDeg: -0.299, magnitude: 2.23, bvIndex: -0.22),
        BrightStar(name: "Schedar", raDeg: 10.127, decDeg: 56.537, magnitude: 2.24, bvIndex: 1.17),
        BrightStar(name: "Eltanin", raDeg: 269.152, decDeg: 51.489, magnitude: 2.24, bvIndex: 1.52),
        BrightStar(name: "Alphecca", raDeg: 233.672, decDeg: 26.715, magnitude: 2.24, bvIndex: -0.02),
        BrightStar(name: "Mizar", raDeg: 200.981, decDeg: 54.925, magnitude: 2.27, bvIndex: 0.02),
        BrightStar(name: "Caph", raDeg: 2.295, decDeg: 59.150, magnitude: 2.28, bvIndex: 0.34),
        BrightStar(name: "Merak", raDeg: 165.460, decDeg: 56.382, magnitude: 2.37, bvIndex: -0.02),
        BrightStar(name: "Gamma Cas", raDeg: 14.177, decDeg: 60.717, magnitude: 2.39, bvIndex: -0.15),
        BrightStar(name: "Phecda", raDeg: 178.458, decDeg: 53.695, magnitude: 2.44, bvIndex: 0.00),
        BrightStar(name: "Gienah Cyg", raDeg: 311.553, decDeg: 33.970, magnitude: 2.48, bvIndex: 1.03),
        BrightStar(name: "Markab", raDeg: 346.190, decDeg: 15.205, magnitude: 2.49, bvIndex: -0.04),
        BrightStar(name: "Ruchbah", raDeg: 21.454, decDeg: 60.235, magnitude: 2.68, bvIndex: 0.13),
        BrightStar(name: "Fawaris", raDeg: 296.244, decDeg: 45.131, magnitude: 2.87, bvIndex: -0.03),
        BrightStar(name: "Mebsuta", raDeg: 100.983, decDeg: 25.131, magnitude: 2.98, bvIndex: 1.40),
        BrightStar(name: "Albireo", raDeg: 292.680, decDeg: 27.960, magnitude: 3.05, bvIndex: 1.13),
        BrightStar(name: "Megrez", raDeg: 183.857, decDeg: 57.033, magnitude: 3.31, bvIndex: 0.08),
        BrightStar(name: "Segin", raDeg: 28.599, decDeg: 63.670, magnitude: 3.38, bvIndex: -0.15)
    ]
}
