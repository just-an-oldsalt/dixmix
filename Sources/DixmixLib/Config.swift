import Foundation

/// Static configuration for the curator.
///
/// The Team ID and Key ID are identifiers, not secrets — the only secret is the
/// `AuthKey_*.p8` private key on disk. Storefront and tuning constants are ported
/// verbatim from the Python prototype (`musickit.py`, `curator.py`, `discover.py`).
enum Config {
    /// Read a non-empty environment variable, or nil.
    private static func env(_ name: String) -> String? {
        guard let raw = ProcessInfo.processInfo.environment[name] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Apple credentials
    //
    // Supplied by the environment rather than compiled in, so the repository
    // carries no one account's identifiers. The Team ID and Key ID are not
    // secrets — the only secret is the `AuthKey_*.p8` private key, which
    // `.gitignore` excludes — but they identify a specific Apple developer
    // account, which does not belong in shared source.
    //
    // Set these once in your shell profile or the LaunchAgent's
    // `EnvironmentVariables`:
    //
    //     export DIXMIX_TEAM_ID=ABCDE12345
    //     export DIXMIX_KEY_ID=FGHIJ67890
    //     export DIXMIX_KEY_PATH=~/.config/dixmix/AuthKey_FGHIJ67890.p8
    //     export DIXMIX_STOREFRONT=us          # optional, defaults to "us"

    /// Apple developer Team ID (JWT `iss`). `$DIXMIX_TEAM_ID`.
    static var teamID: String { env("DIXMIX_TEAM_ID") ?? "" }
    /// MusicKit key ID (JWT header `kid`). `$DIXMIX_KEY_ID`.
    static var keyID: String { env("DIXMIX_KEY_ID") ?? "" }
    /// Apple Music storefront (country code). `$DIXMIX_STOREFRONT`, default `us`.
    static var storefront: String { env("DIXMIX_STOREFRONT") ?? "us" }
    /// Apple Music REST API base URL.
    static let apiBase = "https://api.music.apple.com"
    /// Developer-token lifetime. Apple caps this at 180 days.
    static let devTokenTTLDays = 180

    /// Path to the PKCS#8 PEM private key. `$DIXMIX_KEY_PATH`, default
    /// `~/.config/dixmix/AuthKey.p8`. A leading `~` is expanded.
    static var privateKeyPath: String {
        NSString(string: env("DIXMIX_KEY_PATH") ?? "~/.config/dixmix/AuthKey.p8")
            .expandingTildeInPath
    }

    /// Fail early, and in one place, when the credentials aren't configured —
    /// otherwise the first symptom is an opaque 401 from Apple several requests
    /// into a run.
    static func requireCredentials() throws {
        var missing: [String] = []
        if teamID.isEmpty { missing.append("DIXMIX_TEAM_ID (Apple developer Team ID)") }
        if keyID.isEmpty { missing.append("DIXMIX_KEY_ID (MusicKit key ID)") }
        guard missing.isEmpty else {
            throw DixmixError(
                code: "credentials_missing",
                message: "Not configured: \(missing.joined(separator: ", ")). "
                    + "Set them in the environment; see the README's Setup section."
            )
        }
    }

    /// Prefix for the playlists dixmix writes — the final name is
    /// `"<prefix> \(playlistSeparator) <mix>"`, e.g. `"dix-mix · Modern Country"`.
    ///
    /// Resolution order is `--playlist-prefix` (handled by the commands) →
    /// `DIXMIX_PLAYLIST_PREFIX` → this default. The prefix is also what cleanup
    /// matches on, so changing it orphans the playlists written under the old one
    /// (see `dixmix prune --prefix <old>`).
    static let defaultPlaylistPrefix = "Mix"

    /// Separator between the prefix and the mix name. Not configurable — it is
    /// part of the name grammar that cleanup and `prune` rely on.
    static let playlistSeparator = "·"

    /// Environment override for the playlist prefix, if set and non-empty.
    static var envPlaylistPrefix: String? {
        guard let raw = ProcessInfo.processInfo.environment["DIXMIX_PLAYLIST_PREFIX"] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Mix-building tuning (ported from `curator.py`).
    enum Curation {
        /// Target track count per mix (Python used 20 known + 14 new = 34).
        static let targetPerMix = 34
        /// Max tracks per artist in the familiar lane.
        static let maxPerArtistFamiliar = 2
        /// Max tracks per artist in the new lanes.
        static let maxPerArtistNew = 1
        /// A track is "familiar" when `playCount > minPlaysFamiliar` (Python: `played > 3`).
        static let minPlaysFamiliar = 3
        /// Default share of a mix drawn from discovery vs. the familiar library.
        static let defaultNewRatio = 0.5
        /// Default weekly rotation strength for the familiar lane, 0…1.
        ///
        /// 0 reproduces the original behaviour: the familiar lane is the top-played
        /// tracks and is byte-identical every week. 1 ignores play counts entirely.
        /// Measured against this library, the 0.2 default swaps ~50% of the familiar
        /// lane per week while keeping the mean play count of a pick at ~81 (vs ~94
        /// for the frozen top-N). See ``MixBuilder``.
        static let defaultFamiliarRotation = 0.2
    }

    /// Discovery-engine tuning (ported from `discover.py`).
    ///
    /// These are deliberately tuned for **breadth over depth**. The original
    /// values (5 seeds × 8 catalogue gaps, 8 similar artists × 2 songs) built a
    /// pool that was large but shallow: on the 2026-W31 run the `known_new`
    /// pools held 16–43 candidates drawn from only **4–5 distinct artists**,
    /// in contiguous per-seed blocks. No selection strategy can produce a varied
    /// lane from a pool like that — the variety has to exist in the candidates
    /// before anything downstream can pick it. Asking a few artists for a lot of
    /// songs each is the wrong shape; ask many artists for a few songs each.
    enum Discovery {
        static let seedsPerMix = 12
        static let topSongsPerSeed = 3       // catalogue-gap songs per known artist
        static let latestTracksPerSeed = 2   // tracks from each known artist's newest release
        static let similarPerMix = 16        // new-to-you artists picked per mix
        static let songsPerSimilar = 2       // top songs pulled per new-to-you artist
        static let similarLookup = 12        // similar artists fetched per seed for voting

        /// How many top songs to *fetch* before filtering out ones already owned.
        ///
        /// The Python original fetched exactly as many as it needed, so once a
        /// seed's popular tracks were all in the library the lane returned nothing
        /// — which is precisely what happened: `known_new` came back 0 for four of
        /// five mixes. Over-fetching and then taking the first N unowned keeps the
        /// lane full by reaching deeper into the catalogue instead of giving up.
        static let topSongsLookup = 20

        /// Weekly rotation strength for the discovery seeds, 0…1.
        ///
        /// Seeds were the top `seedsPerMix` artists by play count — frozen, so
        /// every run interrogated the same five similar-artist neighbourhoods and
        /// mined them out. Rotating the seeds is what keeps discovery finding
        /// anything at all: this library has 42–305 artists per mix, and without
        /// rotation 5 of them were ever asked. Applied by ``MixBuilder`` /
        /// ``DiscoveryEngine`` with the same machinery as the familiar lane.
        static let defaultSeedRotation = 0.35

        // MARK: Knowing an artist vs. merely having them
        //
        // Writing a playlist adds its catalogue songs to the library, so bare
        // presence is not evidence of taste — it is often just dixmix's own output
        // from last week. See ``Ownership``.

        /// Total plays across an artist's library tracks before they count as known.
        static let minPlaysKnownArtist = 3
        /// Library tracks by an artist before they count as known regardless of plays.
        static let minTracksKnownArtist = 5
        /// An artist whose most recent addition is older than this is part of the
        /// established collection, and counts as known however little it was played.
        static let establishedArtistDays = 120

        /// Reject discovery candidates whose catalogue genres don't fit the mix.
        ///
        /// Apple's `view=similar-artists` is a listening-behaviour graph, not a
        /// genre graph: seeding on Machine Head happily returns EDM producers.
        /// Without this filter those artists' top songs land straight in
        /// "Hard Rock & Metal". Both the artist and the song carry `genreNames`
        /// in responses we already fetch, so the check costs no extra requests.
        /// See ``Buckets/genreVerdict(mix:genres:)``.
        static let filterByGenre = true
    }
}
