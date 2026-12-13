import XCTest
@testable import DixmixLib

final class JSONTests: XCTestCase {
    func testErrorEnvelopeRoundTrip() throws {
        let err = DixmixError(code: "credentials_missing", message: "nope")
        let data = try JSON.encoder.encode(ErrorEnvelope(error: err))
        let decoded = try JSON.selfDecoder.decode(ErrorEnvelope.self, from: data)
        XCTAssertEqual(decoded.error.code, "credentials_missing")
        XCTAssertEqual(decoded.error.message, "nope")
    }

    func testSnapshotSnakeCaseRoundTrip() throws {
        let snap = Snapshot(
            generated: "2026-01-01T00:00:00Z",
            trackCount: 1,
            profile: TasteProfile(
                generated: "2026-01-01T00:00:00Z",
                totalTracks: 1,
                totalPlays: 5,
                totalSkips: 0,
                discoveryPoolSize: 1,
                genres: [],
                topArtists: []
            ),
            tracks: [
                Track(
                    persistentId: "A1B2C3D4E5F60708",
                    title: "T",
                    artist: "A",
                    album: "Al",
                    genre: "Rock",
                    playCount: 5,
                    skipCount: 0,
                    rating: 0,
                    lastPlayed: nil,
                    dateAdded: nil
                ),
            ]
        )
        let data = try JSON.encoder.encode(snap)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"play_count\""))
        let back = try JSON.selfDecoder.decode(Snapshot.self, from: data)
        XCTAssertEqual(back.tracks.first?.playCount, 5)
    }
}