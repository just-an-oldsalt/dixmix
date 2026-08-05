import Foundation
import ArgumentParser

/// `dixmix candidates` — emit the full menu a curator chooses from, per mix:
/// the eligible familiar library tracks alongside both catalogue discovery
/// pools.
///
/// `discover` answers "what's new that I don't own"; this answers "what could go
/// on this playlist at all", which is the question something doing the choosing
/// actually needs. It exists because the alternative — handing a curator the raw
/// library — means ~4,000 tracks of which almost none are eligible, and because
/// the familiar lane's weekly rotation has to be applied *before* the choice or
/// it doesn't happen at all (see ``familiarPool(from:mix:seed:rotation:limit:)``).
///
/// Output feeds `build --selection`. Read-only: no writes, no user token.
struct CandidatesCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "candidates",
        abstract: "Emit the per-mix candidate menu (familiar pool + both discovery pools) for an external curator."
    )

    @OptionGroup var global: GlobalOptions

    @Option(name: .long, help: "Read tracks from a snapshot file (from `library --json`) instead of the live library.")
    var snapshot: String?

    @Option(name: .long, help: "Read discovery candidates from a file (from `discover --json`) instead of discovering fresh.")
    var discoveryFile: String?

    @Option(name: .long, help: "Limit output to a single mix (exact name).")
    var mix: String?

    @Option(name: .long, help: "How many familiar tracks to offer per mix (default 60).")
    var familiarPool: Int = 60

    @Option(name: .long, help: """
        How much the familiar pool rotates week to week, 0…1 \
        (default \(Config.Curation.defaultFamiliarRotation)).
        """)
    var familiarRotation: Double = Config.Curation.defaultFamiliarRotation

    @Option(name: .long, help: """
        How much the discovery seeds rotate week to week, 0…1 \
        (default \(Config.Discovery.defaultSeedRotation)).
        """)
    var seedRotation: Double = Config.Discovery.defaultSeedRotation

    @Option(name: .long, help: "Rotation seed (default: the current ISO week).")
    var rotationSeed: String?

    func execute() async throws {
        try validateMix(mix)
        for (name, value) in [("--familiar-rotation", familiarRotation), ("--seed-rotation", seedRotation)] {
            guard (0.0...1.0).contains(value) else {
                throw DixmixError(code: "bad_rotation", message: "\(name) must be between 0 and 1, got \(value).")
            }
        }
        guard familiarPool > 0 else {
            throw DixmixError(code: "bad_pool", message: "--familiar-pool must be positive, got \(familiarPool).")
        }
        let seed = rotationSeed ?? currentRotationSeed()

        let tracks = try loadTracks(snapshot: snapshot)
        let discovery = try await resolveDiscovery(tracks: tracks, seed: seed)
        let discByMix = Dictionary(discovery.mixes.map { ($0.mix, $0) }, uniquingKeysWith: { a, _ in a })

        var byMix: [String: [Track]] = [:]
        for t in tracks {
            guard let bucket = Buckets.bucket(genre: t.genre, artist: t.artist) else { continue }
            byMix[bucket, default: []].append(t)
        }

        var mixes = Buckets.mixOrder.map { name -> MixCandidates in
            let disc = discByMix[name]
            return MixCandidates(
                mix: name,
                seeds: disc?.seeds ?? [],
                familiarPool: Self.familiarPool(
                    from: byMix[name] ?? [], mix: name, seed: seed,
                    rotation: familiarRotation, limit: familiarPool
                ),
                knownNewPool: (disc?.knownNew ?? []).map(CandidateOffer.init),
                newArtistPool: (disc?.newArtist ?? []).map(CandidateOffer.init)
            )
        }
        if let mix { mixes = mixes.filter { $0.mix == mix } }

        let result = CandidatesResult(
            generated: nowISO(),
            rotationSeed: seed,
            targetPerMix: Config.Curation.targetPerMix,
            mixes: mixes
        )
        if global.json {
            try JSON.emit(result)
        } else {
            printSummary(result)
        }
    }

    /// This week's eligible familiar tracks, best first.
    ///
    /// Ranked by the same quality/jitter blend the builder uses, then truncated.
    /// The rotation has to be applied here rather than left to the curator: a
    /// curator is stateless week to week and cannot know what it picked last
    /// Friday, so if the menu were the raw top-N by play count it would offer
    /// the same tracks every week and the playlists would ossify no matter how
    /// good the choosing was. Rotating the *menu* is what keeps the output
    /// moving; picking well from it is the curator's job.
    static func familiarPool(
        from mixTracks: [Track], mix: String, seed: String, rotation: Double, limit: Int
    ) -> [FamiliarOffer] {
        MixBuilder.familiarPicks(from: mixTracks, seed: "\(seed)\u{1}\(mix)", rotation: rotation)
            .prefix(limit)
            .map(FamiliarOffer.init)
    }

    private func resolveDiscovery(tracks: [Track], seed: String) async throws -> DiscoveryResult {
        if let discoveryFile {
            Log.info("Loading discovery candidates from \(discoveryFile)")
            return try JSON.load(DiscoveryResult.self, from: discoveryFile)
        }
        Log.info("Signing developer token…")
        let devToken = try DeveloperToken.sign()
        let client = MusicAPIClient(devToken: devToken)
        Log.info("Discovering candidates across \(Buckets.mixOrder.count) mixes…")
        let mixes = await DiscoveryEngine(
            client: client, tracks: tracks, seedRotation: seedRotation, rotationSeed: seed
        ).discover()
        return DiscoveryResult(generated: nowISO(), mixes: mixes)
    }

    private func printSummary(_ result: CandidatesResult) {
        Log.info("\nCandidate menu (seed \(result.rotationSeed), target \(result.targetPerMix)/mix):")
        for m in result.mixes {
            Log.info("  \(m.mix.padded(22)) familiar \(m.familiarPool.count)"
                + " | known-new \(m.knownNewPool.count)"
                + " | new-artist \(m.newArtistPool.count)"
                + "  (distinct artists: \(m.distinctArtists))")
        }
    }
}

// MARK: - Output shapes

/// A library track offered to the curator, with the signals it needs to judge.
struct FamiliarOffer: Encodable, Sendable {
    let persistentId: String
    let artist: String
    let name: String
    let album: String
    let genre: String
    let playCount: Int
    let skipCount: Int
    let rating: Int
    let lastPlayed: String?

    init(_ t: Track) {
        persistentId = t.persistentId
        artist = t.artist
        name = t.title
        album = t.album
        genre = t.genre
        playCount = t.playCount
        skipCount = t.skipCount
        rating = t.rating
        lastPlayed = t.lastPlayed
    }
}

/// A catalogue candidate offered to the curator. Mirrors ``Candidate`` but names
/// the id `catalog_id`, matching what `build --selection` reads back.
struct CandidateOffer: Encodable, Sendable {
    let catalogID: String
    let artist: String
    let name: String
    let date: String?
    let genres: [String]
    let via: String?

    init(_ c: Candidate) {
        catalogID = c.id
        artist = c.artist
        name = c.name
        date = c.date
        genres = c.genres
        via = c.via
    }

    enum CodingKeys: String, CodingKey {
        case artist, name, date, genres, via
        case catalogID = "catalog_id"
    }
}

/// One mix's full menu.
struct MixCandidates: Encodable, Sendable {
    let mix: String
    let seeds: [String]
    let familiarPool: [FamiliarOffer]
    let knownNewPool: [CandidateOffer]
    let newArtistPool: [CandidateOffer]

    /// Distinct primary artists across all three pools — the ceiling on how
    /// varied any playlist built from this menu can possibly be.
    var distinctArtists: Int {
        var s = Set<String>()
        for a in familiarPool.map(\.artist) { s.insert(Text.primaryArtist(a)) }
        for a in knownNewPool.map(\.artist) { s.insert(Text.primaryArtist(a)) }
        for a in newArtistPool.map(\.artist) { s.insert(Text.primaryArtist(a)) }
        return s.count
    }

    enum CodingKeys: String, CodingKey {
        case mix, seeds
        case familiarPool = "familiar_pool"
        case knownNewPool = "known_new_pool"
        case newArtistPool = "new_artist_pool"
        case distinctArtists = "distinct_artists"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mix, forKey: .mix)
        try c.encode(seeds, forKey: .seeds)
        try c.encode(familiarPool, forKey: .familiarPool)
        try c.encode(knownNewPool, forKey: .knownNewPool)
        try c.encode(newArtistPool, forKey: .newArtistPool)
        try c.encode(distinctArtists, forKey: .distinctArtists)
    }
}

/// The `candidates` document.
struct CandidatesResult: Encodable, Sendable {
    let generated: String
    let rotationSeed: String
    /// How many tracks a finished mix should hold — the curator's target.
    let targetPerMix: Int
    let mixes: [MixCandidates]
}
