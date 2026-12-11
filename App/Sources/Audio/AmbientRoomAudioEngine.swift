import AVFoundation
import Foundation

/// Lightweight procedural ambient audio engine (hearth wood crackle + leaded-glass rain patter).
/// - OFF by default; explicitly opt-in via settings/hidden frame drawer.
/// - Automatically mutes smoothly during overnight quiet hours (`isNightDimWindow == true`).
/// - Uses `.ambient` audio session category so it never interrupts other apps or alarms.
@MainActor
final class AmbientRoomAudioEngine {
    private let engine = AVAudioEngine()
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

    // Atomic-safe shared synthesis state accessed from audio render callback via lock-free box
    private final class SynthState: @unchecked Sendable {
        var targetHearthGain: Float = 0.0
        var targetRainGain: Float = 0.0
        var currentHearthGain: Float = 0.0
        var currentRainGain: Float = 0.0
        var rngState: UInt64 = 0x517C_C1B7_2722_0A95
        var lpHearth: Float = 0.0
        var lpRain: Float = 0.0
        var hpRainPrev: Float = 0.0
        var crackleEnv: Float = 0.0
    }

    private let synth = SynthState()

    func update(hearthFire: Float, rainIntensity: Float, isNightDimWindow: Bool) {
        let muted = !isEnabled || isNightDimWindow
        synth.targetHearthGain = muted ? 0.0 : max(0.0, min(1.0, hearthFire)) * 0.22
        synth.targetRainGain = muted ? 0.0 : max(0.0, min(1.0, rainIntensity)) * 0.18
    }

    private func startIfNeeded() {
        guard !isStarted else { return }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)
        #endif

        let state = self.synth
        let node = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let smooth: Float = 0.0005

            for frame in 0..<Int(frameCount) {
                state.currentHearthGain += (state.targetHearthGain - state.currentHearthGain) * smooth
                state.currentRainGain += (state.targetRainGain - state.currentRainGain) * smooth

                // Fast xorshift64* white noise in [-1, 1]
                state.rngState ^= state.rngState >> 12
                state.rngState ^= state.rngState << 25
                state.rngState ^= state.rngState >> 27
                let u = Float((state.rngState &* 2685821657736338717) >> 40) / Float(1 << 24)
                let white = u * 2.0 - 1.0

                // Low warm hearth rumble + sparse crisp wood-ember crackles
                state.lpHearth = state.lpHearth * 0.965 + white * 0.035
                if u > 0.99965 && state.currentHearthGain > 0.01 {
                    state.crackleEnv = 0.75 + (u - 0.99965) * 600.0
                }
                state.crackleEnv *= 0.94
                let hearthSample = (state.lpHearth * 1.4 + white * state.crackleEnv * 0.45) * state.currentHearthGain

                // Soft band-passed rain patter against leaded glass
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
    }
}
