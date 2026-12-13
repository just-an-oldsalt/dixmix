import Foundation
import ArgumentParser

struct SearchCommand: DixmixCommand {
    static let configuration = CommandConfiguration(
        commandName: "search",
        abstract: "Search the Apple Music catalogue (songs and artists)."
    )

    @OptionGroup var global: GlobalOptions

    @Argument(help: "Search terms.")
    var term: String

    @Option(name: .long, help: "Maximum hits per type (1–50, default 25).")
    var limit: Int = 25

    func execute() async throws {
        let client = try APIEnvironment.readClient()
        let resp = try await client.searchCatalog(term: term, limit: limit)
        var hits: [SearchHit] = []
        for song in resp.results.songs?.data ?? [] {
            hits.append(SearchHit(
                type: "song",
                id: song.id,
                name: song.attributes?.name ?? "",
                artist: song.attributes?.artistName,
                genres: song.attributes?.genreNames ?? []
            ))
        }
        for artist in resp.results.artists?.data ?? [] {
            hits.append(SearchHit(
                type: "artist",
                id: artist.id,
                name: artist.attributes?.name ?? "",
                artist: nil,
                genres: artist.attributes?.genreNames ?? []
            ))
        }
        let result = SearchResult(generated: nowISO(), term: term, hits: hits)
        if global.json {
            try JSON.emit(result)
        } else {
            for h in hits {
                let who = h.artist.map { " — \($0)" } ?? ""
                Log.info("\(h.type): \(h.name)\(who) [\(h.id)]")
            }
            Log.info("\n\(hits.count) hits")
        }
    }
}