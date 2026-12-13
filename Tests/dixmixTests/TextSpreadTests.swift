import XCTest
@testable import DixmixLib

final class TextSpreadTests: XCTestCase {
    func testPrimaryArtistTruncatesFeat() {
        XCTAssertEqual(Text.primaryArtist("Turnpike Troubadours & Sierra Hull"), "turnpike troubadours")
        XCTAssertEqual(Text.primaryArtist("2Pac"), "2pac")
    }

    func testTrackKeyNormalizes() {
        let k1 = Text.trackKey("  Artist ", " Song ")
        let k2 = Text.trackKey("artist", "song")
        XCTAssertEqual(k1, k2)
    }

    func testStableHashDeterministic() {
        let a = StableHash.unitInterval("2026-W30\u{1}track-A")
        let b = StableHash.unitInterval("2026-W30\u{1}track-A")
        XCTAssertEqual(a, b)
        XCTAssertGreaterThanOrEqual(a, 0)
        XCTAssertLessThan(a, 1)
    }

    func testSpreadAvoidsSingleArtistBlock() {
        struct Row { let artist: String; let id: Int }
        let pool = (0..<8).map { Row(artist: "Russell Dickerson", id: $0) }
            + (0..<8).map { Row(artist: "Other Act", id: $0 + 100) }
        var used: [String: Int] = [:]
        let picked = spread(pool, n: 8, used: &used, artist: { Text.primaryArtist($0.artist) })
        XCTAssertEqual(picked.count, 8)
        let counts = Dictionary(grouping: picked, by: { Text.primaryArtist($0.artist) }).mapValues(\.count)
        XCTAssertLessThanOrEqual(counts["russell dickerson"] ?? 0, 4)
        XCTAssertGreaterThan(counts["other act"] ?? 0, 0)
    }

    func testPickRespectsPerArtistCap() {
        struct Row { let artist: String }
        let pool = (0..<10).map { _ in Row(artist: "Same") }
        let picked = pick(pool, n: 10, maxPerArtist: 2, artist: \.artist)
        XCTAssertEqual(picked.count, 2)
    }
}