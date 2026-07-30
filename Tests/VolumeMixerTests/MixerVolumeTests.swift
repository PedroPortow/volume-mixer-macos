import AppKit
import CoreAudio
import XCTest
@testable import VolumeMixer

final class MixerVolumeTests: XCTestCase {
    func testVolumeNormalizationClampsAndSnapsToPassthrough() {
        XCTAssertEqual(MixerVolume.normalized(-0.2), 0)
        XCTAssertEqual(MixerVolume.normalized(0.42), 0.42, accuracy: 0.0001)
        XCTAssertEqual(MixerVolume.normalized(0.999), 1)
        XCTAssertEqual(MixerVolume.normalized(2), 1)
    }

    func testHelperProcessesResolveToTheirHostApp() {
        XCTAssertEqual(
            CoreAudio.outermostAppURL(URL(fileURLWithPath: """
            /Applications/Google Chrome.app/Contents/Frameworks/\
            Google Chrome Framework.framework/Versions/1/Helpers/\
            Google Chrome Helper.app
            """))?.path,
            "/Applications/Google Chrome.app"
        )
        XCTAssertEqual(
            CoreAudio.outermostAppURL(
                URL(fileURLWithPath: "/System/Applications/Music.app")
            )?.path,
            "/System/Applications/Music.app"
        )
        XCTAssertNil(
            CoreAudio.outermostAppURL(URL(fileURLWithPath: "/usr/bin/afplay"))
        )
        XCTAssertNil(CoreAudio.outermostAppURL(nil))
    }

    func testGainTaperKeepsTheEndsAndDipsTheMiddle() {
        XCTAssertEqual(MixerVolume.gain(for: 0), 0)
        XCTAssertEqual(MixerVolume.gain(for: 1), 1)
        XCTAssertEqual(MixerVolume.gain(for: 0.5), 0.25, accuracy: 0.0001)
    }

    func testOnlyBundleKeyedVolumesPersist() {
        XCTAssertEqual(
            MixerVolume.persistable([
                "bundle:com.apple.Music": 0.4,
                "pid:1234": 0.7
            ]),
            ["bundle:com.apple.Music": 0.4]
        )
    }

    func testAppEqualityDoesNotDependOnIconInstance() {
        let first = MixerApp(
            id: "pid:1234",
            name: "afplay",
            icon: NSImage(size: NSSize(width: 16, height: 16)),
            volume: 0.5,
            error: nil
        )
        let second = MixerApp(
            id: "pid:1234",
            name: "afplay",
            icon: NSImage(size: NSSize(width: 16, height: 16)),
            volume: 0.5,
            error: nil
        )

        XCTAssertEqual(first, second)
    }

    func testAudioErrorsExplainActionableFailures() {
        XCTAssertEqual(
            AudioError(kAudioDevicePermissionsError).errorDescription,
            "Allow System Audio Recording in Privacy & Security."
        )
        XCTAssertEqual(
            AudioError(kAudioHardwareUnsupportedOperationError).errorDescription,
            "Choose another output device; this device’s audio format is not supported."
        )
    }

    @MainActor
    func testDiscoversAProcessProducingAudio() throws {
        try XCTSkipIf(
            ProcessInfo.processInfo.environment["CI"] != nil,
            "Requires a real macOS audio output device"
        )

        let player = Process()
        player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        player.arguments = [
            "-v", "0",
            "/System/Library/Sounds/Glass.aiff"
        ]
        try player.run()
        defer {
            if player.isRunning {
                player.terminate()
            }
        }

        let deadline = Date().addingTimeInterval(1)
        repeat {
            let process = try CoreAudio.activeOutputProcesses().first(
                where: { $0.pid == player.processIdentifier }
            )
            if let process {
                let device = try CoreAudio.defaultOutputDevice()
                if try CoreAudio.activeOutputApps(on: device).contains(
                    where: { $0.processIDs.contains(process.objectID) }
                ) {
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.02)
        } while Date() < deadline && player.isRunning

        XCTFail("The active afplay process was not discovered")
    }
}
