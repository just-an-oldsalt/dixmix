import Foundation
import ArgumentParser

/// Options shared by every subcommand.
struct GlobalOptions: ParsableArguments {
    @Flag(name: .long, help: "Emit machine-readable JSON to stdout (logs go to stderr).")
    var json = false
}

/// A dixmix subcommand.
///
/// The `execute()`/`run()` split routes all errors through a single handler:
/// in `--json` mode a `{ "error": { code, message } }` object is written to
/// stdout and the process exits non-zero; otherwise the error is logged to
/// stderr.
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

    func emitFailure(_ error: DixmixError) -> Never {
        if global.json {
            try? JSON.emit(ErrorEnvelope(error: error))
        } else {
            Log.info("error [\(error.code)]: \(error.message)")
        }
        Foundation.exit(1)
    }

    func loadTracks(snapshot path: String?) throws -> [Track] {
        if let path {
            Log.info("Loading snapshot from \(path)")
            return try JSON.load(Snapshot.self, from: path).tracks
        }
        Log.info("Reading library via iTunesLibrary…")
        return try LibraryReader.read()
    }
}

/// Root command (entry point: `Sources/dixmix/Entry.swift`).
public struct Dixmix: AsyncParsableCommand {
    public init() {}
    public static let configuration = CommandConfiguration(
        commandName: "dixmix",
        abstract: "A small CLI for AI agents to read and manage Apple Music on this Mac.",
        discussion: """
        Every subcommand supports --json: machine-readable JSON on stdout, progress
        on stderr, and exit codes 0 (ok) or non-zero (with a JSON error object when
        --json is set).

        Typical agent flow: library/search to learn what the user has and what's on
        the catalogue, then playlist create/set-tracks/add-to-library to change things.
        """,
        version: "0.3.0",
        subcommands: [
            LibraryCommand.self,
            SearchCommand.self,
            PlaylistCommand.self,
        ]
    )
}