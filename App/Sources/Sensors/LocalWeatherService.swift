import CoreLocation
import Foundation
import PortraitCore
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class LocalWeatherService: NSObject {
    private let locationManager = CLLocationManager()
    private var locationContinuation: CheckedContinuation<CoarseLocation?, Never>?
    private var nextFetchUptime: TimeInterval = 0
    private var locationRevision: UInt64 = 0

    private(set) var lastKnownLocation: CoarseLocation
    private(set) var lastStatusSummary: String = "Offline Almanac"
    var onLocationUpdated: ((CoarseLocation) -> Void)?

    nonisolated(unsafe) private var tzObserver: NSObjectProtocol?
    nonisolated(unsafe) private var significantTimeObserver: NSObjectProtocol?

    private static let latKey = "lg_coarse_lat"
    private static let lonKey = "lg_coarse_lon"
    private static let hasLocKey = "lg_has_coarse_loc"

    override init() {
        let defaults = UserDefaults.standard
        let tz = Int64(TimeZone.current.secondsFromGMT())
        if defaults.bool(forKey: Self.hasLocKey) {
            self.lastKnownLocation = CoarseLocation(
                latitudeDegrees: defaults.double(forKey: Self.latKey),
                longitudeDegrees: defaults.double(forKey: Self.lonKey),
                utcOffsetSeconds: tz
            )
        } else {
            self.lastKnownLocation = CoarseLocation(
                latitudeDegrees: CoarseLocation.fictionalStorybookDefault.latitudeDegrees,
                longitudeDegrees: CoarseLocation.fictionalStorybookDefault.longitudeDegrees,
                utcOffsetSeconds: tz
            )
        }
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyReduced
        subscribeToTimeZoneChanges()
    }

    deinit {
        if let tzObserver { NotificationCenter.default.removeObserver(tzObserver) }
        if let significantTimeObserver { NotificationCenter.default.removeObserver(significantTimeObserver) }
    }

    @discardableResult
    func refreshTimeZoneOffset() -> Bool {
        let liveOffset = Int64(TimeZone.current.secondsFromGMT())
        guard liveOffset != lastKnownLocation.utcOffsetSeconds else { return false }
        let updated = CoarseLocation(
            latitudeDegrees: lastKnownLocation.latitudeDegrees,
            longitudeDegrees: lastKnownLocation.longitudeDegrees,
            utcOffsetSeconds: liveOffset
        )
        self.lastKnownLocation = updated
        onLocationUpdated?(updated)
        return true
    }

    private func subscribeToTimeZoneChanges() {
        tzObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshTimeZoneOffset()
            }
        }
        #if canImport(UIKit)
        significantTimeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.significantTimeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshTimeZoneOffset()
            }
        }
        #endif
    }

    func setManualCity(latitude: Double, longitude: Double, label: String) {
        locationContinuation?.resume(returning: nil)
        locationContinuation = nil
        let roundedLat = (latitude * 10.0).rounded() / 10.0
        let roundedLon = (longitude * 10.0).rounded() / 10.0
        let tz = Int64(TimeZone.current.secondsFromGMT())
        let loc = CoarseLocation(latitudeDegrees: roundedLat, longitudeDegrees: roundedLon, utcOffsetSeconds: tz)
        save(location: loc)
        lastStatusSummary = "Region: \(label)"
    }

    func requestOneTimeApproximateLocation() async -> CoarseLocation? {
        let status = locationManager.authorizationStatus
        switch status {
        case .denied, .restricted:
            lastStatusSummary = "Location declined (using offline Almanac)"
            return nil
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            break
        @unknown default:
            return nil
        }

        return await withCheckedContinuation { continuation in
            if let existing = self.locationContinuation {
                existing.resume(returning: nil)
            }
            self.locationContinuation = continuation
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.locationManager.requestLocation()
            }
        }
    }

    func fetchWeatherIfDue() async -> LiveWeatherSnapshot? {
        guard UserDefaults.standard.bool(forKey: Self.hasLocKey) else { return nil }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard uptime >= nextFetchUptime else { return nil }
        nextFetchUptime = uptime + 600
        let revision = locationRevision

        let lat = String(format: "%.1f", lastKnownLocation.latitudeDegrees)
        let lon = String(format: "%.1f", lastKnownLocation.longitudeDegrees)
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=weather_code,cloud_cover,wind_speed_10m,temperature_2m") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.allowsCellularAccess = false
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard revision == locationRevision else { return nil }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                lastStatusSummary = "Weather offline (Almanac fallback)"
                return nil
            }
            let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
            let code = decoded.current.weather_code
            let wind = decoded.current.wind_speed_10m
            let (kind, intensity) = Self.mapWMOCode(code, windKmh: wind)
            nextFetchUptime = ProcessInfo.processInfo.systemUptime + 2700
            lastStatusSummary = "Live Wi-Fi weather: \(kind.rawValue)"
            return LiveWeatherSnapshot(
                condition: kind,
                intensity: intensity,
                fetchedAt: PortraitTimestamp(unixSeconds: Int64(Date().timeIntervalSince1970)),
                ttlSeconds: 10_800,
                temperatureCelsius: decoded.current.temperature_2m
            )
        } catch {
            guard revision == locationRevision else { return nil }
            lastStatusSummary = "Offline Almanac active"
            return nil
        }
    }

    private func save(location: CoarseLocation) {
        locationRevision &+= 1
        nextFetchUptime = 0
        self.lastKnownLocation = location
        let defaults = UserDefaults.standard
        defaults.set(location.latitudeDegrees, forKey: Self.latKey)
        defaults.set(location.longitudeDegrees, forKey: Self.lonKey)
        defaults.set(true, forKey: Self.hasLocKey)
    }

    private static func mapWMOCode(_ code: Int, windKmh: Double) -> (WeatherKind, Double) {
        switch code {
        case 0: return windKmh > 32 ? (.windy, 0.7) : (.clear, 0.1)
        case 1, 2: return (.partlyCloudy, 0.45)
        case 3: return (.overcast, 0.85)
        case 45, 48: return (.mist, 0.65)
        case 51...57: return (.drizzle, 0.45)
        case 61...67, 80...82, 95...99: return (.rain, 0.80)
        case 71...77, 85, 86: return (.snow, 0.78)
        default: return (.partlyCloudy, 0.4)
        }
    }
}

extension LocalWeatherService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            if (status == .authorizedWhenInUse || status == .authorizedAlways), self.locationContinuation != nil {
                self.locationManager.requestLocation()
            } else if status == .denied || status == .restricted {
                self.locationContinuation?.resume(returning: nil)
                self.locationContinuation = nil
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coord = locations.last?.coordinate
        Task { @MainActor [weak self] in
            guard let self, self.locationContinuation != nil else { return }
            if let c = coord {
                let roundedLat = (c.latitude * 10.0).rounded() / 10.0
                let roundedLon = (c.longitude * 10.0).rounded() / 10.0
                let tz = Int64(TimeZone.current.secondsFromGMT())
                let loc = CoarseLocation(latitudeDegrees: roundedLat, longitudeDegrees: roundedLon, utcOffsetSeconds: tz)
                self.save(location: loc)
                self.lastStatusSummary = "Approximate location saved"
                self.locationContinuation?.resume(returning: loc)
            } else {
                self.locationContinuation?.resume(returning: nil)
            }
            self.locationContinuation = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor [weak self] in
            guard let self, self.locationContinuation != nil else { return }
            self.lastStatusSummary = "Location unavailable (offline Almanac)"
            self.locationContinuation?.resume(returning: nil)
            self.locationContinuation = nil
        }
    }
}

private struct OpenMeteoResponse: Decodable {
    struct Current: Decodable {
        let weather_code: Int
        let cloud_cover: Double
        let wind_speed_10m: Double
        let temperature_2m: Double?
    }
    let current: Current
}
