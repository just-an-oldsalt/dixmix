import Foundation

// Decodable mirrors of the Apple Music REST JSON. These keep Apple's camelCase
// wire format (artistName, releaseDate) and are decoded with a plain JSONDecoder
// inside MusicAPIClient — distinct from the snake_case decoder used for our own
// files.

/// Generic `{ "data": [ ... ] }` wrapper used by artist/album views.
struct DataEnvelope<T: Decodable & Sendable>: Decodable, Sendable where T: Sendable {
    let data: [T]
}

/// A paginated `{ "data": [ ... ], "next": "…" }` collection (library views).
/// `next` is a relative path+query cursor, absent on the final page.
struct PaginatedEnvelope<T: Decodable & Sendable>: Decodable, Sendable where T: Sendable {
    let data: [T]
    let next: String?
}

/// Catalogue search response.
struct SearchResponse: Decodable, Sendable {
    struct Results: Decodable, Sendable {
        let artists: DataEnvelope<ArtistResource>?
        let songs: DataEnvelope<SongResource>?
    }
    let results: Results
}

/// An artist resource (search hits, similar-artists view).
///
/// `genreNames` is included on search and relationship responses.
struct ArtistResource: Decodable, Sendable {
    struct Attributes: Decodable, Sendable {
        let name: String
        let genreNames: [String]?
    }
    let id: String
    let attributes: Attributes?
}

/// A song resource (top-songs, album tracks). All attributes optional to survive
/// partial metadata.
struct SongResource: Decodable, Sendable {
    struct Attributes: Decodable, Sendable {
        let name: String?
        let artistName: String?
        let releaseDate: String?
        let genreNames: [String]?
    }
    let id: String
    let attributes: Attributes?
}

/// A library-playlist resource (returned after creation and when listing).
struct PlaylistResource: Decodable, Sendable {
    struct Attributes: Decodable, Sendable { let name: String? }
    let id: String
    let attributes: Attributes?
}

/// Summary row for `playlists list`.
struct LibraryPlaylist: Codable, Sendable {
    let id: String
    let name: String
}
