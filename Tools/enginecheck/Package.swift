// swift-tools-version: 6.0
// The app's real speech engine on a Mac: same SpeechEngine, LiveSession and
// TranscriptBuilder sources (symlinked from Verbatim/), real FluidAudio, real
// models. Needs a current Xcode.  swift run -c release enginecheck <audio file>
import PackageDescription

let package = Package(
    name: "enginecheck",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7")
    ],
    targets: [
        .executableTarget(
            name: "enginecheck",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/enginecheck",
            swiftSettings: [.swiftLanguageMode(.v5)]),
        // Compares Parakeet Unified's streamed word start times with Parakeet
        // TDT (Ultra) on the same audio, to measure the streaming emission lag.
        .executableTarget(
            name: "timingcheck",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/timingcheck",
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
