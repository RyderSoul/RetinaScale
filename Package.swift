// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "RetinaScale",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "RetinaScaleCore", targets: ["RetinaScaleCore"]),
        .executable(name: "RetinaScale", targets: ["RetinaScaleApp"])
    ],
    targets: [
        .target(
            name: "CGVirtualDisplayBridge",
            path: "Sources/CGVirtualDisplayBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Foundation")
            ]
        ),
        .target(
            name: "RetinaScaleCore",
            dependencies: ["CGVirtualDisplayBridge"],
            path: "Sources/RetinaScaleCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("ColorSync"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "RetinaScaleApp",
            dependencies: ["RetinaScaleCore"],
            path: "Sources/RetinaScaleApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "RetinaScaleCoreTests",
            dependencies: ["RetinaScaleCore"],
            path: "Tests/RetinaScaleCoreTests"
        )
    ]
)
