import Foundation

/// A structured, machine-readable error. Serialized as `{ "error": { code, message } }`
/// on stdout in `--json` mode, or logged to stderr otherwise.
struct DixmixError: Error, Codable, Sendable {
    let code: String
    let message: String
}

/// Top-level envelope for an error emitted as JSON.
struct ErrorEnvelope: Codable, Sendable {
    let error: DixmixError
}

/// JSON encode/decode with stable, agent-friendly conventions.
///
/// Output uses `snake_case` keys, sorted keys, and pretty printing so shapes are
/// deterministic and diffable. A separate self-decoder reverses the snake casing
/// when re-reading our own snapshot/candidate files. The Apple Music REST decoder
/// lives on ``MusicAPIClient`` and keeps camelCase (Apple's wire format).
enum JSON {
    /// A fresh encoder. Built per call because `JSONEncoder` is not `Sendable`.
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }

    /// Decoder for files this tool wrote (snapshots, discovery candidates).
    static var selfDecoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    /// Encode `value` to stdout followed by a newline.
    static func emit<T: Encodable>(_ value: T) throws {
        let data = try encoder.encode(value)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }

    /// Decode one of our own files.
    static func load<T: Decodable>(_ type: T.Type, from path: String) throws -> T {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try selfDecoder.decode(type, from: data)
    }

    /// Decode a file written by something *else* — one whose keys are declared
    /// explicitly on the type rather than derived from a naming strategy. See
    /// ``SelectionTrack`` for why the two are kept apart.
    static func loadExternal<T: Decodable>(_ type: T.Type, from path: String) throws -> T {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try JSONDecoder().decode(type, from: data)
    }
}

/// Human/progress output. Always goes to stderr so stdout stays pure JSON.
enum Log {
    static func info(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

/// String normalization + junk detection, ported from `discover.py`.
enum Text {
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
}

/// Current time as an ISO-8601 string (seconds precision).
func nowISO() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: Date())
}

/// A stable, process-independent hash used to derive reproducible pseudo-random
/// numbers from strings.
///
/// Swift's `Hasher` is seeded per process, so it cannot be used here: the whole
/// point is that the same (seed, track) pair yields the same number on every run,
/// so a re-run — or a `--dry-run` preview — reproduces the committed playlist
/// exactly.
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

/// The default familiar-lane rotation seed: the ISO-8601 week the run happens in,
/// e.g. `"2026-W30"`.
///
/// Week-granularity is deliberate. The job runs weekly, so this changes exactly
/// once per scheduled run, while two runs in the same week (a manual re-run, a
/// `--dry-run` preview followed by the real build) produce identical playlists.
func currentRotationSeed(_ date: Date = Date()) -> String {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone.current
    let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
    let year = parts.yearForWeekOfYear ?? 0
    let week = parts.weekOfYear ?? 0
    return String(format: "%04d-W%02d", year, week)
}

/// The outcome of deleting playlists through Music.app.
struct MusicDeleteResult: Sendable {
    /// Playlists that matched the name and were deleted, or nil if the script errored.
    let deleted: Int?
    /// The AppleScript/osascript error, if any.
    let error: String?

    var summary: String {
        if let error { return "failed — \(error)" }
        return "removed \(deleted ?? 0)"
    }
}

/// Delete every Music user playlist with an exact name, via Apple Events.
///
/// **Why not REST.** The Apple Music API has no delete for library playlists —
/// its Playlists endpoints cover "get contents, add a playlist, add tracks to an
/// existing playlist" and nothing destructive. `DELETE
/// /v1/me/library/playlists/{id}` is not a documented operation, and where it
/// responds at all it returns 2xx while leaving the playlist in place, so a
/// REST-only rebuild silently duplicates instead of replacing. Music.app sees the
/// real local library with no iCloud listing lag, which makes this the only
/// mechanism that actually works. (The macOS app target reaches the same
/// conclusion in `MusicControl.swift`; it uses in-process `NSAppleScript` because
/// it is sandboxed and cannot spawn a subprocess. This CLI is not sandboxed, so
/// `osascript` is fine and keeps the binary free of an AppKit dependency.)
///
/// The script counts matches before deleting and returns that count, so callers
/// get a real number instead of an exit status — deleting nothing and deleting
/// three playlists are no longer indistinguishable.
func musicDeletePlaylists(named name: String) -> MusicDeleteResult {
    // Escape backslash first, then double-quote, for the AppleScript literal.
    let escaped = name
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    let script = """
    tell application "Music"
        set matchCount to (count of (every user playlist whose name is "\(escaped)"))
        if matchCount > 0 then
            delete (every user playlist whose name is "\(escaped)")
        end if
        return matchCount
    end tell
    """

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    proc.arguments = ["-e", script]
    let out = Pipe(), err = Pipe()
    proc.standardOutput = out
    proc.standardError = err

    do {
        try proc.run()
    } catch {
        return MusicDeleteResult(deleted: nil, error: "could not run osascript: \(error)")
    }
    // Read before waiting: a pipe that fills up would deadlock the child.
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    let errData = err.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()

    guard proc.terminationStatus == 0 else {
        let message = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit \(proc.terminationStatus)"
        return MusicDeleteResult(deleted: nil, error: message)
    }
    let text = (String(data: outData, encoding: .utf8) ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let count = Int(text) else {
        return MusicDeleteResult(deleted: nil, error: "unexpected osascript output: '\(text)'")
    }
    return MusicDeleteResult(deleted: count, error: nil)
}

/// Every Music user playlist name that starts with `prefix`, via Apple Events.
/// Used by `dixmix prune` to find playlists left behind by an earlier prefix.
func musicPlaylistNames(startingWith prefix: String) -> (names: [String], error: String?) {
    let escaped = prefix
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    let script = """
    tell application "Music"
        set out to ""
        repeat with p in (every user playlist whose name starts with "\(escaped)")
            set out to out & (name of p) & linefeed
        end repeat
        return out
    end tell
    """

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    proc.arguments = ["-e", script]
    let out = Pipe(), err = Pipe()
    proc.standardOutput = out
    proc.standardError = err

    do {
        try proc.run()
    } catch {
        return ([], "could not run osascript: \(error)")
    }
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    let errData = err.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()

    guard proc.terminationStatus == 0 else {
        let message = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit \(proc.terminationStatus)"
        return ([], message)
    }
    let names = (String(data: outData, encoding: .utf8) ?? "")
        .split(separator: "\n")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    return (names, nil)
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
