import PortraitCore
import QuartzCore
import UIKit

final class MetalCanvasView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
}

@MainActor
final class PortraitViewController: UIViewController {
    private let canvasView = MetalCanvasView()
    private let session = PortraitSessionController()
    private var renderer: MetalPortraitRenderer?
    private var displayLink: CADisplayLink?
    private let launchMediaTime = CACurrentMediaTime()

    private var maintenancePanel: UIVisualEffectView?
    private var diagnosticsLabel: UILabel?
    private var roomControl: UISegmentedControl?
    private var seasonControl: UISegmentedControl?
    private var orientationControl: UISegmentedControl?
    private var tierControl: UISegmentedControl?
    private var cardsControl: UISegmentedControl?
    private var timeSlider: UISlider?
    private let ambientAudio = AmbientRoomAudioEngine()
    private static let ambientAudioKey = "lp.ambientAudioEnabled"
    private var lastDiagnosticsRefresh = -1.0
    private var isMaintenanceVisible = false
    private var hasPresentedInitialOnboarding = false
    private var twoFingerTapTimes: [CFTimeInterval] = []

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        switch session.orientationMode {
        case .autoFollowDevice: return .all
        case .landscape4x3: return .landscape
        case .portrait3x4: return [.portrait, .portraitUpsideDown]
        }
    }

    private var activeScreen: UIScreen? {
        view.window?.windowScene?.screen
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        ambientAudio.isEnabled = UserDefaults.standard.bool(forKey: Self.ambientAudioKey)

        canvasView.frame = view.bounds
        canvasView.contentScaleFactor = traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0
        view.addSubview(canvasView)

        if let renderer = MetalPortraitRenderer() {
            renderer.configureLayer(canvasView.metalLayer)
            renderer.roomStyle = session.selectedRoomStyle
            renderer.seasonMode = session.selectedSeasonMode
            self.renderer = renderer
            renderer.onFrameCompleted = { [weak self] in self?.session.recordCompletedFrame() }
            Task {
                do {
                    try await renderer.changeCompanions()
                } catch {
                    print("[LookingGlass] Using bundled artwork after library recovery")
                }
            }
            session.onDogCue = { [weak renderer] cue in renderer?.pendingDogCue = cue }
            session.onSoftRebuildRequested = { [weak renderer] in
                renderer?.rebuildCaches()
            }
        } else {
            let errLabel = UILabel()
            errLabel.text = "Living Portrait Metal Error:\n\(MetalPortraitRenderer.lastInitError ?? "Unknown renderer initialization failure")"
            errLabel.textColor = .white
            errLabel.numberOfLines = 0
            errLabel.textAlignment = .center
            errLabel.font = .monospacedSystemFont(ofSize: 15, weight: .medium)
            errLabel.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(errLabel)
            NSLayoutConstraint.activate([
                errLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                errLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                errLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
                errLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32)
            ])
        }

        setupGestures()
        buildMaintenanceOverlay()

        session.start(screen: activeScreen)
        startDisplayLoop()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if session.orientationMode != .autoFollowDevice {
            requestOrientation(session.orientationMode)
        }
        if !session.hasCompletedOnboarding && !hasPresentedInitialOnboarding {
            hasPresentedInitialOnboarding = true
            presentOnboarding()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let scale = activeScreen?.nativeScale ?? (traitCollection.displayScale > 0 ? traitCollection.displayScale : 2.0)
        let bounds = view.bounds
        let turns = session.orientationMode.canvasQuarterTurns(width: Double(bounds.width), height: Double(bounds.height))
        let size = turns == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        canvasView.bounds = CGRect(origin: .zero, size: size)
        canvasView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        canvasView.transform = CGAffineTransform(rotationAngle: CGFloat(turns) * .pi / 2)
        canvasView.contentScaleFactor = scale
        canvasView.metalLayer.contentsScale = scale
        canvasView.metalLayer.drawableSize = CGSize(
            width: size.width * scale,
            height: size.height * scale
        )
    }

    func handleSceneDidBecomeActive() {
        session.handleDidBecomeActive(screen: activeScreen)
        ambientAudio.setSuspended(false)
        displayLink?.isPaused = false
    }

    func handleSceneWillResignActive() {
        displayLink?.isPaused = true
        session.handleWillResignOrBackground()
    }

    func handleSceneDidEnterBackground() {
        displayLink?.isPaused = true
        ambientAudio.setSuspended(true)
        session.sensors.stopAll()
        session.handleWillResignOrBackground()
    }

    func handleSceneDidDisconnect() {
        displayLink?.invalidate()
        displayLink = nil
        ambientAudio.setSuspended(true)
        session.sensors.stopAll()
        session.handleWillResignOrBackground()
    }

    private func startDisplayLoop() {
        let link = CADisplayLink(target: self, selector: #selector(onDisplayLink(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 15)
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    @objc private func onDisplayLink(_ link: CADisplayLink) {
        #if LG_PROFILE
        let began = FrameBenchmark.shared.begin(renderer)
        defer { FrameBenchmark.shared.end(began) }
        #endif
        let snapshot = session.stepIfNeeded(screen: activeScreen, visibleMotion: renderer?.hallMotion)
        let target = Float(max(6, min(30, snapshot.targetFPS)))
        if link.preferredFrameRateRange.preferred != target {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: max(6, target - 2), maximum: target, preferred: target)
        }

        let elapsed = CACurrentMediaTime() - launchMediaTime
        renderer?.showingControls = isMaintenanceVisible || presentedViewController != nil
        renderer?.displayWhitePoint = session.displayWhitePoint
        if ambientAudio.isEnabled {
            let audioSnapshot = session.liveAudioSnapshot ?? snapshot
            let w = audioSnapshot.weather
            let season = session.selectedSeasonMode.resolvedSeason(
                at: session.liveTime, utcOffsetSeconds: session.weatherService.lastKnownLocation.utcOffsetSeconds,
                northernHemisphere: session.weatherService.lastKnownLocation.latitudeDegrees >= 0
            )
            let unlit = session.selectedRoomStyle == .candlelitWinterHall && season == .summerGreen
            let rain: Float = (w.kind == .rain || w.kind == .drizzle) ? Float(w.intensity) : 0
            ambientAudio.update(
                hearthFire: unlit ? 0 : Float(audioSnapshot.lighting.hearthFire),
                rainIntensity: rain,
                isNightDimWindow: audioSnapshot.lighting.isNightDimWindow
            )
        }
        renderer?.draw(into: canvasView.metalLayer, snapshot: snapshot, liveTime: session.liveTime,
                       simLocation: session.weatherService.lastKnownLocation, elapsedSeconds: elapsed)

        if isMaintenanceVisible && elapsed - lastDiagnosticsRefresh >= 0.5 {
            lastDiagnosticsRefresh = elapsed
            refreshDiagnosticsText()
        }
    }

    private func setupGestures() {
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handlePaintingTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.numberOfTouchesRequired = 1
        canvasView.addGestureRecognizer(singleTap)

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerSettingsTap))
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2
        view.addGestureRecognizer(twoFingerTap)

        let maintenanceTap = UITapGestureRecognizer(target: self, action: #selector(toggleMaintenanceOverlay))
        maintenanceTap.numberOfTapsRequired = 2
        maintenanceTap.numberOfTouchesRequired = 3
        view.addGestureRecognizer(maintenanceTap)
    }

    @objc private func handleTwoFingerSettingsTap() {
        guard presentedViewController == nil else { return }
        let now = CACurrentMediaTime()
        twoFingerTapTimes.append(now)
        twoFingerTapTimes.removeAll { now - $0 > 3.5 }
        if twoFingerTapTimes.count >= 5 {
            twoFingerTapTimes.removeAll()
            presentOnboarding()
        }
    }

    @objc private func handlePaintingTap(_ gesture: UITapGestureRecognizer) {
        guard !isMaintenanceVisible else { return }
        let pt = gesture.location(in: canvasView)
        let normX = max(0.0, min(1.0, Double(pt.x / max(1, canvasView.bounds.width))))
        let normYTopDown = max(0.0, min(1.0, Double(pt.y / max(1, canvasView.bounds.height))))
        session.handleTouchTap(normalizedX: normX)
        renderer?.handleTapToRoam(normalizedX: normX, normalizedYBottomUp: 1.0 - normYTopDown)
    }

    @objc private func toggleMaintenanceOverlay() {
        isMaintenanceVisible.toggle()
        if !isMaintenanceVisible {
            timeSlider?.value = 0
            session.previewHourOffset = 0
        }
        maintenancePanel?.isHidden = !isMaintenanceVisible
        if isMaintenanceVisible {
            refreshDiagnosticsText()
        }
    }

    @objc private func presentOnboarding() {
        if isMaintenanceVisible {
            toggleMaintenanceOverlay()
        }
        let onboarding = OnboardingViewController(
            weatherService: session.weatherService,
            selectedRoom: session.selectedRoomStyle,
            selectedOrientation: session.orientationMode,
            selectedTier: session.savedSensorTier,
            nightDimEnabled: session.nightDimEnabled
        )
        onboarding.portraitRenderer = renderer
        onboarding.onRoomSelected = { [weak self] style in
            guard let self else { return }
            self.session.selectedRoomStyle = style
            self.renderer?.roomStyle = style
            self.roomControl?.selectedSegmentIndex = RoomStyleID.allCases.firstIndex(of: style) ?? 0
        }
        onboarding.onOrientationSelected = { [weak self] mode in
            guard let self else { return }
            self.applyOrientationMode(mode)
        }
        onboarding.onTierChanged = { [weak self] tier in
            guard let self else { return }
            self.session.setSensorTier(tier)
            self.tierControl?.selectedSegmentIndex = tier.rawValue
        }
        onboarding.onLocationUpdated = { [weak self] loc in
            self?.session.updateLocation(loc)
        }
        onboarding.onNightDimChanged = { [weak self] enabled in
            self?.session.nightDimEnabled = enabled
        }
        onboarding.onOpenDiagnostics = { [weak self] in
            guard let self else { return }
            if !self.isMaintenanceVisible {
                self.toggleMaintenanceOverlay()
            }
        }
        onboarding.onComplete = { [weak self] armGift in
            guard let self else { return }
            self.session.hasCompletedOnboarding = true
            if armGift {
                self.session.armGiftModeFirstMeeting()
                self.renderer?.pendingDogCue = .warmFamiliar
                self.renderer?.welcomeViewer()
            }
        }
        present(onboarding, animated: true)
    }

    private func buildMaintenanceOverlay() {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterialDark))
        blur.layer.cornerRadius = 16
        blur.clipsToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.isHidden = true

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let header = UILabel()
        header.text = "The Looking Glass  ·  Owner controls"
        header.font = .boldSystemFont(ofSize: 16)
        header.textColor = .white

        let info = UILabel()
        info.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        info.textColor = UIColor(white: 0.92, alpha: 1.0)
        info.numberOfLines = 0
        self.diagnosticsLabel = info

        let roomSeg = UISegmentedControl(items: ["Hearth", "Conservatory", "Cottage", "Winter"])
        roomSeg.selectedSegmentIndex = RoomStyleID.allCases.firstIndex(of: session.selectedRoomStyle) ?? 0
        roomSeg.addTarget(self, action: #selector(onRoomChanged(_:)), for: .valueChanged)
        self.roomControl = roomSeg

        let seasonSeg = UISegmentedControl(items: ["Auto", "Winter", "Spring", "Summer", "Autumn"])
        seasonSeg.selectedSegmentIndex = HallSeasonMode.allCases.firstIndex(of: session.selectedSeasonMode) ?? 0
        seasonSeg.addTarget(self, action: #selector(onSeasonChanged(_:)), for: .valueChanged)
        self.seasonControl = seasonSeg

        let orientSeg = UISegmentedControl(items: ["Auto", "Landscape", "Portrait"])
        orientSeg.selectedSegmentIndex = {
            switch session.orientationMode {
            case .autoFollowDevice: return 0
            case .landscape4x3: return 1
            case .portrait3x4: return 2
            }
        }()
        orientSeg.addTarget(self, action: #selector(onOrientationChanged(_:)), for: .valueChanged)
        self.orientationControl = orientSeg

        let tierSeg = UISegmentedControl(items: ["Touch", "Knock", "Mic", "Camera"])
        tierSeg.selectedSegmentIndex = session.savedSensorTier.rawValue
        tierSeg.addTarget(self, action: #selector(onTierChanged(_:)), for: .valueChanged)
        self.tierControl = tierSeg

        let cardsSeg = UISegmentedControl(items: ["No brushwork", "Light", "Dense"])
        cardsSeg.selectedSegmentIndex = 0
        cardsSeg.addTarget(self, action: #selector(onCardsChanged(_:)), for: .valueChanged)
        self.cardsControl = cardsSeg

        let slider = UISlider()
        slider.minimumValue = -12
        slider.maximumValue = 12
        slider.value = 0
        slider.addTarget(self, action: #selector(onTimeOffsetChanged(_:)), for: .valueChanged)
        self.timeSlider = slider

        let audioRow = UIStackView()
        audioRow.axis = .horizontal
        audioRow.spacing = 12
        let audioLabel = UILabel()
        audioLabel.text = "Hearth crackle & rain sound (muted overnight)"
        audioLabel.textColor = .white
        audioLabel.font = .systemFont(ofSize: 14)
        let audioSwitch = UISwitch()
        audioSwitch.isOn = ambientAudio.isEnabled
        audioSwitch.addTarget(self, action: #selector(onAmbientAudioChanged(_:)), for: .valueChanged)
        audioRow.addArrangedSubview(audioLabel)
        audioRow.addArrangedSubview(audioSwitch)

        let onboardingBtn = UIButton(type: .system)
        onboardingBtn.setTitle("Rooms, companions and permissions", for: .normal)
        onboardingBtn.addTarget(self, action: #selector(presentOnboarding), for: .touchUpInside)

        let roamBtn = UIButton(type: .system)
        roamBtn.setTitle("Call the dog to a new spot", for: .normal)
        roamBtn.addTarget(self, action: #selector(onRoamNext), for: .touchUpInside)

        let previewBtn = UIButton(type: .system)
        previewBtn.setTitle("Preview the visiting light", for: .normal)
        previewBtn.addTarget(self, action: #selector(onPreviewRare), for: .touchUpInside)

        let closeBtn = UIButton(type: .system)
        closeBtn.setTitle("Return to the painting", for: .normal)
        closeBtn.addTarget(self, action: #selector(toggleMaintenanceOverlay), for: .touchUpInside)

        for v: UIView in [header, info, roomSeg, seasonSeg, orientSeg, tierSeg, cardsSeg, slider, audioRow, onboardingBtn, roamBtn, previewBtn, closeBtn] {
            stack.addArrangedSubview(v)
        }

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(scroll)
        scroll.addSubview(stack)
        view.addSubview(blur)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            blur.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            blur.widthAnchor.constraint(equalToConstant: 490).withPriority(.defaultHigh),
            blur.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            blur.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            scroll.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 16),
            scroll.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -16),
            scroll.heightAnchor.constraint(equalTo: stack.heightAnchor).withPriority(.defaultLow),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])

        self.maintenancePanel = blur
    }

    @objc private func onAmbientAudioChanged(_ sender: UISwitch) {
        UserDefaults.standard.set(sender.isOn, forKey: Self.ambientAudioKey)
        ambientAudio.isEnabled = sender.isOn
    }

    @objc private func onRoomChanged(_ sender: UISegmentedControl) {
        let all = RoomStyleID.allCases
        let style = all[min(max(0, sender.selectedSegmentIndex), all.count - 1)]
        session.selectedRoomStyle = style
        renderer?.roomStyle = style
        refreshDiagnosticsText()
    }

    @objc private func onSeasonChanged(_ sender: UISegmentedControl) {
        let all = HallSeasonMode.allCases
        let mode = all[min(max(0, sender.selectedSegmentIndex), all.count - 1)]
        session.selectedSeasonMode = mode
        renderer?.seasonMode = mode
        refreshDiagnosticsText()
    }

    @objc private func onOrientationChanged(_ sender: UISegmentedControl) {
        let modes: [FrameOrientationMode] = [.autoFollowDevice, .landscape4x3, .portrait3x4]
        applyOrientationMode(modes[min(sender.selectedSegmentIndex, modes.count - 1)])
        refreshDiagnosticsText()
    }

    private func applyOrientationMode(_ mode: FrameOrientationMode) {
        session.orientationMode = mode
        orientationControl?.selectedSegmentIndex = {
            switch mode {
            case .autoFollowDevice: return 0
            case .landscape4x3: return 1
            case .portrait3x4: return 2
            }
        }()
        requestOrientation(mode)
    }

    private func requestOrientation(_ mode: FrameOrientationMode) {
        view.setNeedsLayout()
        setNeedsUpdateOfSupportedInterfaceOrientations()
        if let windowScene = view.window?.windowScene {
            let mask: UIInterfaceOrientationMask = switch mode {
            case .autoFollowDevice: .all
            case .landscape4x3: .landscape
            case .portrait3x4: .portrait
            }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
    }

    @objc private func onTierChanged(_ sender: UISegmentedControl) {
        let tier = SensorPrivacyTier(rawValue: sender.selectedSegmentIndex) ?? .tier1AmbientAndKnock
        session.setSensorTier(tier)
        refreshDiagnosticsText()
    }

    @objc private func onCardsChanged(_ sender: UISegmentedControl) {
        let counts = [0, 1800, 3000]
        renderer?.cardsPerDog = counts[min(sender.selectedSegmentIndex, counts.count - 1)]
        refreshDiagnosticsText()
    }

    @objc private func onTimeOffsetChanged(_ sender: UISlider) {
        session.previewHourOffset = Double(sender.value)
        refreshDiagnosticsText()
    }

    @objc private func onRoamNext() {
        renderer?.triggerNextRoamZone()
        refreshDiagnosticsText()
    }

    @objc private func onPreviewRare() {
        session.triggerRarePreview()
        refreshDiagnosticsText()
    }

    private func refreshDiagnosticsText() {
        guard let renderer else { return }
        let diag = session.makeDiagnostics(rendererTelemetry: renderer.telemetry)
        let evText = diag.sensor.lastBrightnessValueEV.map { String(format: "%.2f EV", $0) } ?? "n/a"
        let renderMode = diag.renderer.has3DRoaming ? "1:1 3D Hall (\(diag.renderer.roamingZone), \(diag.renderer.activeSeason.rawValue))" : (diag.renderer.usingBakedRoomTextures ? "Oil Painting 2K" : "Procedural Fallback")
        diagnosticsLabel?.text = """
        Canvas: \(Int(diag.renderer.drawableSize.width))x\(Int(diag.renderer.drawableSize.height)) | Mode: \(renderMode)
        Frame: CPU \(String(format: "%.2f", diag.renderer.rollingFrameMs))ms | GPU \(String(format: "%.2f", diag.renderer.rollingGPUMs))ms | Target: \(diag.renderer.targetFPS) FPS | Cards: \(diag.renderer.activeCardCount)
        RAM: \(String(format: "%.1f", diag.residentMemoryMiB)) MiB | Thermal: \(diag.thermalState) | Power: \(diag.sensor.isOnExternalPower ? "AC" : "Battery")
        Phase: \(diag.worldSnapshot.sky.dayPhase.rawValue) | Weather: \(diag.worldSnapshot.weather.kind.rawValue) (\(diag.weatherStatus))
        ScreenBright: \(String(format: "%.2f", diag.sensor.lastScreenBrightness)) | Mic: \(diag.sensor.microphoneActive ? "on" : "off") | Cam: \(diag.sensor.cameraFormatSummary) | EXIF: \(evText)
        \(session.soakSummary)
        """
    }
}
