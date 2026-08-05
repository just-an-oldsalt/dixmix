import Foundation

// Support helpers shared by the native-read core and the copied curation engine.
// This is the CLI's Support.swift adapted for the app: the stdout `JSON.emit` /
// file `load`, `ErrorEnvelope`, and the `osascript` playlist deleter are dropped
// (the app returns results as MCP JSON, not stdout, and deletes playlists via
// MusicDataRequest). `JSON.value` is added to project Encodable results into the
// MCP `JSONValue` tree so tool output matches the CLI's `--json` shapes.

/// A structured, machine-readable error carried out of the read/curation layers.
struct DixmixError: Error, Codable, Sendable {
    let code: String
    let message: String
}

/// Current time as an ISO-8601 string.
func nowISO() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: Date())
}

/// Progress/diagnostic output. In the app this goes to stderr → unified logging.
enum Log {
    static func info(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

/// A stable, process-independent hash used to derive reproducible pseudo-random
/// numbers from strings.
///
/// Swift's `Hasher` is seeded per process, so it cannot be used here: the whole
/// point is that the same (seed, track) pair yields the same number on every run,
/// so a re-run — or a dry-run preview — reproduces the committed playlist exactly.
enum StableHash {
    /// FNV-1a over the string's UTF-8 bytes.
    static func fnv1a(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in s.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x100_0000_01b3
        }
        return h
    }

    /// SplitMix64 finalizer. FNV-1a alone leaves neighbouring inputs correlated
    /// (adjacent persistent IDs differ in one nibble); this avalanches them.
    static func mix(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A deterministic value in `[0, 1)` for the given string.
    static func unitInterval(_ s: String) -> Double {
        Double(mix(fnv1a(s)) >> 11) * (1.0 / 9_007_199_254_740_992.0)   // 2^53
    }
}

/// The default rotation seed: the ISO-8601 week the run happens in, e.g.
/// `"2026-W30"`.
///
/// Week granularity is deliberate. The weekly job advances it exactly once per
/// scheduled run, while two runs in the same week — a dry-run preview and the
/// build that follows it — produce identical playlists.
func currentRotationSeed(_ date: Date = Date()) -> String {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone.current
    let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
    return String(format: "%04d-W%02d", parts.yearForWeekOfYear ?? 0, parts.weekOfYear ?? 0)
}

/// Order a mix's eligible library tracks so the caller can take the first N as
/// this week's familiar lane.
///
/// The original ranking was `sorted by playCount`, a pure function of the
/// library — so every weekly run rebuilt the *same* familiar half. Play count
/// alone cannot rotate; it needs a term that changes with time but not within a
/// run. Each eligible track is scored as a blend of two values in `[0, 1]`:
/// its percentile rank by net plays (`playCount − skipCount`), and a stable hash
/// of the seed and its persistent ID.
///
/// `score = (1 − rotation) × quality + rotation × jitter`
///
/// `rotation` is a single dial from frozen to ignore-play-counts: 0 reproduces
/// the old top-N exactly, 1 is uniform over everything eligible.
func rotatedByQuality(
    _ tracks: [Track],
    minPlays: Int,
    seed: String,
    rotation: Double
) -> [Track] {
    let eligible = tracks.filter { $0.playCount > minPlays }
    guard eligible.count > 1 else { return eligible }

    let rotation = min(max(rotation, 0), 1)
    // Ties broken on persistent ID so a track's percentile doesn't depend on the
    // library's enumeration order.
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

/// String normalization + junk detection, ported from `discover.py`.
/// (Named `TextUtil`, not `Text`, to avoid colliding with SwiftUI's `Text` view.)
enum TextUtil {
    /// Lowercased, whitespace-trimmed — the key used for library-owned comparisons.
    static func norm(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// `(artist, name)` compound key for owned-track deduplication.
    static func trackKey(_ artist: String, _ name: String) -> String {
        norm(artist) + "\u{1}" + norm(name)
    }

    private static let junkPattern =
        try! NSRegularExpression(pattern: #"^(track|untitled)\s*\d*$"#, options: [.caseInsensitive])

    /// True for empty or obviously-broken track names ("Track 3", "Untitled").
    static func isJunk(_ name: String) -> Bool {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        let range = NSRange(t.startIndex..., in: t)
        return junkPattern.firstMatch(in: t, options: [], range: range) != nil
    }

    private static let creditPattern = try! NSRegularExpression(
        pattern: #"\s*(?:,|&|\bfeat\.?\b|\bft\.?\b|\bfeaturing\b|\bwith\b|\bvs\.?\b|\bx\b|\()"#,
        options: [.caseInsensitive]
    )

    /// The lead credit of an artist string, normalized — the key used to decide
    /// whether two tracks are "by the same act" when spreading a playlist.
    ///
    /// Catalogue credits name the same act many ways: `2Pac` also appears as
    /// `Makaveli` and `Thug Life`, `Turnpike Troubadours` as `Turnpike
    /// Troubadours & Sierra Hull`, `Luke Combs` as `Cody Johnson & Luke Combs`.
    /// Comparing raw strings treats those as different artists, which is how a
    /// mix ends up with eight tracks that are all, to a listener, the same guy.
    ///
    /// This truncates at the first credit separator, so
    /// `Eminem, Dr. Dre & 50 Cent` → `eminem`. It deliberately **over**-merges:
    /// `Shane Smith & the Saints` collapses to `shane smith` and `Brooks & Dunn`
    /// to `brooks`, folding some genuinely-distinct band names together. That
    /// tradeoff is chosen on the asymmetry of the two failure modes — a false
    /// merge only spreads two acts slightly further apart than strictly
    /// necessary, while a false split puts 2Pac and Makaveli on the same
    /// playlist. Aliases stay separate (`Makaveli` ≠ `2pac`); nothing short of a
    /// real identity graph fixes those, and the spread only needs to be roughly
    /// right.
    static func primaryArtist(_ artist: String) -> String {
        let t = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(t.startIndex..., in: t)
        guard let m = creditPattern.firstMatch(in: t, options: [], range: range),
              let r = Range(m.range, in: t), r.lowerBound != t.startIndex
        else { return norm(t) }
        return norm(String(t[t.startIndex..<r.lowerBound]))
    }

    // Parenthetical/bracketed edition noise: "(feat. …)", "(2011 Remaster)",
    // "(Live at …)", "(Single Version)", "(Deluxe Edition)", etc.
    private static let parenNoise = try! NSRegularExpression(
        pattern: #"[\(\[][^\)\]]*\b(feat\.?|ft\.?|featuring|remaster(?:ed)?|live|version|deluxe|single|edition|bonus)\b[^\)\]]*[\)\]]"#,
        options: [.caseInsensitive]
    )
    // Trailing dash-suffix edition noise: " - 2011 Remaster", " - Single", " - EP".
    private static let dashNoise = try! NSRegularExpression(
        pattern: #"\s[-–—]\s.*\b(remaster(?:ed)?|single|ep|version|deluxe|live|edition|bonus)\b.*$"#,
        options: [.caseInsensitive]
    )

    /// Strip trailing/parenthetical edition noise, then lowercase + collapse
    /// whitespace. Used to align iTunesLibrary metadata with the Apple Music API
    /// representation of the SAME library track ("Song (feat. X)" ↔ "Song").
    /// Deliberately conservative — it does NOT strip "Remix"/"Acoustic" so genuine
    /// distinct versions aren't collapsed together.
    static func canonical(_ s: String) -> String {
        let ns = NSMutableString(string: s)
        for re in [parenNoise, dashNoise] {
            re.replaceMatches(in: ns, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        }
        let collapsed = (ns as String)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Canonicalized `(artist, title)` compound key (see ``canonical(_:)``).
    static func canonicalKey(_ artist: String, _ name: String) -> String {
        canonical(artist) + "\u{1}" + canonical(name)
    }
}

/// A two-pass library → catalogue-id index. `exact` is keyed by the raw
/// normalized ``TextUtil/trackKey``; `canonical` by the noise-stripped
/// ``TextUtil/canonicalKey``. Lookups try exact first (never collapses distinct
/// tracks), then canonical (catches metadata drift).
struct LibraryCatalogIndex: Sendable {
    var exact: [String: String] = [:]
    var canonical: [String: String] = [:]

    func lookup(artist: String, title: String) -> String? {
        if let id = exact[TextUtil.trackKey(artist, title)] { return id }
        return canonical[TextUtil.canonicalKey(artist, title)]
    }
}

extension Array {
    /// Split into consecutive sub-arrays of at most `size` elements — used to
    /// keep batched API requests under per-request id caps.
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0 ..< Swift.min($0 + size, count)])
        }
    }
}

/// Take up to `n` items, capping how many share an artist. Optional predicate
/// filter. Ported from `curator.py::_pick`.
func pick<T>(
    _ items: [T],
    n: Int,
    maxPerArtist: Int,
    artist: (T) -> String,
    require: (T) -> Bool = { _ in true }
) -> [T] {
    var out: [T] = []
    var per: [String: Int] = [:]
    for item in items {
        if out.count >= n { break }
        if !require(item) { continue }
        let a = artist(item)
        if per[a, default: 0] >= maxPerArtist { continue }
        per[a, default: 0] += 1
        out.append(item)
    }
    return out
}

/// Take up to `n` items, spread as evenly across artists as the pool allows.
///
/// ``DiscoveryEngine`` emits candidates grouped by the seed that produced them —
/// every song from seed 1, then every song from seed 2 — so taking the first `n`
/// takes one artist's whole block. On the 2026-W31 run that filled the entire
/// eight-slot `known_new` lane of two mixes with a single artist (Russell
/// Dickerson ×8, 2Pac ×8).
///
/// A hard per-artist cap is the obvious fix and the wrong one: it leaves the
/// lane short whenever the pool has fewer distinct artists than slots, which is
/// exactly when the pool is already weakest. Instead this makes repeated passes,
/// each taking at most one item per artist and only from the artists used least
/// often so far, so the second track by an artist is never taken while a
/// first-time artist is still available. It degrades into `pick` behaviour only
/// when the pool genuinely runs out of variety, and always returns `n` items if
/// `n` are available.
///
/// `used` carries counts in and out, so a caller filling several lanes of one
/// playlist passes the same ledger through and an artist already spent in the
/// familiar lane is deprioritized in the discovery lanes. Order within an artist
/// is preserved, so the upstream ranking still decides *which* of their tracks
/// is taken first.
func spread<T>(
    _ items: [T],
    n: Int,
    used: inout [String: Int],
    artist: (T) -> String
) -> [T] {
    guard n > 0 else { return [] }
    var out: [T] = []
    var remaining = items
    while out.count < n, !remaining.isEmpty {
        // Only artists at the current low-water mark are eligible this pass.
        let floor = remaining.map { used[artist($0), default: 0] }.min() ?? 0
        var deferred: [T] = []
        for item in remaining {
            let key = artist(item)
            // Taking an artist lifts them above the floor, so their remaining
            // tracks fall through to `deferred` for a later pass automatically.
            if out.count < n, used[key, default: 0] == floor {
                used[key, default: 0] += 1
                out.append(item)
            } else {
                deferred.append(item)
            }
        }
        if deferred.count == remaining.count { break }   // no progress; bail out
        remaining = deferred
    }
    return out
}

/// JSON encoding for MCP tool results.
enum JSON {
    /// snake_case keys, matching the CLI's `--json` output shapes.
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }

    /// Project an `Encodable` into the MCP ``JSONValue`` tree (snake_case keys),
    /// so a tool's `structuredContent` is byte-for-shape identical to the CLI's
    /// `--json` output.
    static func value<T: Encodable>(_ v: T) throws -> JSONValue {
        let data = try encoder.encode(v)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Pretty, snake_case encoder for on-disk files (config, backups).
    private static var fileEncoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }

    /// snake_case → camelCase decoder for reading our own files.
    private static var fileDecoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    /// Write an `Encodable` to `url` as pretty snake_case JSON.
    static func write<T: Encodable>(_ v: T, to url: URL) throws {
        try fileEncoder.encode(v).write(to: url, options: .atomic)
    }

    /// Read a `Decodable` from a snake_case JSON file.
    static func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try fileDecoder.decode(type, from: Data(contentsOf: url))
    }
}
