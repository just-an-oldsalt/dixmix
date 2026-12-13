import Foundation

// MARK: - Agent-facing JSON (--json on stdout)

struct SearchHit: Codable, Sendable {
    let type: String
    let id: String
    let name: String
    let artist: String?
    let genres: [String]
}

struct SearchResult: Codable, Sendable {
    let generated: String
    let term: String
    let hits: [SearchHit]
}

struct PlaylistsListResult: Codable, Sendable {
    let generated: String
    let playlists: [LibraryPlaylist]
}

struct PlaylistWriteResult: Codable, Sendable {
    let generated: String
    let name: String
    let playlistID: String?
    let trackCount: Int
    let cleanup: PlaylistCleanup?
    let committed: Bool

    enum CodingKeys: String, CodingKey {
        case generated, name, cleanup, committed
        case playlistID = "playlist_id"
        case trackCount = "track_count"
    }
}

struct LibraryAddResult: Codable, Sendable {
    let generated: String
    let added: Int
    let songIDs: [String]

    enum CodingKeys: String, CodingKey {
        case generated, added
        case songIDs = "song_ids"
    }
}