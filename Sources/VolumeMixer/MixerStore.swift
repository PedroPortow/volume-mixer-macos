import AppKit
import AudioBridge
import Combine
import CoreAudio
import Foundation

struct MixerApp: Identifiable {
    let id: AudioObjectID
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

    private var processes: [AudioObjectID: AudioProcessInfo] = [:]
    private var sessions: [AudioObjectID: OpaquePointer] = [:]
    private var errors: [AudioObjectID: String] = [:]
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
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    deinit {
        timer?.invalidate()
        sessions.values.forEach(VMixerSessionDestroy)
    }

    func setVolume(for processID: AudioObjectID, to rawValue: Double) {
        guard let process = processes[processID] else {
            return
        }

        let volume = MixerVolume.normalized(rawValue)
        if volume == 1 {
            savedVolumes.removeValue(forKey: process.volumeKey)
        } else {
            savedVolumes[process.volumeKey] = Double(volume)
        }
        UserDefaults.standard.set(savedVolumes, forKey: "appVolumes")

        apply(volume, to: process)
        publishApps()
    }

    func retry(_ processID: AudioObjectID) {
        guard let process = processes[processID] else {
            return
        }
        errors.removeValue(forKey: processID)
        apply(volume(for: process), to: process)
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
            let activeProcesses = try CoreAudio.activeOutputProcesses()
            discoveryError = nil

            if outputDevice != kAudioObjectUnknown, outputDevice != currentOutput {
                stopAllSessions()
            }
            outputDevice = currentOutput

            let currentIDs = Set(activeProcesses.map(\.objectID))
            for processID in sessions.keys where !currentIDs.contains(processID) {
                stopSession(processID)
            }
            errors = errors.filter { currentIDs.contains($0.key) }
            processes = Dictionary(
                uniqueKeysWithValues: activeProcesses.map { ($0.objectID, $0) }
            )

            for process in activeProcesses {
                apply(volume(for: process), to: process)
            }
            publishApps()
        } catch {
            discoveryError = error.localizedDescription
        }
    }

    private func apply(_ volume: Float, to process: AudioProcessInfo) {
        if volume == 1 {
            stopSession(process.objectID)
            errors.removeValue(forKey: process.objectID)
            return
        }

        if let session = sessions[process.objectID] {
            VMixerSessionSetGain(session, volume)
            return
        }

        var status: OSStatus = noErr
        if let session = VMixerSessionCreate(process.objectID, volume, &status) {
            sessions[process.objectID] = session
            errors.removeValue(forKey: process.objectID)
        } else {
            errors[process.objectID] = AudioError(status).localizedDescription
        }
    }

    private func stopSession(_ processID: AudioObjectID) {
        guard let session = sessions.removeValue(forKey: processID) else {
            return
        }
        VMixerSessionDestroy(session)
    }

    private func stopAllSessions() {
        let activeSessions = sessions.values
        sessions.removeAll()
        activeSessions.forEach(VMixerSessionDestroy)
    }

    private func volume(for process: AudioProcessInfo) -> Float {
        MixerVolume.normalized(savedVolumes[process.volumeKey] ?? 1)
    }

    private func publishApps() {
        apps = processes.values
            .map { process in
                MixerApp(
                    id: process.objectID,
                    name: process.name,
                    icon: process.icon,
                    volume: volume(for: process),
                    error: errors[process.objectID]
                )
            }
            .sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }
}
