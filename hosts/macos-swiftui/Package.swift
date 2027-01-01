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
            dependencies: ["FerroCaptureKit", "FerroCaptureAcp"],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "VaultWorkspaceTests",
            dependencies: ["FerroCapture", "FerroCaptureKit", "FerroCaptureAcp"]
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
