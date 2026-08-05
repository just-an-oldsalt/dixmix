import Foundation

/// The user-editable curation taxonomy + tuning, loaded from
/// `…/Application Support/dixmix/taste.json`.
///
/// This replaces the previously hardcoded `Buckets` (genre→mix map, outlaw
/// artist split, mix order) and the `Config.Curation`/`Config.Discovery` tuning
/// enums. ``defaultConfig`` reproduces those exact values, so a fresh install
/// (which writes the defaults on first run) curates identically to before.
struct TasteConfig: Codable, Sendable {
    /// Ordered mix definitions — drives display and `MIX_ORDER`.
    var mixes: [MixDefinition]
    /// The Country/Folk artist split (Outlaw & Red Dirt vs. Modern Country).
    var artistSplit: ArtistSplit
    /// Curation + discovery tuning numbers.
    var tuning: Tuning
    /// Ratings-loop thresholds. Optional for back-compat with pre-ratings config
    /// files; ``effectiveRatings`` falls back to the shipped defaults (and
    /// `TasteConfigStore.load` back-fills the file so it becomes editable).
    var ratings: RatingsRules? = nil
    /// Weekly rotation of the familiar lane and the discovery seeds.
    var rotation: RotationRules? = nil
    /// Genre screening for discovery candidates.
    var genreScreen: GenreScreen? = nil
    /// Playlist naming.
    var playlist: PlaylistRules? = nil

    /// One mix and the genres that route to it purely by genre. Mixes populated
    /// entirely by the artist split (Outlaw, Modern Country) carry no genres.
    struct MixDefinition: Codable, Sendable {
        var name: String
        var genres: [String]
    }

    /// Reproduces `curator.py::_bucket_for`'s Country handling declaratively.
    ///
    /// Precedence when routing a track by genre:
    ///   1. `alwaysOutlawGenres` → always `outlawMix` (e.g. Americana).
    ///   2. `splitGenres`        → `outlawMix` if the artist is in `artists`,
    ///                             else `defaultMix` (e.g. Country).
    ///   3. `allowlistOnlyGenres`→ `outlawMix` if the artist is in `artists`,
    ///                             else unmapped (e.g. Singer/Songwriter, Folk).
    struct ArtistSplit: Codable, Sendable {
        var splitGenres: [String]
        var allowlistOnlyGenres: [String]
        var alwaysOutlawGenres: [String]
        var outlawMix: String
        var defaultMix: String
        var artists: [String]
    }

    struct Tuning: Codable, Sendable {
        var targetPerMix: Int
        var maxPerArtistFamiliar: Int
        var maxPerArtistNew: Int
        var minPlaysFamiliar: Int
        var defaultNewRatio: Double
        var seedsPerMix: Int
        var topSongsPerSeed: Int
        var latestTracksPerSeed: Int
        var similarPerMix: Int
        var songsPerSimilar: Int
        var similarLookup: Int

        /// How many top songs to *fetch* before filtering out ones already owned.
        ///
        /// Fetching exactly as many as are needed means a seed whose popular
        /// tracks are all in the library contributes nothing — which is what
        /// drove `known_new` to 0 for four of the five mixes. Over-fetching and
        /// keeping the first N unowned reaches deeper instead of giving up.
        var topSongsLookup: Int = 20

        // Hand-written so a `taste.json` from before these keys existed still
        // decodes, taking the defaults above rather than failing the whole load.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            targetPerMix = try c.decode(Int.self, forKey: .targetPerMix)
            maxPerArtistFamiliar = try c.decode(Int.self, forKey: .maxPerArtistFamiliar)
            maxPerArtistNew = try c.decode(Int.self, forKey: .maxPerArtistNew)
            minPlaysFamiliar = try c.decode(Int.self, forKey: .minPlaysFamiliar)
            defaultNewRatio = try c.decode(Double.self, forKey: .defaultNewRatio)
            seedsPerMix = try c.decode(Int.self, forKey: .seedsPerMix)
            topSongsPerSeed = try c.decode(Int.self, forKey: .topSongsPerSeed)
            latestTracksPerSeed = try c.decode(Int.self, forKey: .latestTracksPerSeed)
            similarPerMix = try c.decode(Int.self, forKey: .similarPerMix)
            songsPerSimilar = try c.decode(Int.self, forKey: .songsPerSimilar)
            similarLookup = try c.decode(Int.self, forKey: .similarLookup)
            topSongsLookup = try c.decodeIfPresent(Int.self, forKey: .topSongsLookup) ?? 20
        }

        init(
            targetPerMix: Int, maxPerArtistFamiliar: Int, maxPerArtistNew: Int,
            minPlaysFamiliar: Int, defaultNewRatio: Double, seedsPerMix: Int,
            topSongsPerSeed: Int, latestTracksPerSeed: Int, similarPerMix: Int,
            songsPerSimilar: Int, similarLookup: Int, topSongsLookup: Int = 20
        ) {
            self.targetPerMix = targetPerMix
            self.maxPerArtistFamiliar = maxPerArtistFamiliar
            self.maxPerArtistNew = maxPerArtistNew
            self.minPlaysFamiliar = minPlaysFamiliar
            self.defaultNewRatio = defaultNewRatio
            self.seedsPerMix = seedsPerMix
            self.topSongsPerSeed = topSongsPerSeed
            self.latestTracksPerSeed = latestTracksPerSeed
            self.similarPerMix = similarPerMix
            self.songsPerSimilar = songsPerSimilar
            self.similarLookup = similarLookup
            self.topSongsLookup = topSongsLookup
        }
    }

    /// Weekly rotation, and what counts as an artist you already know.
    ///
    /// Both lanes used to be pure functions of the library, which made them
    /// frozen: the familiar lane rebuilt the identical tracks every week, and
    /// discovery re-interrogated the same handful of seed artists until their
    /// similar-artist neighbourhoods were exhausted. Rotation gives each a term
    /// that changes with time but not within a run.
    struct RotationRules: Codable, Sendable {
        /// Familiar-lane rotation strength, 0…1. 0 restores the frozen top-N.
        var familiar: Double
        /// Discovery-seed rotation strength, 0…1. 0 always seeds the same artists.
        var seeds: Double

        // Knowing an artist vs. merely having them. Writing a playlist adds its
        // catalogue songs to the library, so bare presence is not evidence of
        // taste — it is often just dixmix's own output from last week.

        /// Total plays across an artist's library tracks before they count as known.
        var minPlaysKnownArtist: Int
        /// Library tracks by an artist before they count as known regardless of plays.
        var minTracksKnownArtist: Int
        /// An artist whose most recent addition is older than this many days is part
        /// of the established collection, and counts as known however little played.
        var establishedArtistDays: Int

        static let `default` = RotationRules(
            familiar: 0.2,
            seeds: 0.35,
            minPlaysKnownArtist: 3,
            minTracksKnownArtist: 5,
            establishedArtistDays: 120
        )
    }

    /// Genre screening for discovery candidates.
    ///
    /// Apple's `view=similar-artists` is a listening-behaviour graph, not a genre
    /// graph — seeding on metal readily returns house producers, whose top songs
    /// then land in the metal mix. Artists and songs both carry `genreNames` in
    /// responses already being fetched, so screening costs no extra requests.
    struct GenreScreen: Codable, Sendable {
        var enabled: Bool
        /// Real, recognizable genres that belong to none of the mixes. Seeing one
        /// is evidence a candidate is off-mix.
        ///
        /// "Pop" is deliberately absent: Apple applies it far too broadly to mean
        /// anything — it is the only genre on Frank Ocean and it sits on Dr. Dre's
        /// "Still D.R.E.", both of which a Pop-as-foreign rule wrongly rejected.
        var foreignGenres: [String]
        /// Groups of mixes close enough that a candidate fitting one is not
        /// evidence against the other. Without this the screen is too eager on its
        /// own siblings — Apple tags Seether "Hard Rock" (which must not
        /// disqualify it from Rock & Alternative) and tags Blackberry Smoke and
        /// Whiskey Myers plain "Rock" (which must not disqualify them from Outlaw
        /// & Red Dirt).
        var relatedMixGroups: [[String]]

        static let `default` = GenreScreen(
            enabled: true,
            foreignGenres: [
                "Dance", "Electronic", "House", "Techno", "Trance", "Drum & Bass", "Dubstep",
                "K-Pop", "J-Pop", "Latin", "Reggaeton", "Jazz", "Classical",
                "Christian & Gospel", "Christian", "Gospel", "Soundtrack", "Comedy",
                "Spoken Word", "Easy Listening", "New Age", "Anime", "Children's Music",
                "Holiday", "Fitness & Workout", "Karaoke", "Podcast", "Audiobooks",
            ],
            relatedMixGroups: [
                ["Hard Rock & Metal", "Rock & Alternative"],
                ["Outlaw & Red Dirt", "Modern Country"],
                ["Outlaw & Red Dirt", "Rock & Alternative"],
            ]
        )
    }

    /// Playlist naming. The written name is `"<prefix> <separator> <mix>"`.
    struct PlaylistRules: Codable, Sendable {
        var prefix: String
        var separator: String

        static let `default` = PlaylistRules(prefix: "Mix", separator: "·")

        /// The playlist name for a mix.
        func name(for mix: String) -> String { "\(prefix) \(separator) \(mix)" }
        /// The `"<prefix> <separator> "` stem that cleanup and pruning match on.
        var stem: String { "\(prefix) \(separator) " }
    }

    /// Thresholds for the ratings loop. A track is a **love** candidate when
    /// `plays >= loveMinPlays` AND `skips/max(plays,1) < loveMaxSkipRatio`; a
    /// **dislike** candidate when `skips >= dislikeMinSkips` AND
    /// `skips/max(plays,1) > dislikeMinSkipRatio`.
    struct RatingsRules: Codable, Sendable {
        var loveMinPlays: Int
        var loveMaxSkipRatio: Double
        var dislikeMinSkips: Int
        var dislikeMinSkipRatio: Double

        static let `default` = RatingsRules(
            loveMinPlays: 20,
            loveMaxSkipRatio: 0.08,
            dislikeMinSkips: 5,
            dislikeMinSkipRatio: 0.40
        )
    }

    /// Convenience: mix names in order.
    var mixOrder: [String] { mixes.map(\.name) }

    /// The ratings rules in force (falls back to defaults when unset).
    var effectiveRatings: RatingsRules { ratings ?? .default }
    /// The rotation rules in force (falls back to defaults when unset).
    var effectiveRotation: RotationRules { rotation ?? .default }
    /// The genre screen in force (falls back to defaults when unset).
    var effectiveGenreScreen: GenreScreen { genreScreen ?? .default }
    /// The playlist naming in force (falls back to defaults when unset).
    var effectivePlaylist: PlaylistRules { playlist ?? .default }

    /// The shipped defaults — byte-for-behavior identical to the former
    /// hardcoded `Buckets` + `Config` values.
    static let defaultConfig = TasteConfig(
        mixes: [
            MixDefinition(name: "Hard Rock & Metal", genres: ["Hard Rock", "Metal", "Blues"]),
            MixDefinition(name: "Rock & Alternative", genres: [
                "Rock", "Alternative", "Indie Rock", "Indie Pop",
                "Southern Rock", "Punk", "Adult Alternative", "Folk-Rock",
            ]),
            MixDefinition(name: "Outlaw & Red Dirt", genres: []),
            MixDefinition(name: "Modern Country", genres: []),
            MixDefinition(name: "Hip-Hop & Soul", genres: ["Hip-Hop/Rap", "Hip-Hop", "R&B/Soul", "Reggae"]),
        ],
        artistSplit: ArtistSplit(
            splitGenres: ["Country"],
            allowlistOnlyGenres: ["Singer/Songwriter", "Folk"],
            alwaysOutlawGenres: ["Americana"],
            outlawMix: "Outlaw & Red Dirt",
            defaultMix: "Modern Country",
            artists: [
                "Whiskey Myers", "Southall", "Read Southall Band", "Zach Bryan", "Tyler Childers",
                "Turnpike Troubadours", "Kolton Moore & the Clever Few", "Kenny Feidler",
                "Ryan Bingham", "Chris Stapleton", "The Red Clay Strays", "Colten Jesse",
                "Pecos & The Rooftops", "Kody Lamb", "Uncle Lucius", "Children of Indigo",
                "Black Mountain Whiskey Rebellion", "Brent Cobb", "Bryan Martin", "Warren Zeiders",
                "Cody Jinks", "Charley Crockett", "Colter Wall", "49 Winchester", "Koe Wetzel",
                "Flatland Cavalry", "Wyatt Flores", "Parker McCollum", "Sturgill Simpson",
                "Jason Boland", "Randy Rogers Band", "Wade Bowen", "Shane Smith & the Saints",
                "Muscadine Bloodline", "Treaty Oak Revival", "Cody Canada", "The Brady Wilson Band",
                "Jamey Johnson", "Steve Earle",
            ]
        ),
        tuning: Tuning(
            targetPerMix: 34,
            maxPerArtistFamiliar: 2,
            maxPerArtistNew: 1,
            minPlaysFamiliar: 3,
            defaultNewRatio: 0.5,
            // Breadth over depth: many artists asked for a few songs each, not a
            // few artists asked for many. The old 5×8 / 8×2 shape built pools of
            // 16–43 candidates from only 4–5 distinct artists.
            seedsPerMix: 12,
            topSongsPerSeed: 3,
            latestTracksPerSeed: 2,
            similarPerMix: 16,
            songsPerSimilar: 2,
            similarLookup: 12,
            topSongsLookup: 20
        ),
        ratings: RatingsRules.default,
        rotation: RotationRules.default,
        genreScreen: GenreScreen.default,
        playlist: PlaylistRules.default
    )
}

/// A ``TasteConfig`` with precomputed lookup structures, injected into the
/// discovery/build engine so it reads the effective config instead of globals.
struct Taxonomy: Sendable {
    let config: TasteConfig
    let mixOrder: [String]
    let tuning: TasteConfig.Tuning
    let rotation: TasteConfig.RotationRules
    let playlist: TasteConfig.PlaylistRules

    private let genreToBucket: [String: String]
    private let splitGenres: Set<String>
    private let allowlistOnlyGenres: Set<String>
    private let alwaysOutlawGenres: Set<String>
    private let outlawArtists: Set<String>
    private let outlawMix: String
    private let defaultMix: String

    private let screenEnabled: Bool
    private let foreignGenres: Set<String>
    private let relatedMixGroups: [Set<String>]

    init(_ config: TasteConfig) {
        self.config = config
        self.mixOrder = config.mixes.map(\.name)
        self.tuning = config.tuning
        self.rotation = config.effectiveRotation
        self.playlist = config.effectivePlaylist

        var map: [String: String] = [:]
        for mix in config.mixes {
            for genre in mix.genres { map[genre] = mix.name }
        }
        self.genreToBucket = map

        let split = config.artistSplit
        self.splitGenres = Set(split.splitGenres)
        self.allowlistOnlyGenres = Set(split.allowlistOnlyGenres)
        self.alwaysOutlawGenres = Set(split.alwaysOutlawGenres)
        self.outlawArtists = Set(split.artists)
        self.outlawMix = split.outlawMix
        self.defaultMix = split.defaultMix

        let screen = config.effectiveGenreScreen
        self.screenEnabled = screen.enabled
        self.foreignGenres = Set(screen.foreignGenres)
        self.relatedMixGroups = screen.relatedMixGroups.map(Set.init)
    }

    /// Assign a track to a mix, or `nil` if it belongs to none.
    /// (Reproduces `curator.py::_bucket_for` from configured data.)
    func bucket(genre: String, artist: String) -> String? {
        if alwaysOutlawGenres.contains(genre) { return outlawMix }
        if splitGenres.contains(genre) {
            return outlawArtists.contains(artist) ? outlawMix : defaultMix
        }
        if allowlistOnlyGenres.contains(genre) {
            return outlawArtists.contains(artist) ? outlawMix : nil
        }
        return genreToBucket[genre]
    }

    // MARK: - Genre screening for discovery candidates

    /// The mixes populated by the artist split. Genre names can't tell them apart
    /// — that decision belongs to ``TasteConfig/ArtistSplit/artists`` — so a
    /// country genre is treated as compatible with both. Without this, an unknown
    /// artist tagged "Country" would route to the default mix and every genuine
    /// outlaw discovery would be rejected as off-genre.
    var splitMixes: Set<String> { [outlawMix, defaultMix] }

    /// `mix` plus the mixes it overlaps with.
    func related(to mix: String) -> Set<String> {
        var out: Set<String> = [mix]
        for group in relatedMixGroups where group.contains(mix) { out.formUnion(group) }
        return out
    }

    /// Mixes a single genre name is compatible with. Empty means "this genre tells
    /// us nothing" (unrecognized, or a catch-all like "Music").
    func mixes(forGenre genre: String) -> Set<String> {
        if splitGenres.contains(genre) || alwaysOutlawGenres.contains(genre) { return splitMixes }
        if allowlistOnlyGenres.contains(genre) { return splitMixes }
        if let bucket = genreToBucket[genre] { return [bucket] }
        return []
    }

    /// Whether a genre is precise enough that *not* matching the mix means something.
    ///
    /// The allowlist-only genres are the exception that forces this distinction:
    /// "Singer/Songwriter" maps to the split mixes so a red-dirt act can match on
    /// it, but it is far too broad to count *against* another mix — treating it as
    /// evidence threw Sam Fender out of "Rock & Alternative".
    func isGenreEvidence(_ genre: String) -> Bool {
        if allowlistOnlyGenres.contains(genre) { return false }
        return !mixes(forGenre: genre).isEmpty || foreignGenres.contains(genre)
    }

    /// How a candidate's catalogue genres relate to the mix it was discovered for.
    enum GenreVerdict: String, Sendable {
        /// At least one genre maps to this mix — keep.
        case match
        /// No genre maps to this mix, and something is positive evidence it
        /// belongs elsewhere — reject.
        case conflict
        /// Nothing recognizable to judge on — keep, on benefit of the doubt.
        case unknown
    }

    /// Screen a discovery candidate against the mix it was found for.
    ///
    /// Lenient in one direction by design: a candidate is only rejected on
    /// *positive* evidence that it belongs somewhere else. Missing, unrecognized,
    /// vague, and related-mix genres all pass, so a thinly-tagged catalogue entry
    /// is never silently dropped.
    ///
    /// `artist` is consulted exactly as ``bucket(genre:artist:)`` consults it: a
    /// name in the artist split belongs in the split mixes whatever Apple tagged
    /// the track, which is the only thing that reliably rescues acts straddling
    /// country and southern rock.
    func genreVerdict(mix: String, artist: String, genres: [String]) -> GenreVerdict {
        if splitMixes.contains(mix), outlawArtists.contains(artist) { return .match }

        let acceptable = related(to: mix)
        var sawEvidence = false
        for genre in genres {
            let compatible = mixes(forGenre: genre)
            if compatible.contains(mix) { return .match }
            guard isGenreEvidence(genre) else { continue }
            if compatible.isDisjoint(with: acceptable) { sawEvidence = true }
        }
        return sawEvidence ? .conflict : .unknown
    }

    /// Should this candidate be dropped as off-genre? Always false when the screen
    /// is disabled in config.
    func rejectsAsOffGenre(mix: String, artist: String, genres: [String]) -> Bool {
        screenEnabled && genreVerdict(mix: mix, artist: artist, genres: genres) == .conflict
    }
}
