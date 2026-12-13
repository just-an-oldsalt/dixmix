import Foundation

/// Thin async wrapper over the Apple Music REST API.
///
/// An actor so the artist-id cache and token state stay race-free while
/// discovery fans out across mixes. Catalogue reads need only the developer
/// token; `/v1/me/...` writes additionally send the Music User Token. Ported
/// from `musickit.py` (reads) with the write endpoints added for the port.
actor MusicAPIClient {
    private let devToken: String
    private let userToken: String?
    private let session: URLSession
    private let decoder = JSONDecoder()

    // Memoised artist-id lookups (name → id, and known misses).
    private var idCache: [String: String] = [:]
    private var idMisses: Set<String> = []

    // Memoised catalogue song-id lookups (artist⧉title → id, and known misses).
    private var songIDCache: [String: String] = [:]
    private var songIDMisses: Set<String> = []

    // Self-pacing rate control. `nextRequestTime` is reserved synchronously
    // before any suspension, so concurrent callers queue with `minInterval`
    // spacing despite actor reentrancy. 429s additionally back off + retry.
    private var nextRequestTime = Date.distantPast
    private let minInterval: TimeInterval = 0.2   // ~5 req/s
    private let maxRetries = 4

    init(devToken: String, userToken: String? = nil) {
        self.devToken = devToken
        self.userToken = userToken
        self.session = URLSession(configuration: .default)
    }

    // MARK: - Reads

    /// Best-match catalogue artist id for a name, or nil (memoised). (`artist_id`.)
    func artistID(_ name: String) async throws -> String? {
        let key = Text.norm(name)
        if let hit = idCache[key] { return hit }
        if idMisses.contains(key) { return nil }

        let resp: SearchResponse = try await get(
            "/v1/catalog/\(Config.storefront)/search",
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
        let key = Text.trackKey(artist, title)
        if let hit = songIDCache[key] { return hit }
        if songIDMisses.contains(key) { return nil }

        let resp: SearchResponse = try await get(
            "/v1/catalog/\(Config.storefront)/search",
            query: ["term": "\(artist) \(title)", "types": "songs", "limit": "10"]
        )
        let songs = resp.results.songs?.data ?? []
        let wantArtist = Text.norm(artist)
        let wantTitle = Text.norm(title)

        let artistMatches = songs.filter { Text.norm($0.attributes?.artistName ?? "") == wantArtist }
        let match = artistMatches.first { Text.norm($0.attributes?.name ?? "") == wantTitle }
            ?? artistMatches.first
        if let id = match?.id {
            songIDCache[key] = id
            return id
        }
        songIDMisses.insert(key)
        return nil
    }

    /// An artist's popular catalogue songs. (`top_songs`.)
    func topSongs(_ artistID: String, limit: Int) async throws -> [Candidate] {
        let resp: DataEnvelope<SongResource> = try await get(
            artistView(artistID, "top-songs"),
            query: ["limit": String(limit)]
        )
        return resp.data.map(\.candidate)
    }

    /// A similar artist, with the genres needed to screen it against a mix.
    struct SimilarArtist: Sendable {
        let id: String
        let name: String
        let genres: [String]
    }

    /// Artists Apple considers similar, with ids and genres. (`similar_artist_ids`.)
    ///
    /// Note this is a listening-behaviour graph, not a genre graph — callers must
    /// screen the result if they care what genre comes back. `genreNames` is part
    /// of the artist attributes already in this response, so screening is free.
    func similarArtists(_ artistID: String, limit: Int) async throws -> [SimilarArtist] {
        let resp: DataEnvelope<ArtistResource> = try await get(
            artistView(artistID, "similar-artists"),
            query: ["limit": String(limit)]
        )
        return resp.data.compactMap { r in
            r.attributes.map { SimilarArtist(id: r.id, name: $0.name, genres: $0.genreNames ?? []) }
        }
    }

    /// Tracks from an artist's newest release. (`latest_release_tracks`.)
    /// - Returns: up to `limit` candidates, or `[]` if the artist has no release.
    func latestReleaseTracks(_ artistID: String, limit: Int) async throws -> [Candidate] {
        let release: DataEnvelope<AlbumResource> = try await get(artistView(artistID, "latest-release"))
        guard let album = release.data.first else { return [] }

        let detail: DataEnvelope<AlbumResource> = try await get(
            "/v1/catalog/\(Config.storefront)/albums/\(album.id)"
        )
        let tracks = detail.data.first?.relationships?.tracks?.data ?? []
        return tracks.prefix(limit).map(\.candidate)
    }

    // MARK: - Writes (require the Music User Token)

    /// Add catalogue songs to the user's library. (`POST /v1/me/library`.)
    func addSongsToLibrary(_ ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        var comps = URLComponents(string: Config.apiBase + "/v1/me/library")!
        comps.queryItems = [URLQueryItem(name: "ids[songs]", value: ids.joined(separator: ","))]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        try authorize(&req, requireUser: true)
        _ = try await send(req, context: "add songs to library")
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
        try authorize(&req, requireUser: true)
        let data = try await send(req, context: "create library playlist")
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

    /// Idempotency: remove any existing library playlist(s) with this exact name
    /// so a rebuild replaces rather than duplicates.
    ///
    /// **This does not go through REST, by necessity.** The Apple Music API's
    /// Playlists endpoints are additive only — get contents, create a playlist,
    /// append tracks. There is no delete-playlist and no remove-tracks operation,
    /// so "replace" cannot be expressed in REST at all. Earlier revisions attempted
    /// `DELETE /v1/me/library/playlists/{id}` and fell back to Apple Events on
    /// failure; every run took that fallback, which is why the log carried
    /// "REST DELETE refused" on all five playlists, every week. The attempt is
    /// gone — it was a guaranteed wasted round-trip and a misleading log line.
    ///
    /// Cleanup is therefore Apple Events, then *verified* against REST: the
    /// library listing is re-read to confirm nothing with this name survives.
    /// Verification is advisory — `GET /v1/me/library/playlists` lags iCloud sync,
    /// so a freshly deleted playlist can linger in the listing for a while. A
    /// non-empty result means "worth a look", not "cleanup failed", and is
    /// reported as such rather than treated as an error.
    func removeExistingPlaylists(named name: String) async -> PlaylistCleanup {
        let deletion = musicDeletePlaylists(named: name)

        // Verify via REST. A listing failure is not a cleanup failure — say so.
        var remaining: Int? = nil
        if let ids = try? await findPlaylistIDs(named: name) {
            remaining = ids.count
        }
        return PlaylistCleanup(
            method: "apple-events",
            deleted: deletion.deleted,
            remainingInListing: remaining,
            error: deletion.error
        )
    }

    // MARK: - Plumbing

    private func artistView(_ id: String, _ view: String) -> String {
        "/v1/catalog/\(Config.storefront)/artists/\(id)/view/\(view)"
    }

    private func authorize(_ req: inout URLRequest, requireUser: Bool) throws {
        req.setValue("Bearer \(devToken)", forHTTPHeaderField: "Authorization")
        if requireUser {
            guard let userToken else {
                throw DixmixError(code: "no_user_token", message: "This write needs a Music User Token.")
            }
            req.setValue(userToken, forHTTPHeaderField: "Music-User-Token")
        } else if let userToken {
            req.setValue(userToken, forHTTPHeaderField: "Music-User-Token")
        }
    }

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var comps = URLComponents(string: Config.apiBase + path)!
        if !query.isEmpty {
            comps.queryItems = query
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var req = URLRequest(url: comps.url!)
        try authorize(&req, requireUser: false)
        let data = try await send(req, context: "GET \(path)")
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw DixmixError(code: "decode_error", message: "GET \(path): \(error)")
        }
    }

    /// Reserve the next request slot and wait for it. The state mutation is
    /// synchronous (no await between read and write), so reentrant callers each
    /// grab a distinct, monotonically increasing slot.
    private func pace() async {
        let now = Date()
        let wait = nextRequestTime.timeIntervalSince(now)
        nextRequestTime = (wait > 0 ? nextRequestTime : now).addingTimeInterval(minInterval)
        if wait > 0 {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }

    @discardableResult
    private func send(_ req: URLRequest, context: String) async throws -> Data {
        var attempt = 0
        while true {
            await pace()
            let data: Data
            let resp: URLResponse
            do {
                (data, resp) = try await session.data(for: req)
            } catch {
                throw DixmixError(code: "network_error", message: "\(context): \(error)")
            }
            guard let http = resp as? HTTPURLResponse else {
                throw DixmixError(code: "http_error", message: "\(context): no HTTP response")
            }
            if http.statusCode == 429, attempt < maxRetries {
                attempt += 1
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 0
                let backoff = max(retryAfter, pow(2.0, Double(attempt)) * 0.5)   // 1, 2, 4, 8s
                Log.info("429 on \(context) — backing off \(backoff)s (retry \(attempt)/\(maxRetries))")
                try? await Task.sleep(nanoseconds: UInt64(backoff * 1_000_000_000))
                continue
            }
            guard (200..<300).contains(http.statusCode) else {
                let snippet = String(data: data.prefix(400), encoding: .utf8) ?? ""
                throw DixmixError(code: "http_\(http.statusCode)", message: "\(context): \(snippet)")
            }
            return data
        }
    }
}
