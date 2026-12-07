// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "MiVoice", platforms: [.macOS(.v14)],
    products: [.executable(name: "MiVoice", targets: ["MiVoice"]), .executable(name: "MiVoiceHCIService", targets: ["MiVoiceHCIService"])],
    targets: [
        .target(name: "MiVoiceCore", exclude: ["IREMOTE-LICENSE.txt", "MSBC-LICENSE.txt"]),
        .target(name: "MiVoiceHCITransport"),
        .executableTarget(name: "MiVoice", dependencies: ["MiVoiceCore", "MiVoiceHCITransport"]),
        .executableTarget(name: "MiVoiceHCIService", dependencies: ["MiVoiceHCITransport"]),
        .testTarget(name: "MiVoiceHCITransportTests", dependencies: ["MiVoiceHCITransport"]),
        .testTarget(name: "MiVoiceCoreTests", dependencies: ["MiVoiceCore"], resources: [.copy("Fixtures")])
    ], swiftLanguageModes: [.v5]
)
