import CoreLocation
import Foundation
import PortraitCore

@MainActor
final class LocalWeatherService: NSObject {
    private static let preferencesKey = "lg_weather_selection_v1"
    private static let legacyKeys = ["lg_coarse_lat", "lg_coarse_lon", "lg_has_coarse_loc"]
    private let client = URLSession(configuration: .ephemeral)
    private var selection: WeatherSelection
    private var locationManager: CLLocationManager?
    private var locationContinuation: CheckedContinuation<CoarseLocation?, Never>?
    private var locationTimeout: Task<Void, Never>?
    private var locationRequestID: UUID?
    private var nextFetchUptime: TimeInterval = 0
    private var forecastTask: Task<Void, Never>?
    private var forecastRevision: UInt64 = 0
    private var currentForecast: LiveWeatherSnapshot?
    private(set) var lastKnownLocation: CoarseLocation
    private(set) var lastStatusSummary = "" {
        didSet {
            if lastStatusSummary != oldValue { onStatusChanged?(lastStatusSummary) }
        }
    }
    var onStatusChanged: ((String) -> Void)?
    var onWeatherUpdated: ((CoarseLocation, LiveWeatherSnapshot?) -> Void)?

    var source: WeatherSource { selection.source }
    var manualCondition: WeatherKind { selection.manualCondition }
    var selectedPlace: WeatherPlace? { selection.selectedPlace }
    var hasSavedLocation: Bool { selectedPlace != nil || hasSavedDeviceLocation }
    var hasSavedDeviceLocation: Bool { selection.devicePlace != nil }
    var weatherOverride: LiveWeatherSnapshot? {
        source == .manual ? .manual(manualCondition) : currentForecast
    }

    override init() {
        let defaults = UserDefaults.standard
        let preferences = defaults.data(forKey: Self.preferencesKey).flatMap {
            try? JSONDecoder().decode(WeatherSelection.self, from: $0)
        }
        var restored = preferences ?? WeatherSelection()
        if preferences == nil, defaults.bool(forKey: Self.legacyKeys[2]),
           let device = Self.devicePlace(latitude: defaults.double(forKey: Self.legacyKeys[0]),
                                         longitude: defaults.double(forKey: Self.legacyKeys[1])) {
            restored.useDevice(device)
        }
        self.selection = restored
        self.lastKnownLocation = restored.location(at: Date(), deviceZone: .current)
        super.init()
        persist()
        lastStatusSummary = sourceDescription
    }

    private static func devicePlace(latitude: Double, longitude: Double) -> WeatherPlace? {
        WeatherPlace(id: 0, label: "Approximate location", latitude: latitude,
                     longitude: longitude, timeZoneID: TimeZone.current.identifier)
    }

    private var sourceDescription: String {
        switch source {
        case .almanac: "Offline almanac"
        case .manual: "Chosen weather · Offline"
        case .device, .place: "Waiting for weather"
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(selection) else { return }
        let defaults = UserDefaults.standard
        defaults.set(data, forKey: Self.preferencesKey)
        for key in Self.legacyKeys { defaults.removeObject(forKey: key) }
    }

    func useAlmanac() {
        selection.useAlmanac()
        applySelection()
    }

    func useManual(_ kind: WeatherKind) {
        selection.useManual(kind)
        applySelection()
    }

    func usePlace(_ place: WeatherPlace) {
        selection.usePlace(place)
        applySelection()
    }

    func useSavedDeviceLocation() {
        guard let device = selection.devicePlace else { return }
        selection.useDevice(device)
        applySelection()
    }

    func forgetLocation() {
        selection = WeatherSelection()
        applySelection()
    }

    private func applySelection() {
        finishLocation(nil)
        forecastRevision &+= 1
        forecastTask?.cancel()
        forecastTask = nil
        currentForecast = nil
        nextFetchUptime = 0
        lastStatusSummary = sourceDescription
        persist()
        lastKnownLocation = selection.location(at: Date(), deviceZone: .current)
        onWeatherUpdated?(lastKnownLocation, weatherOverride)
        refreshIfDue()
    }

    func refreshTimeZoneOffset() {
        let updated = selection.location(at: Date(), deviceZone: .current)
        guard updated != lastKnownLocation else { return }
        lastKnownLocation = updated
        onWeatherUpdated?(updated, weatherOverride)
    }

    func searchPlaces(_ query: String) async throws -> [WeatherPlace] {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        guard let url = WeatherPlace.searchURL(for: query, language: language) else { return [] }
        let data = try await fetch(url)
        try Task.checkCancellation()
        return try WeatherPlace.searchResults(data)
    }

    private func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.allowsCellularAccess = false
        request.httpShouldHandleCookies = false
        let (data, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count < 256_000 else { throw URLError(.badServerResponse) }
        return data
    }

    func refreshNow() async {
        nextFetchUptime = 0
        refreshIfDue()
        await forecastTask?.value
    }

    func refreshIfDue() {
        refreshTimeZoneOffset()
        guard let url = selection.activePlace?.forecastURL, forecastTask == nil,
              ProcessInfo.processInfo.systemUptime >= nextFetchUptime else { return }
        let revision = forecastRevision
        lastStatusSummary = "Updating weather…"
        forecastTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if revision == forecastRevision { forecastTask = nil }
            }
            do {
                let data = try await fetch(url)
                guard revision == forecastRevision, !Task.isCancelled else { return }
                let now = PortraitTimestamp(unixSeconds: Int64(Date().timeIntervalSince1970))
                let forecast = try LiveWeatherSnapshot.fromOpenMeteo(data, fetchedAt: now)
                currentForecast = forecast
                nextFetchUptime = ProcessInfo.processInfo.systemUptime + 2700
                let condition = forecast.condition == .partlyCloudy ? "partly cloudy" : forecast.condition.rawValue
                lastStatusSummary = "Live · \(condition.capitalized)"
            } catch {
                guard revision == forecastRevision, !Task.isCancelled else { return }
                nextFetchUptime = ProcessInfo.processInfo.systemUptime + 600
                let now = PortraitTimestamp(unixSeconds: Int64(Date().timeIntervalSince1970))
                if currentForecast?.isFresh(at: now) == true {
                    lastStatusSummary = "Offline · Last known weather"
                } else {
                    currentForecast = nil
                    lastStatusSummary = "Offline · Using almanac"
                }
            }
            onWeatherUpdated?(lastKnownLocation, weatherOverride)
        }
    }

    func requestOneTimeApproximateLocation() async -> CoarseLocation? {
        finishLocation(nil)
        let requestID = UUID()
        locationRequestID = requestID
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                locationContinuation = continuation
                let manager = CLLocationManager()
                locationManager = manager
                manager.desiredAccuracy = kCLLocationAccuracyReduced
                manager.delegate = self
                locationTimeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(45))
                    guard !Task.isCancelled, let self, self.locationRequestID == requestID else { return }
                    self.lastStatusSummary = "Location timed out. Try again."
                    self.finishLocation(nil)
                }
                if manager.authorizationStatus == .notDetermined {
                    manager.requestWhenInUseAuthorization()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.locationRequestID == requestID else { return }
                self.finishLocation(nil)
            }
        }
    }

    private func finishLocation(_ location: CoarseLocation?) {
        locationRequestID = nil
        locationTimeout?.cancel()
        locationTimeout = nil
        locationManager?.delegate = nil
        locationManager = nil
        locationContinuation?.resume(returning: location)
        locationContinuation = nil
    }
}

extension LocalWeatherService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let id = ObjectIdentifier(manager)
        Task { @MainActor [weak self] in
            guard let self, let active = self.locationManager, ObjectIdentifier(active) == id else { return }
            switch active.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                active.requestLocation()
            case .notDetermined:
                break
            default:
                self.lastStatusSummary = "Location access is off. Choose a place or enable access in Settings."
                self.finishLocation(nil)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last(where: { $0.horizontalAccuracy >= 0 })?.coordinate
        let id = ObjectIdentifier(manager)
        Task { @MainActor [weak self] in
            guard let self, let active = self.locationManager, ObjectIdentifier(active) == id else { return }
            guard let coordinate, let device = Self.devicePlace(latitude: coordinate.latitude,
                                                                 longitude: coordinate.longitude) else {
                self.lastStatusSummary = "Location unavailable. Try again."
                self.finishLocation(nil)
                return
            }
            self.finishLocation(device.location(at: Date()))
            self.selection.useDevice(device)
            self.applySelection()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let id = ObjectIdentifier(manager)
        Task { @MainActor [weak self] in
            guard let self, let active = self.locationManager, ObjectIdentifier(active) == id else { return }
            self.lastStatusSummary = "Location unavailable. Try again."
            self.finishLocation(nil)
        }
    }
}
