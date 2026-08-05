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
/// rather than frozen (see ``rotatedByQuality(_:minPlays:seed:rotation:)``). The
/// two new lanes are drawn in order from ``DiscoveryEngine`` output.
struct MixBuilder {
    let tracks: [Track]
    let discovery: [MixDiscovery]
    let newRatio: Double
    let taxonomy: Taxonomy
    /// Rotation seed — the ISO week by default, so it advances once per weekly run.
    var rotationSeed: String = currentRotationSeed()

    /// Build a plan for every mix in `MIX_ORDER`.
    func plans() -> [MixPlan] {
        var buckets: [String: [Track]] = [:]
        for t in tracks {
            guard let bucket = taxonomy.bucket(genre: t.genre, artist: t.artist) else { continue }
            buckets[bucket, default: []].append(t)
        }
        let discByMix = Dictionary(discovery.map { ($0.mix, $0) }, uniquingKeysWith: { a, _ in a })
        return taxonomy.mixOrder.map { mix in
            plan(mix: mix, tracks: buckets[mix] ?? [], disc: discByMix[mix])
        }
    }

    private func plan(mix: String, tracks mixTracks: [Track], disc: MixDiscovery?) -> MixPlan {
        let size = taxonomy.tuning.targetPerMix
        let familiarCount = Int((Double(size) * (1 - newRatio)).rounded())
        let newTotal = max(0, size - familiarCount)
        let knownNewCount = newTotal / 2
        let newArtistCount = newTotal - knownNewCount

        // One artist ledger for the whole mix, threaded through all three lanes:
        // an artist spent on the familiar half is deprioritized in the discovery
        // lanes rather than counted separately, so "2 familiar + 2 known_new by
        // the same act" can't slip through three independently-capped lanes.
        var used: [String: Int] = [:]

        // Rotated, not frozen: ranking by play count alone is a pure function of
        // the library, so it rebuilt the identical familiar half every week.
        let familiarTracks = pick(
            rotatedByQuality(
                mixTracks,
                minPlays: taxonomy.tuning.minPlaysFamiliar,
                seed: "\(rotationSeed)\u{1}\(mix)",
                rotation: taxonomy.rotation.familiar
            ),
            n: familiarCount,
            maxPerArtist: taxonomy.tuning.maxPerArtistFamiliar,
            artist: { TextUtil.primaryArtist($0.artist) }
        )
        for t in familiarTracks { used[TextUtil.primaryArtist(t.artist), default: 0] += 1 }
        let familiar = familiarTracks.map {
            PlanEntry(source: "familiar", catalogID: nil, persistentId: $0.persistentId,
                      artist: $0.artist, name: $0.title, via: nil)
        }

        let knownNew = spread(
            disc?.knownNew ?? [], n: knownNewCount, used: &used,
            artist: { TextUtil.primaryArtist($0.artist) }
        ).map {
            PlanEntry(source: "known_new", catalogID: $0.id, persistentId: nil,
                      artist: $0.artist, name: $0.name, via: $0.via)
        }
        let newArtist = spread(
            disc?.newArtist ?? [], n: newArtistCount, used: &used,
            artist: { TextUtil.primaryArtist($0.artist) }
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
    /// Resolve a plan's familiar tracks to catalogue IDs and assemble the full
    /// ordered id list for the playlist: familiar(resolved) + known_new +
    /// new_artist. Familiar tracks not on the catalogue are skipped and counted;
    /// the two discovery lanes already carry catalogue IDs.
    ///
    /// Network-bound — only run at commit time, never during a dry run.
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

    /// Turn a curated selection into plans, bypassing lane blending entirely.
    ///
    /// The selection *is* the playlist: its order is preserved verbatim and no
    /// track is added, dropped, or reordered. The three lanes are still filled,
    /// grouped by each track's `source`, purely so ``BuildResult`` keeps one
    /// shape whether a build was generated or curated.
    static func plans(from selection: SelectionDocument, taxonomy: Taxonomy) -> [MixPlan] {
        let byMix = Dictionary(selection.mixes.map { ($0.mix, $0) }, uniquingKeysWith: { a, _ in a })
        return taxonomy.mixOrder.compactMap { mix -> MixPlan? in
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
}
