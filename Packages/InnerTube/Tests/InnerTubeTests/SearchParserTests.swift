import Testing
@testable import InnerTube
import Catalog

private func results(_ name: String) throws -> SearchResults {
    try SearchResults(search: Fixture.json(name))
}

@Suite struct SearchParserTests {
    @Test func unfilteredHasChipsTopResultAndFlatItems() throws {
        let search = try results("search")
        #expect(search.chips.map(\.title) == ["Artists", "Albums", "Episodes", "Songs", "Videos", "Community playlists", "Featured playlists", "Podcasts"])
        #expect(!search.chips.contains { $0.searchParams?.hasPrefix("EgWKAQJY") == true })
        #expect(search.chips.allSatisfy { $0.searchParams != nil && $0.target == nil })
        guard case .artist(let top) = try #require(search.topResult) else {
            Issue.record("expected artist card")
            return
        }
        #expect(top.name == "Radiohead")
        #expect(top.browseId.hasPrefix("UC"))
        #expect(top.isSubscribed == nil && top.channelId == nil)
        #expect(search.items.continuation == nil)
        #expect(search.correction == nil)
    }

    @Test func artistTopResultCarriesSubscriptionAndChannel() throws {
        guard case .artist(let top) = try #require(try results("search-artist-subscribe").topResult) else {
            Issue.record("expected artist card")
            return
        }
        #expect(top.isSubscribed == true)
        #expect(top.channelId == "UCq19-LqvG35A-30oyAiPiqA")
        #expect(top.channelId?.rawValue != top.browseId)
    }

    @Test func unfilteredItemsKeepServerOrderAndKinds() throws {
        let kinds = try results("search").items.items.map { item -> String in
            switch item {
            case .album: "album"
            case .track(let song): song.isVideo ? "video" : "song"
            case .artist: "artist"
            case .playlist: "playlist"
            case .link: "link"
            case .podcast: "podcast"
            case .episode: "episode"
            }
        }
        #expect(kinds == ["album", "episode", "song", "artist", "video", "playlist", "podcast"])
    }

    @Test func profilesAreSkippedEpisodesAndPodcastsAreKept() throws {
        let titles = try results("search").items.items.map { item -> String in
            switch item {
            case .album(let album): album.title
            case .track(let song): song.title
            case .artist(let artist): artist.name
            case .playlist(let playlist): playlist.title
            case .link(let link): link.title
            case .podcast(let podcast): podcast.title
            case .episode(let episode): episode.title
            }
        }
        #expect(titles.allSatisfy { !$0.contains("Placeholder Profile") })
        #expect(titles.contains("Placeholder Podcast"))
        #expect(titles.count == 7)
    }

    @Test func episodesFilterListsEpisodesWithTheirShow() throws {
        let page = try results("search-episodes").items
        let episodes = page.items.compactMap { item -> Episode? in
            if case .episode(let episode) = item { episode } else { nil }
        }
        #expect(episodes.count == 3 && page.items.count == 3)
        #expect(episodes[0].videoId == "4XjqOxsqjLk")
        #expect(episodes[0].podcast == ItemRef(name: "The Joe Rogan Experience", browseId: "MPSPPLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"))
        #expect(episodes[0].subtitle == "4d ago \u{2022} The Joe Rogan Experience")
        #expect(page.continuation == "PLACEHOLDER_CONTINUATION_1")
    }

    @Test func podcastsFilterListsShowsThatOpenTheirPage() throws {
        let page = try results("search-podcasts").items
        let shows = page.items.compactMap { item -> Podcast? in
            if case .podcast(let podcast) = item { podcast } else { nil }
        }
        #expect(shows.count == 3 && page.items.count == 3)
        #expect(shows[0].browseId == "MPSPPLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T")
        #expect(shows[0].title == "The Joe Rogan Experience")
        #expect(shows[0].playlistId == "PLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T")
        #expect(page.continuation == "PLACEHOLDER_CONTINUATION_1")
    }

    @Test func withoutACardTheUntitledFirstShelfGivesTheTopResult() throws {
        let search = try results("search-podcast-show")
        guard case .podcast(let show) = try #require(search.topResult) else {
            Issue.record("expected the podcast show as the top result")
            return
        }
        #expect(show.browseId == "MPSPOLVhuCOTxjnhglIaUMroxzCQl0gT_E3ed0g")
        #expect(show.title == "Бездушне Електро // Soulless Electro")
        // The video and the community playlist come in their own item sections; the top result is not repeated.
        #expect(search.items.items.count == 2)
        #expect(!search.items.items.contains { if case .podcast = $0 { true } else { false } })
        // The episode video links its channel, the way to the show's playlists for a guest (#230).
        guard case .track(let video) = try #require(search.items.items.first) else {
            Issue.record("expected the episode video first")
            return
        }
        #expect(video.artists.map(\.browseId) == ["UCoARnCIREsjOp-YlyqRAZ2w"])
    }

    @Test func aTitledShelfNeverGivesATopResult() throws {
        #expect(try results("search-songs").topResult == nil)
        #expect(try results("search-podcasts").topResult == nil)
    }

    @Test func filtersHideProfilesOnly() throws {
        let chips = try results("search-episodes").chips
        #expect(chips.contains { $0.searchParams?.hasPrefix("EgWKAQJI") == true })
        #expect(chips.contains { $0.searchParams?.hasPrefix("EgWKAQJQ") == true })
        #expect(!chips.contains { $0.searchParams?.hasPrefix("EgWKAQJY") == true })
    }

    @Test func filteredResultsHaveContinuationAndExplicitFlag() throws {
        let songs = try results("search-songs")
        #expect(songs.topResult == nil)
        #expect(songs.items.continuation == "PLACEHOLDER_CONTINUATION_1")
        guard case .track(let creep) = songs.items.items[0] else {
            Issue.record("expected song")
            return
        }
        #expect(creep.title == "Creep")
        #expect(creep.isExplicit)
        #expect(creep.duration == .seconds(239))
        #expect(creep.artists.map(\.name) == ["Radiohead"])
        #expect(creep.album?.name == "Creep")
    }

    @Test func filteredSecondPageParsesItemsAndNextToken() throws {
        let next = try results("search-songs-continuation")
        #expect(next.chips.isEmpty)
        #expect(next.items.items.count == 3)
        #expect(next.items.continuation == "PLACEHOLDER_CONTINUATION_1")
    }

    @Test func correctionKeepsBothQueriesAndOriginalParams() throws {
        let search = try results("search-correction")
        #expect(search.correction == SearchCorrection(correctedQuery: "radiohead", originalQuery: "radiohed", originalParams: "QgIIAQ%3D%3D"))
        #expect(search.topResult != nil)
        #expect(!search.items.items.isEmpty)
    }

    @Test func noResultsKeepsChipsAndHasNoItems() throws {
        let empty = try results("search-empty")
        #expect(empty.chips.map(\.title) == ["Songs"])
        #expect(empty.topResult == nil)
        #expect(empty.items == Page(items: [], continuation: nil))
    }

    @Test func responseWithoutResultsRootThrows() throws {
        #expect(throws: InnerTubeError.unexpectedResponse) { try SearchResults(search: Fixture.json("home")) }
    }
}
