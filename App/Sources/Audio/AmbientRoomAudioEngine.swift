import AVFoundation
import Foundation
import Synchronization

@MainActor
enum PortraitAudioSession {
    private static var recording = false
    private static var playing = false

    static func setRecording(_ enabled: Bool) throws {
        recording = enabled
        try configure()
    }

    static func setPlaying(_ enabled: Bool) throws {
        playing = enabled
        try configure()
    }

    private static func configure() throws {
        let session = AVAudioSession.sharedInstance()
        if recording {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
        } else if playing {
            try session.setCategory(.ambient, mode: .default)
        } else {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        try session.setActive(true)
    }
}

@MainActor
final class AmbientRoomAudioEngine {
    private var engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var isStarted = false

    var isEnabled: Bool = false {
        didSet {
            if isEnabled {
                startIfNeeded()
            } else {
                stop()
            }
        }
    }

    private final class SynthState: @unchecked Sendable {
        let targetHearthGain = Atomic<UInt32>(0)
        let targetRainGain = Atomic<UInt32>(0)
        var currentHearthGain: Float = 0.0
        var currentRainGain: Float = 0.0
        var rngState: UInt64 = 0x517C_C1B7_2722_0A95
        var lpHearth: Float = 0.0
        var lpRain: Float = 0.0
        var hpRainPrev: Float = 0.0
        var crackleEnv: Float = 0.0
    }

    private let synth = SynthState()
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    private var suspended = false

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func setSuspended(_ value: Bool) {
        suspended = value
        if value {
            stop()
        } else {
            restartIfEnabled()
        }
    }

    init() {
        #if os(iOS)
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let ended = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
            MainActor.assumeIsolated { if ended { self?.restartIfEnabled() } }
        })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] note in
            let sourceID = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, sourceID == ObjectIdentifier(self.engine) else { return }
                self.restartIfEnabled()
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sourceNode = nil
                self.isStarted = false
                self.engine = AVAudioEngine()
                self.restartIfEnabled()
            }
        })
        #endif
    }

    func restartIfEnabled() {
        guard isEnabled, !suspended else { return }
        if isStarted && engine.isRunning { return }
        stop()
        startIfNeeded()
    }

    func update(hearthFire: Float, rainIntensity: Float, isNightDimWindow: Bool) {
        let muted = !isEnabled || isNightDimWindow
        let hearth = muted ? 0 : max(0, min(1, hearthFire)) * 0.22
        let rain = muted ? 0 : max(0, min(1, rainIntensity)) * 0.18
        synth.targetHearthGain.store(hearth.bitPattern, ordering: .relaxed)
        synth.targetRainGain.store(rain.bitPattern, ordering: .relaxed)
    }

    private func startIfNeeded() {
        guard !isStarted, !suspended else { return }
        do {
            try PortraitAudioSession.setPlaying(true)
        } catch {
            try? PortraitAudioSession.setPlaying(false)
            return
        }

        let state = self.synth
        let node = AVAudioSourceNode { @Sendable silence, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let smooth: Float = 0.0005

            let hearth = Float(bitPattern: state.targetHearthGain.load(ordering: .relaxed))
            let rain = Float(bitPattern: state.targetRainGain.load(ordering: .relaxed))
            if hearth == 0 && rain == 0 && state.currentHearthGain < 0.000001 && state.currentRainGain < 0.000001 {
                for buffer in abl {
                    if let data = buffer.mData {
                        memset(data, 0, Int(buffer.mDataByteSize))
                    }
                }
                silence.pointee = true
                return noErr
            }
            silence.pointee = false
            for frame in 0..<Int(frameCount) {
                state.currentHearthGain += (hearth - state.currentHearthGain) * smooth
                state.currentRainGain += (rain - state.currentRainGain) * smooth

                state.rngState ^= state.rngState >> 12
                state.rngState ^= state.rngState << 25
                state.rngState ^= state.rngState >> 27
                let u = Float((state.rngState &* 2685821657736338717) >> 40) / Float(1 << 24)
                let white = u * 2.0 - 1.0

                state.lpHearth = state.lpHearth * 0.965 + white * 0.035
                if u > 0.99965 && state.currentHearthGain > 0.01 {
                    state.crackleEnv = 0.75 + (u - 0.99965) * 600.0
                }
                state.crackleEnv *= 0.94
                let hearthSample = (state.lpHearth * 1.4 + white * state.crackleEnv * 0.45) * state.currentHearthGain

                let hp = white - state.hpRainPrev * 0.85
                state.hpRainPrev = white
                state.lpRain = state.lpRain * 0.78 + hp * 0.22
                let rainSample = state.lpRain * state.currentRainGain

                let out = max(-0.5, min(0.5, hearthSample + rainSample))
                for buf in abl {
                    if let data = buf.mData?.assumingMemoryBound(to: Float.self) {
                        data[frame] = out
                    }
                }
            }
            return noErr
        }

        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
            sourceNode = node
            isStarted = true
        } catch {
            engine.detach(node)
            try? PortraitAudioSession.setPlaying(false)
        }
    }

    func stop() {
        guard isStarted else { return }
        engine.stop()
        if let node = sourceNode {
            engine.detach(node)
            sourceNode = nil
        }
        isStarted = false
        try? PortraitAudioSession.setPlaying(false)
    }
}
