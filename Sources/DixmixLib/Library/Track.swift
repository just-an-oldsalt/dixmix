import Foundation

/// One song from the local library, with the play/skip/rating signals dixmix
/// curates on.
///
/// The Python prototype also carried `favorited`/`disliked`, but iTunesLibrary
/// exposes neither, so they are omitted (see the task's validated architecture).
/// Rating, play count, and skip count are the signals; nothing is excluded on a
/// "disliked" flag because that flag does not exist here.
struct Track: Codable, Sendable {
    /// Music persistent ID, formatted as a 16-digit uppercase hex string.
    let persistentId: String
    let title: String
    let artist: String
    let album: String
    let genre: String
    let playCount: Int
    let skipCount: Int
    /// 0–100 (Apple's five stars × 20). 0 means unrated.
    let rating: Int
    /// Last-played timestamp as ISO-8601, or nil if never played.
    let lastPlayed: String?
    /// When the track entered the library, ISO-8601, or nil if unknown.
    ///
    /// Used to tell a long-standing part of the collection apart from something
    /// dixmix planted last Friday — see ``Ownership``. Optional so snapshots
    /// written before this field existed still decode.
    let dateAdded: String?
}
