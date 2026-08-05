import Foundation

/// The curation engine as a callable, in-process service — the app-side
/// replacement for the CLI's argument-parser command structs.
///
/// Ports the bodies of the CLI's `discover` / `build` / `weekly` commands and
/// `commitPlans` (Commit.swift). The MCP tools call these. Each method loads the
/// effective ``TasteConfig`` fresh (so `taste.json` edits take effect without a
/// relaunch), requires Apple Music authorization, reads the live library, runs
/// discovery, and (for build/weekly, non-dry-run) commits playlists via
/// MusicDataRequest.
struct Curator {

    /// Produce catalogue candidate streams per mix. Read-only (no writes).
    func discover(mix: String? = nil, rotationSeed: String? = nil) async throws -> DiscoveryResult {
        let taxonomy = try loadTaxonomy()
        try validateMix(mix, taxonomy)
        try await MusicAccess.ensureAuthorized()

        let tracks = try await loadTracks()
        let client = MusicAPIClient()
        var mixes = await DiscoveryEngine(
            client: client, tracks: tracks, taxonomy: taxonomy,
            rotationSeed: rotationSeed ?? currentRotationSeed()
        ).discover()
        if let mix { mixes = mixes.filter { $0.mix == mix } }
        return DiscoveryResult(generated: nowISO(), mixes: mixes)
    }

    /// Blend the mixes and (unless `dryRun`) write "&lt;prefix&gt; · &lt;name&gt;" library
    /// playlists. `newRatio` nil → the configured default; `rotationSeed` nil →
    /// the current ISO week.
    func build(
        mix: String? = nil, newRatio: Double?, dryRun: Bool, rotationSeed: String? = nil
    ) async throws -> BuildResult {
        let taxonomy = try loadTaxonomy()
        let ratio = newRatio ?? taxonomy.tuning.defaultNewRatio
        let seed = rotationSeed ?? currentRotationSeed()
        try validateMix(mix, taxonomy)
        try validateRatio(ratio)
        try await MusicAccess.ensureAuthorized()

        let tracks = try await loadTracks()
        let client = MusicAPIClient()
        let discovered = await DiscoveryEngine(
            client: client, tracks: tracks, taxonomy: taxonomy, rotationSeed: seed
        ).discover()

        var plans = MixBuilder(
            tracks: tracks, discovery: discovered, newRatio: ratio,
            taxonomy: taxonomy, rotationSeed: seed
        ).plans()
        if let mix { plans = plans.filter { $0.mix == mix } }

        var committed: [PlaylistCommitResult]? = nil
        var note: String? = nil
        if !dryRun {
            committed = await commitPlans(plans, client: client, playlist: taxonomy.playlist)
        } else {
            note = Self.dryRunNote
        }
        return buildResult(taxonomy, ratio, seed, dryRun, plans, committed, note)
    }

    /// Write an explicitly curated selection: these tracks, in this order.
    ///
    /// Neither the library nor the catalogue is consulted for *selection* — the
    /// caller has already decided. Only the parts that genuinely need code run:
    /// resolving names to catalogue song IDs, removing the previous same-name
    /// playlist, and writing the ordered list. This is the write path for a
    /// curatorial decision made by something other than ``MixBuilder``.
    func buildFromSelection(
        _ selection: SelectionDocument, dryRun: Bool
    ) async throws -> BuildResult {
        let taxonomy = try loadTaxonomy()
        let known = Set(taxonomy.mixOrder)
        if let bad = selection.mixes.first(where: { !known.contains($0.mix) }) {
            throw DixmixError(
                code: "unknown_mix",
                message: "selection names unknown mix '\(bad.mix)'; expected one of "
                    + taxonomy.mixOrder.joined(separator: ", ")
            )
        }
        if let empty = selection.mixes.first(where: { $0.tracks.isEmpty }) {
            throw DixmixError(
                code: "empty_selection",
                message: "selection for '\(empty.mix)' has no tracks; omit the mix "
                    + "entirely to leave its playlist untouched"
            )
        }
        let plans = MixBuilder.plans(from: selection, taxonomy: taxonomy)
        guard !plans.isEmpty else {
            throw DixmixError(code: "empty_selection", message: "selection names no mixes")
        }

        var committed: [PlaylistCommitResult]? = nil
        var note: String? = nil
        if !dryRun {
            try await MusicAccess.ensureAuthorized()
            committed = await commitPlans(plans, client: MusicAPIClient(), playlist: taxonomy.playlist)
        } else {
            note = "Dry run: no writes and no network. Tracks supplied without a "
                + "catalog_id are NOT resolved here — that happens at commit time."
        }
        // A curated build has no ratio or rotation of its own; the recorded
        // values are the config defaults and describe nothing that was applied.
        return buildResult(
            taxonomy, taxonomy.tuning.defaultNewRatio, currentRotationSeed(),
            dryRun, plans, committed, note
        )
    }

    /// The full pipeline: library → discover → build/commit.
    func weekly(newRatio: Double?, dryRun: Bool, rotationSeed: String? = nil) async throws -> WeeklyResult {
        let taxonomy = try loadTaxonomy()
        let ratio = newRatio ?? taxonomy.tuning.defaultNewRatio
        let seed = rotationSeed ?? currentRotationSeed()
        try validateRatio(ratio)
        try await MusicAccess.ensureAuthorized()

        let tracks = try await loadTracks()
        let profile = TasteProfile.build(from: tracks)
        let client = MusicAPIClient()
        let discovered = await DiscoveryEngine(
            client: client, tracks: tracks, taxonomy: taxonomy, rotationSeed: seed
        ).discover()
        let discovery = DiscoveryResult(generated: nowISO(), mixes: discovered)

        let plans = MixBuilder(
            tracks: tracks, discovery: discovered, newRatio: ratio,
            taxonomy: taxonomy, rotationSeed: seed
        ).plans()
        var committed: [PlaylistCommitResult]? = nil
        var note: String? = nil
        if !dryRun {
            committed = await commitPlans(plans, client: client, playlist: taxonomy.playlist)
        } else {
            note = Self.dryRunNote
        }
        let build = buildResult(taxonomy, ratio, seed, dryRun, plans, committed, note)
        return WeeklyResult(generated: nowISO(), profile: profile, discovery: discovery, build: build)
    }

    /// Delete the playlists written under a prefix — for retiring an old one after
    /// a rename, which leaves the previous playlists orphaned in the library.
    ///
    /// Destructive, so it previews unless `confirm` is true. Matching is by exact
    /// name (`"<prefix> · <mix>"` for each configured mix) so a playlist that
    /// merely starts with the same word is never touched; `anySuffix` widens it to
    /// everything under the prefix stem, catching mixes that no longer exist.
    @MainActor
    func prune(prefix: String, confirm: Bool, anySuffix: Bool) async throws -> PruneResult {
        let taxonomy = try loadTaxonomy()
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DixmixError(code: "bad_prefix", message: "prefix must not be empty.")
        }
        try await MusicAccess.ensureAuthorized()

        let rules = TasteConfig.PlaylistRules(prefix: trimmed, separator: taxonomy.playlist.separator)
        let listing = MusicControl.playlistNames(startingWith: rules.stem)
        if let error = listing.error {
            throw DixmixError(
                code: "music_unavailable",
                message: "Could not list playlists from Music.app: \(error)"
            )
        }
        let names: [String]
        if anySuffix {
            names = listing.names.sorted()
        } else {
            let wanted = Set(taxonomy.mixOrder.map { rules.name(for: $0) })
            names = listing.names.filter { wanted.contains($0) }.sorted()
        }

        var entries: [PruneEntry] = []
        for name in names {
            if confirm {
                let outcome = MusicControl.deletePlaylists(named: name)
                Log.info("  \(name): \(outcome.deleted.map { "removed \($0)" } ?? "failed")")
                entries.append(PruneEntry(name: name, deleted: outcome.deleted, error: outcome.error))
            } else {
                entries.append(PruneEntry(name: name, deleted: nil, error: nil))
            }
        }
        return PruneResult(
            generated: nowISO(), prefix: trimmed, confirmed: confirm,
            matched: names.count, playlists: entries
        )
    }

    // MARK: - Helpers

    private static let dryRunNote =
        "Dry run: no writes. Familiar tracks are NOT catalogue-resolved here — that happens at commit time."

    /// Assemble a ``BuildResult``, recording the settings the build ran with so it
    /// can be reproduced exactly.
    private func buildResult(
        _ taxonomy: Taxonomy, _ ratio: Double, _ seed: String, _ dryRun: Bool,
        _ plans: [MixPlan], _ committed: [PlaylistCommitResult]?, _ note: String?
    ) -> BuildResult {
        BuildResult(
            generated: nowISO(),
            newRatio: ratio,
            playlistPrefix: taxonomy.playlist.prefix,
            familiarRotation: taxonomy.rotation.familiar,
            seedRotation: taxonomy.rotation.seeds,
            rotationSeed: seed,
            committed: !dryRun,
            mixes: plans,
            playlists: committed,
            note: note
        )
    }

    private func loadTaxonomy() throws -> Taxonomy {
        Taxonomy(try TasteConfigStore.load())
    }

    /// Read the library off the main actor (`[Track]` is Sendable).
    private func loadTracks() async throws -> [Track] {
        try await Task.detached(priority: .userInitiated) { try LibraryReader.read() }.value
    }

    private func validateMix(_ mix: String?, _ taxonomy: Taxonomy) throws {
        if let mix, !taxonomy.mixOrder.contains(mix) {
            throw DixmixError(
                code: "unknown_mix",
                message: "'\(mix)' is not a mix. Valid: \(taxonomy.mixOrder.joined(separator: ", "))"
            )
        }
    }

    private func validateRatio(_ ratio: Double) throws {
        guard (0.0...1.0).contains(ratio) else {
            throw DixmixError(code: "bad_ratio", message: "new_ratio must be between 0 and 1, got \(ratio).")
        }
    }
}
