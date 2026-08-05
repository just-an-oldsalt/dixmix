import Foundation

// MARK: - Ratings models

/// A track the ratings loop proposes to love or dislike.
struct RatingCandidate: Codable, Sendable {
    let artist: String
    let title: String
    let plays: Int
    let skips: Int
    let catalogID: String
}

/// The ratings loop's plan: which resolved tracks it would love / dislike, plus
/// the counts of tracks it couldn't resolve and tracks the user already rated.
struct RatingsPlan: Codable, Sendable {
    let generated: String
    let love: [RatingCandidate]
    let dislike: [RatingCandidate]
    /// Candidate tracks whose catalogue id couldn't be resolved (skipped).
    let skippedUnresolved: Int
    /// Candidates already rated (skipped, unless `force`).
    let alreadyRated: Int
    /// The thresholds used.
    let rules: TasteConfig.RatingsRules
}

/// Result of `apply_ratings`: the plan plus how many ratings were actually written.
struct RatingsResult: Codable, Sendable {
    let generated: String
    let dryRun: Bool
    let loved: Int
    let disliked: Int
    let failed: Int
    let skippedUnresolved: Int
    let alreadyRated: Int
    let plan: RatingsPlan
    let errors: [String]?
}

// MARK: - Engine

/// The ratings loop — turns local play/skip history into Apple Music song
/// ratings (love / dislike), which also feed Apple's own For You. Same
/// MusicDataRequest transport, thresholds from ``TasteConfig/RatingsRules``.
struct RatingsEngine {

    /// Build the plan without writing: select candidates by the configured
    /// rules, resolve each to a catalogue id, and skip tracks the user has
    /// already rated (unless `force`).
    func preview(love: Bool, dislike: Bool, force: Bool) async throws -> RatingsPlan {
        try await MusicAccess.ensureAuthorized()
        let rules = try TasteConfigStore.load().effectiveRatings
        let tracks = try await loadTracks()

        // Rule-based candidate selection (love checked first; the thresholds are
        // mutually exclusive, but `else if` makes the intent explicit).
        var loveTracks: [Track] = []
        var dislikeTracks: [Track] = []
        for t in tracks {
            let ratio = Double(t.skipCount) / Double(max(t.playCount, 1))
            if love, t.playCount >= rules.loveMinPlays, ratio < rules.loveMaxSkipRatio {
                loveTracks.append(t)
            } else if dislike, t.skipCount >= rules.dislikeMinSkips, ratio > rules.dislikeMinSkipRatio {
                dislikeTracks.append(t)
            }
        }

        let client = MusicAPIClient()

        // Resolve entirely from the user's own library index (one paged read,
        // cached) — NO per-track catalogue search. The candidates are all library
        // tracks, so they exist in /v1/me/library/songs; a miss is a key mismatch,
        // which the exact→canonical two-pass lookup is designed to absorb.
        let index = (try? await client.libraryCatalogIDMap()) ?? LibraryCatalogIndex()

        // Resolve candidates to catalogue ids; count the ones we can't place.
        var loveResolved: [(track: Track, id: String)] = []
        var dislikeResolved: [(track: Track, id: String)] = []
        var unresolved = 0
        for t in loveTracks {
            if let id = index.lookup(artist: t.artist, title: t.title) {
                loveResolved.append((t, id))
            } else { unresolved += 1 }
        }
        for t in dislikeTracks {
            if let id = index.lookup(artist: t.artist, title: t.title) {
                dislikeResolved.append((t, id))
            } else { unresolved += 1 }
        }

        // Respect existing ratings — fetch them first, skip already-rated tracks
        // (manual OR loop-applied; the API can't tell us which) unless forced.
        let existing = (try? await client.ratings(
            catalogSongIDs: loveResolved.map(\.id) + dislikeResolved.map(\.id)
        )) ?? [:]

        var loveCandidates: [RatingCandidate] = []
        var dislikeCandidates: [RatingCandidate] = []
        var alreadyRated = 0
        for r in loveResolved {
            if !force, existing[r.id] != nil { alreadyRated += 1; continue }
            loveCandidates.append(candidate(r.track, id: r.id))
        }
        for r in dislikeResolved {
            if !force, existing[r.id] != nil { alreadyRated += 1; continue }
            dislikeCandidates.append(candidate(r.track, id: r.id))
        }

        return RatingsPlan(
            generated: nowISO(),
            love: loveCandidates,
            dislike: dislikeCandidates,
            skippedUnresolved: unresolved,
            alreadyRated: alreadyRated,
            rules: rules
        )
    }

    /// Preview, then (unless `dryRun`) write the ratings. Per-track failures are
    /// counted and collected rather than aborting the batch.
    func apply(love: Bool, dislike: Bool, force: Bool, dryRun: Bool) async throws -> RatingsResult {
        let plan = try await preview(love: love, dislike: dislike, force: force)
        if dryRun {
            return RatingsResult(
                generated: nowISO(), dryRun: true,
                loved: 0, disliked: 0, failed: 0,
                skippedUnresolved: plan.skippedUnresolved, alreadyRated: plan.alreadyRated,
                plan: plan, errors: nil
            )
        }

        let client = MusicAPIClient()
        var loved = 0, disliked = 0, failed = 0
        var errors: [String] = []
        for c in plan.love {
            do { try await client.rate(catalogSongID: c.catalogID, value: 1); loved += 1 }
            catch { failed += 1; errors.append("love \(c.artist) — \(c.title): \(error)") }
        }
        for c in plan.dislike {
            do { try await client.rate(catalogSongID: c.catalogID, value: -1); disliked += 1 }
            catch { failed += 1; errors.append("dislike \(c.artist) — \(c.title): \(error)") }
        }
        Log.info("ratings applied — loved \(loved), disliked \(disliked), failed \(failed)")

        return RatingsResult(
            generated: nowISO(), dryRun: false,
            loved: loved, disliked: disliked, failed: failed,
            skippedUnresolved: plan.skippedUnresolved, alreadyRated: plan.alreadyRated,
            plan: plan, errors: errors.isEmpty ? nil : errors
        )
    }

    // MARK: - Helpers

    private func candidate(_ t: Track, id: String) -> RatingCandidate {
        RatingCandidate(artist: t.artist, title: t.title, plays: t.playCount, skips: t.skipCount, catalogID: id)
    }

    private func loadTracks() async throws -> [Track] {
        try await Task.detached(priority: .userInitiated) { try LibraryReader.read() }.value
    }
}
