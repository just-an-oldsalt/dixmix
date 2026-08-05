import Foundation

/// In-process control of Music.app via Apple Events (`NSAppleScript`).
///
/// Why: the Apple Music REST `DELETE /v1/me/library/playlists/{id}` is
/// unreliable — it returns 2xx but the playlist persists, and the library
/// LISTING also lags iCloud sync, so REST-based dedup (find/delete by id or
/// name) can't remove a just-built playlist and every rebuild duplicates it.
/// Music.app sees the real local library instantly, so deleting through it is
/// the only reliable dedup.
///
/// This uses `NSAppleScript` (in-process Apple Events), NOT `Process` /
/// `/usr/bin/osascript` — a sandboxed app can't spawn a subprocess. It requires
/// the `com.apple.security.automation.apple-events` entitlement and prompts the
/// user for "control Music" on first use (covered by
/// `NSAppleEventsUsageDescription`).
enum MusicControl {
    struct DeleteResult: Sendable {
        /// Number of playlists matched/deleted, or nil if the script errored.
        let deleted: Int?
        /// Non-fatal error message, if any.
        let error: String?
    }

    /// Delete every Music user playlist whose name is exactly `name`. Runs on the
    /// main thread (an `NSAppleScript` requirement) and never throws — a failure
    /// is returned in `DeleteResult.error` so a build can proceed.
    @MainActor
    static func deletePlaylists(named name: String) -> DeleteResult {
        // Escape backslash first, then double-quote, for the AppleScript literal.
        let escaped = name
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let source = """
        tell application "Music"
            set matchCount to (count of (every user playlist whose name is "\(escaped)"))
            if matchCount > 0 then
                delete (every user playlist whose name is "\(escaped)")
            end if
            return matchCount
        end tell
        """

        guard let script = NSAppleScript(source: source) else {
            return DeleteResult(deleted: nil, error: "could not compile AppleScript")
        }

        var errorInfo: NSDictionary?
        let output = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let message = (errorInfo[NSAppleScript.errorMessage] as? String)
                ?? "\(errorInfo)"
            return DeleteResult(deleted: nil, error: message)
        }
        return DeleteResult(deleted: Int(output.int32Value), error: nil)
    }

    /// Every Music user playlist name beginning with `prefix`.
    ///
    /// Used by pruning to find playlists left behind by an earlier naming prefix.
    /// Asking Music.app rather than the REST library listing is deliberate: the
    /// listing lags iCloud sync, so it can miss playlists that plainly exist.
    @MainActor
    static func playlistNames(startingWith prefix: String) -> (names: [String], error: String?) {
        let escaped = prefix
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let source = """
        tell application "Music"
            set out to ""
            repeat with p in (every user playlist whose name starts with "\(escaped)")
                set out to out & (name of p) & linefeed
            end repeat
            return out
        end tell
        """

        guard let script = NSAppleScript(source: source) else {
            return ([], "could not compile AppleScript")
        }
        var errorInfo: NSDictionary?
        let output = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            return ([], (errorInfo[NSAppleScript.errorMessage] as? String) ?? "\(errorInfo)")
        }
        let names = (output.stringValue ?? "")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return (names, nil)
    }
}

/// One playlist considered by pruning.
struct PruneEntry: Codable, Sendable {
    let name: String
    /// Copies deleted, or nil in preview mode / on error.
    let deleted: Int?
    let error: String?
}

/// The `prune` tool's output.
struct PruneResult: Codable, Sendable {
    let generated: String
    let prefix: String
    /// False for a preview run.
    let confirmed: Bool
    let matched: Int
    let playlists: [PruneEntry]
}
