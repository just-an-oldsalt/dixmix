import Foundation
import ArgumentParser

/// `dixmix discover` — produce the two candidate streams per mix from the
/// catalogue. Catalogue reads need only the developer token (no user sign-in).
struct DiscoverCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "discover",
        abstract: "Produce catalogue candidate streams (known-new + new-artist) per mix."
    )

    @OptionGroup var global: GlobalOptions

    @Option(name: .long, help: "Read tracks from a snapshot file (from `library --json`) instead of the live library.")
    var snapshot: String?

    @Option(name: .long, help: "Limit output to a single mix (exact name).")
    var mix: String?

    @Option(name: .long, help: """
        How much the discovery seeds rotate week to week, 0…1 \
        (default \(Config.Discovery.defaultSeedRotation)). 0 always seeds the same top artists.
        """)
    var seedRotation: Double = Config.Discovery.defaultSeedRotation

    @Option(name: .long, help: "Rotation seed (default: the current ISO week).")
    var rotationSeed: String?

    func execute() async throws {
        try validateMix(mix)
        guard (0.0...1.0).contains(seedRotation) else {
            throw DixmixError(
                code: "bad_rotation",
                message: "--seed-rotation must be between 0 and 1, got \(seedRotation)."
            )
        }
        let tracks = try loadTracks(snapshot: snapshot)

        Log.info("Signing developer token…")
        let devToken = try DeveloperToken.sign()
        let client = MusicAPIClient(devToken: devToken)

        Log.info("Discovering candidates across \(Buckets.mixOrder.count) mixes…")
        let engine = DiscoveryEngine(
            client: client, tracks: tracks,
            seedRotation: seedRotation, rotationSeed: rotationSeed ?? currentRotationSeed()
        )
        var mixes = await engine.discover()
        if let mix { mixes = mixes.filter { $0.mix == mix } }

        let result = DiscoveryResult(generated: nowISO(), mixes: mixes)
        if global.json {
            try JSON.emit(result)
        } else {
            printSummary(result)
        }
    }

    private func printSummary(_ result: DiscoveryResult) {
        var totalKnown = 0, totalNew = 0
        for m in result.mixes {
            totalKnown += m.knownNew.count
            totalNew += m.newArtist.count
            Log.info("\n=== \(m.mix) ===   seeds: \(m.seeds.joined(separator: ", "))")
            Log.info("  NEW FROM ARTISTS YOU KNOW (\(m.knownNew.count)):")
            for s in m.knownNew {
                Log.info("    · \(s.artist) — \(s.name)  (\(s.date ?? "?"))  [\(s.via ?? "")]")
            }
            Log.info("  NEW-TO-YOU ARTISTS (\(m.newArtist.count)):")
            for s in m.newArtist {
                Log.info("    + \(s.artist) — \(s.name)  (\(s.date ?? "?"))")
            }
        }
        Log.info("\nTOTALS — known-artist-new: \(totalKnown) | new-artist: \(totalNew) | overall: \(totalKnown + totalNew)")
    }
}
