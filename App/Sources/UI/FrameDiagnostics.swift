import PortraitCore
import SwiftUI

@MainActor
struct FrameDiagnostics: View {
    let session: PortraitSessionController
    let renderer: MetalPortraitRenderer?
    @State private var offset = 0.0

    var body: some View {
        Form {
            Section("Preview") {
                LabeledContent("Light", value: offset == 0 ? "Now" : String(format: "%+.1f hours", offset))
                Slider(value: $offset, in: -12...12, step: 0.5) { Text("Preview time offset") }
                    .onChange(of: offset) { _, value in session.previewHourOffset = value }
                Button("Return to now") { offset = 0 }.disabled(offset == 0)
                Button("Call the dog to another spot") { renderer?.triggerNextRoamZone() }
                Button("Preview a rare event") { session.triggerRarePreview() }
            }
            if let renderer {
                Section("This iPad") {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let d = session.makeDiagnostics(rendererTelemetry: renderer.telemetry)
                        let r = d.renderer
                        VStack(alignment: .leading, spacing: 12) {
                            LabeledContent("Canvas", value: "\(Int(r.drawableSize.width)) × \(Int(r.drawableSize.height))")
                            LabeledContent("Rendering", value: r.has3DRoaming ? r.roamingZone : (r.usingBakedRoomTextures ? "Painting" : "Procedural"))
                            LabeledContent("Target", value: "\(r.targetFPS) FPS")
                            LabeledContent("CPU / GPU", value: String(format: "%.2f / %.2f ms", r.rollingFrameMs, r.rollingGPUMs))
                            LabeledContent("Memory", value: String(format: "%.1f MiB", d.residentMemoryMiB))
                            LabeledContent("Thermal state", value: String(describing: d.thermalState))
                            LabeledContent("Power", value: d.sensor.isOnExternalPower ? "Connected" : "Battery")
                            LabeledContent("Sky", value: d.worldSnapshot.sky.dayPhase.rawValue)
                            LabeledContent("Weather", value: d.worldSnapshot.weather.kind.rawValue)
                            LabeledContent("Brightness", value: String(format: "%.0f%%", d.sensor.lastScreenBrightness * 100))
                            LabeledContent("Microphone", value: d.sensor.microphoneActive ? "Active" : "Off")
                            LabeledContent("Camera", value: d.sensor.cameraFormatSummary)
                            if let ev = d.sensor.lastBrightnessValueEV { LabeledContent("Exposure", value: String(format: "%.2f EV", ev)) }
                            Text(session.soakSummary).font(.footnote).foregroundStyle(.secondary)
                        }.monospacedDigit()
                    }
                    if !renderer.telemetry.usingBakedRoomTextures {
                        Picker("Fur cards", selection: Binding(get: { renderer.cardsPerDog }, set: { renderer.cardsPerDog = $0 })) {
                            Text("Off").tag(0)
                            Text("1,800").tag(1800)
                            Text("3,000").tag(3000)
                        }
                    }
                }
            }
        }
        .navigationTitle("Frame diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { session.previewHourOffset = 0 }
    }
}
