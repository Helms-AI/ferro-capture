// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FerroCapture",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "FerroCapture", targets: ["FerroCapture"]),
        .executable(name: "ferro-capture", targets: ["FerroCaptureCli"]),
        .library(name: "FerroCaptureKit", targets: ["FerroCaptureKit"]),
        .library(name: "FerroCaptureAcp", targets: ["FerroCaptureAcp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/Helms-AI/ferro-ui.git", revision: "d4effeb127ad0d6b619fdebb2a2c95e30be5d7fe"),
    ],
    targets: [
        .target(
            name: "FerroCaptureKit"
        ),
        .target(
            name: "FerroCaptureAcp",
            dependencies: ["FerroCaptureKit"]
        ),
        .executableTarget(
            name: "FerroCaptureCli",
            dependencies: ["FerroCaptureKit", "FerroCaptureAcp"]
        ),
        .executableTarget(
            name: "FerroCapture",
            dependencies: [
                "FerroCaptureKit", "FerroCaptureAcp",
                .product(name: "FerroUIThemeKit", package: "ferro-ui"),
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "FerroCaptureTests",
            dependencies: ["FerroCapture", "FerroCaptureKit"],
            resources: [.copy("Fixtures/midnight.ferro-theme.json")]
        ),
        .testTarget(
            name: "FerroCaptureKitTests",
            dependencies: ["FerroCaptureKit"]
        ),
        .testTarget(
            name: "FerroCaptureAcpTests",
            dependencies: ["FerroCaptureAcp", "FerroCaptureKit"]
        ),
        .testTarget(
            name: "FerroCaptureCliTests",
            dependencies: ["FerroCaptureCli", "FerroCaptureKit", "FerroCaptureAcp"]
        ),
    ]
)
