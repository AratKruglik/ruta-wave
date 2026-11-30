import Foundation
import Testing
@testable import InnerTube
import Catalog

@Suite struct PodcastParserTests {
    private func page(_ name: String = "podcast") throws -> PodcastPage {
        try PodcastPage(podcast: Fixture.json(name))
    }

    @Test func headerHasTitleAndAuthorChannelAndNoPlayTargets() throws {
        let header = try page().header
        #expect(header.title == "The Joe Rogan Experience")
        #expect(header.artists == [ItemRef(name: "PowerfulJRE", browseId: "UCzQUP1qoWDoEbmsQxvdjxgQ")])
        #expect(header.thumbnailURL != nil)
        #expect(header.description == nil)
        #expect(header.play == nil && header.shuffle == nil && header.radio == nil)
        #expect(!header.isSaved)
    }

    @Test func saveTargetIsTheBarePlaylistId() throws {
        #expect(try page().playlistId == "PLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T")
    }

    @Test func episodesKeepServerOrderAndCarryTheirDisplayText() throws {
        let show = try page()
        #expect(show.episodes.items.count == 3)
        let first = show.episodes.items[0]
        #expect(first.videoId == "cf1n4m2TajQ")
        #expect(first.title == "Joe Rogan Experience #2588 - Deric Poston & Ehsan Ahmad")
        #expect(first.subtitle == "627K views \u{2022} 2d ago")
        #expect(first.durationText == "2 hr 53 min")
        #expect(first.playedPercent == 0)
        #expect(first.description?.hasPrefix("Deric Poston and Ehsan Ahmad") == true)
        #expect(first.thumbnailURL != nil)
        #expect(first.isAvailable)
        #expect(show.episodes.continuation == "PLACEHOLDER_CONTINUATION_1")
    }

    @Test func continuationIsAMusicShelfContinuation() throws {
        let next = try Page<Episode>(podcastContinuation: Fixture.json("podcast-continuation"))
        #expect(next.items.count == 3)
        #expect(next.continuation != nil)
        #expect(throws: InnerTubeError.unexpectedResponse) { try Page<Episode>(podcastContinuation: Fixture.json("playlist-continuation")) }
    }

    @Test func missingShowIsNotAvailable() throws {
        #expect(throws: InnerTubeError.notAvailable) { try page("podcast-missing") }
    }

    @Test func pageWithoutAShowHeaderIsUnexpected() throws {
        #expect(throws: InnerTubeError.unexpectedResponse) { try PodcastPage(podcast: Fixture.json("home")) }
    }

    @Test func savedShowAndPartlyPlayedEpisodeReadFromTheirToggleAndPercentage() throws {
        let show = try page("podcast-saved")
        #expect(show.header.isSaved)
        #expect(show.header.description != nil)
        #expect(show.header.artists.first?.browseId == "UC6If-LcFxUDJhgL9dmB8oMA")
        #expect(show.episodes.items.map(\.playedPercent) == [30, 100, 0])
        #expect(show.episodes.items[0].durationText == "1 год і 48 хв")
        #expect(show.episodes.continuation != nil)
    }

    @Test func savedShowKeepsUkrainianTextFromTheRealCapture() throws {
        let show = try page("podcast-saved")
        #expect(show.header.title.contains("DOU"))
        let first = show.episodes.items[0]
        #expect(first.title.hasPrefix("Освіта, Трамп"))
        #expect(first.description?.contains("Інтро") == true)
        #expect(show.episodes.items.allSatisfy { !$0.title.isEmpty && $0.videoId != nil })
    }

    @Test func savedShowContinuationIsTheLastPage() throws {
        let next = try Page<Episode>(podcastContinuation: Fixture.json("podcast-saved-continuation"))
        #expect(next.items.count == 3)
        #expect(next.continuation == nil)
    }

    @Test func emptyEpisodesForLaterIsAnEmptyPage() throws {
        let later = try Page<Episode>(episodesPlaylist: Fixture.json("episodes-for-later-empty"))
        #expect(later.items.isEmpty && later.continuation == nil)
    }

    @Test func episodeBrowseIdsAndPlaylistRowsStayOutOfPlaylists() throws {
        let shelf = try Fixture.json("podcast")["contents"]?["twoColumnBrowseResultsRenderer"]?["secondaryContents"]?["sectionListRenderer"]?["contents"]?[0]?["musicShelfRenderer"]?["contents"]?.array
        let row = try #require(shelf?.first)
        #expect(ItemParser.song(row) == nil)
        #expect(ItemParser.playlistRow(row) == nil)
        #expect(ItemParser.libraryItem(row) == nil)
    }

    @Test func episodesForLaterParsesTheSignedInCapture() throws {
        let later = try Page<Episode>(episodesPlaylist: Fixture.json("episodes-for-later"))
        let episode = try #require(later.items.first)
        #expect(later.items.count == 1 && later.continuation == nil)
        #expect(episode.videoId == "-tAON7KHPFE")
        #expect(episode.title.hasPrefix("Вибори в США"))
        #expect(episode.podcast?.name == "DOU Podcast")
    }

    @Test func episodesForLaterListsEpisodeRowsOnly() throws {
        let later = try Page<Episode>(episodesPlaylist: Fixture.json("episodes-for-later-mixed"))
        #expect(later.items.count == 2)
        #expect(later.items[0].videoId == "4XjqOxsqjLk")
        #expect(later.items[0].title == "Joe Rogan Experience #2586 - Jocko Willink")
        #expect(later.items[0].podcast?.name == "The Joe Rogan Experience")
        #expect(later.continuation == "PLACEHOLDER_CONTINUATION_1")
    }

    @Test func episodesForLaterContinuationUsesThePlaylistEnvelope() throws {
        let next = try Page<Episode>(episodesContinuation: Fixture.json("episodes-for-later-continuation"))
        #expect(next.items.count == 1)
        #expect(next.continuation == nil)
    }

    @Test func episodesForLaterWithoutContentsIsNotAvailable() throws {
        #expect(throws: InnerTubeError.notAvailable) { try Page<Episode>(episodesPlaylist: JSONValue(response: Data("{}".utf8))) }
    }

    @Test func episodesForLaterWithoutAShelfIsEmpty() throws {
        let page = try Page<Episode>(episodesPlaylist: JSONValue(response: Data(#"{"contents":{}}"#.utf8)))
        #expect(page.items.isEmpty && page.continuation == nil)
    }
}
