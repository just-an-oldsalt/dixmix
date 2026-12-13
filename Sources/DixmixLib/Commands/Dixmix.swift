import Foundation
import ArgumentParser

/// Options shared by every subcommand.
struct GlobalOptions: ParsableArguments {
    @Flag(name: .long, help: "Emit machine-readable JSON to stdout (logs go to stderr).")
    var json = false
}

/// Options shared by the two commands that write playlists (`build`, `weekly`).
struct CurationOptions: ParsableArguments {
    @Option(name: .long, help: """
        Playlist name prefix — playlists are written as '<prefix> \(Config.playlistSeparator) <mix>'. \
        Defaults to $DIXMIX_PLAYLIST_PREFIX, else '\(Config.defaultPlaylistPrefix)'. \
        Changing this orphans playlists written under the old prefix; \
        remove those with `dixmix prune --prefix <old>`.
        """)
    var playlistPrefix: String?

    @Option(name: .long, help: """
        Share of each mix drawn from discovery, 0…1 (default \(Config.Curation.defaultNewRatio)).
        """)
    var newRatio: Double = Config.Curation.defaultNewRatio

    @Option(name: .long, help: """
        How much the familiar lane rotates week to week, 0…1 \
        (default \(Config.Curation.defaultFamiliarRotation)). 0 freezes it to the top-played \
        tracks — identical every run; higher values reach further down the play counts.
        """)
    var familiarRotation: Double = Config.Curation.defaultFamiliarRotation

    @Option(name: .long, help: """
        How much the discovery seeds rotate week to week, 0…1 \
        (default \(Config.Discovery.defaultSeedRotation)). 0 always seeds the same top artists, \
        which exhausts their similar-artist neighbourhoods after a few runs.
        """)
    var seedRotation: Double = Config.Discovery.defaultSeedRotation

    @Option(name: .long, help: """
        Seed for the familiar-lane and discovery-seed rotation (default: the current ISO \
        week, e.g. '\(currentRotationSeed())'). Pass a fixed value to reproduce a previous build.
        """)
    var rotationSeed: String?

    /// The prefix actually in force: `--playlist-prefix` → `$DIXMIX_PLAYLIST_PREFIX` → default.
    var resolvedPrefix: String {
        if let playlistPrefix {
            let trimmed = playlistPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return Config.envPlaylistPrefix ?? Config.defaultPlaylistPrefix
    }

    /// The rotation seed actually in force: `--rotation-seed` → the current ISO week.
    var resolvedRotationSeed: String { rotationSeed ?? currentRotationSeed() }

    /// Reject out-of-range ratios before any network work happens.
    func validated() throws {
        guard (0.0...1.0).contains(newRatio) else {
            throw DixmixError(code: "bad_ratio", message: "--new-ratio must be between 0 and 1, got \(newRatio).")
        }
        guard (0.0...1.0).contains(familiarRotation) else {
            throw DixmixError(
                code: "bad_rotation",
                message: "--familiar-rotation must be between 0 and 1, got \(familiarRotation)."
            )
        }
        guard (0.0...1.0).contains(seedRotation) else {
            throw DixmixError(
                code: "bad_rotation",
                message: "--seed-rotation must be between 0 and 1, got \(seedRotation)."
            )
        }
    }
}

/// A dixmix subcommand.
///
/// The `execute()`/`run()` split routes all errors through a single handler:
/// in `--json` mode a `{ "error": { code, message } }` object is written to
/// stdout and the process exits non-zero; otherwise the error is logged to
/// stderr. This keeps the agent-facing contract clean — stdout is always either
/// a valid result document or a valid error document.
protocol DixmixCommand: AsyncParsableCommand {
    var global: GlobalOptions { get }
    func execute() async throws
}

extension DixmixCommand {
    func run() async throws {
        do {
            try await execute()
        } catch let error as DixmixError {
            emitFailure(error)
        } catch {
            emitFailure(DixmixError(code: "internal_error", message: "\(error)"))
        }
    }

    /// Emit an error and exit non-zero. Never returns.
    func emitFailure(_ error: DixmixError) -> Never {
        if global.json {
            try? JSON.emit(ErrorEnvelope(error: error))
        } else {
            Log.info("error [\(error.code)]: \(error.message)")
        }
        Foundation.exit(1)
    }

    /// Load tracks from a snapshot file, or read the live library.
    func loadTracks(snapshot path: String?) throws -> [Track] {
        if let path {
            Log.info("Loading snapshot from \(path)")
            return try JSON.load(Snapshot.self, from: path).tracks
        }
        Log.info("Reading library via iTunesLibrary…")
        return try LibraryReader.read()
    }

    /// Validate a mix name against ``Buckets/mixOrder``.
    func validateMix(_ name: String?) throws {
        if let name, !Buckets.mixOrder.contains(name) {
            throw DixmixError(
                code: "unknown_mix",
                message: "'\(name)' is not a mix. Valid: \(Buckets.mixOrder.joined(separator: ", "))"
            )
        }
    }
}

/// Root command (entry point: `Sources/dixmix/Entry.swift`).
public struct Dixmix: AsyncParsableCommand {
    public init() {}
    public static let configuration = CommandConfiguration(
        commandName: "dixmix",
        abstract: "An agent-friendly Apple Music curator: read your library, discover catalogue candidates, and build blended mixes.",
        discussion: """
        Every subcommand supports --json: machine-readable JSON on stdout, all
        human/progress text on stderr, and meaningful exit codes (0 ok, non-zero
        with a JSON error object on failure).
        """,
        version: "0.2.0",
        subcommands: [
            LibraryCommand.self, DiscoverCommand.self, CandidatesCommand.self,
            BuildCommand.self, WeeklyCommand.self, PruneCommand.self,
        ]
    )
}
