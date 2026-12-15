import Foundation
import Testing
@testable import PortraitCore

@Suite("Painted weather")
struct WeatherSelectionTests {
    @Test("Manual weather survives clock changes, time preview and restart without live network access")
    func manualModes() throws {
        let almanac = Almanac(worldSeed: 42)
        var choice = WeatherSelection()
        for kind in WeatherKind.allCases {
            choice.useManual(kind)
            let data = try JSONEncoder().encode(choice)
            let restored = try JSONDecoder().decode(WeatherSelection.self, from: data)
            #expect(restored.source == .manual)
            #expect(restored.manualCondition == kind)
            #expect(restored.activePlace == nil)
            for seconds: Int64 in [-86_400, 0, 1_900_000_000] {
                let result = almanac.weather(at: PortraitTimestamp(unixSeconds: seconds), liveOverride: .manual(kind))
                #expect(result.kind == kind)
                #expect(!result.isLiveOverride)
                #expect(result.intensity > 0)
            }
        }
    }

    @Test("Switching sources keeps named and device places distinct, including DST and fractional offsets")
    func placeTime() throws {
        let berlin = try #require(WeatherPlace(id: 1, label: "Berlin", latitude: 52.52437, longitude: 13.41053, timeZoneID: "Europe/Berlin"))
        let device = try #require(WeatherPlace(id: 0, label: "Device", latitude: 0, longitude: 0, timeZoneID: "GMT"))
        let zone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
        let january = Date(timeIntervalSince1970: 1_767_225_600)
        let july = january.addingTimeInterval(182 * 86400)
        var choice = WeatherSelection()
        choice.useDevice(device)
        #expect(choice.location(at: january, deviceZone: zone).utcOffsetSeconds == 20700)
        choice.usePlace(berlin)
        let data = try JSONEncoder().encode(choice)
        var restored = try JSONDecoder().decode(WeatherSelection.self, from: data)
        #expect(restored.activePlace == berlin)
        #expect(restored.devicePlace == device)
        #expect(restored.location(at: january, deviceZone: zone).utcOffsetSeconds == 3600)
        #expect(restored.location(at: july, deviceZone: zone).utcOffsetSeconds == 7200)
        #expect(berlin.forecastURL?.absoluteString.contains("latitude=52.5&longitude=13.4&") == true)
        restored.useManual(.windy)
        #expect(restored.activePlace == nil)
        restored.useAlmanac()
        #expect(restored.activePlace == nil)
        #expect(restored.location(at: july, deviceZone: zone).utcOffsetSeconds == 20700)
        #expect(restored.selectedPlace == berlin)
        #expect(WeatherSelection().selectedPlace == nil)
    }

    @Test("Search encodes Unicode and delimiters; malformed places are discarded")
    func search() throws {
        #expect(WeatherPlace.searchURL(for: " a ", language: "en") == nil)
        let name = "São Paulo & +#"
        let url = try #require(WeatherPlace.searchURL(for: name, language: "pt"))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.queryItems?.first?.value == name)
        #expect(parts.fragment == nil)
        #expect(url.absoluteString.contains("%2B"))
        let response = """
        {"results":[
          {"id":1,"name":"Berlin","admin1":"Berlin","country":"Germany","latitude":52.52,"longitude":13.41,"timezone":"Europe/Berlin"},
          {"id":1,"name":"Berlin","latitude":52.52,"longitude":13.41,"timezone":"Europe/Berlin"},
          {"id":2,"name":"Unknown","latitude":36,"longitude":2},
          {"id":3,"name":"Bad zone","latitude":1,"longitude":2,"timezone":"Unknown/Zone"},
          {"id":4,"name":"Bad location","latitude":120,"longitude":20,"timezone":"GMT"},
          {"id":5,"name":"Tromsø","latitude":69.649,"longitude":18.955,"timezone":"Europe/Oslo"}
        ]}
        """
        let places = try WeatherPlace.searchResults(Data(response.utf8))
        #expect(places.map(\.label) == ["Berlin, Germany", "Tromsø"])
        #expect(places.last?.forecastURL?.absoluteString.contains("latitude=69.6&longitude=19.0&") == true)
        #expect(try WeatherPlace.searchResults(Data("{}".utf8)).isEmpty)
    }

    @Test("Live cloud and wind observations affect lighting, expire and fall back to the local almanac")
    func forecast() throws {
        let now = PortraitTimestamp(unixSeconds: 1_767_225_600)
        let almanac = Almanac(worldSeed: 41)
        for (code, kind) in [(0, WeatherKind.windy), (2, .partlyCloudy), (3, .overcast), (45, .mist), (51, .drizzle), (99, .rain), (86, .snow)] {
            let response = """
            {"current":{"weather_code":\(code),"cloud_cover":73,"wind_speed_10m":41,"temperature_2m":1.5}}
            """
            let forecast = try LiveWeatherSnapshot.fromOpenMeteo(Data(response.utf8), fetchedAt: now)
            let live = almanac.weather(at: now, liveOverride: forecast)
            #expect(live.kind == kind)
            #expect(live.cloudCover == 0.73)
            #expect(live.windStrength == 0.82)
            #expect(live.temperatureCelsius == 1.5)
            #expect(live.isLiveOverride)
            let expired = PortraitTimestamp(unixSeconds: now.unixSeconds + 10_801)
            #expect(almanac.weather(at: expired, liveOverride: forecast) == almanac.weather(at: expired))
        }
    }

    @Test("Daylight follows longitude, daylight saving, the date line and polar seasons")
    func solarTime() {
        let summer = CivilDate(year: 2026, month: 6, day: 21)
        let winter = CivilDate(year: 2026, month: 12, day: 21, hour: 12)
        let oslo = CoarseLocation(latitudeDegrees: 59.9, longitudeDegrees: 10.8, utcOffsetSeconds: 7200)
        let standard = CoarseLocation(latitudeDegrees: 59.9, longitudeDegrees: 10.8, utcOffsetSeconds: 3600)
        let east = CoarseLocation(latitudeDegrees: 59.9, longitudeDegrees: 25.8, utcOffsetSeconds: 7200)
        let local = OfflineAstronomy.evaluate(date: summer, location: oslo)
        #expect(local.sunriseMinutesFromMidnight - OfflineAstronomy.evaluate(date: summer, location: standard).sunriseMinutesFromMidnight == 60)
        #expect(local.sunsetMinutesFromMidnight - OfflineAstronomy.evaluate(date: summer, location: east).sunsetMinutesFromMidnight == 60)
        let polar = CoarseLocation(latitudeDegrees: 69.6, longitudeDegrees: 19, utcOffsetSeconds: 7200)
        #expect(OfflineAstronomy.evaluate(date: summer, location: polar).solarElevationDegrees > 0)
        #expect(OfflineAstronomy.evaluate(date: winter, location: polar).solarElevationDegrees < 0)
        let dateLine = CoarseLocation(latitudeDegrees: 1.8, longitudeDegrees: -157.4, utcOffsetSeconds: 50400)
        #expect(OfflineAstronomy.evaluate(date: winter, location: dateLine).solarElevationDegrees > 55)
    }
}
