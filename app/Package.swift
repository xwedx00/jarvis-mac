// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Jarvis",
    platforms: [.macOS(.v15)],
    dependencies: [
        // Speech in. No traits: without them it leaves out its own voices and a Rust library, which could not be linked
        // together with the one in Phonon.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: []),
        // Speech out. Its Rust core comes compiled, pinned by its checksum.
        .package(url: "https://github.com/gradium-ai/xn-ptts.git", exact: "0.10.2"),
    ],
    targets: [
        // Turns the exceptions of Apple's sound engine into errors, which only Objective-C can do.
        .target(name: "SafeSound", path: "sound"),
        .executableTarget(
            name: "Jarvis",
            dependencies: [
                "SafeSound",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "ptts", package: "xn-ptts"),
            ],
            path: ".",
            exclude: ["tests", "sound", "BRIDGE.md", "LATENCY.md", "build.sh", "icon.swift", "Info.plist", "Jarvis.entitlements"],
            sources: ["logic", "mac"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"), .linkedFramework("AVFoundation"), .linkedFramework("Carbon"),
                .linkedFramework("CoreML"), .linkedFramework("Speech"), .linkedFramework("WebKit"),
            ]
        )
    ]
)
