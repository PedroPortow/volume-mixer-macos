import AppKit
import AudioBridge
import Combine
import CoreAudio
import Foundation

struct MixerApp: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
    let volume: Float
    let error: String?
}

enum MixerVolume {
    static func normalized(_ value: Double) -> Float {
        let clamped = min(max(value, 0), 1)
        return clamped >= 0.995 ? 1 : Float(clamped)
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

    init() {
        savedVolumes = UserDefaults.standard.dictionary(
            forKey: "appVolumes"
        ) as? [String: Double] ?? [:]
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) {
            [weak self] _ in
            guard let self else {
                return
            }
            Task { @MainActor in
                self.refresh()
            }
        }
    }

    deinit {
        timer?.invalidate()
        for session in sessions.values {
            _ = VMixerSessionDestroy(session)
        }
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
        UserDefaults.standard.set(savedVolumes, forKey: "appVolumes")

        apply(volume, to: app)
        publishApps()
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
            audioApps = Dictionary(
                uniqueKeysWithValues: activeApps.map { ($0.id, $0) }
            )

            for app in activeApps {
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
                VMixerSessionSetGain(session, volume)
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
                volume,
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
        apps = audioApps.values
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
    }
}
