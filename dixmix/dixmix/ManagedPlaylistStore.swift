import Foundation

/// Persists the playlist ids dixmix has created, keyed by exact playlist name.
///
/// `GET /v1/me/library/playlists` has iCloud sync lag — a just-created library
/// playlist doesn't appear in the listing for seconds-to-minutes, so a
/// find-by-name lookup is blind to our own recent creates and the next build
/// makes a duplicate. Tracking the id `createLibraryPlaylist` returns lets us
/// delete the prior playlist by its known id (which is reliable) instead of
/// finding it.
///
/// Stored at `…/Application Support/dixmix/managed_playlists.json` as a flat
/// `{ "Mix · <name>": "p.xxxxx" }` map. Uses a PLAIN JSON encoder (no
/// snake_case key conversion) because the keys are human playlist names, not
/// Swift identifiers.
enum ManagedPlaylistStore {
    static var fileURL: URL { AppPaths.support.appendingPathComponent("managed_playlists.json") }

    /// Load the name → id map (empty if absent or unreadable).
    static func load() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    /// Persist the map (best-effort; failures are non-fatal to a build).
    static func save(_ map: [String: String]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(map) else {
            Log.info("managed_playlists: encode failed")
            return
        }
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            Log.info("managed_playlists: write failed — \(error)")
        }
    }
}
