import AppKit
import AudioBridge
import Combine
import CoreAudio
import Foundation

struct MixerApp: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: NSImage
    let volume: Float
    let error: String?

    static func == (lhs: MixerApp, rhs: MixerApp) -> Bool {
        lhs.id == rhs.id
            && lhs.name == rhs.name
            && lhs.volume == rhs.volume
            && lhs.error == rhs.error
    }
}

enum MixerVolume {
    static func normalized(_ value: Double) -> Float {
        let clamped = min(max(value, 0), 1)
        return clamped >= 0.995 ? 1 : Float(clamped)
    }

    /// A slider position maps to amplitude, where half-way is only about 6 dB
    /// down and barely sounds quieter. Squaring approximates a fader taper, so
    /// half-way lands near -12 dB.
    static func gain(for position: Float) -> Float {
        position * position
    }

    /// Volumes keyed by pid cannot be matched to the same app again, and a
    /// recycled pid would inherit a stranger's volume, so only bundles persist.
    static func persistable(_ volumes: [String: Double]) -> [String: Double] {
        volumes.filter { $0.key.hasPrefix("bundle:") }
    }
}

@MainActor
final class MixerStore: ObservableObject {
    @Published private(set) var apps: [MixerApp] = []
    @Published private(set) var discoveryError: String?
    @Published private(set) var hasCompletedFirstMix = UserDefaults.standard.bool(
        forKey: "hasCompletedFirstMix"
    )

    private var audioApps: [String: AudioAppInfo] = [:]
    private var sessions: [String: OpaquePointer] = [:]
    private var sessionProcessIDs: [String: [AudioObjectID]] = [:]
    private var errors: [String: String] = [:]
    private var timer: Timer?
    private var outputDevice = kAudioObjectUnknown
    private var savedVolumes: [String: Double]
    private var isMenuVisible = false

    init() {
        savedVolumes = MixerVolume.persistable(
            UserDefaults.standard.dictionary(
                forKey: "appVolumes"
            ) as? [String: Double] ?? [:]
        )
        refresh()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Terminating does not wait for a Task, and a leaked tap mutes the
            // app it captures, so tear the sessions down synchronously.
            MainActor.assumeIsolated {
                self?.stopAllSessions()
            }
        }
        startTimer()
    }

    /// While the menu is closed the list is only polled to pick up apps that
    /// start playing, which tolerates a slower interval.
    func setMenuVisible(_ isVisible: Bool) {
        guard isVisible != isMenuVisible else {
            return
        }
        isMenuVisible = isVisible
        if isVisible {
            refresh()
        }
        startTimer()
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer.scheduledTimer(
            withTimeInterval: isMenuVisible ? 1 : 5,
            repeats: true
        ) { [weak self] _ in
            guard let self else {
                return
            }
            Task { @MainActor in
                self.refresh()
            }
        }
        // Let the system coalesce the wake-up with other timers.
        timer.tolerance = 0.5
        self.timer = timer
    }

    func setVolume(for appID: String, to rawValue: Double) {
        guard let app = audioApps[appID] else {
            return
        }

        let volume = MixerVolume.normalized(rawValue)
        if volume == 1 {
            savedVolumes.removeValue(forKey: app.volumeKey)
        } else {
            savedVolumes[app.volumeKey] = Double(volume)
        }
        if errors[appID] == nil || sessions[appID] != nil || volume == 1 {
            apply(volume, to: app)
        }
        publishApps()
    }

    /// Called when a slider is released; dragging one would otherwise write to
    /// disk on every step.
    func persistVolumes() {
        UserDefaults.standard.set(
            MixerVolume.persistable(savedVolumes),
            forKey: "appVolumes"
        )
    }

    func retry(_ appID: String) {
        guard let app = audioApps[appID] else {
            return
        }
        errors.removeValue(forKey: appID)
        apply(volume(for: app), to: app)
        publishApps()
    }

    func openAudioPrivacySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        ) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func refresh() {
        do {
            let currentOutput = try CoreAudio.defaultOutputDevice()
            let activeApps = try CoreAudio.activeOutputApps(on: currentOutput)
            discoveryError = nil

            if outputDevice != kAudioObjectUnknown, outputDevice != currentOutput {
                stopAllSessions()
            }
            outputDevice = currentOutput

            let currentIDs = Set(activeApps.map(\.id))
            for appID in Array(sessions.keys) where !currentIDs.contains(appID) {
                _ = stopSession(appID)
            }
            errors = errors.filter { currentIDs.contains($0.key) }
            let updatedAudioApps = Dictionary(
                uniqueKeysWithValues: activeApps.map { ($0.id, $0) }
            )
            for (appID, previousApp) in audioApps where appID.hasPrefix("pid:") {
                if updatedAudioApps[appID]?.processIDs != previousApp.processIDs {
                    savedVolumes.removeValue(forKey: appID)
                }
            }
            audioApps = updatedAudioApps

            // A failed app keeps its error until the user retries; retrying here
            // would hammer Core Audio once per refresh.
            for app in activeApps where errors[app.id] == nil {
                apply(volume(for: app), to: app)
            }
            publishApps()
        } catch {
            discoveryError = error.localizedDescription
        }
    }

    private func apply(_ volume: Float, to app: AudioAppInfo) {
        if volume == 1 {
            if stopSession(app.id) {
                errors.removeValue(forKey: app.id)
            }
            return
        }

        if let session = sessions[app.id] {
            if sessionProcessIDs[app.id] == app.processIDs {
                VMixerSessionSetGain(session, MixerVolume.gain(for: volume))
                return
            }
            guard stopSession(app.id) else {
                return
            }
        }

        var status: OSStatus = noErr
        let session = app.processIDs.withUnsafeBufferPointer {
            VMixerSessionCreate(
                $0.baseAddress,
                UInt32($0.count),
                MixerVolume.gain(for: volume),
                &status
            )
        }
        if let session {
            sessions[app.id] = session
            sessionProcessIDs[app.id] = app.processIDs
            errors.removeValue(forKey: app.id)
            if !hasCompletedFirstMix {
                hasCompletedFirstMix = true
                UserDefaults.standard.set(true, forKey: "hasCompletedFirstMix")
            }
        } else {
            errors[app.id] = AudioError(status).localizedDescription
        }
    }

    @discardableResult
    private func stopSession(_ appID: String) -> Bool {
        guard let session = sessions[appID] else {
            return true
        }
        let status = VMixerSessionDestroy(session)
        guard status == noErr else {
            errors[appID] = "Could not stop audio route: \(AudioError(status).localizedDescription)"
            return false
        }
        sessions.removeValue(forKey: appID)
        sessionProcessIDs.removeValue(forKey: appID)
        return true
    }

    private func stopAllSessions() {
        for appID in Array(sessions.keys) {
            _ = stopSession(appID)
        }
    }

    private func volume(for app: AudioAppInfo) -> Float {
        MixerVolume.normalized(savedVolumes[app.volumeKey] ?? 1)
    }

    private func publishApps() {
        let updated = audioApps.values
            .map { app in
                MixerApp(
                    id: app.id,
                    name: app.name,
                    icon: app.icon,
                    volume: volume(for: app),
                    error: errors[app.id]
                )
            }
            .sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        if updated != apps {
            apps = updated
        }
    }
}
