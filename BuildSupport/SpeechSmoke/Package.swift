// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "SpeechSmoke",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SpeechSmoke", targets: ["SpeechSmoke"]),
        .executable(name: "SpeechBench", targets: ["SpeechBench"]),
        .executable(name: "SpeechLifecycle", targets: ["SpeechLifecycle"]),
        .executable(name: "SpeechStream", targets: ["SpeechStream"]),
    ],
    dependencies: [
        .package(path: "../../Packages/LocalSpeech"),
        .package(
            url: "https://github.com/Blaizzy/mlx-audio-swift.git",
            revision: "ea001a1087a813abd1d73d7267fb9f807bddb319"),
        .package(url: "https://github.com/ml-explore/mlx-swift.git", exact: "0.33.1"),
    ],
    targets: [
        .executableTarget(name: "SpeechSmoke", dependencies: ["LocalSpeech"]),
        .executableTarget(name: "SpeechLifecycle", dependencies: ["LocalSpeech"]),
        .executableTarget(name: "SpeechStream", dependencies: ["LocalSpeech"]),
        .executableTarget(
            name: "SpeechBench",
            dependencies: [
                "LocalSpeech",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXAudioCore", package: "mlx-audio-swift"),
                .product(name: "MLXAudioSTT", package: "mlx-audio-swift"),
            ]),
    ]
)
