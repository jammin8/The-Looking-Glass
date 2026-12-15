import PortraitCore
import SwiftUI

extension WeatherKind {
    var title: String { self == .partlyCloudy ? "Partly cloudy" : rawValue.capitalized }
    var symbol: String {
        switch self {
        case .clear: "sun.max"
        case .partlyCloudy: "cloud.sun"
        case .overcast: "cloud"
        case .mist: "cloud.fog"
        case .drizzle: "cloud.drizzle"
        case .rain: "cloud.rain"
        case .snow: "cloud.snow"
        case .windy: "wind"
        }
    }
}

@MainActor
struct WeatherSettings: View {
    let service: LocalWeatherService
    @State private var source: WeatherSource
    @State private var kind: WeatherKind
    @State private var status: String
    @State private var locating = false
    @State private var refreshing = false
    @State private var forget = false
    @State private var savedPlace: WeatherPlace?
    @State private var savedDevice: Bool

    init(service: LocalWeatherService) {
        self.service = service
        _source = State(initialValue: service.source)
        _kind = State(initialValue: service.manualCondition)
        _status = State(initialValue: service.lastStatusSummary)
        _savedPlace = State(initialValue: service.selectedPlace)
        _savedDevice = State(initialValue: service.hasSavedDeviceLocation)
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text(sourceName).font(.system(.title2, design: .serif, weight: .semibold))
                    if status != sourceName { Text(status).foregroundStyle(.secondary) }
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        DaylightReadout(date: context.date, location: service.lastKnownLocation)
                    }
                }.padding(.vertical, 6)
                if source.usesNetwork {
                    Button("Refresh weather") {
                        refreshing = true
                        Task {
                            await service.refreshNow()
                            refreshing = false
                        }
                    }.disabled(refreshing)
                }
            }
            Section {
                choice("Offline almanac", "calendar", source == .almanac) { service.useAlmanac() }
                choice("Choose a condition", kind.symbol, source == .manual) { service.useManual(kind) }
                if source == .manual {
                    Picker("Weather", selection: $kind) {
                        ForEach(WeatherKind.allCases, id: \.self) { weather in
                            Label(weather.title, systemImage: weather.symbol).tag(weather)
                        }
                    }.onChange(of: kind) { _, new in service.useManual(new) }
                }
            } header: { Text("Offline") } footer: {
                Text("The almanac changes with the seasons. A chosen condition stays until you change it.")
            }
            Section {
                if let place = savedPlace {
                    choice(place.label, "globe", source == .place) { service.usePlace(place) }
                }
                NavigationLink {
                    PlaceSearch(service: service) { place in
                        service.usePlace(place)
                        sync()
                    }
                } label: { Label("Find a city or town", systemImage: "magnifyingglass") }
                if savedDevice {
                    choice("Saved iPad area", "location", source == .device) { service.useSavedDeviceLocation() }
                }
                Button {
                    locating = true
                    Task {
                        _ = await service.requestOneTimeApproximateLocation()
                        locating = false
                        sync()
                    }
                } label: {
                    if locating { ProgressView("Finding your area…") }
                    else { Label(savedDevice ? "Update my area" : "Use my approximate location", systemImage: "location.circle") }
                }.disabled(locating)
            } header: { Text("Live weather") } footer: {
                Text("A city follows its own daylight and weather. The iPad checks your location only when you ask. Live updates send rounded coordinates to Open-Meteo over Wi-Fi. Night dimming follows this iPad’s clock.")
            }
            Section {
                if savedDevice || savedPlace != nil {
                    Button("Forget saved locations", role: .destructive) { forget = true }
                        .confirmationDialog("Forget both saved locations and return to the offline almanac?", isPresented: $forget, titleVisibility: .visible) {
                            Button("Forget locations", role: .destructive) {
                                service.forgetLocation()
                                sync()
                            }
                        }
                }
                Text("[Weather by Open-Meteo](https://open-meteo.com/) · [Places by GeoNames](https://www.geonames.org/)").font(.footnote)
            }
        }
        .navigationTitle("Sky & weather")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            sync()
            service.onStatusChanged = { value in status = value }
        }
        .onDisappear { service.onStatusChanged = nil }
    }

    private var sourceName: String {
        switch source {
        case .manual: kind.title
        case .device: "My area"
        case .place: savedPlace?.label ?? "Selected place"
        case .almanac: "Offline almanac"
        }
    }

    private func sync() {
        status = service.lastStatusSummary
        source = service.source
        savedPlace = service.selectedPlace
        savedDevice = service.hasSavedDeviceLocation
    }

    private func choice(_ title: String, _ icon: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            sync()
        } label: {
            HStack {
                Label(title, systemImage: icon).foregroundStyle(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").bold() }
            }.frame(minHeight: 34).contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct DaylightReadout: View {
    let date: Date
    let location: CoarseLocation

    var body: some View {
        let zone = TimeZone(secondsFromGMT: Int(location.utcOffsetSeconds)) ?? .current
        let stamp = PortraitTimestamp(unixSeconds: Int64(date.timeIntervalSince1970))
        let local = CivilDate(timestamp: stamp, utcOffsetSeconds: location.utcOffsetSeconds)
        let sky = OfflineAstronomy.evaluate(date: local, location: location)
        let clock = Date.FormatStyle(timeZone: zone).hour().minute()
        let start = date.addingTimeInterval(-Double(local.secondsOfDay))
        VStack(alignment: .leading, spacing: 8) {
            Text(date.formatted(clock.weekday())).font(.headline)
            if sky.sunriseMinutesFromMidnight == sky.sunsetMinutesFromMidnight {
                Text("Polar night")
            } else if sky.sunriseMinutesFromMidnight == 0 && sky.sunsetMinutesFromMidnight == 1439 {
                Text("Midnight sun")
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { sunTimes(sky, start, clock) }.fixedSize()
                    VStack(alignment: .leading) { sunTimes(sky, start, clock) }
                }
            }
        }.monospacedDigit().padding(.top, 6)
    }

    @ViewBuilder
    private func sunTimes(_ sky: SkySnapshot, _ start: Date, _ clock: Date.FormatStyle) -> some View {
        let rise = start.addingTimeInterval(Double(sky.sunriseMinutesFromMidnight * 60)).formatted(clock)
        let set = start.addingTimeInterval(Double(sky.sunsetMinutesFromMidnight * 60)).formatted(clock)
        Label(rise, systemImage: "sunrise").accessibilityLabel("Sunrise " + rise)
        Label(set, systemImage: "sunset").accessibilityLabel("Sunset " + set)
    }
}

@MainActor
private struct PlaceSearch: View {
    let service: LocalWeatherService
    let select: (WeatherPlace) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results = [WeatherPlace]()
    @State private var message: String?
    @State private var searching = false
    @State private var submitted = ""

    var body: some View {
        Form {
            Section {
                TextField("City or town", text: $query)
                    .submitLabel(.search)
                    .onSubmit { submit() }
                    .onChange(of: query) { _, _ in
                        submitted = ""
                        results = []
                        message = nil
                        searching = false
                    }
                Button("Search") { submit() }.disabled(term.count < 2 || searching)
            } footer: {
                Text("Search sends the place name to Open-Meteo over Wi-Fi. You can search without sharing this iPad’s location.")
            }
            if searching { ProgressView("Searching…") }
            if let message { Text(message) }
            ForEach(results) { place in
                Button {
                    select(place)
                    dismiss()
                } label: {
                    VStack(alignment: .leading) {
                        Text(place.label)
                        Text(place.timeZoneID.replacingOccurrences(of: "_", with: " ")).font(.caption).foregroundStyle(.secondary)
                    }.frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("Find a place")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: submitted) {
            let search = submitted
            guard !search.isEmpty else { return }
            defer { if submitted == search { searching = false } }
            do {
                let matches = try await service.searchPlaces(search)
                guard !Task.isCancelled, submitted == search else { return }
                results = matches
                if matches.isEmpty { message = "No matches. Try a nearby city or a different spelling." }
            } catch {
                guard !Task.isCancelled, submitted == search else { return }
                message = "Search unavailable. Check Wi-Fi and try again."
            }
            searching = false
            submitted = ""
        }
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func submit() {
        guard term.count >= 2, !searching else { return }
        guard term.count <= 120 else {
            message = "Enter a place name of up to 120 characters."
            return
        }
        message = nil
        results = []
        searching = true
        submitted = term
    }
}
