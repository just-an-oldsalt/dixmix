import Foundation
import ArgumentParser

/// `dixmix prune` — delete the playlists dixmix wrote under a given prefix.
///
/// Renaming the prefix (`--playlist-prefix`) doesn't touch what the previous
/// prefix already wrote: those playlists stop being rebuilt and just sit in the
/// library forever. This removes them.
///
/// Destructive, so it previews by default and only deletes when passed
/// `--confirm`. Matching is by exact name — `"<prefix> · <mix>"` for each mix in
/// ``Buckets/mixOrder`` — so a playlist that merely starts with the same word is
/// never touched. `--any-suffix` widens that to every playlist beginning with
/// `"<prefix> \(Config.playlistSeparator)"`, for cleaning up mixes that no longer
/// exist in ``Buckets/mixOrder``.
struct PruneCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "prune",
        abstract: "Delete the playlists written under a given prefix (preview unless --confirm).",
        discussion: """
        Previews by default:

            dixmix prune --prefix Mix

        Then deletes:

            dixmix prune --prefix Mix --confirm
        """
    )

    @OptionGroup var global: GlobalOptions

    @Option(name: .long, help: "Prefix whose playlists should be removed, e.g. 'Mix'.")
    var prefix: String

    @Flag(name: .long, help: "Actually delete. Without this, the matches are only listed.")
    var confirm = false

    @Flag(name: .long, help: """
        Match every playlist starting with '<prefix> \(Config.playlistSeparator)', not just the \
        current mix names. Catches playlists for mixes that no longer exist.
        """)
    var anySuffix = false

    func execute() async throws {
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DixmixError(code: "bad_prefix", message: "--prefix must not be empty.")
        }

        let names = try matchingNames(prefix: trimmed)
        if names.isEmpty {
            Log.info("No playlists found for prefix '\(trimmed)'.")
        }

        var results: [PruneEntry] = []
        for name in names {
            if confirm {
                let outcome = musicDeletePlaylists(named: name)
                Log.info("  \(name): \(outcome.summary)")
                results.append(PruneEntry(name: name, deleted: outcome.deleted, error: outcome.error))
            } else {
                Log.info("  would delete: \(name)")
                results.append(PruneEntry(name: name, deleted: nil, error: nil))
            }
        }

        if !confirm, !names.isEmpty {
            Log.info("\nPreview only — \(names.count) playlist(s) matched. "
                + "Re-run with --confirm to delete them.")
        }

        let result = PruneResult(
            generated: nowISO(),
            prefix: trimmed,
            confirmed: confirm,
            matched: names.count,
            playlists: results
        )
        if global.json { try JSON.emit(result) }
    }

    /// The playlist names to act on.
    ///
    /// The default path enumerates ``Buckets/mixOrder`` and keeps the names that
    /// actually exist, which is cheap and exact. `--any-suffix` instead asks
    /// Music.app for everything under the prefix.
    private func matchingNames(prefix: String) throws -> [String] {
        let stem = "\(prefix) \(Config.playlistSeparator)"
        let (found, error) = musicPlaylistNames(startingWith: stem)
        if let error {
            throw DixmixError(
                code: "music_unavailable",
                message: "Could not list playlists from Music.app: \(error)"
            )
        }
        if anySuffix { return found.sorted() }
        let wanted = Set(Buckets.mixOrder.map { playlistName(for: $0, prefix: prefix) })
        return found.filter { wanted.contains($0) }.sorted()
    }
}

/// One playlist considered by `prune`.
struct PruneEntry: Codable, Sendable {
    let name: String
    /// Copies deleted, or nil in preview mode / on error.
    let deleted: Int?
    let error: String?
}

/// The `prune` command's output.
struct PruneResult: Codable, Sendable {
    let generated: String
    let prefix: String
    /// False for a preview run.
    let confirmed: Bool
    let matched: Int
    let playlists: [PruneEntry]
}
