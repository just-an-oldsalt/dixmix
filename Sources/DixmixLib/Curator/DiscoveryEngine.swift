import Foundation

/// The catalogue discovery engine, ported from `discover.py`.
///
/// For each mix it seeds from the top-played artists in that lane, then produces
/// two clearly separated streams of catalogue songs NOT already in the library:
///
///   - `knownNew`  — latest release + popular catalogue gaps from artists you know
///   - `newArtist` — top songs from similar, new-to-you artists (voted across seeds)
///
/// Everything is filtered against the library, deduped, and (unlike the Python
/// original) mixes are fanned out concurrently, then reassembled in `MIX_ORDER`
/// for deterministic output.
struct DiscoveryEngine: Sendable {
    let client: MusicAPIClient
    private let seeds: [String: [String]]
    private let ownership: Ownership

    init(
        client: MusicAPIClient,
        tracks: [Track],
        seedRotation: Double = Config.Discovery.defaultSeedRotation,
        rotationSeed: String = currentRotationSeed()
    ) {
        self.client = client
        self.seeds = Self.seedArtists(tracks, rotation: seedRotation, seed: rotationSeed)
        self.ownership = Ownership(tracks: tracks)
    }

    /// Seed artists per mix. (`discover.py::_seed_artists`.)
    ///
    /// Originally the top `seedsPerMix` by play count, with a name tiebreak for
    /// determinism. That made the seeds a pure function of the library, so every
    /// weekly run asked the catalogue about the *same five artists* — the same
    /// five similar-artist neighbourhoods, the same catalogue gaps — and once
    /// those were exhausted discovery had nothing left to return. On this library
    /// that meant 5 of 42–305 artists per mix were ever consulted; Tyler Childers,
    /// Colter Wall, Metallica and Arctic Monkeys were never seeded once.
    ///
    /// Seeds now rotate on the same blend the familiar lane uses: percentile rank
    /// by plays, mixed with a stable per-week jitter. `rotation` is the dial (0
    /// restores the frozen top-N). A different five neighbourhoods get explored
    /// each week, still weighted toward artists actually listened to.
    static func seedArtists(
        _ tracks: [Track],
        rotation: Double = Config.Discovery.defaultSeedRotation,
        seed: String = currentRotationSeed()
    ) -> [String: [String]] {
        var plays: [String: [String: Int]] = [:]
        for t in tracks {
            guard let bucket = Buckets.bucket(genre: t.genre, artist: t.artist) else { continue }
            plays[bucket, default: [:]][t.artist, default: 0] += t.playCount
        }

        let rotation = min(max(rotation, 0), 1)
        var out: [String: [String]] = [:]
        for (mix, artists) in plays {
            let ranked = artists
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map(\.key)
            guard ranked.count > 1 else {
                out[mix] = ranked
                continue
            }
            let lastIndex = Double(ranked.count - 1)
            out[mix] = ranked.enumerated()
                .map { index, artist -> (score: Double, artist: String) in
                    let quality = 1.0 - Double(index) / lastIndex
                    let jitter = StableHash.unitInterval("\(seed)\u{1}\(mix)\u{1}\(artist)")
                    return ((1 - rotation) * quality + rotation * jitter, artist)
                }
                .sorted { $0.score != $1.score ? $0.score > $1.score : $0.artist < $1.artist }
                .prefix(Config.Discovery.seedsPerMix)
                .map(\.artist)
        }
        return out
    }

    /// Run discovery for every mix concurrently; return results in `MIX_ORDER`.
    func discover() async -> [MixDiscovery] {
        var byMix: [String: MixDiscovery] = [:]
        await withTaskGroup(of: MixDiscovery.self) { group in
            for mix in Buckets.mixOrder {
                let mixSeeds = seeds[mix] ?? []
                group.addTask { await self.discoverMix(mix, seeds: mixSeeds) }
            }
            for await result in group { byMix[result.mix] = result }
        }
        return Buckets.mixOrder.compactMap { byMix[$0] }
    }

    /// Discover one mix. Seeds are processed sequentially to preserve the
    /// similar-artist vote order (matching Python's `Counter.most_common`).
    private func discoverMix(_ mix: String, seeds mixSeeds: [String]) async -> MixDiscovery {
        var knownNew: [Candidate] = []
        var newRaw: [Candidate] = []
        var votes: [String: Int] = [:]
        var voteOrder: [String] = []          // first-seen order, for tie-breaking
        var simIDs: [String: String] = [:]
        var rejected: [GenreRejection] = []

        for seed in mixSeeds {
            do {
                guard let aid = try await client.artistID(seed) else { continue }

                // Latest release (may 404 for some artists — tolerate).
                if let latest = try? await client.latestReleaseTracks(aid, limit: Config.Discovery.latestTracksPerSeed) {
                    for var song in latest {
                        song.via = "new release · \(seed)"
                        knownNew.append(song)
                    }
                }

                // Catalogue gaps. Over-fetch, then keep the first N *unowned* —
                // a seed whose popular tracks are all in the library would
                // otherwise contribute nothing at all.
                let top = try await client.topSongs(aid, limit: Config.Discovery.topSongsLookup)
                for var song in top.filter({ !ownership.owns(artist: $0.artist, title: $0.name) })
                    .prefix(Config.Discovery.topSongsPerSeed) {
                    song.via = "catalogue gap · \(seed)"
                    knownNew.append(song)
                }

                // Similar-artist votes (only ones not already owned, and only ones
                // whose own genres fit this mix — Apple's similar-artists graph is
                // built on listening behaviour, so a metal seed readily returns
                // house producers).
                for similar in try await client.similarArtists(aid, limit: Config.Discovery.similarLookup) {
                    // Engagement, not mere presence — see `Ownership`.
                    guard !ownership.knows(artist: similar.name) else { continue }
                    if Config.Discovery.filterByGenre,
                       Buckets.genreVerdict(mix: mix, artist: similar.name, genres: similar.genres) == .conflict {
                        if votes[similar.name] == nil, !rejected.contains(where: { $0.artist == similar.name }) {
                            rejected.append(GenreRejection(
                                artist: similar.name, name: nil,
                                genres: similar.genres, via: "similar artist · \(seed)"))
                        }
                        continue
                    }
                    if votes[similar.name] == nil { voteOrder.append(similar.name) }
                    votes[similar.name, default: 0] += 1
                    simIDs[similar.name] = similar.id
                }
            } catch {
                Log.info("  ! seed \(seed): \(error)")
            }
        }

        // most_common(SIMILAR_PER_MIX): by votes desc, first-seen order on ties.
        let chosenNewArtists = voteOrder.enumerated()
            .sorted { lhs, rhs in
                let a = votes[lhs.element] ?? 0, b = votes[rhs.element] ?? 0
                return a != b ? a > b : lhs.offset < rhs.offset
            }
            .prefix(Config.Discovery.similarPerMix)
            .map(\.element)

        for sname in chosenNewArtists {
            guard let sid = simIDs[sname] else { continue }
            do {
                // Over-fetch here too: a partly-absorbed artist (a couple of
                // unplayed tracks from a previous run) is still eligible, and the
                // point is to go *deeper* into their catalogue rather than
                // re-offer what is already sitting in the library.
                let top = try await client.topSongs(sid, limit: Config.Discovery.topSongsLookup)
                for var song in top.filter({ !ownership.owns(artist: $0.artist, title: $0.name) })
                    .prefix(Config.Discovery.songsPerSimilar) {
                    song.via = "new artist · \(sname)"
                    newRaw.append(song)
                }
            } catch {
                Log.info("  ! similar \(sname): \(error)")
            }
        }

        // Shared `seen` across both lanes avoids cross-lane overlap.
        var seen = Set<String>()
        let knownFinal = dedupe(knownNew, mix: mix, seen: &seen, rejected: &rejected)
        let newFinal = dedupe(newRaw, mix: mix, seen: &seen, rejected: &rejected)

        if !rejected.isEmpty {
            Log.info("  \(mix): dropped \(rejected.count) off-genre candidate(s) "
                + "(e.g. \(rejected.prefix(3).map(\.label).joined(separator: "; ")))")
        }

        return MixDiscovery(
            mix: mix,
            seeds: mixSeeds,
            newArtists: chosenNewArtists,
            knownNew: knownFinal,
            newArtist: newFinal,
            genreRejected: rejected
        )
    }

    /// Drop owned, already-seen, junk, and off-genre candidates.
    /// (`discover.py::_dedupe`, plus the genre screen.)
    ///
    /// The genre screen runs at song level as well as artist level because the two
    /// catch different things: the artist screen stops a whole off-genre act from
    /// being voted in, while this catches a one-off — the dance remix sitting in an
    /// otherwise-on-genre artist's top songs.
    private func dedupe(
        _ candidates: [Candidate],
        mix: String,
        seen: inout Set<String>,
        rejected: inout [GenreRejection]
    ) -> [Candidate] {
        var out: [Candidate] = []
        for c in candidates {
            let key = Text.trackKey(c.artist, c.name)
            if seen.contains(key) || ownership.ownedTracks.contains(key) || Text.isJunk(c.name) { continue }
            if Config.Discovery.filterByGenre,
               Buckets.genreVerdict(mix: mix, artist: c.artist, genres: c.genres) == .conflict {
                seen.insert(key)   // don't reconsider it in the other lane either
                rejected.append(GenreRejection(artist: c.artist, name: c.name, genres: c.genres, via: c.via))
                continue
            }
            seen.insert(key)
            out.append(c)
        }
        return out
    }
}
