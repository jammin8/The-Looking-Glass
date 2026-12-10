import AVFoundation
import CoreMotion
import Foundation
import ImageIO
import PortraitCore
import UIKit

struct SensorTelemetry: Sendable {
    var activeTier: SensorPrivacyTier = .tier1AmbientAndKnock
    var accelerometerActive: Bool = false
    var microphoneActive: Bool = false
    var cameraActive: Bool = false
    var cameraFormatSummary: String = "inactive"
    var lastBrightnessValueEV: Double? = nil
    var lastScreenBrightness: Double = 0.0
    var batteryLevel: Float = -1.0
    var isOnExternalPower: Bool = true
    var eventsEmittedCount: Int = 0
}

/// Implements the 4-tier privacy ladder (ADR-001).
/// - Tier 0: Touch taps (handled by PortraitViewController).
/// - Tier 1: CoreMotion 25 Hz frame-knock accelerometer + battery state (zero permissions, zero OS dots).
/// - Tier 2: Opt-in AVAudioEngine RMS/crest-factor transient detector (zero retention, orange dot).
/// - Tier 3: Opt-in continuous low-FPS front camera Y-plane motion + EXIF BrightnessValue (zero retention, green dot).
final class SensorManager: NSObject, @unchecked Sendable {
    var onObservation: (@Sendable (WorldObservation) -> Void)?

    private let stateLock = NSLock()
    private var _telemetry = SensorTelemetry()

    private let motionManager = CMMotionManager()
    private let motionQueue = OperationQueue()

    private var audioEngine: AVAudioEngine?
    private var audioNoiseFloor: Float = 0.01

    private var captureSession: AVCaptureSession?
    private let captureQueue = DispatchQueue(label: "com.lookingglass.camera", qos: .utility)
    private var prevLumaGrid: [UInt8] = []
    private var baselineBrightnessEV: Double?

    private let bootMonotonic = ProcessInfo.processInfo.systemUptime

    var telemetry: SensorTelemetry {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _telemetry
    }

    override init() {
        super.init()
        motionQueue.name = "com.lookingglass.motion"
        motionQueue.maxConcurrentOperationCount = 1
    }

    func monotonicSecondsNow() -> Int64 {
        Int64(max(0, ProcessInfo.processInfo.systemUptime - bootMonotonic))
    }

    @MainActor
    func updateDeviceMetrics(screen: UIScreen?) {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let pluggedIn = (device.batteryState == .charging || device.batteryState == .full)
        let level = device.batteryLevel
        let screenBright = Double(screen?.brightness ?? 0.5)

        stateLock.lock()
        _telemetry.isOnExternalPower = pluggedIn || device.batteryState == .unknown
        _telemetry.batteryLevel = level
        _telemetry.lastScreenBrightness = screenBright
        stateLock.unlock()
    }

    func setTier(_ tier: SensorPrivacyTier) {
        stateLock.lock()
        _telemetry.activeTier = tier
        stateLock.unlock()

        if tier >= .tier1AmbientAndKnock {
            startAccelerometerKnock()
        } else {
            stopAccelerometerKnock()
        }

        if tier >= .tier2Microphone {
            requestAndStartMicrophone()
        } else {
            stopMicrophone()
        }

        if tier >= .tier3Camera {
            requestAndStartCamera()
        } else {
            stopCamera()
        }
    }

    func stopAll() {
        stopAccelerometerKnock()
        stopMicrophone()
        stopCamera()
    }

    // MARK: - Tier 1: CoreMotion 25 Hz Frame-Knock Detector (Zero Permissions / Zero Dots)

    private func startAccelerometerKnock() {
        guard motionManager.isAccelerometerAvailable, !motionManager.isAccelerometerActive else { return }
        motionManager.accelerometerUpdateInterval = 1.0 / 25.0
        var lastMag: Double = 1.0

        motionManager.startAccelerometerUpdates(to: motionQueue) { [weak self] data, _ in
            guard let self, let acc = data?.acceleration else { return }
            let mag = (acc.x * acc.x + acc.y * acc.y + acc.z * acc.z).squareRoot()
            let jerk = abs(mag - lastMag)
            lastMag = lastMag * 0.8 + mag * 0.2

            if jerk > 0.14 {
                let obs = WorldObservation(
                    kind: .frameKnock,
                    tier: .tier1AmbientAndKnock,
                    monotonicSeconds: self.monotonicSecondsNow(),
                    confidence: min(1.0, 0.55 + jerk * 1.5),
                    intensity: min(1.0, jerk * 2.5)
                )
                self.emit(obs)
            }
        }

        stateLock.lock()
        _telemetry.accelerometerActive = true
        stateLock.unlock()
    }

    private func stopAccelerometerKnock() {
        if motionManager.isAccelerometerActive {
            motionManager.stopAccelerometerUpdates()
        }
        stateLock.lock()
        _telemetry.accelerometerActive = false
        stateLock.unlock()
    }

    // MARK: - Tier 2: Opt-in Transient Microphone Detector (Zero Retention)

    private func requestAndStartMicrophone() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            guard let self, granted else { return }
            guard self.telemetry.activeTier >= .tier2Microphone else { return }
            self.startMicrophoneCapture()
        }
    }

    private func startMicrophoneCapture() {
        guard audioEngine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)

            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0 else { return }

            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let self, let samples = buffer.floatChannelData?[0] else { return }
                let n = Int(buffer.frameLength)
                guard n > 0 else { return }
                var sumSq: Float = 0
                var peak: Float = 0
                for i in 0..<n {
                    let s = abs(samples[i])
                    sumSq += s * s
                    if s > peak { peak = s }
                }
                let rms = (sumSq / Float(n)).squareRoot()
                self.audioNoiseFloor = self.audioNoiseFloor * 0.97 + rms * 0.03
                let crest = rms > 1e-5 ? (peak / rms) : 0

                // Sharp transient (knock, clap, whistle) well above ambient noise floor
                if peak > 0.18 && rms > max(0.035, self.audioNoiseFloor * 3.5) && crest > 3.2 {
                    let obs = WorldObservation(
                        kind: .acousticTransient,
                        tier: .tier2Microphone,
                        monotonicSeconds: self.monotonicSecondsNow(),
                        confidence: min(1.0, Double(crest / 6.0)),
                        intensity: min(1.0, Double(peak))
                    )
                    self.emit(obs)
                }
            }

            try engine.start()
            self.audioEngine = engine
            stateLock.lock()
            _telemetry.microphoneActive = true
            stateLock.unlock()
        } catch {
            stopMicrophone()
        }
    }

    private func stopMicrophone() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        stateLock.lock()
        _telemetry.microphoneActive = false
        stateLock.unlock()
    }

    // MARK: - Tier 3: Opt-in Low-FPS Front Camera (Y-Plane Motion + EXIF BrightnessValue)

    private func requestAndStartCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            captureQueue.async { [weak self] in self?.startCameraSession() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self, granted else { return }
                guard self.telemetry.activeTier >= .tier3Camera else { return }
                self.captureQueue.async {
                    guard self.telemetry.activeTier >= .tier3Camera else { return }
                    self.startCameraSession()
                }
            }
        default:
            break
        }
    }

    private func startCameraSession() {
        guard captureSession == nil else { return }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            return
        }

        let session = AVCaptureSession()
        session.beginConfiguration()

        do {
            let input = try AVCaptureDeviceInput(device: camera)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                return
            }
            session.addInput(input)

            // Select smallest resolution format & clamp hardware FPS to its minimum to minimize A12 ISP heat.
            var bestFormat: AVCaptureDevice.Format?
            var bestMinFPS: Double = 60.0
            var bestPixels = Int.max
            for fmt in camera.formats {
                let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
                let pixels = Int(dims.width) * Int(dims.height)
                guard let range = fmt.videoSupportedFrameRateRanges.min(by: { $0.minFrameRate < $1.minFrameRate }) else {
                    continue
                }
                if pixels < bestPixels || (pixels == bestPixels && range.minFrameRate < bestMinFPS) {
                    bestPixels = pixels
                    bestMinFPS = range.minFrameRate
                    bestFormat = fmt
                }
            }

            var summary = "default"
            if let chosen = bestFormat {
                try camera.lockForConfiguration()
                camera.activeFormat = chosen
                let minFPS = max(1.0, bestMinFPS)
                let minDuration = CMTime(value: 1, timescale: CMTimeScale(minFPS.rounded()))
                camera.activeVideoMinFrameDuration = minDuration
                camera.activeVideoMaxFrameDuration = minDuration
                camera.unlockForConfiguration()

                let dims = CMVideoFormatDescriptionGetDimensions(chosen.formatDescription)
                summary = "\(dims.width)x\(dims.height) @ \(Int(minFPS.rounded()))fps"
            }

            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
            output.setSampleBufferDelegate(self, queue: captureQueue)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                return
            }
            session.addOutput(output)
            session.commitConfiguration()
            session.startRunning()

            captureSession = session
            stateLock.lock()
            _telemetry.cameraActive = true
            _telemetry.cameraFormatSummary = summary
            stateLock.unlock()
        } catch {
            session.commitConfiguration()
            stopCamera()
        }
    }

    private func stopCamera() {
        captureQueue.async { [weak self] in
            guard let self else { return }
            self.captureSession?.stopRunning()
            self.captureSession = nil
            self.prevLumaGrid.removeAll()
            self.baselineBrightnessEV = nil
            self.stateLock.lock()
            self._telemetry.cameraActive = false
            self._telemetry.cameraFormatSummary = "inactive"
            self.stateLock.unlock()
        }
    }

    private func emit(_ obs: WorldObservation) {
        stateLock.lock()
        _telemetry.eventsEmittedCount += 1
        stateLock.unlock()
        onObservation?(obs)
    }
}

extension SensorManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // 1. Read EXIF BrightnessValue for reliable room-light on/off sensing (immune to auto-exposure flattening)
        if let metadata = CMCopyDictionaryOfAttachments(
            allocator: kCFAllocatorDefault,
            target: sampleBuffer,
            attachmentMode: kCMAttachmentMode_ShouldPropagate
        ) as? [String: Any],
           let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any],
           let bv = exif[kCGImagePropertyExifBrightnessValue as String] as? Double {
            stateLock.lock()
            _telemetry.lastBrightnessValueEV = bv
            stateLock.unlock()

            if let base = baselineBrightnessEV {
                let deltaEV = bv - base
                if abs(deltaEV) > 1.8 {
                    let kind: ObservationKind = deltaEV > 0 ? .roomLightsOn : .roomLightsOff
                    emit(WorldObservation(
                        kind: kind,
                        tier: .tier3Camera,
                        monotonicSeconds: monotonicSecondsNow(),
                        confidence: min(1.0, abs(deltaEV) / 3.0),
                        intensity: min(1.0, abs(deltaEV) / 4.0)
                    ))
                    baselineBrightnessEV = bv
                } else {
                    baselineBrightnessEV = base * 0.96 + bv * 0.04
                }
            } else {
                baselineBrightnessEV = bv
            }
        }

        // 2. Coarse 16x12 Y-plane luma motion diff (transient only; buffer released immediately)
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return }
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard width >= 16, height >= 12 else { return }

        let ptr = yBase.assumingMemoryBound(to: UInt8.self)
        let cols = 16
        let rows = 12
        var grid = [UInt8](repeating: 0, count: cols * rows)
        for r in 0..<rows {
            let py = (r * height) / rows
            for c in 0..<cols {
                let px = (c * width) / cols
                grid[r * cols + c] = ptr[py * stride + px]
            }
        }

        if prevLumaGrid.count == grid.count {
            var totalDiff = 0
            var weightedX = 0.0
            var activeCells = 0
            for i in 0..<grid.count {
                let d = abs(Int(grid[i]) - Int(prevLumaGrid[i]))
                if d > 18 {
                    totalDiff += d
                    activeCells += 1
                    let col = i % cols
                    weightedX += (Double(col) / Double(cols - 1)) * 2.0 - 1.0
                }
            }

            if activeCells >= 12 {
                let avgZone = weightedX / Double(activeCells)
                let intensity = min(1.0, Double(totalDiff) / 3500.0)
                let kind: ObservationKind = activeCells >= 38 ? .personApproach : .motionPassBy
                emit(WorldObservation(
                    kind: kind,
                    tier: .tier3Camera,
                    monotonicSeconds: monotonicSecondsNow(),
                    confidence: min(1.0, 0.50 + intensity * 0.50),
                    intensity: intensity,
                    coarseHorizontalZone: avgZone
                ))
            }
        }
        prevLumaGrid = grid
    }
}
