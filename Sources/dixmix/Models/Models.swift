import Foundation

// MARK: - Library snapshot

/// The `library` command's output: totals, taste profile, and full track list.
/// Consumed by `discover`/`build` via `--snapshot <path>`.
struct Snapshot: Codable, Sendable {
    let generated: String
    let trackCount: Int
    let profile: TasteProfile
    let tracks: [Track]
}

// MARK: - Discovery

/// A single catalogue song proposed for a mix. Mirrors `musickit.py::_song` plus
/// a `via` provenance string ("new release · X", "catalogue gap · X",
/// "new artist · X").
struct Candidate: Codable, Sendable {
    let id: String
    let artist: String
    let name: String
    let date: String?
    /// Catalogue genre names, used to screen the candidate against its mix.
    /// Empty when re-reading a candidates file written before this field existed —
    /// an empty list screens as ``Buckets/GenreVerdict/unknown``, i.e. it is kept,
    /// so `--candidates` against an old file behaves exactly as it did.
    var genres: [String] = []
    var via: String?

    init(id: String, artist: String, name: String, date: String?, genres: [String] = [], via: String? = nil) {
        self.id = id
        self.artist = artist
        self.name = name
        self.date = date
        self.genres = genres
        self.via = via
    }

    // Written by hand because a synthesized `Decodable` treats every
    // non-Optional property as required — property defaults apply only to the
    // memberwise init — which would make old candidate files undecodable.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        artist = try c.decode(String.self, forKey: .artist)
        name = try c.decode(String.self, forKey: .name)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        genres = try c.decodeIfPresent([String].self, forKey: .genres) ?? []
        via = try c.decodeIfPresent(String.self, forKey: .via)
    }
}

/// A candidate dropped because its catalogue genres belong to a different mix.
/// Kept in the output so an off-genre result is visible and diagnosable rather
/// than silently vanishing — if the mixes look thin, this is the first thing to
/// read.
struct GenreRejection: Codable, Sendable {
    let artist: String
    /// The song, or nil when a whole artist was screened out before their songs
    /// were fetched.
    let name: String?
    let genres: [String]
    let via: String?

    /// Compact log form, e.g. `Cudmos [Dance, Electronic]`.
    var label: String {
        let who = name.map { "\(artist) — \($0)" } ?? artist
        return "\(who) [\(genres.joined(separator: ", "))]"
    }
}

/// Per-mix discovery output. `knownNew` = new songs from artists you already
/// know (latest release + catalogue gaps); `newArtist` = top songs from
/// similar, new-to-you artists. (`discover.py`.)
struct MixDiscovery: Codable, Sendable {
    let mix: String
    let seeds: [String]
    let newArtists: [String]
    let knownNew: [Candidate]
    let newArtist: [Candidate]
    /// Candidates screened out by the genre filter. Empty when the filter is off
    /// or nothing was rejected; absent from files written before it existed.
    var genreRejected: [GenreRejection] = []

    init(
        mix: String, seeds: [String], newArtists: [String],
        knownNew: [Candidate], newArtist: [Candidate], genreRejected: [GenreRejection] = []
    ) {
        self.mix = mix
        self.seeds = seeds
        self.newArtists = newArtists
        self.knownNew = knownNew
        self.newArtist = newArtist
        self.genreRejected = genreRejected
    }

    // Hand-written for the same reason as ``Candidate``: so a candidates file
    // from an older build still decodes.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mix = try c.decode(String.self, forKey: .mix)
        seeds = try c.decode([String].self, forKey: .seeds)
        newArtists = try c.decode([String].self, forKey: .newArtists)
        knownNew = try c.decode([Candidate].self, forKey: .knownNew)
        newArtist = try c.decode([Candidate].self, forKey: .newArtist)
        genreRejected = try c.decodeIfPresent([GenreRejection].self, forKey: .genreRejected) ?? []
    }
}

/// The `discover` command's output.
struct DiscoveryResult: Codable, Sendable {
    let generated: String
    let mixes: [MixDiscovery]
}

// MARK: - Build

/// One resolved slot in a mix plan.
struct PlanEntry: Codable, Sendable {
    /// `"familiar"`, `"known_new"`, or `"new_artist"`.
    let source: String
    /// Apple Music catalogue song ID (new lanes only).
    let catalogID: String?
    /// Local library persistent ID (familiar lane only).
    let persistentId: String?
    let artist: String
    let name: String
    /// Discovery provenance (new lanes only).
    let via: String?
}

/// Lane counts for a mix.
struct PlanCounts: Codable, Sendable {
    let familiar: Int
    let knownNew: Int
    let newArtist: Int
    let total: Int
}

/// A fully-resolved plan for one mix: the three blended lanes plus counts.
struct MixPlan: Codable, Sendable {
    let mix: String
    let counts: PlanCounts
    let familiar: [PlanEntry]
    let knownNew: [PlanEntry]
    let newArtist: [PlanEntry]
}

/// What happened when dixmix removed the previous build's playlist before
/// writing the new one.
struct PlaylistCleanup: Codable, Sendable {
    /// Always `"apple-events"` — the Apple Music REST API cannot delete library
    /// playlists. Recorded explicitly so the JSON says which mechanism ran.
    let method: String
    /// Playlists matched and deleted, or nil if the delete errored.
    let deleted: Int?
    /// Same-name playlists still visible in the REST library listing afterwards,
    /// or nil if the listing could not be read. Non-zero is usually iCloud sync
    /// lag rather than a failed delete — see ``MusicAPIClient/removeExistingPlaylists(named:)``.
    let remainingInListing: Int?
    let error: String?

    /// One-line log form.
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

/// Result of committing one mix to a library playlist.
struct PlaylistCommitResult: Codable, Sendable {
    let mix: String
    let name: String
    /// How the previous same-name playlist was removed before this write.
    let cleanup: PlaylistCleanup
    /// The new playlist's id, or nil if creation failed.
    let playlistID: String?
    /// Familiar tracks resolved to catalogue song IDs (included in the playlist).
    let familiarResolved: Int
    /// Familiar tracks not found on the catalogue and therefore skipped.
    let familiarUnmatched: Int
    /// Total catalogue songs written to the playlist (familiar + new lanes).
    let totalAdded: Int
    let error: String?
}

/// The `build` command's output.
struct BuildResult: Codable, Sendable {
    let generated: String
    let newRatio: Double
    /// The prefix these playlists were written under.
    let playlistPrefix: String
    /// Familiar-lane rotation strength and the seed it was applied with — enough
    /// to reproduce this exact build with `--familiar-rotation` / `--rotation-seed`.
    let familiarRotation: Double
    let rotationSeed: String
    let committed: Bool
    let mixes: [MixPlan]
    /// Present only when writes were performed (not `--dry-run`).
    let playlists: [PlaylistCommitResult]?
    /// Human-readable caveat, e.g. the dry-run note. Nil on committed runs.
    let note: String?
}

// MARK: - Weekly

/// The `weekly` command's output: the full library→discover→build pipeline.
struct WeeklyResult: Codable, Sendable {
    let generated: String
    let profile: TasteProfile
    let discovery: DiscoveryResult
    let build: BuildResult
}
