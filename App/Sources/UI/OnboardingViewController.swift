import PortraitCore
import UIKit
import UniformTypeIdentifiers

@MainActor
final class OnboardingViewController: UIViewController {
    var onRoomSelected: ((RoomStyleID) -> Void)?
    var onOrientationSelected: ((FrameOrientationMode) -> Void)?
    var onTierChanged: ((SensorPrivacyTier) -> Void)?
    var onLocationUpdated: ((CoarseLocation) -> Void)?
    var onNightDimChanged: ((Bool) -> Void)?
    var onOpenDiagnostics: (() -> Void)?
    var onComplete: ((_ armGiftMode: Bool) -> Void)?

    private let weatherService: LocalWeatherService
    private var selectedRoom: RoomStyleID
    private var selectedOrientation: FrameOrientationMode
    private var selectedTier: SensorPrivacyTier
    private var nightDimEnabled: Bool
    private var currentPage = 0

    private let cardView = UIView()
    private let pageIndicator = UILabel()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let bodyStack = UIStackView()
    private let backButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let locationFactLabel = UILabel()
    private let packageStatusLabel = UILabel()

    private let parchment = UIColor(red: 0.95, green: 0.91, blue: 0.82, alpha: 0.96)
    private let inkUmber = UIColor(red: 0.14, green: 0.10, blue: 0.08, alpha: 1.0)
    private let mutedInk = UIColor(red: 0.34, green: 0.26, blue: 0.20, alpha: 1.0)
    private let antiqueGold = UIColor(red: 0.62, green: 0.44, blue: 0.18, alpha: 1.0)

    init(
        weatherService: LocalWeatherService,
        selectedRoom: RoomStyleID,
        selectedOrientation: FrameOrientationMode,
        selectedTier: SensorPrivacyTier,
        nightDimEnabled: Bool
    ) {
        self.weatherService = weatherService
        self.selectedRoom = selectedRoom
        self.selectedOrientation = selectedOrientation
        self.selectedTier = selectedTier
        self.nightDimEnabled = nightDimEnabled
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.38)
        setupLayout()
        renderPage()
    }

    private func setupLayout() {
        cardView.backgroundColor = parchment
        cardView.layer.cornerRadius = 20
        cardView.layer.borderWidth = 2
        cardView.layer.borderColor = antiqueGold.withAlphaComponent(0.65).cgColor
        cardView.layer.shadowColor = UIColor.black.cgColor
        cardView.layer.shadowOpacity = 0.45
        cardView.layer.shadowRadius = 24
        cardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cardView)

        pageIndicator.font = .italicSystemFont(ofSize: 13)
        pageIndicator.textColor = antiqueGold
        pageIndicator.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = UIFont(descriptor: UIFontDescriptor.preferredFontDescriptor(withTextStyle: .title2).withDesign(.serif) ?? UIFontDescriptor(), size: 24)
        titleLabel.textColor = inkUmber
        titleLabel.numberOfLines = 0
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 14)
        subtitleLabel.textColor = mutedInk
        subtitleLabel.numberOfLines = 0
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        bodyStack.axis = .vertical
        bodyStack.spacing = 12
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

        backButton.setTitle("← Back", for: .normal)
        backButton.tintColor = mutedInk
        backButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        backButton.addTarget(self, action: #selector(goBack), for: .touchUpInside)

        var nextConfig = UIButton.Configuration.filled()
        nextConfig.baseBackgroundColor = inkUmber
        nextConfig.baseForegroundColor = parchment
        nextConfig.cornerStyle = .medium
        nextConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        nextButton.configuration = nextConfig
        nextButton.addTarget(self, action: #selector(goNext), for: .touchUpInside)

        let navRow = UIStackView(arrangedSubviews: [backButton, UIView(), nextButton])
        navRow.axis = .horizontal
        navRow.alignment = .center
        navRow.translatesAutoresizingMaskIntoConstraints = false

        for sub in [pageIndicator, titleLabel, subtitleLabel, bodyStack, navRow] {
            cardView.addSubview(sub)
        }

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            cardView.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
            cardView.widthAnchor.constraint(equalToConstant: 560).withPriority(.defaultHigh),
            cardView.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.86),

            pageIndicator.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 22),
            pageIndicator.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 28),

            titleLabel.topAnchor.constraint(equalTo: pageIndicator.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 28),
            titleLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -28),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 28),
            subtitleLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -28),

            bodyStack.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 18),
            bodyStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 28),
            bodyStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -28),

            navRow.topAnchor.constraint(equalTo: bodyStack.bottomAnchor, constant: 22),
            navRow.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 28),
            navRow.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -28),
            navRow.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -22)
        ])
    }

    private func renderPage() {
        for v in bodyStack.arrangedSubviews {
            bodyStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        pageIndicator.text = "Page \(currentPage + 1) of 4 · The Looking Glass"
        backButton.isHidden = (currentPage == 0)

        switch currentPage {
        case 0:
            titleLabel.text = "Choose Your Sanctuary"
            subtitleLabel.text = "Pick the painted room where the companions live. You can see it change live behind this page—and switch anytime."
            nextButton.setTitle("Next: Sky & Weather →", for: .normal)
            buildRoomPickerPage()
        case 1:
            titleLabel.text = "Where Does This Painting Hang?"
            subtitleLabel.text = "Optional one-time approximate location aligns sunrise, sunset, moon phase, and live Wi-Fi weather with the real sky outside."
            nextButton.setTitle("Next: Living Reactions →", for: .normal)
            buildLocationPage()
        case 2:
            titleLabel.text = "Shall the Dogs Notice You?"
            subtitleLabel.text = "Every sensor runs strictly on-device with zero recording or uploads. Everything works beautifully even with all sensors off."
            nextButton.setTitle("Next: Companions & Night →", for: .normal)
            buildSensorsPage()
        default:
            titleLabel.text = "Ready to Frame"
            subtitleLabel.text = "Check a portrait package (.lppkg) while using the built-in companions. Reopen settings anytime with five 2-finger taps in a row."
            nextButton.setTitle("Enter the Painting", for: .normal)
            buildFinishPage()
        }
    }

    private func buildRoomPickerPage() {
        for room in RoomDefinition.builtInRooms {
            let isSelected = (room.style == selectedRoom)
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.bordered()
            cfg.title = (isSelected ? "✦ " : "○ ") + room.title
            cfg.subtitle = room.subtitle
            cfg.baseForegroundColor = inkUmber
            cfg.baseBackgroundColor = isSelected ? antiqueGold.withAlphaComponent(0.22) : UIColor.white.withAlphaComponent(0.45)
            cfg.titleAlignment = .leading
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
            btn.configuration = cfg
            btn.contentHorizontalAlignment = .leading
            btn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.selectedRoom = room.style
                self.onRoomSelected?(room.style)
                self.renderPage()
            }, for: .touchUpInside)
            bodyStack.addArrangedSubview(btn)
        }

        let orientLabel = UILabel()
        orientLabel.text = "Frame Layout Orientation"
        orientLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        orientLabel.textColor = mutedInk
        bodyStack.addArrangedSubview(orientLabel)

        let orientSeg = UISegmentedControl(items: ["Auto", "Landscape 4:3", "Portrait 3:4"])
        switch selectedOrientation {
        case .autoFollowDevice: orientSeg.selectedSegmentIndex = 0
        case .landscape4x3: orientSeg.selectedSegmentIndex = 1
        case .portrait3x4: orientSeg.selectedSegmentIndex = 2
        }
        orientSeg.addAction(UIAction { [weak self, weak orientSeg] _ in
            guard let self, let orientSeg else { return }
            let modes: [FrameOrientationMode] = [.autoFollowDevice, .landscape4x3, .portrait3x4]
            let picked = modes[min(orientSeg.selectedSegmentIndex, modes.count - 1)]
            self.selectedOrientation = picked
            self.onOrientationSelected?(picked)
        }, for: .valueChanged)
        bodyStack.addArrangedSubview(orientSeg)
    }

    private func buildLocationPage() {
        let locBtn = UIButton(type: .system)
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Use Approximate Location (One-Time)"
        cfg.baseBackgroundColor = antiqueGold
        cfg.baseForegroundColor = .white
        locBtn.configuration = cfg
        locBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.locationFactLabel.text = "Checking approximate sky coordinates..."
            Task { @MainActor in
                if let loc = await self.weatherService.requestOneTimeApproximateLocation() {
                    self.onLocationUpdated?(loc)
                    self.refreshSkyFact(for: loc)
                } else {
                    self.locationFactLabel.text = self.weatherService.lastStatusSummary
                }
            }
        }, for: .touchUpInside)
        bodyStack.addArrangedSubview(locBtn)

        let presets: [(String, Double, Double)] = [
            ("US Midwest (41.9° N)", 41.9, -87.6),
            ("US East (40.7° N)", 40.7, -74.0),
            ("US West (45.5° N)", 45.5, -122.7),
            ("English Countryside (51.5° N)", 51.5, -1.2)
        ]
        let presetRow = UIStackView()
        presetRow.axis = .horizontal
        presetRow.distribution = .fillEqually
        presetRow.spacing = 8
        for (name, lat, lon) in presets {
            let b = UIButton(type: .system)
            var c = UIButton.Configuration.bordered()
            c.title = name.components(separatedBy: " (").first
            c.baseForegroundColor = inkUmber
            b.configuration = c
            b.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.weatherService.setManualCity(latitude: lat, longitude: lon, label: name)
                let loc = self.weatherService.lastKnownLocation
                self.onLocationUpdated?(loc)
                self.refreshSkyFact(for: loc)
            }, for: .touchUpInside)
            presetRow.addArrangedSubview(b)
        }
        bodyStack.addArrangedSubview(presetRow)

        locationFactLabel.font = .italicSystemFont(ofSize: 14)
        locationFactLabel.textColor = inkUmber
        locationFactLabel.numberOfLines = 0
        refreshSkyFact(for: weatherService.lastKnownLocation)
        bodyStack.addArrangedSubview(locationFactLabel)
    }

    private func refreshSkyFact(for location: CoarseLocation) {
        let now = PortraitTimestamp(unixSeconds: Int64(Date().timeIntervalSince1970))
        let date = CivilDate(timestamp: now, utcOffsetSeconds: location.utcOffsetSeconds)
        let sky = OfflineAstronomy.evaluate(date: date, location: location)
        let srH = sky.sunriseMinutesFromMidnight / 60
        let srM = sky.sunriseMinutesFromMidnight % 60
        let ssH = sky.sunsetMinutesFromMidnight / 60
        let ssM = sky.sunsetMinutesFromMidnight % 60
        locationFactLabel.text = String(
            format: "Today's window sky: sunrise %02d:%02d · sunset %02d:%02d (%@)",
            srH, srM, ssH, ssM, weatherService.lastStatusSummary
        )
    }

    private func buildSensorsPage() {
        let rows: [(SensorPrivacyTier, String, String)] = [
            (.tier0Touch, "Touch Only (Zero Indicators)", "Companions respond gently to taps. No permissions or OS dots."),
            (.tier1AmbientAndKnock, "Touch + Frame Knock (Zero Indicators)", "Adds subtle reaction to knocking on the wooden frame. Still zero OS dots."),
            (.tier2Microphone, "Sound Transients (Orange OS Dot)", "Opt-in local clap/knock detection. Never records or uploads audio."),
            (.tier3Camera, "Camera Presence & Room Lights (Green OS Dot)", "Camera only, without microphone access. Shows Apple's green dot on screen.")
        ]

        for (tier, title, desc) in rows {
            let isSelected = (tier == selectedTier)
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.bordered()
            cfg.title = (isSelected ? "✦ " : "○ ") + title
            cfg.subtitle = desc
            cfg.baseForegroundColor = inkUmber
            cfg.baseBackgroundColor = isSelected ? antiqueGold.withAlphaComponent(0.22) : UIColor.white.withAlphaComponent(0.45)
            cfg.titleAlignment = .leading
            btn.configuration = cfg
            btn.contentHorizontalAlignment = .leading
            btn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.selectedTier = tier
                self.onTierChanged?(tier)
                self.renderPage()
            }, for: .touchUpInside)
            bodyStack.addArrangedSubview(btn)
        }
    }

    private func buildFinishPage() {
        let dimSwitch = UISwitch()
        dimSwitch.isOn = nightDimEnabled
        dimSwitch.onTintColor = antiqueGold
        dimSwitch.addAction(UIAction { [weak self, weak dimSwitch] _ in
            guard let self, let dimSwitch else { return }
            self.nightDimEnabled = dimSwitch.isOn
            self.onNightDimChanged?(dimSwitch.isOn)
        }, for: .valueChanged)

        let dimLabel = UILabel()
        dimLabel.text = "Near-off overnight dim (00:00–06:00, saves backlight)"
        dimLabel.font = .systemFont(ofSize: 14, weight: .medium)
        dimLabel.textColor = inkUmber

        let dimRow = UIStackView(arrangedSubviews: [dimLabel, UIView(), dimSwitch])
        dimRow.axis = .horizontal
        dimRow.alignment = .center
        bodyStack.addArrangedSubview(dimRow)

        let importBtn = UIButton(type: .system)
        var impCfg = UIButton.Configuration.bordered()
        impCfg.title = "Check Portrait Package (.lppkg)"
        impCfg.baseForegroundColor = inkUmber
        importBtn.configuration = impCfg
        importBtn.addAction(UIAction { [weak self] _ in
            self?.presentPackagePicker()
        }, for: .touchUpInside)
        bodyStack.addArrangedSubview(importBtn)

        packageStatusLabel.font = .italicSystemFont(ofSize: 13)
        packageStatusLabel.textColor = mutedInk
        packageStatusLabel.text = "The built-in companions stay active after a package check."
        packageStatusLabel.numberOfLines = 0
        bodyStack.addArrangedSubview(packageStatusLabel)

        let giftBtn = UIButton(type: .system)
        var gCfg = UIButton.Configuration.borderedProminent()
        gCfg.title = "Arm Gift Mode (First Meeting Greeting)"
        gCfg.baseBackgroundColor = antiqueGold
        gCfg.baseForegroundColor = .white
        giftBtn.configuration = gCfg
        giftBtn.addAction(UIAction { [weak self] _ in
            self?.dismiss(animated: true) {
                self?.onComplete?(true)
            }
        }, for: .touchUpInside)
        bodyStack.addArrangedSubview(giftBtn)

        let diagBtn = UIButton(type: .system)
        diagBtn.setTitle("Live Time Preview & Hardware Diagnostics", for: .normal)
        diagBtn.tintColor = mutedInk
        diagBtn.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        diagBtn.addAction(UIAction { [weak self] _ in
            self?.dismiss(animated: true) {
                self?.onOpenDiagnostics?()
            }
        }, for: .touchUpInside)
        bodyStack.addArrangedSubview(diagBtn)
    }

    private func presentPackagePicker() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip, .data])
        picker.delegate = self
        present(picker, animated: true)
    }

    @objc private func goBack() {
        guard currentPage > 0 else { return }
        currentPage -= 1
        renderPage()
    }

    @objc private func goNext() {
        if currentPage < 3 {
            currentPage += 1
            renderPage()
        } else {
            dismiss(animated: true) { [weak self] in
                self?.onComplete?(false)
            }
        }
    }
}

extension OnboardingViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        packageStatusLabel.text = "Checking package…"
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize,
                          size > 0, size <= PackageValidator.maxTotalBytes else {
                        return "Choose a nonempty portrait package within the size limit."
                    }
                    let data = try Data(contentsOf: url, options: .alwaysMapped)
                    let entries = try PackageValidator.inspectStoreOnlyZip(data)
                    guard let entry = entries.first(where: { $0.path == "manifest.json" }),
                          entry.byteLength <= 1_048_576 else { return "Missing or oversized manifest." }
                    let json = data.subdata(in: entry.dataOffset..<(entry.dataOffset + entry.byteLength))
                    let manifest = try JSONDecoder().decode(PortraitPackageManifest.self, from: json)
                    try PackageValidator.validateManifest(manifest, presentPaths: Set(entries.map(\.path)))
                    return "Manifest and file list checked. Built-in companions remain active."
                } catch {
                    return "Could not validate this portrait package."
                }
            }.value
            self?.packageStatusLabel.text = result
        }
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
