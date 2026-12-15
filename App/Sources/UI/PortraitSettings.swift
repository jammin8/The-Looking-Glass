import PortraitCore
import SwiftUI
import UniformTypeIdentifiers

private extension RoomStyleID {
    var title: String {
        switch self {
        case .candlelitWinterHall: "Candlelit Winter Hall"
        case .enchantedStoneHearth: "Stone Hearth"
        case .botanicalConservatory: "Botanical Conservatory"
        case .sunlitStorybookCottage: "Sunlit Cottage"
        }
    }

    var symbol: String {
        switch self {
        case .candlelitWinterHall: "chandelier"
        case .enchantedStoneHearth: "fireplace"
        case .botanicalConservatory: "leaf"
        case .sunlitStorybookCottage: "sun.max"
        }
    }
}

@MainActor
struct PortraitSettings: View {
    let session: PortraitSessionController
    let renderer: MetalPortraitRenderer?
    let setSound: (Bool) -> Void
    let orient: (FrameOrientationMode) -> Void
    let finish: (Bool) -> Void
    @State private var room: RoomStyleID
    @State private var season: HallSeasonMode
    @State private var orientation: FrameOrientationMode
    @State private var tier: SensorPrivacyTier
    @State private var dim: Bool
    @State private var glaze: Bool
    @State private var audio: Bool
    @State private var diagnostics: Bool
    @State private var importing = false
    @State private var restoring = false
    @State private var busy = false
    @State private var packageError: String?
    @State private var names: [String]

    init(session: PortraitSessionController, renderer: MetalPortraitRenderer?, diagnostics: Bool,
         sound: Bool, setSound: @escaping (Bool) -> Void, orient: @escaping (FrameOrientationMode) -> Void,
         finish: @escaping (Bool) -> Void) {
        self.session = session
        self.renderer = renderer
        self.setSound = setSound
        self.orient = orient
        self.finish = finish
        _room = State(initialValue: session.selectedRoomStyle)
        _season = State(initialValue: session.selectedSeasonMode)
        _orientation = State(initialValue: session.orientationMode)
        _tier = State(initialValue: session.savedSensorTier)
        _dim = State(initialValue: session.nightDimEnabled)
        _glaze = State(initialValue: renderer?.oilAtRest ?? true)
        _audio = State(initialValue: sound)
        _diagnostics = State(initialValue: diagnostics)
        _names = State(initialValue: renderer?.companionNames ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                if !session.hasCompletedOnboarding {
                    Text("Choose a room to begin. Hold the painting with two fingers to return here anytime.")
                        .font(.system(.body, design: .serif))
                        .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(RoomStyleID.allCases, id: \.self) { style in
                        Button {
                            room = style
                        } label: {
                            HStack {
                                Label(style.title, systemImage: style.symbol).foregroundStyle(.primary)
                                Spacer()
                                if style == room { Image(systemName: "checkmark").bold() }
                            }.frame(minHeight: 34).contentShape(Rectangle())
                        }.accessibilityAddTraits(style == room ? .isSelected : [])
                    }
                    if room == .candlelitWinterHall {
                        Picker("Season", selection: $season) {
                            Text("Automatic").tag(HallSeasonMode.autoCalendar)
                            Text("Winter").tag(HallSeasonMode.winterYule)
                            Text("Spring").tag(HallSeasonMode.springBlossom)
                            Text("Summer").tag(HallSeasonMode.summerGreen)
                            Text("Autumn").tag(HallSeasonMode.autumnHarvest)
                        }
                    }
                } header: { Text("Room").font(.system(.headline, design: .serif)).textCase(nil) }

                Section {
                    NavigationLink {
                        WeatherSettings(service: session.weatherService)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label("Sky & weather", systemImage: "cloud.sun")
                            TimelineView(.periodic(from: .now, by: 2)) { _ in
                                Text(weatherSummary).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 4)
                    }
                    Toggle("Ambient sound", isOn: $audio)
                    Toggle("Soften brushwork at rest", isOn: $glaze)
                }

                Section("Frame") {
                    Picker("Orientation", selection: $orientation) {
                        Text("Follow iPad").tag(FrameOrientationMode.autoFollowDevice)
                        Text("Landscape").tag(FrameOrientationMode.landscape4x3)
                        Text("Portrait").tag(FrameOrientationMode.portrait3x4)
                    }
                    Toggle("Dim at night", isOn: $dim)
                }
                Section {
                    Picker("Respond to", selection: $tier) {
                        Text("Touch only").tag(SensorPrivacyTier.tier0Touch)
                        Text("Touch and knocks").tag(SensorPrivacyTier.tier1AmbientAndKnock)
                        Text("Sound").tag(SensorPrivacyTier.tier2Microphone)
                        Text("Presence").tag(SensorPrivacyTier.tier3Camera)
                    }
                } header: { Text("Interaction & privacy") } footer: {
                    Text("Sound uses the microphone. Presence uses the front camera without the microphone. Both process signals on this iPad. Touch and knocks need neither.")
                }
                companionSection
                Section {
                    Button("Start with a welcome") { finish(true) }
                    Button("Preview light and check performance") { diagnostics = true }
                } footer: {
                    Text("To reopen settings, touch and hold the painting with two fingers. Double-tap with three fingers for diagnostics.")
                }
            }
            .disabled(busy)
            .navigationTitle(session.hasCompletedOnboarding ? "Portrait settings" : "The Looking Glass")
            .navigationDestination(isPresented: $diagnostics) { FrameDiagnostics(session: session, renderer: renderer) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(session.hasCompletedOnboarding ? "Done" : "Begin") { finish(false) }.disabled(busy)
                }
            }
            .onChange(of: room) { _, value in
                session.selectedRoomStyle = value
                renderer?.roomStyle = value
            }
            .onChange(of: season) { _, value in
                session.selectedSeasonMode = value
                renderer?.seasonMode = value
            }
            .onChange(of: orientation) { _, value in
                session.orientationMode = value
                orient(value)
            }
            .onChange(of: tier) { _, value in session.setSensorTier(value) }
            .onChange(of: dim) { _, value in session.nightDimEnabled = value }
            .onChange(of: audio) { _, value in setSound(value) }
            .onChange(of: glaze) { _, value in renderer?.oilAtRest = value }
        }
        .tint(Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.79, blue: 0.5, alpha: 1)
                : UIColor(red: 0.48, green: 0.235, blue: 0.095, alpha: 1)
        }))
        .interactiveDismissDisabled(busy || !session.hasCompletedOnboarding)
    }

    private var weatherSummary: String {
        let service = session.weatherService
        switch service.source {
        case .place: return [service.selectedPlace?.label, service.lastStatusSummary].compactMap { $0 }.joined(separator: " · ")
        case .device: return "My area · " + service.lastStatusSummary
        case .almanac: return service.lastStatusSummary
        case .manual: return service.manualCondition.title + " · Offline"
        }
    }

    private var companionSection: some View {
        Section("Companions") {
            Text(names.isEmpty ? "Thunder · Built-in painting" : names.joined(separator: ", "))
            if busy { ProgressView("Preparing artwork…") }
            if let packageError { Text(packageError).foregroundStyle(.red) }
            Button("Import from Files") { importing = true }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, .data]) { result in
                    switch result {
                    case .success(let url): install(url)
                    case .failure: packageError = "Couldn’t open this file. Try another package."
                    }
                }
            if !names.isEmpty {
                Button("Restore built-in artwork", role: .destructive) { restoring = true }
                    .confirmationDialog("Remove imported companions from this iPad? The source package stays in Files.", isPresented: $restoring, titleVisibility: .visible) {
                        Button("Restore artwork", role: .destructive) { install(nil) }
                    }
            }
        }.disabled(renderer == nil)
    }

    private func install(_ url: URL?) {
        guard !busy, let renderer else { return }
        busy = true
        packageError = nil
        Task {
            defer { busy = false }
            do {
                try await renderer.changeCompanions(from: url, reset: url == nil)
                names = renderer.companionNames
                if url != nil { room = .candlelitWinterHall }
            } catch {
                packageError = url == nil ? "Couldn’t restore the artwork. Try again." : "Choose an uncompressed .lppkg with six poses per companion."
            }
        }
    }
}
