import Foundation

// Decodable mirrors of the Apple Music REST JSON. These keep Apple's camelCase
// wire format (artistName, releaseDate) and are decoded with a plain JSONDecoder
// inside MusicAPIClient. Under the MusicDataRequest transport we still parse the
// raw response JSON ourselves — only the transport changed, not these models.

/// Generic `{ "data": [ ... ] }` wrapper used by artist/album views.
struct DataEnvelope<T: Decodable>: Decodable {
    let data: [T]
}

/// A paginated `{ "data": [ ... ], "next": "…", "meta": { "total": N } }`
/// collection (library views). `next` is a relative path+query cursor, absent on
/// the final page; `meta.total` (when present) lets us page by parallel offsets.
struct PaginatedEnvelope<T: Decodable>: Decodable {
    struct Meta: Decodable { let total: Int? }
    let data: [T]
    let next: String?
    let meta: Meta?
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
    struct Description: Decodable { let standard: String? }
    struct Attributes: Decodable {
        let name: String?
        let description: Description?
    }
    let id: String
    let attributes: Attributes?
}

/// A ratings resource: `{ id, type: "ratings", attributes: { value } }`.
/// `value` is 1 (loved) or -1 (disliked); unrated songs are simply absent.
struct RatingResource: Decodable {
    struct Attributes: Decodable { let value: Int? }
    let id: String
    let attributes: Attributes?
}

/// A library-song resource inside a playlist's `tracks` relationship. The
/// catalogue equivalent id (needed to restore the track) lives in
/// `attributes.playParams.catalogId` when the song came from the catalogue;
/// purely local songs have none.
struct LibraryTrackResource: Decodable, Sendable {
    struct PlayParams: Decodable, Sendable { let catalogId: String? }
    struct Attributes: Decodable, Sendable {
        let name: String?
        let artistName: String?
        let playParams: PlayParams?
    }
    let id: String
    let attributes: Attributes?
}
