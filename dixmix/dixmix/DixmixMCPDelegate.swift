import Foundation

/// The dixmix MCP tool surface.
///
/// - `library_stats` — read-only native library read (Phase 1).
/// - `discover`      — read-only catalogue discovery (Phase 2).
/// - `build`/`weekly`— mutating: create "Mix · <name>" library playlists. These
///   gate through ``AppApprovalStore`` before writing (dry-run + discover don't).
///
/// Tool result shapes mirror the CLI's `--json` output exactly (Snapshot /
/// DiscoveryResult / BuildResult / WeeklyResult), projected via `JSON.value`.
@MainActor
final class DixmixMCPDelegate: MCPDelegate {

    private let curator = Curator()
    private let archive = PlaylistArchive()
    private let ratingsEngine = RatingsEngine()

    /// Synthetic identity for the connected MCP client. HTTP requests carry no
    /// app bundle id, so all agent writes share one approval entry: the user
    /// approves "agent may modify my library" once (Always Allow) or per-call.
    private static let mcpClientKey = "dixmix.mcp.agent"

    func mcpInstructions() -> String? {
        """
        dixmix curates Apple Music "Mix · <name>" playlists from this Mac's local \
        library. It reads listening signals natively (play counts, skip counts, \
        ratings, genres) and reaches the Apple Music catalogue for discovery. \
        Catalogue + library access uses MusicKit's provisioned tokens; nothing \
        leaves the device except the Apple Music API calls themselves.

        Tools:
        • library_stats — library totals + top genres (read-only, local).
        • discover — per-mix candidate songs NOT already owned: new releases and \
          catalogue gaps from artists you know, plus top songs from similar \
          new-to-you artists (read-only).
        • build — assemble the five mixes BY RULE (~50% familiar / 25% \
          new-from-known / 25% new-artist, tunable via new_ratio) and, unless \
          dry_run, WRITE them as library playlists.
        • weekly — the full pipeline: library → discover → build/write.
        • build_from_selection — write the exact tracks you choose, in your \
          order. Prefer this when you have been asked to curate rather than to \
          run the pipeline: `build` and `weekly` apply fixed heuristics and \
          discard any judgment of yours, whereas this writes your list verbatim. \
          The intended shape is discover → decide → build_from_selection.

        • get_config / reset_config — inspect or reset the user's taste config \
          (mix taxonomy + tuning). Editing is via the file at the path returned \
          by get_config.
        • backup_playlists / list_backups / restore_backup — snapshot every \
          library playlist to a local file and restore from it (the purge-saver).
        • ratings_status / apply_ratings — turn play/skip history into Apple \
          Music song ratings (love the heavily-played-rarely-skipped, dislike \
          the heavily-skipped), which also feeds Apple's own For You. \
          apply_ratings defaults to dry_run:true.

        build, build_from_selection, weekly, restore_backup, reset_config, and a \
        non-dry-run apply_ratings MODIFY user state. The \
        first such call prompts the user locally (Allow Once / Always Allow / \
        Deny); if denied, surface the error rather than retrying. Prefer \
        dry_run:true first to preview without writing.
        """
    }

    // MARK: - Tool definitions

    private func annotations(readOnly: Bool, destructive: Bool, openWorld: Bool) -> JSONValue {
        .object([
            "readOnlyHint": .bool(readOnly),
            "destructiveHint": .bool(destructive),
            "idempotentHint": .bool(!destructive),
            "openWorldHint": .bool(openWorld),
        ])
    }

    func mcpToolDefinitions() -> [JSONValue] {
        [
            .object([
                "name": .string("library_stats"),
                "description": .string("Summarize the local Apple Music library: total tracks, total plays, total skips, discovery-pool size (tracks played 3 times or fewer), and the top genres by play count. Read-only native read of the on-device library."),
                "annotations": annotations(readOnly: true, destructive: false, openWorld: false),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "top_genres": .object([
                            "type": .string("integer"),
                            "description": .string("How many top genres to return (default 10, clamped to 0…50)."),
                        ]),
                    ]),
                ]),
            ]),
            .object([
                "name": .string("discover"),
                "description": .string("Produce catalogue candidate streams per mix: new releases + catalogue-gap songs from artists you already play (known_new), and top songs from similar new-to-you artists (new_artist), all filtered against your library. Read-only — proposes songs but writes nothing."),
                "annotations": annotations(readOnly: true, destructive: false, openWorld: true),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "mix": .object([
                            "type": .string("string"),
                            "description": .string("Limit to one mix by exact name (Hard Rock & Metal, Rock & Alternative, Outlaw & Red Dirt, Modern Country, Hip-Hop & Soul). Omit for all five."),
                        ]),
                    ]),
                ]),
            ]),
            .object([
                "name": .string("build"),
                "description": .string("Assemble the five mixes (~50% familiar / 25% new-from-known-artists / 25% new-to-you-artists) and, unless dry_run is true, WRITE them as 'Mix · <name>' library playlists (replacing any existing same-name playlist). Mutating: prompts the user for approval before writing. Use dry_run:true to preview the plan without writing."),
                "annotations": annotations(readOnly: false, destructive: true, openWorld: true),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "mix": .object([
                            "type": .string("string"),
                            "description": .string("Limit the build to one mix by exact name. Omit to build all five."),
                        ]),
                        "new_ratio": .object([
                            "type": .string("number"),
                            "description": .string("Share of each mix drawn from discovery, 0…1 (default 0.5 → 50% familiar / 25% / 25%)."),
                        ]),
                        "dry_run": .object([
                            "type": .string("boolean"),
                            "description": .string("If true, return the plan without writing playlists and without prompting for approval (default false)."),
                        ]),
                    ]),
                ]),
            ]),
            .object([
                "name": .string("weekly"),
                "description": .string("Run the full pipeline: read the library, discover candidates, build the five mixes, and (unless dry_run) WRITE them as library playlists. Mutating: prompts the user for approval before writing."),
                "annotations": annotations(readOnly: false, destructive: true, openWorld: true),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "new_ratio": .object([
                            "type": .string("number"),
                            "description": .string("Share of each mix drawn from discovery, 0…1 (default 0.5)."),
                        ]),
                        "dry_run": .object([
                            "type": .string("boolean"),
                            "description": .string("If true, return the plan without writing playlists and without prompting for approval (default false)."),
                        ]),
                    ]),
                ]),
            ]),
            .object([
                "name": .string("build_from_selection"),
                "description": .string("""
                    Write playlists from tracks YOU chose, in the order you give them. \
                    This is the curation seam: `build` and `weekly` pick tracks by fixed \
                    rules (top play counts, per-artist caps, a 50/25/25 lane blend) and \
                    ignore any judgment you might have; this tool writes exactly the \
                    list you supply and nothing else. Typical use: call `discover` to \
                    see candidates, decide which belong together and in what running \
                    order, then pass them here. Only `artist` and `name` are required \
                    per track — pass `catalog_id` when you have one (candidates from \
                    `discover` carry it) to skip a catalogue search and guarantee the \
                    right song. Tracks that can't be resolved are skipped and counted. \
                    A mix you omit is left untouched; a mix you include REPLACES that \
                    playlist wholesale. MUTATING and gated — prompts for approval. \
                    Use dry_run:true to preview.
                    """),
                "annotations": annotations(readOnly: false, destructive: true, openWorld: true),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "mixes": .object([
                            "type": .string("array"),
                            "description": .string("One entry per playlist to write. Omit a mix to leave it alone."),
                            "items": .object([
                                "type": .string("object"),
                                "properties": .object([
                                    "mix": .object([
                                        "type": .string("string"),
                                        "description": .string("Exact mix name (see get_config for the list)."),
                                    ]),
                                    "tracks": .object([
                                        "type": .string("array"),
                                        "description": .string("The playlist, in running order."),
                                        "items": .object([
                                            "type": .string("object"),
                                            "properties": .object([
                                                "artist": .object(["type": .string("string")]),
                                                "name": .object(["type": .string("string"), "description": .string("Song title.")]),
                                                "catalog_id": .object([
                                                    "type": .string("string"),
                                                    "description": .string("Apple Music catalogue song id, when known. Skips the search."),
                                                ]),
                                                "source": .object([
                                                    "type": .string("string"),
                                                    "description": .string("familiar | known_new | new_artist — reporting only."),
                                                ]),
                                                "via": .object([
                                                    "type": .string("string"),
                                                    "description": .string("Why this track was chosen. Free text, echoed back."),
                                                ]),
                                            ]),
                                            "required": .array([.string("artist"), .string("name")]),
                                        ]),
                                    ]),
                                ]),
                                "required": .array([.string("mix"), .string("tracks")]),
                            ]),
                        ]),
                        "dry_run": .object([
                            "type": .string("boolean"),
                            "description": .string("If true, report what would be written without writing and without prompting (default false)."),
                        ]),
                    ]),
                    "required": .array([.string("mixes")]),
                ]),
            ]),
            .object([
                "name": .string("get_config"),
                "description": .string("Return the effective taste config (ordered mix definitions with their genres, the Outlaw/Modern-Country artist split, and the curation/discovery tuning numbers) plus the on-disk file path. Edit the file to customize; changes take effect on the next tool call. Read-only."),
                "annotations": annotations(readOnly: true, destructive: false, openWorld: false),
                "inputSchema": .object(["type": .string("object"), "properties": .object([:])]),
            ]),
            .object([
                "name": .string("reset_config"),
                "description": .string("Overwrite the taste config file with the shipped defaults. Mutating (rewrites on-disk config); prompts the user for approval."),
                "annotations": annotations(readOnly: false, destructive: true, openWorld: false),
                "inputSchema": .object(["type": .string("object"), "properties": .object([:])]),
            ]),
            .object([
                "name": .string("backup_playlists"),
                "description": .string("Snapshot every Apple Music library playlist (name, description, ordered tracks with catalogue ids where available) to a timestamped local JSON file. Reads Apple Music and writes only a local file — no library changes. Returns the file path and track counts."),
                "annotations": annotations(readOnly: true, destructive: false, openWorld: true),
                "inputSchema": .object(["type": .string("object"), "properties": .object([:])]),
            ]),
            .object([
                "name": .string("list_backups"),
                "description": .string("List existing playlist backups (filename, path, timestamp, playlist count), newest first. Read-only."),
                "annotations": annotations(readOnly: true, destructive: false, openWorld: false),
                "inputSchema": .object(["type": .string("object"), "properties": .object([:])]),
            ]),
            .object([
                "name": .string("restore_backup"),
                "description": .string("Recreate playlists from a backup file, restoring catalogue tracks (local/non-catalogue tracks are skipped and counted). Restore one named playlist or the whole backup. Mutating: prompts for approval unless dry_run. Use dry_run:true to preview restore/skip counts without writing."),
                "annotations": annotations(readOnly: false, destructive: true, openWorld: true),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "file": .object([
                            "type": .string("string"),
                            "description": .string("Backup filename (from list_backups) or an absolute path."),
                        ]),
                        "playlist": .object([
                            "type": .string("string"),
                            "description": .string("Restore only the playlist with this exact name. Omit to restore all playlists in the backup."),
                        ]),
                        "dry_run": .object([
                            "type": .string("boolean"),
                            "description": .string("If true, report restore/skip counts without writing and without prompting (default false)."),
                        ]),
                    ]),
                    "required": .array([.string("file")]),
                ]),
            ]),
            .object([
                "name": .string("ratings_status"),
                "description": .string("Preview the ratings loop: how many library tracks it would love (heavily played, rarely skipped) and dislike (heavily skipped), how many are already rated (skipped), and how many couldn't be resolved to the catalogue. Read-only — writes no ratings."),
                "annotations": annotations(readOnly: true, destructive: false, openWorld: true),
                "inputSchema": .object(["type": .string("object"), "properties": .object([:])]),
            ]),
            .object([
                "name": .string("apply_ratings"),
                "description": .string("Apply song ratings from play/skip history: love tracks with many plays and a low skip ratio, dislike tracks with many skips and a high skip ratio. Writes to the user's Apple Music ratings (which also feed Apple's For You). MUTATING and gated. dry_run defaults to TRUE — a dry run returns the plan without writing; pass dry_run:false to actually apply. Tracks the user already rated are left untouched unless force:true."),
                "annotations": annotations(readOnly: false, destructive: true, openWorld: true),
                "inputSchema": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "dry_run": .object([
                            "type": .string("boolean"),
                            "description": .string("If true (DEFAULT), return the plan without writing any ratings and without prompting. Pass false to apply."),
                        ]),
                        "love": .object([
                            "type": .string("boolean"),
                            "description": .string("Include the love lane (default true)."),
                        ]),
                        "dislike": .object([
                            "type": .string("boolean"),
                            "description": .string("Include the dislike lane (default true)."),
                        ]),
                        "force": .object([
                            "type": .string("boolean"),
                            "description": .string("If true, re-rate tracks even if already rated, overriding existing (including manual) ratings (default false)."),
                        ]),
                    ]),
                ]),
            ]),
        ]
    }

    // MARK: - Dispatch

    func mcpCallTool(name: String, args: [String: JSONValue]) async throws -> JSONValue {
        switch name {
        case "library_stats":    return try await libraryStats(args: args)
        case "discover":         return try await discover(args: args)
        case "build":            return try await build(args: args)
        case "build_from_selection": return try await buildFromSelection(args: args)
        case "weekly":           return try await weekly(args: args)
        case "get_config":       return try getConfig()
        case "reset_config":     return try await resetConfig()
        case "backup_playlists": return try await backupPlaylists()
        case "list_backups":     return try listBackups()
        case "restore_backup":   return try await restoreBackup(args: args)
        case "ratings_status":   return try await ratingsStatus()
        case "apply_ratings":    return try await applyRatings(args: args)
        default:                 throw MCPToolError.unknownTool(name)
        }
    }

    // MARK: - library_stats

    private func libraryStats(args: [String: JSONValue]) async throws -> JSONValue {
        let limit = max(0, min(intArg(args["top_genres"]) ?? 10, 50))

        // Read off the main actor — iTunesLibrary enumeration can take a moment
        // on large libraries, and [Track] is Sendable so the hop is clean.
        let tracks: [Track]
        do {
            tracks = try await Task.detached(priority: .userInitiated) {
                try LibraryReader.read()
            }.value
        } catch let error as DixmixError {
            throw MCPToolError.internalError(error.message)
        } catch {
            throw MCPToolError.internalError(error.localizedDescription)
        }

        let profile = TasteProfile.build(from: tracks)
        let topGenres = Array(profile.genres.prefix(limit))

        let genreJSON: JSONValue = .array(topGenres.map { g in
            .object([
                "name": .string(g.name),
                "plays": .int(g.plays),
                "tracks": .int(g.tracks),
                "skips": .int(g.skips),
            ])
        })

        let summary = "\(profile.totalTracks) tracks · \(profile.totalPlays) plays · "
            + "\(profile.totalSkips) skips · \(profile.discoveryPoolSize) in discovery pool (≤3 plays)"
        let genreLines = topGenres
            .map { "  \($0.name): \($0.plays) plays / \($0.tracks) tracks" }
            .joined(separator: "\n")
        let text = topGenres.isEmpty ? summary : summary + "\nTop genres:\n" + genreLines

        return .object([
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "structuredContent": .object([
                "generated": .string(profile.generated),
                "total_tracks": .int(profile.totalTracks),
                "total_plays": .int(profile.totalPlays),
                "total_skips": .int(profile.totalSkips),
                "discovery_pool_size": .int(profile.discoveryPoolSize),
                "top_genres": genreJSON,
            ]),
        ])
    }

    // MARK: - discover (read-only)

    private func discover(args: [String: JSONValue]) async throws -> JSONValue {
        let mix = stringArg(args["mix"])
        try requireKnownMix(mix)
        return try await runDiscover(mix: mix)
    }

    private func runDiscover(mix: String?) async throws -> JSONValue {
        do {
            let result = try await curator.discover(mix: mix)
            let known = result.mixes.reduce(0) { $0 + $1.knownNew.count }
            let new = result.mixes.reduce(0) { $0 + $1.newArtist.count }
            let text = "Discovered \(known + new) candidates across \(result.mixes.count) mix(es): "
                + "\(known) new-from-known-artists, \(new) new-to-you-artists."
            return try result.toolResult(text: text)
        } catch let error as DixmixError {
            throw mcpError(error)
        }
    }

    // MARK: - build (mutating)

    private func build(args: [String: JSONValue]) async throws -> JSONValue {
        let mix = stringArg(args["mix"])
        let newRatio = doubleArg(args["new_ratio"])
        let dryRun = boolArg(args["dry_run"]) ?? false
        try requireKnownMix(mix)
        if let newRatio { try requireValidRatio(newRatio) }

        if !dryRun {
            try await requireWriteApproval(action: "build and write your dixmix playlists")
        }
        do {
            let result = try await curator.build(mix: mix, newRatio: newRatio, dryRun: dryRun)
            return try result.toolResult(text: buildSummary(result))
        } catch let error as DixmixError {
            throw mcpError(error)
        }
    }

    // MARK: - build_from_selection (mutating)

    private func buildFromSelection(args: [String: JSONValue]) async throws -> JSONValue {
        guard let mixesArg = args["mixes"], case .array(let raw) = mixesArg, !raw.isEmpty else {
            throw MCPToolError.invalidArguments(
                "`mixes` is required and must be a non-empty array of {mix, tracks}")
        }
        // JSONValue is Codable, so the arg round-trips into the selection model
        // rather than being unpacked case by case. A plain decoder is used
        // deliberately — SelectionTrack declares its own snake_case keys.
        let selection: SelectionDocument
        do {
            let data = try JSONEncoder().encode(mixesArg)
            let mixes = try JSONDecoder().decode([SelectionMix].self, from: data)
            selection = SelectionDocument(generated: nowISO(), mixes: mixes)
        } catch {
            throw MCPToolError.invalidArguments(
                "could not read `mixes`: \(error.localizedDescription). Each entry needs "
                    + "{mix: string, tracks: [{artist, name}]}.")
        }

        let dryRun = boolArg(args["dry_run"]) ?? false
        if !dryRun {
            let names = selection.mixes.map(\.mix).joined(separator: ", ")
            try await requireWriteApproval(action: "replace these dixmix playlists: \(names)")
        }
        do {
            let result = try await curator.buildFromSelection(selection, dryRun: dryRun)
            return try result.toolResult(text: buildSummary(result))
        } catch let error as DixmixError {
            throw mcpError(error)
        }
    }

    // MARK: - weekly (mutating)

    private func weekly(args: [String: JSONValue]) async throws -> JSONValue {
        let newRatio = doubleArg(args["new_ratio"])
        let dryRun = boolArg(args["dry_run"]) ?? false
        if let newRatio { try requireValidRatio(newRatio) }

        if !dryRun {
            try await requireWriteApproval(action: "run the weekly rebuild and write your dixmix playlists")
        }
        do {
            let result = try await curator.weekly(newRatio: newRatio, dryRun: dryRun)
            let text = "Weekly: \(result.profile.totalTracks) tracks scanned. " + buildSummary(result.build)
            return try result.toolResult(text: text)
        } catch let error as DixmixError {
            throw mcpError(error)
        }
    }

    // MARK: - config tools

    private func getConfig() throws -> JSONValue {
        let config = try loadConfig()
        let structured: JSONValue = .object([
            "path": .string(TasteConfigStore.fileURL.path),
            "config": try JSON.value(config),
        ])
        let text = "Taste config at \(TasteConfigStore.fileURL.path): "
            + "\(config.mixes.count) mixes (\(config.mixOrder.joined(separator: ", "))). Edit the file to customize."
        return .object([
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "structuredContent": structured,
        ])
    }

    private func resetConfig() async throws -> JSONValue {
        try await requireWriteApproval(action: "reset your dixmix taste config to the shipped defaults")
        let config: TasteConfig
        do {
            config = try TasteConfigStore.resetToDefaults()
        } catch let error as DixmixError {
            throw MCPToolError.internalError(error.message)
        }
        let structured: JSONValue = .object([
            "path": .string(TasteConfigStore.fileURL.path),
            "config": try JSON.value(config),
        ])
        return .object([
            "content": .array([.object(["type": .string("text"), "text": .string("Reset taste config to defaults at \(TasteConfigStore.fileURL.path).")])]),
            "structuredContent": structured,
        ])
    }

    // MARK: - backup / restore tools

    private func backupPlaylists() async throws -> JSONValue {
        do {
            let summary = try await archive.backup()
            let text = "Backed up \(summary.playlists) playlists (\(summary.tracks) tracks, "
                + "\(summary.restorableTracks) restorable) → \(summary.path)"
            return try summary.toolResult(text: text)
        } catch let error as DixmixError {
            throw mcpError(error)
        }
    }

    private func listBackups() throws -> JSONValue {
        let backups = archive.list()
        let text = backups.isEmpty
            ? "No backups yet. Run backup_playlists first."
            : backups.map { "\($0.file) — \($0.playlists) playlists (\($0.generated))" }.joined(separator: "\n")
        return .object([
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "structuredContent": .object(["backups": try JSON.value(backups)]),
        ])
    }

    private func restoreBackup(args: [String: JSONValue]) async throws -> JSONValue {
        guard let file = stringArg(args["file"]) else {
            throw MCPToolError.invalidArguments("restore_backup requires a non-empty 'file'.")
        }
        let playlist = stringArg(args["playlist"])
        let dryRun = boolArg(args["dry_run"]) ?? false

        if !dryRun {
            try await requireWriteApproval(action: "restore playlists from a backup into your library")
        }
        do {
            let result = try await archive.restore(file: file, playlist: playlist, dryRun: dryRun)
            let restored = result.playlists.reduce(0) { $0 + $1.restored }
            let skipped = result.playlists.reduce(0) { $0 + $1.skipped }
            let verb = dryRun ? "Would restore" : "Restored"
            let text = "\(verb) \(result.playlists.count) playlist(s): \(restored) tracks, \(skipped) skipped (non-catalogue)."
            return try result.toolResult(text: text)
        } catch let error as DixmixError {
            throw mcpError(error)
        }
    }

    private func buildSummary(_ r: BuildResult) -> String {
        let head = "\(r.committed ? "Wrote" : "Planned") \(r.mixes.count) mix(es) "
            + "(new_ratio \(r.newRatio), committed: \(r.committed)):"
        let lines = r.mixes.map { m in
            "  Mix · \(m.mix): \(m.counts.total) tracks "
                + "(\(m.counts.familiar) familiar / \(m.counts.knownNew) known-new / \(m.counts.newArtist) new-artist)"
        }
        return ([head] + lines).joined(separator: "\n")
    }

    // MARK: - ratings tools

    private func ratingsStatus() async throws -> JSONValue {
        do {
            let plan = try await ratingsEngine.preview(love: true, dislike: true, force: false)
            let text = "Ratings loop preview: would love \(plan.love.count), would dislike \(plan.dislike.count). "
                + "\(plan.alreadyRated) already rated (skipped), \(plan.skippedUnresolved) unresolved."
            return try plan.toolResult(text: text)
        } catch let error as DixmixError {
            throw mcpError(error)
        }
    }

    private func applyRatings(args: [String: JSONValue]) async throws -> JSONValue {
        let dryRun = boolArg(args["dry_run"]) ?? true      // safety default
        let love = boolArg(args["love"]) ?? true
        let dislike = boolArg(args["dislike"]) ?? true
        let force = boolArg(args["force"]) ?? false

        if !dryRun {
            try await requireWriteApproval(
                action: "love/dislike tracks in your Apple Music library based on play/skip history")
        }
        do {
            let result = try await ratingsEngine.apply(love: love, dislike: dislike, force: force, dryRun: dryRun)
            let verb = dryRun ? "Would apply" : "Applied"
            let loveN = dryRun ? result.plan.love.count : result.loved
            let dislikeN = dryRun ? result.plan.dislike.count : result.disliked
            var text = "\(verb): \(loveN) loves, \(dislikeN) dislikes"
            if result.failed > 0 { text += ", \(result.failed) failed" }
            text += ". \(result.alreadyRated) already rated, \(result.skippedUnresolved) unresolved."
            return try result.toolResult(text: text)
        } catch let error as DixmixError {
            throw mcpError(error)
        }
    }

    // MARK: - Write approval gate

    private func requireWriteApproval(action: String) async throws {
        let approvals = AppState.shared.approvals
        if approvals.isAlwaysAllowed(bundleID: Self.mcpClientKey) { return }

        let decision = await AppApprovalPrompt.ask(action: action, clientName: "The connected agent")
        switch decision {
        case .allowAlways:
            approvals.allowAlways(bundleID: Self.mcpClientKey, displayName: "MCP agent")
        case .allowOnce:
            break
        case .deny:
            throw MCPToolError.internalError("User denied the library modification")
        }
    }

    // MARK: - Argument + error helpers

    private func loadConfig() throws -> TasteConfig {
        do { return try TasteConfigStore.load() }
        catch let error as DixmixError { throw MCPToolError.internalError(error.message) }
        catch { throw MCPToolError.internalError("config load failed: \(error)") }
    }

    private func requireKnownMix(_ mix: String?) throws {
        guard let mix else { return }
        let order = try loadConfig().mixOrder
        if !order.contains(mix) {
            throw MCPToolError.invalidArguments("'\(mix)' is not a mix. Valid: \(order.joined(separator: ", "))")
        }
    }

    private func requireValidRatio(_ ratio: Double) throws {
        guard (0.0...1.0).contains(ratio) else {
            throw MCPToolError.invalidArguments("new_ratio must be between 0 and 1, got \(ratio).")
        }
    }

    private func mcpError(_ e: DixmixError) -> MCPToolError {
        switch e.code {
        case "unknown_mix", "bad_ratio": return .invalidArguments(e.message)
        default:                         return .internalError(e.message)
        }
    }

    private func stringArg(_ value: JSONValue?) -> String? {
        if case .string(let s) = value ?? .null, !s.isEmpty { return s }
        return nil
    }

    private func intArg(_ value: JSONValue?) -> Int? {
        guard let value else { return nil }
        switch value {
        case .int(let n): return n
        case .double(let d): return Int(d)
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    private func doubleArg(_ value: JSONValue?) -> Double? {
        guard let value else { return nil }
        switch value {
        case .double(let d): return d
        case .int(let n): return Double(n)
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    private func boolArg(_ value: JSONValue?) -> Bool? {
        guard let value else { return nil }
        switch value {
        case .bool(let b): return b
        case .int(let n): return n != 0
        case .string(let s): return ["true", "1", "yes"].contains(s.lowercased())
        default: return nil
        }
    }
}

/// Wrap an Encodable curation result into an MCP tool result: a text summary
/// plus `structuredContent` matching the CLI's `--json` shape.
private extension Encodable {
    func toolResult(text: String) throws -> JSONValue {
        .object([
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "structuredContent": try JSON.value(self),
        ])
    }
}
