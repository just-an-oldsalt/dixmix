import Foundation
import ArgumentParser

/// `dixmix library` — read the local library and emit a snapshot + taste profile.
struct LibraryCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "library",
        abstract: "Read the local library and emit a snapshot (totals, taste profile, tracks)."
    )

    @OptionGroup var global: GlobalOptions

    @Flag(name: .long, help: "Emit only the taste profile, omitting the full track list.")
    var summary = false

    func execute() async throws {
        let tracks = try loadTracks(snapshot: nil)
        let profile = TasteProfile.build(from: tracks)
        let snapshot = Snapshot(
            generated: nowISO(),
            trackCount: tracks.count,
            profile: profile,
            tracks: summary ? [] : tracks
        )

        if global.json {
            try JSON.emit(snapshot)
        } else {
            printSummary(profile)
        }
    }

    private func printSummary(_ p: TasteProfile) {
        Log.info("")
        Log.info("\(p.totalTracks) tracks | \(p.totalPlays) plays | \(p.totalSkips) skips | "
            + "\(p.discoveryPoolSize) in discovery pool (<=3 plays)")
        Log.info("\nTop genres by play:")
        for g in p.genres.prefix(10) {
            Log.info("  \(g.name.padded(24)) \(g.plays) plays  \(g.tracks) tracks")
        }
        Log.info("\nTop artists by play:")
        for a in p.topArtists.prefix(12) {
            Log.info("  \(a.name.padded(26)) \(a.plays) plays  \(a.skips) skips")
        }
    }
}

extension String {
    /// Right-pad (or truncate) to a fixed width for aligned stderr tables.
    func padded(_ width: Int) -> String {
        if count >= width { return String(prefix(width)) }
        return self + String(repeating: " ", count: width - count)
    }
}
