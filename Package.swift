// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "VolumeMixer",
    platforms: [.macOS("14.2")],
    products: [
        .executable(name: "VolumeMixer", targets: ["VolumeMixer"])
    ],
    targets: [
        .target(
            name: "AudioBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "VolumeMixer",
            dependencies: ["AudioBridge"],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "VolumeMixerTests",
            dependencies: ["VolumeMixer"]
        )
    ],
    swiftLanguageVersions: [.v5],
    cxxLanguageStandard: .cxx11
)
