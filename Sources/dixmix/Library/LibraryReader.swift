import Foundation
import iTunesLibrary

/// Reads the local Apple Music library natively via iTunesLibrary — no
/// AppleScript, no per-track Apple Events.
///
/// This is the proven pattern from `swift-probe/probe.swift`: open
/// `ITLibrary(apiVersion: "1.1")`, keep only `.kindSong` items, and read
/// `playCount`, `skipCount`, `rating`, and `lastPlayedDate` off each item.
enum LibraryReader {
    /// Read every song in the library and map it to a Sendable ``Track``.
    ///
    /// The `ITLibrary` (which is not Sendable) is created and fully consumed
    /// inside this synchronous call and never crosses a suspension point, so the
    /// result is safe to hand to concurrent code.
    static func read() throws -> [Track] {
        let library: ITLibrary
        do {
            library = try ITLibrary(apiVersion: "1.1")
        } catch {
            throw DixmixError(
                code: "library_unavailable",
                message: "Could not open iTunesLibrary. Grant Media & Apple Music access. (\(error))"
            )
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        return library.allMediaItems
            .filter { $0.mediaKind == .kindSong }
            .map { item in
                Track(
                    persistentId: String(format: "%016llX", item.persistentID.uint64Value),
                    title: item.title,
                    artist: item.artist?.name ?? "",
                    album: item.album.title ?? "",
                    genre: item.genre,
                    playCount: Int(item.playCount),
                    skipCount: Int(item.skipCount),
                    rating: item.rating,
                    lastPlayed: item.lastPlayedDate.map { iso.string(from: $0) },
                    dateAdded: item.addedDate.map { iso.string(from: $0) }
                )
            }
    }
}
