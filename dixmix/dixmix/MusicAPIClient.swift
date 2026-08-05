import Foundation
import MusicKit

/// Thin async wrapper over the Apple Music REST API, transported through
/// MusicKit's `MusicDataRequest`.
///
/// Phase 2 swaps the transport ONLY: endpoint paths, query params, request
/// bodies, and the Codable models are unchanged from the CLI. `MusicDataRequest`
/// injects MusicKit's provisioned developer + user tokens and manages rate
/// limiting, so the CLI's `.p8` developer-token signing, StoreKit user-token
/// minting, `Authorization`/`Music-User-Token` header plumbing, and the
/// hand-rolled pacing/429-retry are all gone. The id caches stay, and the
/// storefront is now the user's own (fetched from MusicKit) rather than a
/// hardcoded "ca".
///
/// All public method signatures are preserved so `DiscoveryEngine`, `MixBuilder`,
/// and `commitPlans` are untouched.
actor MusicAPIClient {
    private let decoder = JSONDecoder()

    // Memoised artist-id lookups (name → id, and known misses).
    private var idCache: [String: String] = [:]
    private var idMisses: Set<String> = []

    // Memoised catalogue song-id lookups (artist⧉title → id, and known misses).
    private var songIDCache: [String: String] = [:]
    private var songIDMisses: Set<String> = []

    // Max library-song pages fetched concurrently. Bounded so MusicDataRequest's
    // own rate limiting isn't tripped.
    private static let pageConcurrency = 8

    // The user's storefront (country code), fetched once from MusicKit.
    private var cachedStorefront: String?

    private func storefront() async throws -> String {
        if let cachedStorefront { return cachedStorefront }
        let code = try await MusicDataRequest.currentCountryCode
        cachedStorefront = code
        return code
    }

    // MARK: - Reads

    /// Best-match catalogue artist id for a name, or nil (memoised). (`artist_id`.)
    func artistID(_ name: String) async throws -> String? {
        let key = TextUtil.norm(name)
        if let hit = idCache[key] { return hit }
        if idMisses.contains(key) { return nil }

        let sf = try await storefront()
        let resp: SearchResponse = try await get(
            "/v1/catalog/\(sf)/search",
            query: ["term": name, "types": "artists", "limit": "1"]
        )
        if let id = resp.results.artists?.data.first?.id {
            idCache[key] = id
            return id
        }
        idMisses.insert(key)
        return nil
    }

    /// Best-match catalogue song id for a library track, or nil (memoised).
    ///
    /// Searches `types=songs`, then keeps only hits whose normalized artist name
    /// matches (so we never resolve a familiar track to another artist's cover),
    /// preferring an exact normalized title and otherwise trusting Apple's
    /// relevance order. A nil result means "not confidently on the catalogue" —
    /// callers skip and count it.
    func resolveSongID(artist: String, title: String) async throws -> String? {
        let key = TextUtil.trackKey(artist, title)
        if let hit = songIDCache[key] { return hit }
        if songIDMisses.contains(key) { return nil }

        let sf = try await storefront()
        let resp: SearchResponse = try await get(
            "/v1/catalog/\(sf)/search",
            query: ["term": "\(artist) \(title)", "types": "songs", "limit": "10"]
        )
        let songs = resp.results.songs?.data ?? []
        let wantArtist = TextUtil.norm(artist)
        let wantTitle = TextUtil.norm(title)

        let artistMatches = songs.filter { TextUtil.norm($0.attributes?.artistName ?? "") == wantArtist }
        let match = artistMatches.first { TextUtil.norm($0.attributes?.name ?? "") == wantTitle }
            ?? artistMatches.first
        if let id = match?.id {
            songIDCache[key] = id
            return id
        }
        songIDMisses.insert(key)
        return nil
    }

    /// Bulk index of the user's library → catalogue song id. Each song is
    /// registered under BOTH its exact ``TextUtil/trackKey`` and its
    /// noise-stripped ``TextUtil/canonicalKey``, so candidates match exact-first
    /// then canonical (see ``LibraryCatalogIndex``). The catalogue id comes from
    /// each library song's `attributes.playParams.catalogId`.
    ///
    /// Returns the process-wide cached index when still fresh (see
    /// ``LibraryIndexCache``). On a miss it fetches page 0 of
    /// `GET /v1/me/library/songs` (limit 100), reads `meta.total`, then fetches
    /// the remaining offsets **concurrently** (bounded to ``pageConcurrency``),
    /// merging pages in ascending-offset order so first-occurrence-wins stays
    /// deterministic. Falls back to sequential cursor paging if `meta.total` is
    /// absent.
    func libraryCatalogIDMap() async throws -> LibraryCatalogIndex {
        if let cached = await LibraryIndexCache.shared.current() { return cached }

        let first: PaginatedEnvelope<LibraryTrackResource> = try await get(
            "/v1/me/library/songs", query: ["limit": "100", "offset": "0"])

        var index = LibraryCatalogIndex()

        if let total = first.meta?.total, total > first.data.count {
            // Parallel offset paging.
            var pages: [Int: [LibraryTrackResource]] = [0: first.data]
            let offsets = Array(stride(from: 100, to: total, by: 100))
            try await withThrowingTaskGroup(of: (Int, [LibraryTrackResource]).self) { group in
                var pending = offsets.makeIterator()
                var inFlight = 0
                for _ in 0 ..< Self.pageConcurrency {
                    guard let offset = pending.next() else { break }
                    group.addTask { [self] in (offset, try await self.fetchSongPage(offset: offset)) }
                    inFlight += 1
                }
                while inFlight > 0, let (offset, data) = try await group.next() {
                    pages[offset] = data
                    inFlight -= 1
                    if let offset = pending.next() {
                        group.addTask { [self] in (offset, try await self.fetchSongPage(offset: offset)) }
                        inFlight += 1
                    }
                }
            }
            for offset in pages.keys.sorted() { mergeSongs(pages[offset]!, into: &index) }
        } else {
            // No total (or single page): sequential cursor fallback.
            mergeSongs(first.data, into: &index)
            var cursor = first.next
            var guardCount = 0
            while let next = cursor,
                  let comps = URLComponents(string: next), !comps.path.isEmpty,
                  guardCount < 400 {
                var query: [String: String] = [:]
                for item in comps.queryItems ?? [] { query[item.name] = item.value }
                let page: PaginatedEnvelope<LibraryTrackResource> = try await get(comps.path, query: query)
                mergeSongs(page.data, into: &index)
                cursor = page.next
                guardCount += 1
            }
        }

        await LibraryIndexCache.shared.store(index)
        return index
    }

    private func fetchSongPage(offset: Int) async throws -> [LibraryTrackResource] {
        let page: PaginatedEnvelope<LibraryTrackResource> = try await get(
            "/v1/me/library/songs", query: ["limit": "100", "offset": String(offset)])
        return page.data
    }

    private func mergeSongs(_ songs: [LibraryTrackResource], into index: inout LibraryCatalogIndex) {
        for r in songs {
            guard let catalogID = r.attributes?.playParams?.catalogId else { continue }
            let artist = r.attributes?.artistName ?? ""
            let name = r.attributes?.name ?? ""
            let exactKey = TextUtil.trackKey(artist, name)
            if index.exact[exactKey] == nil { index.exact[exactKey] = catalogID }
            let canonKey = TextUtil.canonicalKey(artist, name)
            if index.canonical[canonKey] == nil { index.canonical[canonKey] = catalogID }
        }
    }

    /// An artist's popular catalogue songs. (`top_songs`.)
    func topSongs(_ artistID: String, limit: Int) async throws -> [Candidate] {
        let resp: DataEnvelope<SongResource> = try await get(
            artistView(try await storefront(), artistID, "top-songs"),
            query: ["limit": String(limit)]
        )
        return resp.data.map(\.candidate)
    }

    /// Artists Apple considers similar, with ids. (`similar_artist_ids`.)
    func similarArtists(_ artistID: String, limit: Int) async throws -> [SimilarArtist] {
        let resp: DataEnvelope<ArtistResource> = try await get(
            artistView(try await storefront(), artistID, "similar-artists"),
            query: ["limit": String(limit)]
        )
        return resp.data.compactMap { r in
            r.attributes.map { SimilarArtist(id: r.id, name: $0.name, genres: $0.genreNames ?? []) }
        }
    }

    /// A similar artist, with the genres needed to screen it against a mix.
    struct SimilarArtist: Sendable {
        let id: String
        let name: String
        let genres: [String]
    }

    /// Tracks from an artist's newest release. (`latest_release_tracks`.)
    /// - Returns: up to `limit` candidates, or `[]` if the artist has no release.
    func latestReleaseTracks(_ artistID: String, limit: Int) async throws -> [Candidate] {
        let sf = try await storefront()
        let release: DataEnvelope<AlbumResource> = try await get(artistView(sf, artistID, "latest-release"))
        guard let album = release.data.first else { return [] }

        let detail: DataEnvelope<AlbumResource> = try await get("/v1/catalog/\(sf)/albums/\(album.id)")
        let tracks = detail.data.first?.relationships?.tracks?.data ?? []
        return tracks.prefix(limit).map(\.candidate)
    }

    /// The user's storefront (country code), for backup metadata.
    func currentStorefront() async throws -> String {
        try await storefront()
    }

    /// Every library playlist with its ordered tracks — the backup source.
    /// Paginates the playlist list, then each playlist's tracks.
    func allLibraryPlaylists() async throws -> [PlaylistBackup] {
        var path = "/v1/me/library/playlists"
        var query: [String: String] = ["limit": "100"]
        var out: [PlaylistBackup] = []
        for _ in 0..<50 {   // hard page cap
            let page: PaginatedEnvelope<PlaylistResource> = try await get(path, query: query)
            for p in page.data {
                let tracks = (try? await playlistTracks(playlistID: p.id)) ?? []
                out.append(PlaylistBackup(
                    name: p.attributes?.name ?? "(untitled)",
                    description: p.attributes?.description?.standard,
                    tracks: tracks
                ))
            }
            guard let next = page.next, let comps = URLComponents(string: next), !comps.path.isEmpty else { break }
            path = comps.path
            query = [:]
            for item in comps.queryItems ?? [] { query[item.name] = item.value }
        }
        return out
    }

    /// Ordered tracks of one library playlist, mapped to backup rows.
    private func playlistTracks(playlistID: String) async throws -> [BackupTrack] {
        var path = "/v1/me/library/playlists/\(playlistID)/tracks"
        var query: [String: String] = ["limit": "100"]
        var out: [BackupTrack] = []
        for _ in 0..<200 {   // hard page cap
            let page: PaginatedEnvelope<LibraryTrackResource> = try await get(path, query: query)
            out += page.data.map { r in
                let catalogID = r.attributes?.playParams?.catalogId
                return BackupTrack(
                    catalogID: catalogID,
                    name: r.attributes?.name ?? "",
                    artist: r.attributes?.artistName ?? "",
                    restorable: catalogID != nil
                )
            }
            guard let next = page.next, let comps = URLComponents(string: next), !comps.path.isEmpty else { break }
            path = comps.path
            query = [:]
            for item in comps.queryItems ?? [] { query[item.name] = item.value }
        }
        return out
    }

    // MARK: - Writes

    /// Add catalogue songs to the user's library. (`POST /v1/me/library`.)
    func addSongsToLibrary(_ ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        var comps = URLComponents(string: Config.apiBase + "/v1/me/library")!
        comps.queryItems = [URLQueryItem(name: "ids[songs]", value: ids.joined(separator: ","))]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        _ = try await perform(req, context: "add songs to library")
    }

    /// Create a library playlist containing `songIDs` (catalogue songs).
    /// (`POST /v1/me/library/playlists`.) Returns the new playlist id.
    func createLibraryPlaylist(name: String, description: String, songIDs: [String]) async throws -> String? {
        let body: [String: Any] = [
            "attributes": ["name": name, "description": description],
            "relationships": [
                "tracks": ["data": songIDs.map { ["id": $0, "type": "songs"] }],
            ],
        ]
        var req = URLRequest(url: URL(string: Config.apiBase + "/v1/me/library/playlists")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await perform(req, context: "create library playlist")
        return (try? decoder.decode(DataEnvelope<PlaylistResource>.self, from: data))?.data.first?.id
    }

    /// Library playlist ids whose name matches `name` exactly (paged).
    func findPlaylistIDs(named name: String) async throws -> [String] {
        var path = "/v1/me/library/playlists"
        var query: [String: String] = ["limit": "100"]
        var ids: [String] = []
        for _ in 0..<25 {   // hard page cap — libraries rarely have >2500 playlists
            let page: PaginatedEnvelope<PlaylistResource> = try await get(path, query: query)
            ids += page.data.filter { $0.attributes?.name == name }.map(\.id)
            guard let next = page.next, let comps = URLComponents(string: next), !comps.path.isEmpty else {
                break
            }
            path = comps.path
            query = [:]
            for item in comps.queryItems ?? [] { query[item.name] = item.value }
        }
        return ids
    }

    // There is deliberately no delete-playlist method here.
    //
    // The Apple Music API's Playlists endpoints are additive only — get contents,
    // create a playlist, append tracks to one. There is no delete-playlist and no
    // remove-tracks operation, so "replace this playlist" cannot be expressed in
    // REST at all, and a REST-only rebuild duplicates instead of replacing. Where
    // `DELETE /v1/me/library/playlists/{id}` responds it returns 2xx and leaves
    // the playlist in place, which is worse than an error: it looks like success.
    //
    // Three unused methods (`deletePlaylistREST`, `deleteStoredPlaylist`,
    // `removeExistingPlaylists`) survived here after ``Commit`` moved to Apple
    // Events, carrying doc comments that flatly contradicted ``MusicControl``.
    // They are gone. Playlist removal is ``MusicControl/deletePlaylists(named:)``,
    // which talks to Music.app and sees the real local library with no iCloud
    // listing lag.

    // MARK: - Ratings

    /// Set a rating on a catalogue song. (`PUT /v1/me/ratings/songs/{id}`,
    /// body `{"type":"rating","attributes":{"value": <value>}}`.)
    /// `value` is 1 (love) or -1 (dislike).
    func rate(catalogSongID: String, value: Int) async throws {
        let body: [String: Any] = ["type": "rating", "attributes": ["value": value]]
        var req = URLRequest(url: URL(string: Config.apiBase + "/v1/me/ratings/songs/\(catalogSongID)")!)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        _ = try await perform(req, context: "rate song \(catalogSongID)")
    }

    /// Remove a rating. (`DELETE /v1/me/ratings/songs/{id}`.)
    func deleteRating(catalogSongID: String) async throws {
        var req = URLRequest(url: URL(string: Config.apiBase + "/v1/me/ratings/songs/\(catalogSongID)")!)
        req.httpMethod = "DELETE"
        _ = try await perform(req, context: "delete rating \(catalogSongID)")
    }

    /// Existing ratings for the given catalogue song ids → id → value (1 loved,
    /// -1 disliked). Unrated ids are simply absent from the result. Chunked to
    /// stay under the per-request id cap.
    /// (`GET /v1/me/ratings/songs?ids=<comma-list>`.)
    func ratings(catalogSongIDs: [String]) async throws -> [String: Int] {
        var out: [String: Int] = [:]
        for chunk in catalogSongIDs.chunked(into: 300) where !chunk.isEmpty {
            let resp: DataEnvelope<RatingResource> = try await get(
                "/v1/me/ratings/songs",
                query: ["ids": chunk.joined(separator: ",")]
            )
            for r in resp.data { if let value = r.attributes?.value { out[r.id] = value } }
        }
        return out
    }

    // MARK: - Transport (MusicDataRequest)

    private func artistView(_ storefront: String, _ id: String, _ view: String) -> String {
        "/v1/catalog/\(storefront)/artists/\(id)/view/\(view)"
    }

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var comps = URLComponents(string: Config.apiBase + path)!
        if !query.isEmpty {
            comps.queryItems = query
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        let req = URLRequest(url: comps.url!)
        let data = try await perform(req, context: "GET \(path)")
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw DixmixError(code: "decode_error", message: "GET \(path): \(error)")
        }
    }

    /// Execute a prepared `URLRequest` via `MusicDataRequest`, which injects the
    /// provisioned developer + user tokens and manages rate limiting. Non-2xx
    /// statuses throw (which the discovery engine tolerates with `try?` where a
    /// 404 is expected, e.g. an artist with no latest release).
    @discardableResult
    private func perform(_ request: URLRequest, context: String) async throws -> Data {
        do {
            let response = try await MusicDataRequest(urlRequest: request).response()
            return response.data
        } catch {
            throw DixmixError(code: "musickit_error", message: "\(context): \(error)")
        }
    }
}
