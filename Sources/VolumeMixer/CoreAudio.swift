import AppKit
import AudioBridge
import CoreAudio

struct AudioProcessInfo {
    let objectID: AudioObjectID
    let pid: pid_t
    let appID: String
    let name: String
    let icon: NSImage
    let outputDevices: [AudioObjectID]
}

struct AudioAppInfo {
    let id: String
    let processIDs: [AudioObjectID]
    let name: String
    let icon: NSImage

    var volumeKey: String {
        id
    }
}

private struct AppMetadata {
    let bundleID: String?
    let name: String?
    let icon: NSImage
}

@MainActor
enum CoreAudio {
    /// Reading a bundle and its icon hits the disk, so the result is kept for
    /// the lifetime of the app. Bounded by the number of apps that play audio.
    private static var metadataCache: [String: AppMetadata] = [:]

    static func activeOutputProcesses() throws -> [AudioProcessInfo] {
        try objectIDsProperty(
            AudioObjectID(kAudioObjectSystemObject),
            kAudioHardwarePropertyProcessObjectList
        )
        .compactMap(processInfo)
            .filter { $0.pid != ProcessInfo.processInfo.processIdentifier }
    }

    static func activeOutputApps(on deviceID: AudioObjectID) throws -> [AudioAppInfo] {
        Dictionary(
            grouping: try activeOutputProcesses().filter {
                $0.outputDevices.contains(deviceID)
            },
            by: \.appID
        )
        .map { appID, processes in
            let first = processes[0]
            return AudioAppInfo(
                id: appID,
                processIDs: processes.map(\.objectID).sorted(),
                name: first.name,
                icon: first.icon
            )
        }
    }

    static func defaultOutputDevice() throws -> AudioObjectID {
        var status: OSStatus = noErr
        let device = VMixerDefaultOutputDevice(&status)
        try check(status)
        return device
    }

    private static func processInfo(_ objectID: AudioObjectID) -> AudioProcessInfo? {
        guard let isRunningOutput = try? uint32Property(
            objectID,
            kAudioProcessPropertyIsRunningOutput
        ),
            isRunningOutput != 0,
            let pid = try? pidProperty(objectID),
            pid > 0 else {
            return nil
        }

        let runningApp = NSRunningApplication(processIdentifier: pid)
        let processBundleID = (try? stringProperty(
            objectID,
            kAudioProcessPropertyBundleID
        ))
            ?? runningApp?.bundleIdentifier
            ?? ""
        let metadata = outermostAppURL(runningApp?.bundleURL).map(appMetadata)
        let hostBundleID = metadata?.bundleID ?? processBundleID
        let name = metadata?.name
            ?? runningApp?.localizedName
            ?? (processBundleID.isEmpty ? "Process \(pid)" : processBundleID)
        let icon = metadata?.icon ?? runningApp?.icon ?? NSImage(
            systemSymbolName: "speaker.wave.2.fill",
            accessibilityDescription: nil
        )!
        let outputDevices = (try? objectIDsProperty(
            objectID,
            kAudioProcessPropertyDevices,
            scope: kAudioObjectPropertyScopeOutput
        )) ?? []

        return AudioProcessInfo(
            objectID: objectID,
            pid: pid,
            appID: hostBundleID.isEmpty
                ? "pid:\(pid)"
                : "bundle:\(hostBundleID)",
            name: name,
            icon: icon,
            outputDevices: outputDevices
        )
    }

    private static func appMetadata(_ hostURL: URL) -> AppMetadata {
        if let cached = metadataCache[hostURL.path] {
            return cached
        }

        let bundle = Bundle(url: hostURL)
        let metadata = AppMetadata(
            bundleID: bundle?.bundleIdentifier,
            name: (bundle?.object(
                forInfoDictionaryKey: "CFBundleDisplayName"
            ) as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String),
            icon: NSWorkspace.shared.icon(forFile: hostURL.path)
        )
        metadataCache[hostURL.path] = metadata
        return metadata
    }

    /// Helper processes live inside their host app, so the first `.app` on the
    /// path is what groups them under one entry.
    nonisolated static func outermostAppURL(_ bundleURL: URL?) -> URL? {
        guard let bundleURL else {
            return nil
        }

        var candidate = URL(fileURLWithPath: "/")
        for component in bundleURL.pathComponents.dropFirst() {
            candidate.appendPathComponent(component)
            if candidate.pathExtension == "app" {
                return candidate
            }
        }
        return nil
    }

    private static func objectIDsProperty(
        _ objectID: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) throws -> [AudioObjectID] {
        var address = propertyAddress(selector, scope: scope)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(
            objectID,
            &address,
            0,
            nil,
            &size
        ))
        guard size > 0 else {
            return []
        }

        var values = [AudioObjectID](
            repeating: kAudioObjectUnknown,
            count: Int(size) / MemoryLayout<AudioObjectID>.stride
        )
        try values.withUnsafeMutableBytes { bytes in
            try check(AudioObjectGetPropertyData(
                objectID,
                &address,
                0,
                nil,
                &size,
                bytes.baseAddress!
            ))
        }
        return values
    }

    private static func pidProperty(_ objectID: AudioObjectID) throws -> pid_t {
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.stride)
        var address = propertyAddress(kAudioProcessPropertyPID)
        try check(AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &value
        ))
        return value
    }

    private static func uint32Property(
        _ objectID: AudioObjectID,
        _ selector: AudioObjectPropertySelector
    ) throws -> UInt32 {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.stride)
        var address = propertyAddress(selector)
        try check(AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &value
        ))
        return value
    }

    private static func stringProperty(
        _ objectID: AudioObjectID,
        _ selector: AudioObjectPropertySelector
    ) throws -> String {
        var value: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.stride)
        var address = propertyAddress(selector)
        try withUnsafeMutablePointer(to: &value) { pointer in
            try check(AudioObjectGetPropertyData(
                objectID,
                &address,
                0,
                nil,
                &size,
                pointer
            ))
        }
        return value as String
    }

    private static func propertyAddress(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func check(_ status: OSStatus) throws {
        guard status == noErr else {
            throw AudioError(status)
        }
    }
}

struct AudioError: LocalizedError {
    let status: OSStatus

    init(_ status: OSStatus) {
        self.status = status
    }

    var errorDescription: String? {
        switch status {
        case kAudioDevicePermissionsError:
            return "Allow System Audio Recording in Privacy & Security."
        case kAudioHardwareUnsupportedOperationError:
            return "Choose another output device; this device’s audio format is not supported."
        default:
            break
        }

        let bits = UInt32(bitPattern: status)
        let bytes = [
            UInt8((bits >> 24) & 0xff),
            UInt8((bits >> 16) & 0xff),
            UInt8((bits >> 8) & 0xff),
            UInt8(bits & 0xff)
        ]
        if bytes.allSatisfy({ (32...126).contains($0) }) {
            return "'\(String(bytes: bytes, encoding: .ascii)!)' (\(status))"
        }
        return "Core Audio error \(status)"
    }
}
