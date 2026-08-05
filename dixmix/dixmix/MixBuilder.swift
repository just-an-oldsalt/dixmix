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
            artist: { $0.artist }
        )
        let familiar = familiarTracks.map {
            PlanEntry(source: "familiar", catalogID: nil, persistentId: $0.persistentId,
                      artist: $0.artist, name: $0.title, via: nil)
        }

        let knownNew = Array((disc?.knownNew ?? []).prefix(knownNewCount)).map {
            PlanEntry(source: "known_new", catalogID: $0.id, persistentId: nil,
                      artist: $0.artist, name: $0.name, via: $0.via)
        }
        let newArtist = Array((disc?.newArtist ?? []).prefix(newArtistCount)).map {
            PlanEntry(source: "new_artist", catalogID: $0.id, persistentId: nil,
                      artist: $0.artist, name: $0.name, via: $0.via)
        }

        let counts = PlanCounts(
            familiar: familiar.count,
            knownNew: knownNew.count,
            newArtist: newArtist.count,
            total: familiar.count + knownNew.count + newArtist.count
        )
        return MixPlan(mix: mix, counts: counts, familiar: familiar, knownNew: knownNew, newArtist: newArtist)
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
        var resolved = 0
        var unmatched = 0
        for entry in plan.familiar {
            if let id = try? await client.resolveSongID(artist: entry.artist, title: entry.name) {
                ids.append(id)
                resolved += 1
            } else {
                unmatched += 1
            }
        }
        ids += plan.knownNew.compactMap(\.catalogID)
        ids += plan.newArtist.compactMap(\.catalogID)
        return ResolvedMix(songIDs: ids, familiarResolved: resolved, familiarUnmatched: unmatched)
    }
}
