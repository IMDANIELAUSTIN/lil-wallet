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
    dependencies: [
        .package(path: "../SaltFFmpeg")
    ],
    targets: [
        .target(
            name: "CSaltFFmpegBridge",
            dependencies: [
                .product(name: "SaltFFmpeg", package: "SaltFFmpeg")
            ],
            path: "Sources/CSaltFFmpegBridge",
            publicHeadersPath: "include",
            cSettings: [
                .define("SALT_FFMPEG_ENABLED", to: "1")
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
                "CSaltFFmpegBridge",
                .product(name: "SaltFFmpeg", package: "SaltFFmpeg")
            ],
            path: "Sources/SaltMediaCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
