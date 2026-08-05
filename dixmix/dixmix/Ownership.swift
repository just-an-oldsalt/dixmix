import Foundation

/// What the library means for discovery: which songs must never be suggested
/// again, and which artists the listener actually *knows*.
///
/// These are deliberately two different questions, because the original code
/// answered both with "is it in the library?" and that turned out to be
/// self-defeating. Creating a library playlist from catalogue song IDs *adds
/// those songs to the library*, so every artist dixmix discovered on Friday was
/// "owned" by the following Friday and permanently barred from the new-to-you
/// lane — after two runs, "Outlaw & Red Dirt" had no new artists left to offer.
/// Presence in the library was recording dixmix's own suggestions, not taste.
///
/// So:
///
///   - **Songs** stay strict. Anything in the library is never suggested again,
///     whatever the play count. This is what stops the same "new" track being
///     re-added every week.
///   - **Artists** go by engagement. Two unplayed tracks that appeared last week
///     do not make someone an artist you know, so they stay eligible and
///     discovery digs further into their catalogue instead of dropping them.
///     Real listening, a substantial number of their tracks, or simply having
///     been in the collection a long time all count as knowing them.
///
/// Thresholds come from ``TasteConfig/RotationRules``, so they are editable in
/// `taste.json` alongside everything else.
struct Ownership: Sendable {
    /// `artist ⧉ title` keys for every track in the library.
    let ownedTracks: Set<String>
    /// Normalized names of artists the listener demonstrably knows.
    let knownArtists: Set<String>
    /// Normalized names of artists present in the library but not yet known —
    /// still fair game for the new-to-you lane. Reported for diagnostics.
    let unabsorbedArtists: Set<String>

    init(tracks: [Track], rules: TasteConfig.RotationRules, now: Date = Date()) {
        var owned = Set<String>()
        var byArtist: [String: (plays: Int, tracks: Int, newest: Date?)] = [:]

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        for t in tracks {
            owned.insert(TextUtil.trackKey(t.artist, t.title))
            let key = TextUtil.norm(t.artist)
            var entry = byArtist[key] ?? (0, 0, nil)
            entry.plays += t.playCount
            entry.tracks += 1
            // Track the *most recent* addition: an artist counts as long-standing
            // only if nothing of theirs arrived recently.
            if let added = t.dateAdded.flatMap({ iso.date(from: $0) }) {
                entry.newest = max(entry.newest ?? added, added)
            }
            byArtist[key] = entry
        }

        let graceInterval = TimeInterval(rules.establishedArtistDays) * 86_400
        var known = Set<String>()
        var unabsorbed = Set<String>()
        for (artist, entry) in byArtist where !artist.isEmpty {
            let engaged = entry.plays >= rules.minPlaysKnownArtist
                || entry.tracks >= rules.minTracksKnownArtist
            // No add-date at all is treated as long-standing: absent dates come
            // from older snapshots, where the safe reading is "this was already
            // here", not "this just landed".
            let established = entry.newest.map { now.timeIntervalSince($0) > graceInterval } ?? true
            if engaged || established {
                known.insert(artist)
            } else {
                unabsorbed.insert(artist)
            }
        }

        self.ownedTracks = owned
        self.knownArtists = known
        self.unabsorbedArtists = unabsorbed
    }

    /// Is this exact song already in the library?
    func owns(artist: String, title: String) -> Bool {
        ownedTracks.contains(TextUtil.trackKey(artist, title))
    }

    /// Does the listener know this artist well enough that they aren't "new to you"?
    func knows(artist: String) -> Bool {
        knownArtists.contains(TextUtil.norm(artist))
    }
}
