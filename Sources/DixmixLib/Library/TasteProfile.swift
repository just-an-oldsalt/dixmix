import Foundation

/// Aggregated genre stats for the taste profile.
struct GenreEntry: Codable, Sendable {
    let name: String
    let tracks: Int
    let plays: Int
    let skips: Int
}

/// Aggregated artist stats for the taste profile.
struct ArtistEntry: Codable, Sendable {
    let name: String
    let tracks: Int
    let plays: Int
    let skips: Int
}

/// A rollup of the library's shape: totals, discovery-pool size, and the top
/// genres/artists by play. Ported from `curator.py::cmd_snapshot`.
struct TasteProfile: Codable, Sendable {
    let generated: String
    let totalTracks: Int
    let totalPlays: Int
    let totalSkips: Int
    /// Count of low-play tracks (`playCount <= 3`) — the local discovery pool.
    let discoveryPoolSize: Int
    /// Genres sorted by plays desc, then name asc (deterministic).
    let genres: [GenreEntry]
    /// Top 40 artists sorted by plays desc, then name asc.
    let topArtists: [ArtistEntry]

    static func build(from tracks: [Track]) -> TasteProfile {
        var genres: [String: (tracks: Int, plays: Int, skips: Int)] = [:]
        var artists: [String: (tracks: Int, plays: Int, skips: Int)] = [:]

        for t in tracks {
            let g = t.genre.isEmpty ? "(none)" : t.genre
            var gv = genres[g] ?? (0, 0, 0)
            gv.tracks += 1; gv.plays += t.playCount; gv.skips += t.skipCount
            genres[g] = gv

            let a = t.artist.isEmpty ? "(none)" : t.artist
            var av = artists[a] ?? (0, 0, 0)
            av.tracks += 1; av.plays += t.playCount; av.skips += t.skipCount
            artists[a] = av
        }

        let genreEntries = genres
            .map { GenreEntry(name: $0.key, tracks: $0.value.tracks, plays: $0.value.plays, skips: $0.value.skips) }
            .sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.name < $1.name }

        let artistEntries = artists
            .map { ArtistEntry(name: $0.key, tracks: $0.value.tracks, plays: $0.value.plays, skips: $0.value.skips) }
            .sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.name < $1.name }
            .prefix(40)

        return TasteProfile(
            generated: nowISO(),
            totalTracks: tracks.count,
            totalPlays: tracks.reduce(0) { $0 + $1.playCount },
            totalSkips: tracks.reduce(0) { $0 + $1.skipCount },
            discoveryPoolSize: tracks.filter { $0.playCount <= 3 }.count,
            genres: genreEntries,
            topArtists: Array(artistEntries)
        )
    }
}
