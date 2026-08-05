import Foundation
import ArgumentParser

/// `dixmix weekly` — the full pipeline: library → discover → build.
/// The scheduled New-Music-Friday job.
struct WeeklyCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "weekly",
        abstract: "Run the full pipeline: read library, discover candidates, and build/commit the mixes."
    )

    @OptionGroup var global: GlobalOptions
    @OptionGroup var curation: CurationOptions

    @Flag(name: .long, help: "Plan only; do not write to the library.")
    var dryRun = false

    func execute() async throws {
        try curation.validated()
        let prefix = curation.resolvedPrefix
        let seed = curation.resolvedRotationSeed

        Log.info("===== weekly re-evaluation \(nowISO()) =====")
        Log.info("Playlist prefix '\(prefix)'; rotation seed \(seed) "
            + "(familiar \(curation.familiarRotation), seeds \(curation.seedRotation)).")

        // 1. Library
        let tracks = try loadTracks(snapshot: nil)
        let profile = TasteProfile.build(from: tracks)
        Log.info("Library: \(profile.totalTracks) tracks, \(profile.discoveryPoolSize) in discovery pool.")

        // 2. Discover
        Log.info("Signing developer token…")
        let devToken = try DeveloperToken.sign()
        let readClient = MusicAPIClient(devToken: devToken)
        Log.info("Discovering candidates…")
        let discoveredMixes = await DiscoveryEngine(
            client: readClient, tracks: tracks,
            seedRotation: curation.seedRotation, rotationSeed: seed
        ).discover()
        let discovery = DiscoveryResult(generated: nowISO(), mixes: discoveredMixes)

        // 3. Build
        let plans = MixBuilder(
            tracks: tracks,
            discovery: discovery.mixes,
            newRatio: curation.newRatio,
            familiarRotation: curation.familiarRotation,
            rotationSeed: seed
        ).plans()
        var committed: [PlaylistCommitResult]? = nil
        var note: String? = nil
        if !dryRun {
            Log.info("Minting Music User Token + writing playlists…")
            let userToken = try await MusicUserToken.mint(developerToken: devToken)
            let writeClient = MusicAPIClient(devToken: devToken, userToken: userToken)
            committed = await commitPlans(plans, client: writeClient, prefix: prefix)
        } else {
            note = "Dry run: no writes. Familiar tracks are NOT catalogue-resolved here — that "
                + "happens at commit time."
            Log.info("Dry run — no playlists written; familiar tracks left unresolved.")
        }

        let build = BuildResult(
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
        let result = WeeklyResult(generated: nowISO(), profile: profile, discovery: discovery, build: build)

        if global.json {
            try JSON.emit(result)
        } else {
            Log.info("\n===== weekly done — \(plans.count) mixes, committed: \(!dryRun) =====")
        }
    }
}
