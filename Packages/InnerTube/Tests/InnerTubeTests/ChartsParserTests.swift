import Testing
@testable import InnerTube
import Catalog

@Suite struct ChartsParserTests {
    private func charts() throws -> ChartsPage {
        try ChartsPage(charts: Fixture.json("charts"))
    }

    @Test func countriesJoinOptionsAndFormMutations() throws {
        let page = try charts()
        #expect(page.countries.map(\.code) == ["ZZ", "AR", "DE", "US"])
        #expect(page.countries.first { $0.code == "ZZ" }?.name == "Global")
        #expect(page.selectedCountry == "US")
    }

    @Test func rankedArtistsCarryPositionAndTrend() throws {
        let artists = try #require(try charts().page.shelves.items.first { $0.title == "Top artists" })
        #expect(artists.layout == .rows)
        let ranks = artists.items.compactMap { item -> ChartRank? in
            guard case .artist(let artist) = item else { return nil }
            return artist.rank
        }
        #expect(ranks.map(\.position) == Array(1...ranks.count))
        #expect(Set(ranks.compactMap(\.trend)).isSuperset(of: [.neutral, .up]))
    }

    @Test func podcastShelfIsAShelfOfShowsAndTheCountrySelectorIsNot() throws {
        let shelves = try charts().page.shelves.items
        #expect(shelves.map(\.title) == ["Video charts", "Genres", "Top artists", "Weekly top podcast shows"])
        #expect(shelves.last?.items.allSatisfy { if case .podcast = $0 { true } else { false } } == true)
    }

    @Test func pageWithoutFormDataHasNoCountries() throws {
        let page = try ChartsPage(charts: Fixture.json("explore"))
        #expect(page.countries.isEmpty)
        #expect(page.selectedCountry == nil)
    }
}
