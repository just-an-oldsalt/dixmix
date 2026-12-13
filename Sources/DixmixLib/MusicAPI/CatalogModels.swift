import Foundation

// Decodable mirrors of the Apple Music REST JSON. These keep Apple's camelCase
// wire format (artistName, releaseDate) and are decoded with a plain JSONDecoder
// inside MusicAPIClient — distinct from the snake_case decoder used for our own
// files.

/// Generic `{ "data": [ ... ] }` wrapper used by artist/album views.
struct DataEnvelope<T: Decodable>: Decodable {
    let data: [T]
}

/// A paginated `{ "data": [ ... ], "next": "…" }` collection (library views).
/// `next` is a relative path+query cursor, absent on the final page.
struct PaginatedEnvelope<T: Decodable>: Decodable {
    let data: [T]
    let next: String?
}

/// Catalogue search response.
struct SearchResponse: Decodable {
    struct Results: Decodable {
        let artists: DataEnvelope<ArtistResource>?
        let songs: DataEnvelope<SongResource>?
    }
    let results: Results
}

/// An artist resource (search hits, similar-artists view).
///
/// `genreNames` rides along in the same responses we already fetch, so genre
/// screening in ``DiscoveryEngine`` costs no extra requests.
struct ArtistResource: Decodable {
    struct Attributes: Decodable {
        let name: String
        let genreNames: [String]?
    }
    let id: String
    let attributes: Attributes?
}

/// A song resource (top-songs, album tracks). All attributes optional to survive
/// partial metadata.
struct SongResource: Decodable {
    struct Attributes: Decodable {
        let name: String?
        let artistName: String?
        let releaseDate: String?
        let genreNames: [String]?
    }
    let id: String
    let attributes: Attributes?

    /// Project to the tool's ``Candidate`` shape (`via` filled in by the caller).
    var candidate: Candidate {
        Candidate(
            id: id,
            artist: attributes?.artistName ?? "",
            name: attributes?.name ?? "",
            date: attributes?.releaseDate,
            genres: attributes?.genreNames ?? [],
            via: nil
        )
    }
}

/// An album resource (latest-release view + album detail with track relationships).
struct AlbumResource: Decodable {
    struct Attributes: Decodable {
        let name: String?
        let releaseDate: String?
    }
    struct Relationships: Decodable {
        let tracks: DataEnvelope<SongResource>?
    }
    let id: String
    let attributes: Attributes?
    let relationships: Relationships?
}

/// A library-playlist resource (returned after creation and when listing).
struct PlaylistResource: Decodable {
    struct Attributes: Decodable { let name: String? }
    let id: String
    let attributes: Attributes?
}
