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

    /// An explicit running order for the playlist, when one was supplied rather
    /// than generated — see ``SelectionDocument``.
    ///
    /// ``MixBuilder`` blends by lane and has no opinion about sequencing, so a
    /// generated plan leaves this nil and is written familiar-then-known_new-
    /// then-new_artist. A curated plan does have an opinion (that's most of what
    /// curating *is*), so its order is carried separately and the three lanes
    /// become a by-source grouping for reporting only. Nil encodes as an absent
    /// key, so generated output is unchanged.
    let order: [PlanEntry]?

    /// The playlist in the order it should be written.
    var ordered: [PlanEntry] { order ?? (familiar + knownNew + newArtist) }
}

// MARK: - Curated selection

/// One track in a curated selection. Everything but `artist` and `name` is
/// optional: a curator that only knows "this song by this artist" produces a
/// valid entry, and commit-time catalogue resolution fills in the rest.
///
/// Keys are declared explicitly and this type is read with a **plain** decoder
/// (see ``JSON/loadExternal(_:from:)``) rather than the `convertFromSnakeCase`
/// one used for dixmix's own files. That strategy is not the inverse of
/// `convertToSnakeCase`: it maps `catalog_id` to `catalogId`, which does not
/// match a property named `catalogID`, so every supplied catalogue ID would
/// silently decode as nil and be re-searched. This file format is authored by
/// other programs, so it is pinned here instead of inherited from a strategy.
struct SelectionTrack: Codable, Sendable {
    let artist: String
    let name: String
    /// Apple Music catalogue song ID, when the curator had one (e.g. it came
    /// straight from `discover`). Skips the catalogue search at commit time.
    let catalogID: String?
    /// Local library persistent ID, informational only.
    let persistentId: String?
    /// `"familiar"`, `"known_new"`, or `"new_artist"`. Only affects reporting;
    /// inferred from whether a `catalog_id` is present when omitted.
    let source: String?
    /// Free-text provenance, echoed into the build result.
    let via: String?

    enum CodingKeys: String, CodingKey {
        case artist, name, source, via
        case catalogID = "catalog_id"
        case persistentId = "persistent_id"
    }
}

/// One mix's curated running order.
struct SelectionMix: Codable, Sendable {
    let mix: String
    let tracks: [SelectionTrack]
}

/// An externally-supplied playlist selection — the write path for a curatorial
/// decision made outside the deterministic builder.
///
/// `discover` proposes candidates and `build` picks from them by rule; this is
/// the seam that lets something else do the picking (a model, a script, a human
/// editing JSON) and still get the resolve-and-commit machinery, which is the
/// part that genuinely needs code: catalogue ID resolution, playlist cleanup via
/// Apple Events, and the ordered write.
struct SelectionDocument: Codable, Sendable {
    let generated: String?
    let mixes: [SelectionMix]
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
