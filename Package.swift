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

// dixmix — an agent-friendly Apple Music curator CLI.
//
// A native Swift port of a proven Python prototype. Reads the local library
// via iTunesLibrary, signs a developer token with CryptoKit, mints a Music
// User Token via StoreKit, and talks to the Apple Music REST API for catalogue
// discovery + library writes.
//
// The binary needs an embedded Info.plist (NSAppleMusicUsageDescription) and an
// ad-hoc code signature to prompt for Media & Apple Music access at runtime.
// `swift build` compiles the code; the interactive build+sign recipe lives in
// the README. See README "Build & sign".
let package = Package(
    name: "dixmix",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0"),
    ],
    targets: [
        .executableTarget(
            name: "dixmix",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/dixmix",
            linkerSettings: [
                // Embed Info.plist (NSAppleMusicUsageDescription) so a plain
                // `swift build` yields a runnable binary — no manual re-link.
                // The path is resolved against the package root at manifest
                // load time, so this works from any checkout location.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlistPath,
                ])
            ]
        ),
    ]
)
