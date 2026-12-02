import SwiftUI

@main
struct MonitorVolumeApp: App {
    @StateObject private var audio = MonitorAudio()

    var body: some Scene {
        MenuBarExtra {
            MenuView(audio: audio)
        } label: {
            Image(systemName: audio.muted ? "speaker.slash" : "speaker.wave.2")
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuView: View {
    @ObservedObject var audio: MonitorAudio

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "display")
                Text("Monitor volume").font(.headline)
                Spacer()
                Text(audio.connected ? (audio.muted ? "Muted" : "\(audio.percent)%") : "--")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Text(audio.status)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button { audio.step(up: false) } label: {
                    Image(systemName: "speaker.minus.fill").frame(maxWidth: .infinity)
                }
                Button { audio.toggleMute() } label: {
                    Image(systemName: audio.muted ? "speaker.slash.fill" : "speaker.fill").frame(maxWidth: .infinity)
                }
                Button { audio.step(up: true) } label: {
                    Image(systemName: "speaker.plus.fill").frame(maxWidth: .infinity)
                }
            }
            .controlSize(.large)
            .disabled(!audio.connected)

            Slider(
                value: Binding(get: { Double(audio.volume) }, set: { audio.setVolume(Int($0.rounded())) }),
                in: 0...Double(audio.maxVolume)
            )
            .disabled(!audio.connected)

            Divider()

            Toggle("Use keyboard volume keys", isOn: $audio.keysEnabled)
            if audio.keysEnabled && !audio.keysActive {
                HStack {
                    Text("Needs Accessibility permission").font(.caption)
                    Spacer()
                    Button("Open Settings") { audio.openAccessibilitySettings() }
                }
            }
            Text("Sound output: \(audio.outputName)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            HStack {
                Button("Refresh") { audio.refresh() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { audio.refresh() }
    }
}
