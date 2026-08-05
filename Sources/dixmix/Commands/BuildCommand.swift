import Foundation
import ArgumentParser

/// `dixmix build` — blend the five mixes and (unless `--dry-run`) commit them to
/// library playlists.
///
/// Planning needs only the developer token (for discovery). Committing needs a
/// Music User Token; the new catalogue songs are added to the library and one
/// "Mix · <name>" playlist is created per mix.
struct BuildCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "build",
        abstract: "Build the five mixes (~50% familiar / ~25% new-known / ~25% new-artist) and write playlists."
    )

    @OptionGroup var global: GlobalOptions
    @OptionGroup var curation: CurationOptions

    @Option(name: .long, help: "Read tracks from a snapshot file instead of the live library.")
    var snapshot: String?

    @Option(name: .long, help: "Read discovery candidates from a file (from `discover --json`) instead of discovering fresh.")
    var candidates: String?

    @Option(name: .long, help: "Limit build to a single mix (exact name).")
    var mix: String?

    @Flag(name: .long, help: "Plan only; do not write to the library (skips the Music User Token prompt).")
    var dryRun = false

    func execute() async throws {
        try validateMix(mix)
        try curation.validated()
        let prefix = curation.resolvedPrefix
        let seed = curation.resolvedRotationSeed

        let tracks = try loadTracks(snapshot: snapshot)
        let discovery = try await resolveDiscovery(tracks: tracks)

        var plans = MixBuilder(
            tracks: tracks,
            discovery: discovery.mixes,
            newRatio: curation.newRatio,
            familiarRotation: curation.familiarRotation,
            rotationSeed: seed
        ).plans()
        if let mix { plans = plans.filter { $0.mix == mix } }

        var committed: [PlaylistCommitResult]? = nil
        var note: String? = nil
        if !dryRun {
            committed = try await commit(plans: plans, prefix: prefix)
        } else {
            note = "Dry run: no writes and no network. Familiar tracks are NOT catalogue-resolved "
                + "here — that happens at commit time, so a committed playlist also includes the "
                + "familiar lane resolved to catalogue IDs."
            Log.info("Dry run — no playlists written; familiar tracks left unresolved.")
        }

        let result = BuildResult(
            generated: nowISO(),
            newRatio: curation.newRatio,
            playlistPrefix: prefix,
            familiarRotation: curation.familiarRotation,
            rotationSeed: seed,
            committed: !dryRun,
            mixes: plans,
            playlists: committed,
            note: note
        )
        if global.json {
            try JSON.emit(result)
        } else {
            printSummary(result)
        }
    }

    /// Load discovery from a file, or run the engine fresh.
    private func resolveDiscovery(tracks: [Track]) async throws -> DiscoveryResult {
        if let candidates {
            Log.info("Loading discovery candidates from \(candidates)")
            return try JSON.load(DiscoveryResult.self, from: candidates)
        }
        Log.info("Signing developer token…")
        let devToken = try DeveloperToken.sign()
        let client = MusicAPIClient(devToken: devToken)
        Log.info("Discovering candidates…")
        let mixes = await DiscoveryEngine(
            client: client, tracks: tracks,
            seedRotation: curation.seedRotation, rotationSeed: curation.resolvedRotationSeed
        ).discover()
        return DiscoveryResult(generated: nowISO(), mixes: mixes)
    }

    /// Resolve each mix's familiar tracks to catalogue IDs, delete any existing
    /// same-name playlist, and write a "<prefix> · <name>" playlist containing the
    /// full blend. Requires a Music User Token.
    private func commit(plans: [MixPlan], prefix: String) async throws -> [PlaylistCommitResult] {
        Log.info("Signing developer token + minting Music User Token…")
        let devToken = try DeveloperToken.sign()
        let userToken = try await MusicUserToken.mint(developerToken: devToken)
        let client = MusicAPIClient(devToken: devToken, userToken: userToken)
        return await commitPlans(plans, client: client, prefix: prefix)
    }

    private func printSummary(_ result: BuildResult) {
        Log.info("\nBuilt \(result.mixes.count) mixes (new-ratio \(result.newRatio), "
            + "familiar-rotation \(result.familiarRotation) seed \(result.rotationSeed), "
            + "committed: \(result.committed)):")
        for m in result.mixes {
            Log.info("  \(playlistName(for: m.mix, prefix: result.playlistPrefix).padded(34)) \(m.counts.total) tracks "
                + "(\(m.counts.familiar) familiar / \(m.counts.knownNew) known-new / \(m.counts.newArtist) new-artist)")
        }
    }
}
