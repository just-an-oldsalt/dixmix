import Foundation

/// Write each mix plan to a "&lt;prefix&gt; · &lt;name&gt;" library playlist, shared by
/// `build` and `weekly` (single-mix builds pass a filtered `plans` but flow
/// through here too). The prefix is configurable — see
/// ``TasteConfig/PlaylistRules``.
///
/// Per mix, to REPLACE-not-duplicate: delete the old same-name playlist(s)
/// through Music.app via Apple Events (`MusicControl`), then create the new one.
/// Apple Events see the real local library instantly, so this removes prior
/// builds' playlists AND same-session duplicates — unlike the Apple Music REST
/// API, which has no delete-playlist operation at all and, where a DELETE
/// responds, returns 2xx while leaving the playlist. The catalogue id we get
/// back is recorded in `managed_playlists.json` purely as bookkeeping (it is NOT
/// used for deletion). A per-mix failure is recorded and does not abort the rest.
func commitPlans(
    _ plans: [MixPlan],
    client: MusicAPIClient,
    playlist: TasteConfig.PlaylistRules
) async -> [PlaylistCommitResult] {
    var managed = ManagedPlaylistStore.load()
    var results: [PlaylistCommitResult] = []

    for plan in plans {
        let name = playlist.name(for: plan.mix)

        // Dedup via Music.app (in-process Apple Events) — the reliable mechanism.
        let dedup = await MusicControl.deletePlaylists(named: name)
        let cleanup = PlaylistCleanup(method: "apple-events", deleted: dedup.deleted, error: dedup.error)
        Log.info("  \(name): cleanup — \(cleanup.summary)")

        // Resolve familiar → catalogue IDs and create the new playlist.
        let resolved = await MixBuilder.resolve(plan: plan, using: client)
        do {
            let id = try await client.createLibraryPlaylist(
                name: name,
                description: "dixmix curated blend",
                songIDs: resolved.songIDs
            )
            // Track (or clear) the managed id for this name.
            if let id { managed[name] = id } else { managed[name] = nil }
            Log.info("  wrote \(name) — \(resolved.songIDs.count) tracks "
                + "(familiar \(resolved.familiarResolved) resolved / \(resolved.familiarUnmatched) unmatched)")
            results.append(PlaylistCommitResult(
                mix: plan.mix, name: name, cleanup: cleanup, playlistID: id,
                familiarResolved: resolved.familiarResolved,
                familiarUnmatched: resolved.familiarUnmatched,
                totalAdded: resolved.songIDs.count, error: nil))
        } catch let error as DixmixError {
            managed[name] = nil   // old one was deleted, new one wasn't created
            Log.info("  ! \(name): \(error.code): \(error.message)")
            results.append(PlaylistCommitResult(
                mix: plan.mix, name: name, cleanup: cleanup, playlistID: nil,
                familiarResolved: resolved.familiarResolved,
                familiarUnmatched: resolved.familiarUnmatched,
                totalAdded: 0, error: "\(error.code): \(error.message)"))
        } catch {
            managed[name] = nil
            results.append(PlaylistCommitResult(
                mix: plan.mix, name: name, cleanup: cleanup, playlistID: nil,
                familiarResolved: resolved.familiarResolved,
                familiarUnmatched: resolved.familiarUnmatched,
                totalAdded: 0, error: "\(error)"))
        }
    }

    // Persist the updated name → id map for the next build.
    ManagedPlaylistStore.save(managed)
    return results
}
