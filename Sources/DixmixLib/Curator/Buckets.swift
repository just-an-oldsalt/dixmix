import Foundation

/// The curation model, ported verbatim from `curator.py`.
///
/// Four of the five mixes are pure genre buckets. Country is special: almost
/// everything is tagged plain "Country", so genre alone can't separate outlaw/
/// red-dirt from mainstream — it splits by **artist** instead. Names in
/// ``outlawArtists`` route to "Outlaw & Red Dirt"; any other Country track goes
/// to "Modern Country". Americana leans outlaw by default; the ambiguous
/// singer-songwriter/folk genres are only claimed when the artist is a known
/// red-dirt name (otherwise they aren't country at all and stay unmapped).
enum Buckets {
    /// Pure genre → mix buckets.
    static let genreBuckets: [String: Set<String>] = [
        "Hard Rock & Metal": ["Hard Rock", "Metal", "Blues"],
        "Rock & Alternative": ["Rock", "Alternative", "Indie Rock", "Indie Pop",
                               "Southern Rock", "Punk", "Adult Alternative", "Folk-Rock"],
        "Hip-Hop & Soul": ["Hip-Hop/Rap", "Hip-Hop", "R&B/Soul", "Reggae"],
    ]

    /// Flattened reverse index: genre → mix.
    static let genreToBucket: [String: String] = {
        var map: [String: String] = [:]
        for (bucket, genres) in genreBuckets {
            for g in genres { map[g] = bucket }
        }
        return map
    }()

    /// Genres that are reliably country.
    static let strictCountryGenres: Set<String> = ["Country", "Americana"]

    /// Genres where pop singer-songwriters also live — only outlaw if the artist is known.
    static let ambiguousFolkGenres: Set<String> = ["Singer/Songwriter", "Folk"]

    /// Artists that route Country/Folk tracks into "Outlaw & Red Dirt".
    /// Rebalance by moving a name in or out of this set and re-running `build`.
    static let outlawArtists: Set<String> = [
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

    /// Stable build order — drives display and which "Mix · <name>" playlists exist.
    static let mixOrder = [
        "Hard Rock & Metal", "Rock & Alternative",
        "Outlaw & Red Dirt", "Modern Country", "Hip-Hop & Soul",
    ]

    /// Assign a track to a mix, or `nil` if it belongs to none.
    /// Country splits by artist; everything else by genre. (`curator.py::_bucket_for`.)
    static func bucket(genre: String, artist: String) -> String? {
        if strictCountryGenres.contains(genre) {
            if outlawArtists.contains(artist) || genre == "Americana" {
                return "Outlaw & Red Dirt"
            }
            return "Modern Country"
        }
        if ambiguousFolkGenres.contains(genre) {
            return outlawArtists.contains(artist) ? "Outlaw & Red Dirt" : nil
        }
        return genreToBucket[genre]
    }

    // MARK: - Genre screening for discovery candidates

    /// The two country mixes. Country genre names can't tell them apart — the
    /// outlaw/mainstream split is an *artist* decision (``outlawArtists``), so a
    /// country genre is treated as compatible with both. Without this, an unknown
    /// new artist tagged "Country" would route to "Modern Country" and every
    /// genuine Outlaw & Red Dirt discovery (Cody Jinks, The Steel Woods, …) would
    /// be rejected as off-genre.
    static let countryMixes: Set<String> = ["Outlaw & Red Dirt", "Modern Country"]

    /// Mixes close enough that a candidate fitting one is not evidence it doesn't
    /// belong in the other.
    ///
    /// Without this the screen is too eager on its own siblings: Apple tags
    /// Seether and NOTHING MORE "Hard Rock", which would disqualify them from
    /// "Rock & Alternative" even though the two lanes overlap by design. The
    /// country pair needs it for a different reason — genre names can't express
    /// the outlaw/mainstream split at all, which is decided by ``outlawArtists``.
    /// The outlaw/red-dirt pairing with rock is not symmetry for its own sake:
    /// that scene sits on the country/southern-rock line, and Apple tags its acts
    /// accordingly. Blackberry Smoke, Austin Meade and even Whiskey Myers'
    /// "Rolling Stone" all come back as plain "Rock", and a screen without this
    /// threw all three out of "Outlaw & Red Dirt" — including Whiskey Myers, who
    /// is in ``outlawArtists`` and was a *seed* for that very mix. Mainstream
    /// country is deliberately not in this group; nothing about it justifies
    /// admitting generic rock.
    static let relatedMixGroups: [Set<String>] = [
        ["Hard Rock & Metal", "Rock & Alternative"],
        ["Outlaw & Red Dirt", "Modern Country"],
        ["Outlaw & Red Dirt", "Rock & Alternative"],
    ]

    /// `mix` plus the mixes it overlaps with.
    static func related(to mix: String) -> Set<String> {
        var out: Set<String> = [mix]
        for group in relatedMixGroups where group.contains(mix) { out.formUnion(group) }
        return out
    }

    /// Apple genre names that are real, recognizable, and belong to none of the
    /// mixes. Seeing one of these is positive evidence that a candidate is off-mix
    /// — as opposed to an unrecognized or missing genre, which proves nothing.
    ///
    /// This is what catches the EDM-in-the-metal-mix case: those artists come back
    /// tagged Dance / House / Electronic, none of which map to any bucket.
    ///
    /// **"Pop" is deliberately absent.** Apple applies it far too broadly to be
    /// evidence of anything: it is the only genre on Frank Ocean, and it sits on
    /// Dr. Dre's "Still D.R.E." — both of which a Pop-as-foreign rule threw out of
    /// "Hip-Hop & Soul". Losing those is a worse error than the one it prevents,
    /// so a Pop-only candidate is kept.
    static let foreignGenres: Set<String> = [
        "Dance", "Electronic", "House", "Techno", "Trance", "Drum & Bass", "Dubstep",
        "K-Pop", "J-Pop", "Latin", "Reggaeton", "Jazz", "Classical",
        "Christian & Gospel", "Christian", "Gospel", "Soundtrack", "Comedy",
        "Spoken Word", "Easy Listening", "New Age", "Anime", "Children's Music",
        "Holiday", "Fitness & Workout", "Karaoke", "Podcast", "Audiobooks",
    ]

    /// Mixes a single genre name is compatible with. Empty means "this genre tells
    /// us nothing" (unrecognized, or a catch-all like "Music").
    static func mixes(forGenre genre: String) -> Set<String> {
        if strictCountryGenres.contains(genre) || ambiguousFolkGenres.contains(genre) {
            return countryMixes
        }
        if let bucket = genreToBucket[genre] { return [bucket] }
        return []
    }

    /// Whether a genre is precise enough that *not* matching the mix means
    /// something.
    ///
    /// ``ambiguousFolkGenres`` are the exception that forces this distinction:
    /// "Singer/Songwriter" maps to the country mixes so a red-dirt act can match
    /// on it, but it is far too broad to be evidence *against* anything — treating
    /// it as such threw Sam Fender out of "Rock & Alternative".
    static func isGenreEvidence(_ genre: String) -> Bool {
        if ambiguousFolkGenres.contains(genre) { return false }
        return !mixes(forGenre: genre).isEmpty || foreignGenres.contains(genre)
    }

    /// How a candidate's catalogue genres relate to the mix it was discovered for.
    enum GenreVerdict: String, Sendable {
        /// At least one genre maps to this mix — keep.
        case match
        /// No genre maps to this mix, and at least one maps elsewhere or is a
        /// known non-mix genre — reject.
        case conflict
        /// Nothing recognizable to judge on — keep, on benefit of the doubt.
        case unknown
    }

    /// Screen a discovery candidate against the mix it was found for.
    ///
    /// Deliberately lenient in one direction: a candidate is only rejected on
    /// *positive* evidence that it belongs somewhere else — a precise genre that
    /// maps to an unrelated mix, or one of the ``foreignGenres``. Missing,
    /// unrecognized, vague, and related-mix genres all pass, so a thinly-tagged
    /// catalogue entry is never silently dropped.
    ///
    /// `artist` is consulted the same way ``bucket(genre:artist:)`` consults it:
    /// a name in ``outlawArtists`` belongs in the country lanes whatever Apple
    /// tagged the track, which is the only thing that reliably rescues acts
    /// straddling country and southern rock.
    static func genreVerdict(mix: String, artist: String, genres: [String]) -> GenreVerdict {
        if countryMixes.contains(mix), outlawArtists.contains(artist) { return .match }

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

    /// Convenience: does this candidate survive genre screening for `mix`?
    static func fits(mix: String, artist: String, genres: [String]) -> Bool {
        genreVerdict(mix: mix, artist: artist, genres: genres) != .conflict
    }
}
