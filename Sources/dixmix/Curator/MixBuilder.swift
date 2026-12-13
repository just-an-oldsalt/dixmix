import Foundation

/// Blends each mix from three lanes into a final ``MixPlan``.
///
/// The target blend is ~50% familiar / ~25% new-from-known-artists / ~25%
/// new-to-you-artists, tunable via `newRatio`:
///
///   - familiar  = round(targetPerMix × (1 − newRatio))   — top-played library tracks
///   - new total = targetPerMix − familiar, split evenly between the two new lanes
///
/// Familiar picks come from `curator.py`'s known lane — library tracks with
/// `playCount > minPlaysFamiliar`, capped per artist — but are *rotated* weekly
/// rather than frozen (see ``familiarPicks(from:seed:)``). The two new lanes are
/// drawn in order from ``DiscoveryEngine`` output.
struct MixBuilder {
    let tracks: [Track]
    let discovery: [MixDiscovery]
    let newRatio: Double
    /// Weekly rotation strength for the familiar lane, 0…1. See ``familiarPicks(from:seed:)``.
    let familiarRotation: Double
    /// Rotation seed — the ISO week by default, so it advances once per scheduled run.
    let rotationSeed: String

    init(
        tracks: [Track],
        discovery: [MixDiscovery],
        newRatio: Double,
        familiarRotation: Double = Config.Curation.defaultFamiliarRotation,
        rotationSeed: String = currentRotationSeed()
    ) {
        self.tracks = tracks
        self.discovery = discovery
        self.newRatio = newRatio
        self.familiarRotation = familiarRotation
        self.rotationSeed = rotationSeed
    }

    /// Build a plan for every mix in `MIX_ORDER`.
    func plans() -> [MixPlan] {
        var buckets: [String: [Track]] = [:]
        for t in tracks {
            guard let bucket = Buckets.bucket(genre: t.genre, artist: t.artist) else { continue }
            buckets[bucket, default: []].append(t)
        }
        let discByMix = Dictionary(discovery.map { ($0.mix, $0) }, uniquingKeysWith: { a, _ in a })
        return Buckets.mixOrder.map { mix in
            plan(mix: mix, tracks: buckets[mix] ?? [], disc: discByMix[mix])
        }
    }

    private func plan(mix: String, tracks mixTracks: [Track], disc: MixDiscovery?) -> MixPlan {
        let size = Config.Curation.targetPerMix
        let familiarCount = Int((Double(size) * (1 - newRatio)).rounded())
        let newTotal = max(0, size - familiarCount)
        let knownNewCount = newTotal / 2
        let newArtistCount = newTotal - knownNewCount

        // One artist ledger for the whole mix, threaded through all three lanes:
        // an artist spent on the familiar half is deprioritized in the discovery
        // lanes rather than counted separately, so "2 familiar + 2 known_new by
        // the same act" can't slip through three independently-capped lanes.
        var used: [String: Int] = [:]

        let familiarTracks = pick(
            Self.familiarPicks(from: mixTracks, seed: "\(rotationSeed)\u{1}\(mix)", rotation: familiarRotation),
            n: familiarCount,
            maxPerArtist: Config.Curation.maxPerArtistFamiliar,
            artist: { Text.primaryArtist($0.artist) }
        )
        for t in familiarTracks { used[Text.primaryArtist(t.artist), default: 0] += 1 }
        let familiar = familiarTracks.map {
            PlanEntry(source: "familiar", catalogID: nil, persistentId: $0.persistentId,
                      artist: $0.artist, name: $0.title, via: nil)
        }

        let knownNew = spread(
            disc?.knownNew ?? [], n: knownNewCount, used: &used,
            artist: { Text.primaryArtist($0.artist) }
        ).map {
            PlanEntry(source: "known_new", catalogID: $0.id, persistentId: nil,
                      artist: $0.artist, name: $0.name, via: $0.via)
        }
        let newArtist = spread(
            disc?.newArtist ?? [], n: newArtistCount, used: &used,
            artist: { Text.primaryArtist($0.artist) }
        ).map {
            PlanEntry(source: "new_artist", catalogID: $0.id, persistentId: nil,
                      artist: $0.artist, name: $0.name, via: $0.via)
        }

        let counts = PlanCounts(
            familiar: familiar.count,
            knownNew: knownNew.count,
            newArtist: newArtist.count,
            total: familiar.count + knownNew.count + newArtist.count
        )
        return MixPlan(mix: mix, counts: counts, familiar: familiar,
                       knownNew: knownNew, newArtist: newArtist, order: nil)
    }

    /// Turn a curated selection into plans, bypassing lane blending entirely.
    ///
    /// The selection *is* the playlist: its order is preserved verbatim and no
    /// track is added, dropped, or reordered. The three lanes are still filled,
    /// grouped by each track's `source`, purely so ``BuildResult`` keeps one
    /// shape whether a build was generated or curated — the counts describe what
    /// was chosen rather than driving what gets written.
    ///
    /// Mixes are emitted in `MIX_ORDER`; a selection naming an unknown mix is
    /// rejected by the caller, and a mix the selection omits is simply absent.
    static func plans(from selection: SelectionDocument) -> [MixPlan] {
        let byMix = Dictionary(selection.mixes.map { ($0.mix, $0) }, uniquingKeysWith: { a, _ in a })
        return Buckets.mixOrder.compactMap { mix -> MixPlan? in
            guard let sel = byMix[mix] else { return nil }
            let entries = sel.tracks.map { t in
                PlanEntry(
                    source: t.source ?? (t.catalogID == nil ? "familiar" : "known_new"),
                    catalogID: t.catalogID,
                    persistentId: t.persistentId,
                    artist: t.artist,
                    name: t.name,
                    via: t.via
                )
            }
            let familiar = entries.filter { $0.source == "familiar" }
            let knownNew = entries.filter { $0.source == "known_new" }
            let newArtist = entries.filter { $0.source == "new_artist" }
            let counts = PlanCounts(
                familiar: familiar.count,
                knownNew: knownNew.count,
                newArtist: newArtist.count,
                total: entries.count
            )
            return MixPlan(mix: mix, counts: counts, familiar: familiar,
                           knownNew: knownNew, newArtist: newArtist, order: entries)
        }
    }

    /// Order a mix's eligible library tracks so the caller can take the first N as
    /// this week's familiar lane.
    ///
    /// The original ranking was `sorted by playCount`, which is a pure function of
    /// the library — so every weekly run rebuilt the *same* familiar half. (Two
    /// consecutive runs against this library produced 17/17 identical familiar
    /// tracks in four of the five mixes.) Play count alone can't rotate; it needs
    /// a term that changes with time but not within a run.
    ///
    /// Each eligible track is scored as a blend of two values in `[0, 1]`:
    ///
    ///   - **quality** — the track's percentile rank by net plays (`playCount −
    ///     skipCount`), 1.0 for the most-played track in the mix.
    ///   - **jitter** — `StableHash.unitInterval(seed ⧉ persistentId)`: uniform,
    ///     uncorrelated between tracks, and constant for a given seed. The seed is
    ///     the ISO week, so it advances once per scheduled run.
    ///
    /// `score = (1 − rotation) × quality + rotation × jitter`
    ///
    /// `rotation` is therefore a single dial from "frozen" to "ignore play counts":
    /// 0 reproduces the old top-N exactly; 1 is uniform random over everything
    /// eligible. Measured over 12 simulated weeks on this library, the 0.2 default
    /// turns over ~50% of the familiar lane per week while the mean play count of a
    /// pick stays at ~81 (the frozen top-N averages ~94). Over those 12 weeks it
    /// reaches 239 distinct tracks against the frozen lane's 85 — which is 85 by
    /// construction, since the same 85 are re-picked every single week.
    ///
    /// Ties and ordering are fully deterministic, so a `--dry-run` preview and the
    /// commit that follows it produce the same playlist.
    static func familiarPicks(from mixTracks: [Track], seed: String, rotation: Double) -> [Track] {
        let eligible = mixTracks.filter { $0.playCount > Config.Curation.minPlaysFamiliar }
        guard eligible.count > 1 else { return eligible }

        let rotation = min(max(rotation, 0), 1)
        // Rank by net plays; ties broken on persistent ID so the percentile a track
        // gets doesn't depend on the library's enumeration order.
        let ranked = eligible.sorted {
            let (a, b) = ($0.playCount - $0.skipCount, $1.playCount - $1.skipCount)
            return a != b ? a > b : $0.persistentId < $1.persistentId
        }
        let lastIndex = Double(ranked.count - 1)
        return ranked.enumerated()
            .map { index, track -> (score: Double, track: Track) in
                let quality = 1.0 - Double(index) / lastIndex
                let jitter = StableHash.unitInterval("\(seed)\u{1}\(track.persistentId)")
                return ((1 - rotation) * quality + rotation * jitter, track)
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.track.persistentId < $1.track.persistentId }
            .map(\.track)
    }
}

/// The commit-time resolution of a ``MixPlan`` into a concrete playlist:
/// familiar tracks resolved to catalogue song IDs, then the ordered full
/// track list (familiar + known_new + new_artist).
struct ResolvedMix: Sendable {
    /// Ordered catalogue song IDs for the playlist.
    let songIDs: [String]
    let familiarResolved: Int
    let familiarUnmatched: Int
}

extension MixBuilder {
    /// Walk a plan in playlist order and turn every entry into a catalogue song
    /// ID: entries that already carry one are used as-is, entries that don't are
    /// catalogue-searched by artist + title. Entries that can't be found are
    /// skipped and counted.
    ///
    /// For a generated plan `ordered` is familiar + known_new + new_artist, and
    /// only the familiar lane lacks IDs — so this reproduces the original
    /// familiar-resolved-then-append behaviour exactly. For a curated plan the
    /// supplied order is honoured and any entry may need looking up, which is
    /// what lets a curator name a song it has no ID for.
    ///
    /// Network-bound — only run at commit time, never during `--dry-run`.
    static func resolve(plan: MixPlan, using client: MusicAPIClient) async -> ResolvedMix {
        var ids: [String] = []
        var seen = Set<String>()
        var resolved = 0
        var unmatched = 0
        for entry in plan.ordered {
            var songID = entry.catalogID
            if songID == nil {
                songID = try? await client.resolveSongID(artist: entry.artist, title: entry.name)
                if songID != nil { resolved += 1 } else { unmatched += 1 }
            }
            // A curator can name the same song twice, and a search can land two
            // entries on one catalogue ID; the playlist should hold it once.
            guard let id = songID, seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        return ResolvedMix(songIDs: ids, familiarResolved: resolved, familiarUnmatched: unmatched)
    }
}
