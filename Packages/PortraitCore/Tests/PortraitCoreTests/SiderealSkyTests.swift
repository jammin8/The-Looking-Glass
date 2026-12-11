import Foundation
import Testing
@testable import PortraitCore

@Suite("SiderealSky & Living Sundial Ephemeris")
struct SiderealSkyTests {

    @Test("GMST at J2000.0 epoch matches 280.46 deg within 0.02 deg")
    func gmstAtJ2000Epoch() {
        // 2000-01-01 12:00:00 UTC == JD 2451545.0 == unix 946728000
        let j2000 = PortraitTimestamp(unixSeconds: 946_728_000)
        let gmst = SiderealSky.gmstDegrees(for: j2000)
        #expect(abs(gmst - 280.4606) < 0.02)
    }

    @Test("Equatorial-from-Horizontal matrix is orthonormal and maps zenith correctly")
    func equatorialMatrixOrthonormality() {
        let loc = CoarseLocation(latitudeDegrees: 45.0, longitudeDegrees: -90.0, utcOffsetSeconds: -21_600)
        let ts = PortraitTimestamp(unixSeconds: 1_766_275_200) // Dec 21, 2025 00:00Z
        let m = SiderealSky.equatorialFromHorizontalMatrix(timestamp: ts, location: loc)
        #expect(m.count == 9)

        // Zenith (0, 0, 1) must have z = sin(latitude) = sin(45 deg)
        let zVec = SiderealSky.horizontalToEquatorial(east: 0, north: 0, up: 1, matrix: m)
        let len = sqrt(zVec.x * zVec.x + zVec.y * zVec.y + zVec.z * zVec.z)
        #expect(abs(len - 1.0) < 1e-6)
        #expect(abs(zVec.z - sin(45.0 * .pi / 180.0)) < 1e-6)
    }

    @Test("Night galaxy restraint strictly enforces zero in daylight and <= 6% white at deep night")
    func galaxyRestraintAndSundial() {
        let loc = CoarseLocation(latitudeDegrees: 40.0, longitudeDegrees: -75.0, utcOffsetSeconds: -18_000)
        // High noon local (17:00 UTC on June 21, 2025)
        let noon = PortraitTimestamp(unixSeconds: 1_750_525_200)
        let dayState = SiderealSky.evaluateSundial(timestamp: noon, location: loc, candlelight: 0.05, cloudCover: 0.1)
        #expect(dayState.solarAltitudeDeg > 55.0)
        #expect(dayState.galaxyPeakLuminance == 0.0)
        #expect(dayState.keyGain > 0.7)

        // Deep midnight local (05:00 UTC on Dec 21, 2025)
        let midnight = PortraitTimestamp(unixSeconds: 1_766_293_200)
        let nightState = SiderealSky.evaluateSundial(timestamp: midnight, location: loc, candlelight: 0.04, cloudCover: 0.0)
        #expect(nightState.solarAltitudeDeg < -20.0)
        #expect(nightState.galaxyPeakLuminance > 0.0)
        #expect(nightState.galaxyPeakLuminance <= 0.06)

        // Named night 90-second gold-leaf constellation window (Dec 21 22:15:45 local = Dec 22 03:15:45 UTC)
        let solsticeWindow = PortraitTimestamp(unixSeconds: 1_766_373_345)
        let namedState = SiderealSky.evaluateSundial(timestamp: solsticeWindow, location: loc, candlelight: 0.2, cloudCover: 0.0)
        #expect(namedState.constellationGlint > 0.8)
    }

    @Test("Bright star catalogue vectors are normalized and B-V color temperature trends blue->amber")
    func brightStarCatalogueIntegrity() {
        #expect(SiderealSky.brightStars.count >= 50)
        guard let rigel = SiderealSky.brightStars.first(where: { $0.name == "Rigel" }),
              let betelgeuse = SiderealSky.brightStars.first(where: { $0.name == "Betelgeuse" }) else {
            Issue.record("Expected Rigel and Betelgeuse in catalogue")
            return
        }
        let v = rigel.equatorialUnitVector
        #expect(abs(sqrt(v.x * v.x + v.y * v.y + v.z * v.z) - 1.0) < 1e-6)
        // Blue supergiant Rigel has higher blue/red ratio than red supergiant Betelgeuse
        #expect(rigel.linearRGB.b / max(1e-4, rigel.linearRGB.r) > betelgeuse.linearRGB.b / max(1e-4, betelgeuse.linearRGB.r))
    }
}
