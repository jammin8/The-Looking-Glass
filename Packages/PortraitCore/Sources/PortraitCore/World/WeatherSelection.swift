import Foundation

public enum WeatherSource: String, Codable, Sendable {
    case almanac, manual, device, place

    public var usesNetwork: Bool { self == .place || self == .device }
}

public struct WeatherPlace: Codable, Sendable, Identifiable, Hashable {
    public let id: Int
    public let label: String
    public let latitude: Double
    public let longitude: Double
    public let timeZoneID: String

    public init?(id: Int, label: String, latitude: Double, longitude: Double, timeZoneID: String) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude),
              !label.isEmpty, TimeZone(identifier: timeZoneID) != nil else { return nil }
        self.id = id
        self.label = label
        self.latitude = (latitude * 10).rounded() / 10
        self.longitude = (longitude * 10).rounded() / 10
        self.timeZoneID = timeZoneID
    }

    public func location(at date: Date, overridingZone: TimeZone? = nil) -> CoarseLocation {
        let zone = overridingZone ?? TimeZone(identifier: timeZoneID) ?? .current
        return CoarseLocation(latitudeDegrees: latitude, longitudeDegrees: longitude,
                              utcOffsetSeconds: Int64(zone.secondsFromGMT(for: date)))
    }

    public static func searchURL(for query: String, language: String) -> URL? {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...120).contains(name.count) else { return nil }
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        url?.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "10"),
            URLQueryItem(name: "language", value: language)
        ]
        let encodedQuery = url?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        url?.percentEncodedQuery = encodedQuery
        return url?.url
    }

    public var forecastURL: URL? {
        let locale = Locale(identifier: "en_US_POSIX")
        let lat = String(format: "%.1f", locale: locale, latitude)
        let lon = String(format: "%.1f", locale: locale, longitude)
        return URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=weather_code,cloud_cover,wind_speed_10m,temperature_2m")
    }

    public static func searchResults(_ data: Data) throws -> [WeatherPlace] {
        struct Result: Decodable {
            let id: Int
            let name: String
            let admin1: String?
            let country: String?
            let timezone: String?
            let latitude: Double
            let longitude: Double
        }
        struct Response: Decodable {
            let results: [Result]?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        var seen = Set<Int>()
        return (response.results ?? []).compactMap { result in
            guard let zone = result.timezone, seen.insert(result.id).inserted else { return nil }
            var parts = [result.name]
            for part in [result.admin1, result.country].compactMap({ $0 }) where !part.isEmpty && !parts.contains(part) {
                parts.append(part)
            }
            return WeatherPlace(id: result.id, label: parts.joined(separator: ", "),
                                latitude: result.latitude, longitude: result.longitude, timeZoneID: zone)
        }
    }
}

public struct WeatherSelection: Codable, Sendable, Equatable {
    public private(set) var source: WeatherSource = .almanac
    public private(set) var manualCondition: WeatherKind = .clear
    public private(set) var selectedPlace: WeatherPlace?
    public private(set) var devicePlace: WeatherPlace?

    public init() {}

    public var activePlace: WeatherPlace? {
        switch source {
        case .almanac, .manual: nil
        case .place: selectedPlace
        case .device: devicePlace
        }
    }

    public func location(at date: Date, deviceZone: TimeZone) -> CoarseLocation {
        if let activePlace {
            return activePlace.location(at: date, overridingZone: source == .device ? deviceZone : nil)
        }
        let fallback = CoarseLocation.fictionalStorybookDefault
        let offset = deviceZone.secondsFromGMT(for: date)
        let meridian = Double(offset) / 240
        return CoarseLocation(latitudeDegrees: fallback.latitudeDegrees,
                              longitudeDegrees: meridian > 180 ? meridian - 360 : meridian,
                              utcOffsetSeconds: Int64(offset))
    }

    public mutating func useAlmanac() {
        source = .almanac
    }

    public mutating func useManual(_ condition: WeatherKind) {
        manualCondition = condition
        source = .manual
    }

    public mutating func usePlace(_ place: WeatherPlace) {
        selectedPlace = place
        source = .place
    }

    public mutating func useDevice(_ device: WeatherPlace) {
        devicePlace = device
        source = .device
    }
}

public extension LiveWeatherSnapshot {
    static func fromOpenMeteo(_ data: Data, fetchedAt: PortraitTimestamp) throws -> Self {
        struct Response: Decodable {
            struct Current: Decodable {
                let weather_code: Int
                let cloud_cover: Double
                let wind_speed_10m: Double
                let temperature_2m: Double?
            }
            let current: Current
        }
        let current = try JSONDecoder().decode(Response.self, from: data).current
        let weather: (WeatherKind, Double) = switch current.weather_code {
        case 0: current.wind_speed_10m > 32 ? (.windy, 0.7) : (.clear, 0.1)
        case 1, 2: (.partlyCloudy, 0.45)
        case 3: (.overcast, 0.85)
        case 45, 48: (.mist, 0.65)
        case 51...57: (.drizzle, 0.45)
        case 61...67, 80...82, 95...99: (.rain, 0.8)
        case 71...77, 85, 86: (.snow, 0.78)
        default: (.partlyCloudy, 0.4)
        }
        return Self(condition: weather.0, intensity: weather.1, fetchedAt: fetchedAt,
                    temperatureCelsius: current.temperature_2m, cloudCover: current.cloud_cover / 100,
                    windStrength: current.wind_speed_10m / 50)
    }
}
