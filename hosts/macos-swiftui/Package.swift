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
        .package(url: "https://github.com/Helms-AI/ferro-ui.git", exact: "0.11.0"),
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
                .product(name: "FerroUIWindow", package: "ferro-ui"),
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "VaultWorkspaceTests",
            dependencies: ["FerroCapture", "FerroCaptureKit", "FerroCaptureAcp"]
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
