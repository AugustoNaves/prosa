// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "MeetingMinutes",
    platforms: [.macOS("26.0")],
    dependencies: [
        // On-device speaker diarization (pyannote Community-1 on Core ML), Apache-2.0.
        // A trimmed copy (diarization only, no prebuilt binaries): see Vendor/FluidAudio/Package.swift.
        .package(path: "Vendor/FluidAudio"),
    ],
    targets: [
        .executableTarget(
            name: "MeetingMinutes",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/MeetingMinutes",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
