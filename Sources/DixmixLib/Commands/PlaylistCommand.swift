import Foundation
import ArgumentParser

struct PlaylistCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "playlist",
        abstract: "Create, replace, or delete library playlists.",
        subcommands: [
            PlaylistListCommand.self,
            PlaylistCreateCommand.self,
            PlaylistSetTracksCommand.self,
            PlaylistDeleteCommand.self,
            LibraryAddCommand.self,
        ]
    )
}

// MARK: - list

struct PlaylistListCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List playlists in your Apple Music library."
    )

    @OptionGroup var global: GlobalOptions

    func execute() async throws {
        let client = try await APIEnvironment.writeClient()
        let playlists = try await client.listLibraryPlaylists()
        let result = PlaylistsListResult(generated: nowISO(), playlists: playlists)
        if global.json {
            try JSON.emit(result)
        } else {
            for p in playlists {
                Log.info("\(p.name)  [\(p.id)]")
            }
            Log.info("\n\(playlists.count) playlists")
        }
    }
}

// MARK: - create

struct PlaylistCreateCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "create",
        abstract: "Create a new library playlist."
    )

    @OptionGroup var global: GlobalOptions

    @Option(name: .long, help: "Playlist name.")
    var name: String

    @Option(name: .long, help: "Description shown in Music.")
    var description: String = ""

    @Option(name: .long, help: "Comma-separated catalogue song IDs to include.")
    var songIDs: String = ""

    func execute() async throws {
        let ids = parseSongIDs(songIDs)
        let client = try await APIEnvironment.writeClient()
        let id = try await client.createLibraryPlaylist(
            name: name,
            description: description.isEmpty ? "Created by dixmix" : description,
            songIDs: ids
        )
        try emitPlaylistWrite(
            global: global, name: name, playlistID: id, trackCount: ids.count, cleanup: nil
        )
    }
}

// MARK: - set-tracks (replace)

struct PlaylistSetTracksCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "set-tracks",
        abstract: "Replace a playlist's contents (deletes same-named playlists, then creates one)."
    )

    @OptionGroup var global: GlobalOptions

    @Option(name: .long, help: "Playlist name.")
    var name: String

    @Option(name: .long, help: "Comma-separated catalogue song IDs in order.")
    var songIDs: String

    @Flag(name: .long, help: "Preview only; do not write.")
    var dryRun = false

    func execute() async throws {
        let ids = parseSongIDs(songIDs)
        guard !ids.isEmpty else {
            throw DixmixError(code: "no_tracks", message: "Provide --song-ids with at least one catalogue song id.")
        }
        if dryRun {
            let result = PlaylistWriteResult(
                generated: nowISO(), name: name, playlistID: nil,
                trackCount: ids.count, cleanup: nil, committed: false
            )
            if global.json { try JSON.emit(result) }
            else { Log.info("dry-run: would replace \"\(name)\" with \(ids.count) tracks") }
            return
        }
        let client = try await APIEnvironment.writeClient()
        let cleanup = await client.removeExistingPlaylists(named: name)
        let id = try await client.createLibraryPlaylist(
            name: name,
            description: "Updated by dixmix",
            songIDs: ids
        )
        try emitPlaylistWrite(
            global: global, name: name, playlistID: id, trackCount: ids.count, cleanup: cleanup
        )
    }
}

// MARK: - delete

struct PlaylistDeleteCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "delete",
        abstract: "Delete all library playlists with an exact name (via Music.app)."
    )

    @OptionGroup var global: GlobalOptions

    @Option(name: .long, help: "Playlist name to delete.")
    var name: String

    @Flag(name: .long, help: "Required to perform the delete.")
    var confirm = false

    func execute() async throws {
        guard confirm else {
            throw DixmixError(
                code: "confirm_required",
                message: "Pass --confirm to delete playlists named \"\(name)\"."
            )
        }
        let client = try await APIEnvironment.writeClient()
        let cleanup = await client.removeExistingPlaylists(named: name)
        let result = PlaylistWriteResult(
            generated: nowISO(),
            name: name,
            playlistID: nil,
            trackCount: 0,
            cleanup: cleanup,
            committed: true
        )
        if global.json {
            try JSON.emit(result)
        } else {
            Log.info("delete \"\(name)\": \(cleanup.summary)")
        }
    }
}

// MARK: - library add

struct LibraryAddCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "add-to-library",
        abstract: "Add catalogue songs to your library by ID."
    )

    @OptionGroup var global: GlobalOptions

    @Option(name: .long, help: "Comma-separated catalogue song IDs.")
    var songIDs: String

    func execute() async throws {
        let ids = parseSongIDs(songIDs)
        guard !ids.isEmpty else {
            throw DixmixError(code: "no_tracks", message: "Provide --song-ids.")
        }
        let client = try await APIEnvironment.writeClient()
        try await client.addSongsToLibrary(ids)
        let result = LibraryAddResult(generated: nowISO(), added: ids.count, songIDs: ids)
        if global.json {
            try JSON.emit(result)
        } else {
            Log.info("added \(ids.count) song(s) to library")
        }
    }
}

// MARK: - helpers

private func parseSongIDs(_ raw: String) -> [String] {
    raw.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

private func emitPlaylistWrite(
    global: GlobalOptions,
    name: String,
    playlistID: String?,
    trackCount: Int,
    cleanup: PlaylistCleanup?
) throws {
    let result = PlaylistWriteResult(
        generated: nowISO(),
        name: name,
        playlistID: playlistID,
        trackCount: trackCount,
        cleanup: cleanup,
        committed: true
    )
    if global.json {
        try JSON.emit(result)
    } else {
        Log.info("wrote \"\(name)\" — \(trackCount) tracks [\(playlistID ?? "no id")]")
    }
}