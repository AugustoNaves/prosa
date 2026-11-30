// swift-tools-version: 6.2
// FluidAudio 0.18.4 (https://github.com/FluidInference/FluidAudio, Apache-2.0, see LICENSE),
// trimmed for Prosa: speaker diarization only. The text-to-speech subsystem and the prebuilt
// NeMo text-normalization binary are left out, and nothing is downloaded at build time.
import PackageDescription

let package = Package(
    name: "FluidAudio",
    platforms: [.macOS(.v14)],
    products: [.library(name: "FluidAudio", targets: ["FluidAudio"])],
    targets: [
        .target(
            name: "FluidAudio",
            dependencies: ["FastClusterWrapper", "MachTaskSelfWrapper"],
            path: "Sources/FluidAudio",
            exclude: ["ASR/Parakeet/Unified/benchmark.md"],
            swiftSettings: [.define("Diarizer")]
        ),
        .target(name: "FastClusterWrapper", path: "Sources/FastClusterWrapper", exclude: ["README.md"], publicHeadersPath: "include"),
        .target(name: "MachTaskSelfWrapper", path: "Sources/MachTaskSelfWrapper", publicHeadersPath: "include"),
    ],
    cxxLanguageStandard: .cxx17
)
