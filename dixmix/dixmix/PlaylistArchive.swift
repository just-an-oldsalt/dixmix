import Foundation

/// Playlist backup & restore — the "purge-saver". Reads every library playlist
/// via MusicDataRequest and archives it to a local JSON file; restore recreates
/// playlists from a backup using catalogue song ids.
struct PlaylistArchive {

    /// Snapshot every library playlist to a timestamped backup file.
    /// Read-only against the user's library (only writes a local file).
    func backup() async throws -> BackupSummary {
        try await MusicAccess.ensureAuthorized()
        let client = MusicAPIClient()

        let playlists = try await client.allLibraryPlaylists()
        let storefront = try? await client.currentStorefront()
        let file = BackupFile(generated: nowISO(), storefront: storefront, playlists: playlists)
        let url = try BackupStore.write(file)

        let trackCount = playlists.reduce(0) { $0 + $1.tracks.count }
        let restorable = playlists.reduce(0) { $0 + $1.tracks.filter(\.restorable).count }
        return BackupSummary(
            file: url.lastPathComponent,
            path: url.path,
            generated: file.generated,
            playlists: playlists.count,
            tracks: trackCount,
            restorableTracks: restorable
        )
    }

    /// All existing backups, newest first.
    func list() -> [BackupListing] {
        BackupStore.list()
    }

    /// Recreate playlists from a backup. Restores catalogue tracks only; local /
    /// non-restorable tracks are skipped and counted. Restore ONE named playlist
    /// (`playlist`) or the whole backup. `dryRun` previews counts without writing.
    func restore(file: String, playlist: String?, dryRun: Bool) async throws -> RestoreResult {
        try await MusicAccess.ensureAuthorized()

        let backup = try BackupStore.read(file: file)
        var targets = backup.playlists
        if let playlist {
            targets = targets.filter { $0.name == playlist }
            if targets.isEmpty {
                throw DixmixError(code: "playlist_not_found", message: "No playlist named '\(playlist)' in \(file).")
            }
        }

        let client = MusicAPIClient()
        var results: [RestorePlaylistResult] = []
        for p in targets {
            let ids = p.tracks.filter(\.restorable).compactMap(\.catalogID)
            let skipped = p.tracks.count - ids.count

            if dryRun {
                results.append(RestorePlaylistResult(
                    name: p.name, playlistID: nil, restored: ids.count, skipped: skipped, error: nil))
                continue
            }
            do {
                let id = try await client.createLibraryPlaylist(
                    name: p.name,
                    description: p.description ?? "restored by dixmix",
                    songIDs: ids
                )
                Log.info("  restored \(p.name) — \(ids.count) tracks (\(skipped) skipped)")
                results.append(RestorePlaylistResult(
                    name: p.name, playlistID: id, restored: ids.count, skipped: skipped, error: nil))
            } catch let error as DixmixError {
                results.append(RestorePlaylistResult(
                    name: p.name, playlistID: nil, restored: 0, skipped: skipped,
                    error: "\(error.code): \(error.message)"))
            }
        }
        return RestoreResult(generated: nowISO(), file: file, dryRun: dryRun, playlists: results)
    }
}
