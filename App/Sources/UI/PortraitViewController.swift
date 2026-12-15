import PortraitCore
import QuartzCore
import UIKit
import SwiftUI

final class MetalCanvasView: UIView {
    var openSettings: (() -> Void)?
    override func accessibilityActivate() -> Bool {
        openSettings?()
        return true
    }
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

    private let ambientAudio = AmbientRoomAudioEngine()
    private static let ambientAudioKey = "lp.ambientAudioEnabled"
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
        canvasView.isAccessibilityElement = true
        canvasView.accessibilityLabel = "Living portrait"
        canvasView.accessibilityHint = "Double-tap to open portrait settings."
        canvasView.accessibilityTraits = .button
        canvasView.openSettings = { [weak self] in self?.presentSettings() }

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
            presentSettings()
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
        renderer?.showingControls = presentedViewController != nil
        renderer?.displayWhitePoint = session.displayWhitePoint
        if ambientAudio.isEnabled {
            let audioSnapshot = session.liveAudioSnapshot ?? snapshot
            let w = audioSnapshot.weather
            let season = session.selectedSeasonMode.resolvedSeason(
                at: session.liveTime, utcOffsetSeconds: session.weatherService.lastKnownLocation.utcOffsetSeconds,
                northernHemisphere: session.weatherService.lastKnownLocation.latitudeDegrees >= 0
            )
            let hasFire = session.selectedRoomStyle == .enchantedStoneHearth
                || (session.selectedRoomStyle == .candlelitWinterHall && season != .summerGreen)
            let rain: Float = (w.kind == .rain || w.kind == .drizzle) ? Float(w.intensity) : 0
            ambientAudio.update(
                hearthFire: hasFire ? Float(audioSnapshot.lighting.hearthFire) : 0,
                rainIntensity: rain,
                isNightDimWindow: audioSnapshot.lighting.isNightDimWindow
            )
        }
        renderer?.draw(into: canvasView.metalLayer, snapshot: snapshot, liveTime: session.liveTime,
                       simLocation: session.weatherService.lastKnownLocation, elapsedSeconds: elapsed,
                       displayTimestamp: link.timestamp)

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

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(openSettingsOnHold(_:)))
        hold.numberOfTouchesRequired = 2
        hold.minimumPressDuration = 1.2
        canvasView.addGestureRecognizer(hold)

        let maintenanceTap = UITapGestureRecognizer(target: self, action: #selector(toggleMaintenanceOverlay))
        maintenanceTap.numberOfTapsRequired = 2
        maintenanceTap.numberOfTouchesRequired = 3
        view.addGestureRecognizer(maintenanceTap)
    }

    @objc private func openSettingsOnHold(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { presentSettings() }
    }

    @objc private func handleTwoFingerSettingsTap() {
        guard presentedViewController == nil else { return }
        let now = CACurrentMediaTime()
        twoFingerTapTimes.append(now)
        twoFingerTapTimes.removeAll { now - $0 > 3.5 }
        if twoFingerTapTimes.count >= 5 {
            twoFingerTapTimes.removeAll()
            presentSettings()
        }
    }

    @objc private func handlePaintingTap(_ gesture: UITapGestureRecognizer) {
        guard presentedViewController == nil else { return }
        let pt = gesture.location(in: canvasView)
        let normX = max(0.0, min(1.0, Double(pt.x / max(1, canvasView.bounds.width))))
        let normYTopDown = max(0.0, min(1.0, Double(pt.y / max(1, canvasView.bounds.height))))
        session.handleTouchTap(normalizedX: normX)
        renderer?.handleTapToRoam(normalizedX: normX, normalizedYBottomUp: 1.0 - normYTopDown)
    }

    @objc private func toggleMaintenanceOverlay() {
        presentSettings(diagnostics: true)
    }

    private func presentSettings(diagnostics: Bool = false) {
        guard presentedViewController == nil else { return }
        twoFingerTapTimes.removeAll()
        let settings = PortraitSettings(
            session: session, renderer: renderer, diagnostics: diagnostics,
            sound: ambientAudio.isEnabled,
            setSound: { [weak self] enabled in
                self?.ambientAudio.isEnabled = enabled
                UserDefaults.standard.set(enabled, forKey: Self.ambientAudioKey)
            },
            orient: { [weak self] in self?.requestOrientation($0) },
            finish: { [weak self] welcome in
                guard let self else { return }
                self.session.hasCompletedOnboarding = true
                self.dismiss(animated: true) {
                    if welcome {
                        self.session.armGiftModeFirstMeeting()
                        self.renderer?.pendingDogCue = .warmFamiliar
                        self.renderer?.welcomeViewer()
                    }
                }
            })
        let host = UIHostingController(rootView: settings)
        host.modalPresentationStyle = .formSheet
        host.preferredContentSize = CGSize(width: 484, height: 650)
        host.isModalInPresentation = !session.hasCompletedOnboarding
        present(host, animated: true)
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

}
