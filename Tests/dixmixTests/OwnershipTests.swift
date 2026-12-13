import XCTest
@testable import DixmixLib

final class OwnershipTests: XCTestCase {
    private func track(
        artist: String,
        title: String,
        plays: Int = 0,
        dateAdded: String? = nil
    ) -> Track {
        Track(
            persistentId: "A1B2C3D4E5F60708",
            title: title,
            artist: artist,
            album: "Al",
            genre: "Country",
            playCount: plays,
            skipCount: 0,
            rating: 0,
            lastPlayed: nil,
            dateAdded: dateAdded
        )
    }

    func testOwnsSongStrict() {
        let o = Ownership(tracks: [track(artist: "A", title: "One")])
        XCTAssertTrue(o.owns(artist: "A", title: "One"))
        XCTAssertFalse(o.owns(artist: "A", title: "Two"))
    }

    func testRecentLowPlayArtistStaysUnabsorbed() throws {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let yesterday = iso.string(from: Date().addingTimeInterval(-86_400))
        let o = Ownership(
            tracks: [
                track(artist: "New Artist", title: "X", plays: 1, dateAdded: yesterday),
                track(artist: "New Artist", title: "Y", plays: 0, dateAdded: yesterday),
            ],
            now: Date()
        )
        XCTAssertFalse(o.knownArtists.contains("new artist"))
        XCTAssertTrue(o.unabsorbedArtists.contains("new artist"))
    }

    func testEngagedArtistIsKnown() {
        let o = Ownership(tracks: [track(artist: "Regular", title: "Hit", plays: 50)])
        XCTAssertTrue(o.knownArtists.contains("regular"))
    }
}