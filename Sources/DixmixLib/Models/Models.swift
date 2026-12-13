import Foundation

// MARK: - Library snapshot

/// The `library` command's output: totals, taste profile, and full track list.
struct Snapshot: Codable, Sendable {
    let generated: String
    let trackCount: Int
    let profile: TasteProfile
    let tracks: [Track]
}

// MARK: - Playlist writes

/// What happened when dixmix removed same-named library playlists before a write.
struct PlaylistCleanup: Codable, Sendable {
    /// Always `"apple-events"` — the Apple Music REST API cannot delete library playlists.
    let method: String
    let deleted: Int?
    let remainingInListing: Int?
    let error: String?

    var summary: String {
        var parts: [String] = []
        if let error {
            parts.append("failed — \(error)")
        } else {
            parts.append("removed \(deleted ?? 0)")
        }
        switch remainingInListing {
        case .none: parts.append("listing unavailable")
        case .some(0): parts.append("verified clear")
        case .some(let n): parts.append("\(n) still in listing (iCloud lag?)")
        }
        return parts.joined(separator: ", ")
    }
}