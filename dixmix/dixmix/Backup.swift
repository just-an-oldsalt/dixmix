import Foundation

// MARK: - Backup file model

/// One track inside a backed-up playlist.
///
/// `catalogID` is the Apple Music catalogue song id (from the library song's
/// `playParams.catalogId`) when present — that's what makes the track
/// restorable. Purely local / non-catalogue tracks have no catalogue id, keep
/// their name/artist for readability, and are marked `restorable: false`.
struct BackupTrack: Codable, Sendable {
    let catalogID: String?
    let name: String
    let artist: String
    let restorable: Bool
}

/// One backed-up library playlist.
struct PlaylistBackup: Codable, Sendable {
    let name: String
    let description: String?
    let tracks: [BackupTrack]
}

/// A whole-library playlist backup document.
struct BackupFile: Codable, Sendable {
    let generated: String
    let storefront: String?
    let playlists: [PlaylistBackup]
}

/// A row for `list_backups`.
struct BackupListing: Codable, Sendable {
    let file: String
    let path: String
    let generated: String
    let playlists: Int
}

/// Result of `backup_playlists`.
struct BackupSummary: Codable, Sendable {
    let file: String
    let path: String
    let generated: String
    let playlists: Int
    let tracks: Int
    let restorableTracks: Int
}

// MARK: - Restore result model

/// Per-playlist restore outcome.
struct RestorePlaylistResult: Codable, Sendable {
    let name: String
    /// New playlist id (nil on dry run or failure).
    let playlistID: String?
    /// Catalogue tracks written to the recreated playlist.
    let restored: Int
    /// Non-restorable (local / non-catalogue) tracks skipped.
    let skipped: Int
    let error: String?
}

/// Result of `restore_backup`.
struct RestoreResult: Codable, Sendable {
    let generated: String
    let file: String
    let dryRun: Bool
    let playlists: [RestorePlaylistResult]
}

// MARK: - Backup store

/// Reads/writes timestamped backup JSON under
/// `…/Application Support/dixmix/backups/`.
enum BackupStore {
    static var directory: URL { AppPaths.backups }

    /// Write a backup to `backup-<ISO>.json` (colons sanitized for the filename).
    static func write(_ file: BackupFile) throws -> URL {
        let stamp = file.generated.replacingOccurrences(of: ":", with: "-")
        let url = directory.appendingPathComponent("backup-\(stamp).json")
        try JSON.write(file, to: url)
        return url
    }

    /// List backups newest-first (filename sorts descending on the ISO stamp).
    static func list() -> [BackupListing] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        return urls
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .compactMap { url in
                guard let f = try? JSON.read(BackupFile.self, from: url) else { return nil }
                return BackupListing(
                    file: url.lastPathComponent,
                    path: url.path,
                    generated: f.generated,
                    playlists: f.playlists.count
                )
            }
    }

    /// Resolve `file` (a bare filename in the backups dir, or an absolute path)
    /// and decode it.
    static func read(file: String) throws -> BackupFile {
        let url = file.hasPrefix("/")
            ? URL(fileURLWithPath: file)
            : directory.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DixmixError(code: "backup_not_found", message: "No backup at \(url.path).")
        }
        return try JSON.read(BackupFile.self, from: url)
    }
}
