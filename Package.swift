// swift-tools-version: 6.0
import PackageDescription
import Foundation

/// Absolute path to `Info.plist` beside this manifest. `-sectcreate` needs an
/// absolute path, and the manifest's own file URL is the only thing that knows
/// where the checkout lives — so it is derived rather than hardcoded.
let infoPlistPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Info.plist")
    .path

// dixmix — agent-friendly Apple Music management CLI for macOS.
let package = Package(
    name: "dixmix",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "DixmixLib",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/DixmixLib"
        ),
        .executableTarget(
            name: "dixmix",
            dependencies: ["DixmixLib"],
            path: "Sources/dixmix",
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlistPath,
                ])
            ]
        ),
        .testTarget(
            name: "dixmixTests",
            dependencies: ["DixmixLib"],
            path: "Tests/dixmixTests",
            resources: [.process("Fixtures")]
        ),
    ]
)