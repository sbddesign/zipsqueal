// swift-tools-version:5.10
import PackageDescription

// whisper.cpp official prebuilt xcframework, pinned by tag and sha256.
// https://github.com/ggml-org/whisper.cpp/releases/tag/b5907
let whisperURL = "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-b5907-xcframework.zip"
let whisperChecksum = "2482ad38f3c8f25a0521d284c9ad3e5838aaa812f57c936f32624b9b7b1bc36c"

let package = Package(
    name: "zipsqueal",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "zipsqueal", targets: ["zipsqueal"]),
        .library(name: "ZipsquealCore", targets: ["ZipsquealCore"]),
    ],
    targets: [
        .binaryTarget(name: "whisper", url: whisperURL, checksum: whisperChecksum),
        .target(name: "ZipsquealCore"),
        .executableTarget(
            name: "zipsqueal",
            dependencies: ["ZipsquealCore", "whisper"]
        ),
        .testTarget(name: "ZipsquealCoreTests", dependencies: ["ZipsquealCore"]),
    ]
)
