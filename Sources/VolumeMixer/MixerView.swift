import AppKit
import SwiftUI

struct MixerView: View {
    @ObservedObject var store: MixerStore

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Volume Mixer")
                    .font(.headline)
                Spacer()
                Text("\(store.apps.count) playing")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()

            Divider()

            if let error = store.discoveryError {
                ContentUnavailableView(
                    "Audio unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
                .frame(height: 180)
            } else if store.apps.isEmpty {
                ContentUnavailableView(
                    "No apps are playing audio",
                    systemImage: "speaker.slash",
                    description: Text("Start playback and it will appear here.")
                )
                .frame(height: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(store.apps) { app in
                            MixerRow(app: app, store: store)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 420)
            }

            if !store.hasCompletedFirstMix, !store.apps.isEmpty {
                Divider()
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lock.shield")
                        .accessibilityHidden(true)
                    Text(
                        "Lower a slider to begin. macOS will ask for System Audio Recording permission."
                    )
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(12)
            }

            Divider()

            HStack {
                Button("Privacy Settings") {
                    store.openAudioPrivacySettings()
                }
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(12)
        }
        .frame(width: 360)
        .onAppear {
            store.setMenuVisible(true)
        }
        .onDisappear {
            store.setMenuVisible(false)
        }
    }
}

private struct MixerRow: View {
    let app: MixerApp
    @ObservedObject var store: MixerStore

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: app.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(app.name)
                        .lineLimit(1)
                    Spacer()
                    Text("\(Int((app.volume * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Slider(
                    value: Binding(
                        get: { Double(app.volume) },
                        set: { store.setVolume(for: app.id, to: $0) }
                    ),
                    in: 0...1,
                    onEditingChanged: { isEditing in
                        if !isEditing {
                            store.persistVolumes()
                        }
                    }
                )
                .accessibilityLabel("\(app.name) volume")
                .accessibilityValue("\(Int((app.volume * 100).rounded())) percent")

                if let error = app.error {
                    HStack {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                            .help(error)
                        Spacer()
                        Button("Retry") {
                            store.retry(app.id)
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}
