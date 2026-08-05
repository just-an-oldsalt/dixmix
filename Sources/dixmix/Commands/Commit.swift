import Foundation

/// Build the playlist name for a mix under a given prefix, e.g.
/// `playlistName(for: "Modern Country", prefix: "dix-mix")` → `"dix-mix · Modern Country"`.
func playlistName(for mix: String, prefix: String) -> String {
    "\(prefix) \(Config.playlistSeparator) \(mix)"
}

/// Write each mix plan to a "<prefix> · <name>" library playlist, shared by
/// `build` and `weekly`.
///
/// Per mix: delete any existing same-name playlist (idempotency), resolve the
/// familiar lane to catalogue IDs, then create the playlist from the full
/// ordered blend (familiar + known_new + new_artist). A per-mix failure is
/// recorded and does not abort the others.
func commitPlans(_ plans: [MixPlan], client: MusicAPIClient, prefix: String) async -> [PlaylistCommitResult] {
    var results: [PlaylistCommitResult] = []
    for plan in plans {
        let name = playlistName(for: plan.mix, prefix: prefix)

        // Idempotency — replace, don't duplicate.
        let cleanup = await client.removeExistingPlaylists(named: name)
        Log.info("  \(name): cleanup — \(cleanup.summary)")

        // Resolve familiar → catalogue IDs and assemble the full ordered list.
        let resolved = await MixBuilder.resolve(plan: plan, using: client)

        do {
            let id = try await client.createLibraryPlaylist(
                name: name,
                description: "dixmix curated blend",
                songIDs: resolved.songIDs
            )
            Log.info("  wrote \(name) — \(resolved.songIDs.count) tracks "
                + "(familiar \(resolved.familiarResolved) resolved / \(resolved.familiarUnmatched) unmatched)")
            results.append(PlaylistCommitResult(
                mix: plan.mix, name: name, cleanup: cleanup, playlistID: id,
                familiarResolved: resolved.familiarResolved,
                familiarUnmatched: resolved.familiarUnmatched,
                totalAdded: resolved.songIDs.count, error: nil))
        } catch let error as DixmixError {
            Log.info("  ! \(name): \(error.code): \(error.message)")
            results.append(PlaylistCommitResult(
                mix: plan.mix, name: name, cleanup: cleanup, playlistID: nil,
                familiarResolved: resolved.familiarResolved,
                familiarUnmatched: resolved.familiarUnmatched,
                totalAdded: 0, error: "\(error.code): \(error.message)"))
        } catch {
            results.append(PlaylistCommitResult(
                mix: plan.mix, name: name, cleanup: cleanup, playlistID: nil,
                familiarResolved: resolved.familiarResolved,
                familiarUnmatched: resolved.familiarUnmatched,
                totalAdded: 0, error: "\(error)"))
        }
    }
    return results
}
