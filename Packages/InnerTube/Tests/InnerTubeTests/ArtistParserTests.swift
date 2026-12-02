import Foundation
import Testing
@testable import InnerTube
import Catalog

@Suite struct ArtistParserTests {
    @Test func headerAndSubscribeState() throws {
        let artist = try ArtistPage(artist: Fixture.json("artist"))
        #expect(artist.name == "Radiohead")
        #expect(artist.thumbnailURL != nil)
        #expect(artist.subscriberCountText == "5.47M subscribers")
        #expect(artist.isSubscribed == false)
        #expect(artist.channelId == "UCq19-LqvG35A-30oyAiPiqA")
        #expect(artist.channelId != "UCr_iyUANcn9OX_yy9piYoLw")
        #expect(artist.shuffle?.videoId != nil || artist.shuffle?.playlistId != nil)
        #expect(artist.radio?.playlistId?.rawValue.hasPrefix("RD") == true)
    }

    @Test func aPodcastAuthorsChannelListsItsVideosAndPlaylists() throws {
        let channel = try ArtistPage(artist: Fixture.json("artist-podcast-channel"))
        #expect(channel.name == "Бездушне Електро // Soulless Electro")
        #expect(channel.shelves.map(\.title) == ["Відео", "Списки відтворення"])
        let videos = try #require(channel.shelves.first).items
        #expect(!videos.isEmpty && videos.allSatisfy { if case .track(let video) = $0 { video.isVideo } else { false } })
        let playlists = try #require(channel.shelves.last).items.compactMap { item -> Playlist? in
            if case .playlist(let playlist) = item { playlist } else { nil }
        }
        #expect(playlists.map(\.title) == ["Бездушне Електро", "БЭ"])
        #expect(playlists.first?.browseId == "VLPLfYFvazwVhsNHQE2SBXStg0mXtOsbXZCR")
    }

    @Test func podcastChannelIsAnArtistPageWithEpisodeAndShowShelves() throws {
        let channel = try ArtistPage(artist: Fixture.json("podcast-channel"))
        #expect(channel.name == "fwdays")
        #expect(channel.channelId == "UC3NDbeN0Jq_InNAhiJtvHcQ")
        #expect(channel.isSubscribed == false)
        #expect(channel.subscriberCountText != nil)
        #expect(channel.shuffle == nil && channel.radio == nil && channel.description == nil)
        #expect(channel.shelves.count == 2)
        let episodes = channel.shelves[0]
        #expect(episodes.items.count == 3)
        #expect(episodes.items.allSatisfy { if case .episode = $0 { true } else { false } })
        #expect(episodes.more?.browseId == "UC3NDbeN0Jq_InNAhiJtvHcQ")
        #expect(episodes.more?.params != nil)
        guard case .podcast(let show)? = channel.shelves[1].items.first, channel.shelves[1].items.count == 1 else {
            Issue.record("expected one show")
            return
        }
        #expect(show.browseId == "MPSPPLPcgQFk9n9y9kc6MilJKf9EXhe_RbcpAu")
    }

    @Test func topSongsIsTheListShelfWithAPlaylistTarget() throws {
        let top = try #require(ArtistPage(artist: Fixture.json("artist")).shelves.first)
        #expect(top.title == "Top songs")
        #expect(top.layout == .list)
        #expect(top.items.count == 2)
        #expect(top.more?.browseId.hasPrefix("VLOLAK5uy_") == true)
        #expect(top.more?.params == "ggMCCAI%3D")
    }

    @Test func shelvesKeepServerOrderAndTheirMoreTarget() throws {
        let shelves = try ArtistPage(artist: Fixture.json("artist")).shelves
        #expect(shelves.map(\.title) == [
            "Top songs", "Albums", "Singles & EPs", "Videos", "Live performances", "Featured on", "Playlists by Radiohead", "Fans might also like",
        ])
        let more = Dictionary(uniqueKeysWithValues: shelves.compactMap { shelf in shelf.title.map { ($0, shelf.more?.browseId.prefix(4)) } })
        #expect(more["Albums"] == "MPAD")
        #expect(more["Videos"] == "VLOL")
        #expect(more["Live performances"] == "UCr_")
        #expect(shelves.first { $0.title == "Featured on" }?.more == nil)
    }

    @Test func aboutCarriesDescriptionAndViews() throws {
        let artist = try ArtistPage(artist: Fixture.json("artist"))
        #expect(artist.description?.hasPrefix("Radiohead are an English rock band") == true)
        #expect(artist.viewCountText == "5,409,889,352 views")
    }

    @Test func unknownShelfIsSkipped() throws {
        let text = String(decoding: try Fixture.data("artist"), as: UTF8.self)
            .replacingOccurrences(of: "\"musicCarouselShelfRenderer\"", with: "\"someFutureShelfRenderer\"")
        let artist = try ArtistPage(artist: JSONValue(response: Data(text.utf8)))
        #expect(artist.shelves.map(\.title) == ["Top songs"])
    }

    @Test func showAllParsesThroughBrowsePage() throws {
        let page = try BrowsePage(browse: Fixture.json("artist-albums"))
        #expect(page.shelves.items.count == 1)
        #expect(page.shelves.items[0].layout == .grid)
        #expect(page.shelves.items[0].items.count == 3)
    }

    @Test func missingArtistIsNotAvailable() throws {
        #expect(throws: InnerTubeError.notAvailable) { try ArtistPage(artist: Fixture.json("playlist-missing")) }
    }
}
