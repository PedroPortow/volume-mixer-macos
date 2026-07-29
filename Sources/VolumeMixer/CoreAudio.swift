import AppKit
import AudioBridge
import CoreAudio

struct AudioProcessInfo {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let name: String
    let icon: NSImage

    var volumeKey: String {
        bundleID.isEmpty ? "name:\(name)" : "bundle:\(bundleID)"
    }
}

enum CoreAudio {
    static func activeOutputProcesses() throws -> [AudioProcessInfo] {
        var address = propertyAddress(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        ))

        var objectIDs = [AudioObjectID](
            repeating: kAudioObjectUnknown,
            count: Int(size) / MemoryLayout<AudioObjectID>.stride
        )
        try objectIDs.withUnsafeMutableBytes { bytes in
            try check(AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &size,
                bytes.baseAddress!
            ))
        }

        return objectIDs.compactMap(processInfo)
            .filter { $0.pid != ProcessInfo.processInfo.processIdentifier }
            .sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    static func defaultOutputDevice() throws -> AudioObjectID {
        var status: OSStatus = noErr
        let device = VMixerDefaultOutputDevice(&status)
        try check(status)
        return device
    }

    private static func processInfo(_ objectID: AudioObjectID) -> AudioProcessInfo? {
        guard (try? uint32Property(objectID, kAudioProcessPropertyIsRunningOutput)) != 0,
              let pid = try? pidProperty(objectID),
              pid > 0 else {
            return nil
        }

        let runningApp = NSRunningApplication(processIdentifier: pid)
        let bundleID = (try? stringProperty(objectID, kAudioProcessPropertyBundleID))
            ?? runningApp?.bundleIdentifier
            ?? ""
        let name = runningApp?.localizedName
            ?? (bundleID.isEmpty ? "Process \(pid)" : bundleID)
        let icon = runningApp?.icon ?? NSImage(
            systemSymbolName: "speaker.wave.2.fill",
            accessibilityDescription: nil
        )!

        return AudioProcessInfo(
            objectID: objectID,
            pid: pid,
            bundleID: bundleID,
            name: name,
            icon: icon
        )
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
        _ selector: AudioObjectPropertySelector
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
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
