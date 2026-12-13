import XCTest
@testable import DixmixLib

final class BucketsTests: XCTestCase {
    func testCountryOutlawRoutesByArtist() {
        XCTAssertEqual(
            Buckets.bucket(genre: "Country", artist: "Zach Bryan"),
            "Outlaw & Red Dirt"
        )
        XCTAssertEqual(
            Buckets.bucket(genre: "Country", artist: "Luke Combs"),
            "Modern Country"
        )
    }

    func testAmericanaDefaultsOutlaw() {
        XCTAssertEqual(
            Buckets.bucket(genre: "Americana", artist: "Random Act"),
            "Outlaw & Red Dirt"
        )
    }

    func testGenreRock() {
        XCTAssertEqual(
            Buckets.bucket(genre: "Rock", artist: "Anyone"),
            "Rock & Alternative"
        )
    }

    func testGenreVerdictRejectsHouseFromMetal() {
        XCTAssertEqual(
            Buckets.genreVerdict(mix: "Hard Rock & Metal", artist: "DJ X", genres: ["House"]),
            .conflict
        )
    }

    func testGenreVerdictDoesNotRejectSeetherOnRockAlt() {
        // Hard Rock only maps to the sibling mix; that is not evidence *against* Rock & Alt.
        XCTAssertNotEqual(
            Buckets.genreVerdict(mix: "Rock & Alternative", artist: "Seether", genres: ["Hard Rock"]),
            .conflict
        )
    }

    func testOutlawArtistOverridesGenreConflict() {
        XCTAssertEqual(
            Buckets.genreVerdict(mix: "Modern Country", artist: "Whiskey Myers", genres: ["Rock"]),
            .match
        )
    }

    func testMixOrderIncludesFiveLanes() {
        XCTAssertEqual(Buckets.mixOrder.count, 5)
        XCTAssertTrue(Buckets.mixOrder.contains("Hip-Hop & Soul"))
    }
}