import XCTest
@testable import DixmixLib

final class MixBuilderTests: XCTestCase {
    private func libraryTrack(artist: String, title: String, genre: String, plays: Int) -> Track {
        Track(
            persistentId: UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).description,
            title: title,
            artist: artist,
            album: "Al",
            genre: genre,
            playCount: plays,
            skipCount: 0,
            rating: 80,
            lastPlayed: "2026-01-01T00:00:00Z",
            dateAdded: "2020-01-01T00:00:00Z"
        )
    }

    func testPlanRespectsTargetSizeAndSpread() {
        let outlawRoster = [
            "Tyler Childers", "Zach Bryan", "Cody Jinks", "Colter Wall", "Jason Boland",
            "Turnpike Troubadours", "Whiskey Myers", "Sturgill Simpson", "Charley Crockett",
            "Wade Bowen", "Ryan Bingham", "Chris Stapleton", "Flatland Cavalry",
            "Parker McCollum", "Koe Wetzel", "Brent Cobb", "Warren Zeiders",
            "Jamey Johnson", "Steve Earle", "Randy Rogers Band",
        ]
        let tracks = outlawRoster.enumerated().map { i, name in
            libraryTrack(artist: name, title: "Familiar \(i)", genre: "Country", plays: 20 + i)
        }
        var knownNew: [Candidate] = []
        for i in 0..<16 {
            knownNew.append(Candidate(
                id: "100\(i)",
                artist: i < 8 ? "Russell Dickerson" : "Band \(i)",
                name: "New \(i)",
                date: "2026-01-01",
                genres: ["Country"],
                via: "gap"
            ))
        }
        var newArtist: [Candidate] = []
        for i in 0..<16 {
            newArtist.append(Candidate(
                id: "200\(i)",
                artist: "Fresh \(i)",
                name: "Debut \(i)",
                date: "2026-01-01",
                genres: ["Country"],
                via: "new"
            ))
        }
        let discovery = [
            MixDiscovery(
                mix: "Outlaw & Red Dirt",
                seeds: ["Tyler Childers"],
                newArtists: [],
                knownNew: knownNew,
                newArtist: newArtist,
                genreRejected: []
            ),
        ]
        let builder = MixBuilder(
            tracks: tracks,
            discovery: discovery,
            newRatio: 0.5,
            familiarRotation: 0,
            rotationSeed: "2026-W01"
        )
        let plan = builder.plans().first { $0.mix == "Outlaw & Red Dirt" }
        XCTAssertNotNil(plan)
        XCTAssertEqual(plan?.counts.total, Config.Curation.targetPerMix)
        let artists = (plan!.familiar + plan!.knownNew + plan!.newArtist).map { Text.primaryArtist($0.artist) }
        let worst = Dictionary(grouping: artists, by: { $0 }).mapValues(\.count).values.max() ?? 0
        XCTAssertLessThanOrEqual(worst, 4)
    }
}