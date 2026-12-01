// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SaltMediaCore",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "SaltMediaCore",
            targets: ["SaltMediaCore"]
        )
    ],
    dependencies: [],
    targets: [
        .target(
            name: "CSaltFFmpegBridge",
            dependencies: [],
            path: "Sources/CSaltFFmpegBridge",
            publicHeadersPath: "include",
            cSettings: [
                .define("SALT_FFMPEG_ENABLED", to: "0")
            ],
            linkerSettings: [
                .linkedFramework("VideoToolbox"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Metal")
            ]
        ),
        .target(
            name: "SaltMediaCore",
            dependencies: [
                "CSaltFFmpegBridge"
            ],
            path: "Sources/SaltMediaCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
