import XCTest
@testable import VolumeMixer

final class MixerVolumeTests: XCTestCase {
    func testVolumeNormalizationClampsAndSnapsToPassthrough() {
        XCTAssertEqual(MixerVolume.normalized(-0.2), 0)
        XCTAssertEqual(MixerVolume.normalized(0.42), 0.42, accuracy: 0.0001)
        XCTAssertEqual(MixerVolume.normalized(0.999), 1)
        XCTAssertEqual(MixerVolume.normalized(2), 1)
    }

    func testDiscoversAProcessProducingAudio() throws {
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
            if try CoreAudio.activeOutputProcesses().contains(
                where: { $0.pid == player.processIdentifier }
            ) {
                return
            }
            Thread.sleep(forTimeInterval: 0.02)
        } while Date() < deadline && player.isRunning

        XCTFail("The active afplay process was not discovered")
    }
}
