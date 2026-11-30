import Foundation
import Testing
@testable import InnerTube
import Catalog
import Library

private func library(_ name: String) throws -> LibraryPage {
    try LibraryPage(library: Fixture.json(name))
}

@Suite struct LibraryParserTests {
    @Test(arguments: [
        ("library-playlists", "playlist", true),
        ("library-songs", "song", true),
        ("library-albums", "album", false),
        ("library-artists", "artist", false),
        ("library-subscriptions", "artist", false),
    ])
    func everySectionParsesItsKind(name: String, kind: String, hasContinuation: Bool) throws {
        let page = try library(name)
        #expect(!page.items.items.isEmpty)
        #expect(page.items.items.contains { Self.kind($0) == kind })
        #expect((page.items.continuation != nil) == hasContinuation)
    }

    private static let podcastsTarget = BrowseTarget(browseId: "FEmusic_library_non_music_audio_list")

    private static func kind(_ item: MusicItem) -> String {
        switch item {
        case .track: "song"
        case .album: "album"
        case .artist: "artist"
        case .playlist: "playlist"
        case .link: "link"
        case .podcast: "podcast"
        case .episode: "episode"
        }
    }

    @Test func playlistsDropTheNewPlaylistCardAndKeepLikedMusic() throws {
        let items = try library("library-playlists").items.items
        let ids = items.compactMap { item -> String? in
            if case .playlist(let playlist) = item { playlist.browseId } else { nil }
        }
        #expect(ids.count == 2)
        #expect(ids[0] == BrowseTarget.likedMusic.browseId)
    }

    @Test func aSectionPageOffersOnlyItsOwnChipAndItsServerOrders() throws {
        let page = try library("library-playlists")
        #expect(page.sections.map(\.title) == ["Playlists"])
        #expect(page.sections.map(\.target) == [.likedPlaylists])
        #expect(page.sortOptions.map(\.title) == ["Recently saved", "A to Z", "Z to A"])
        #expect(page.sortOptions.map(\.isSelected) == [true, false, false])
        #expect(page.sortOptions.map(\.continuation) == ["PLACEHOLDER_SORT_0", "PLACEHOLDER_SORT_1", "PLACEHOLDER_SORT_2"])
    }

    @Test func theLandingPageListsEverySectionButProfiles() throws {
        let page = try library("library-landing")
        #expect(page.sections.map(\.title) == ["Playlists", "Podcasts", "Songs", "Albums", "Artists"])
        #expect(page.sections.map(\.target) == [.likedPlaylists, Self.podcastsTarget, .likedSongs, .likedAlbums, .libraryArtists])
    }

    @Test func podcastsSectionListsSavedShows() throws {
        let page = try library("library-podcasts")
        #expect(page.sections.map(\.title) == ["Podcasts"])
        #expect(page.sections.map(\.target) == [Self.podcastsTarget])
        #expect(page.items.items.map(Self.kind) == ["podcast", "podcast"])
        #expect(page.items.continuation == "PLACEHOLDER_CONTINUATION_1")
    }

    @Test func likedSongsNeverHoldAnEpisode() throws {
        let episode = #"""
        {"musicResponsiveListItemRenderer":{"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Ep"}]}}}],
        "overlay":{"musicItemThumbnailOverlayRenderer":{"content":{"musicPlayButtonRenderer":{"playNavigationEndpoint":{"watchEndpoint":{"videoId":"ep","watchEndpointMusicSupportedConfigs":{"watchEndpointMusicConfig":{"musicVideoType":"MUSIC_VIDEO_TYPE_PODCAST_EPISODE"}}}}}}}}}}
        """#
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"continuationContents":{"musicShelfContinuation":{"contents":[\#(episode)]}}}"#.utf8))
        #expect(try Page<MusicItem>(libraryContinuation: json).items.isEmpty)
    }

    @Test func artistsOfferSubscriptionsAndOpenThePublicArtistPage() throws {
        let page = try library("library-artists")
        #expect(page.sections.map(\.target) == [.libraryArtists, .librarySubscriptions])
        let ids = page.items.items.compactMap { item -> String? in
            if case .artist(let artist) = item { artist.browseId } else { nil }
        }
        #expect(!ids.isEmpty)
        #expect(ids.allSatisfy { $0.hasPrefix("UC") })
    }

    @Test func aSortReloadIsASectionListContinuationWithItsHeader() throws {
        let page = try library("library-reload")
        #expect(page.sortOptions.first(where: \.isSelected)?.title == "A to Z")
        #expect(page.items.items.count == 1)
    }

    @Test func aShowInsideAlbumsPassesThroughAsAPodcast() throws {
        let kinds = try library("library-albums").items.items.map(Self.kind)
        #expect(kinds == ["album", "album", "podcast"])
    }

    @Test func continuationReadsGridAndShelfRoots() throws {
        let grid = try Page<MusicItem>(libraryContinuation: Fixture.json("library-continuation"))
        #expect(grid.items.count == 1)
        #expect(grid.continuation == nil)
        #expect(throws: InnerTubeError.unexpectedResponse) { try Page<MusicItem>(libraryContinuation: JSONValue.object([:])) }
    }

    @Test func guestLibraryIsAnEmptyPage() throws {
        let page = try library("library-guest")
        #expect(page.items.items.isEmpty)
        #expect(page.items.continuation == nil)
        #expect(page.sections.isEmpty)
    }

    @Test func guideListsPlaylistsInOrderWithLikedMusicFirst() throws {
        let playlists = try [Playlist](guide: Fixture.json("guide"))
        #expect(playlists.map(\.title) == ["Liked music", "Episodes for Later", "Placeholder playlist 1", "Placeholder playlist 2"])
        #expect(playlists[0].browseId == BrowseTarget.likedMusic.browseId)
        #expect(playlists.allSatisfy { $0.subtitle == nil && $0.thumbnailURL != nil })
    }

    @Test func guestGuideHasNoPlaylists() throws {
        #expect(try [Playlist](guide: Fixture.json("guide-guest")).isEmpty)
    }

    @Test func guideRecursesIntoCollapsibleSectionsInOrder() throws {
        let entry: (String, String) -> JSONValue = { title, id in
            .object(["guideEntryRenderer": .object([
                "formattedTitle": .object(["simpleText": .string(title)]),
                "navigationEndpoint": .object(["browseEndpoint": .object(["browseId": .string(id)])]),
            ])])
        }
        let collapsible = JSONValue.object(["guideCollapsibleSectionEntryRenderer": .object([
            "headerEntry": entry("Playlists", "FEmusic_liked_playlists"),
            "sectionItems": .array([entry("A", "VLPLa"), entry("B", "VLPLb")]),
        ])])
        let json = JSONValue.object(["items": .array([.object(["guideSectionRenderer": .object(["items": .array([collapsible])])])])])
        #expect([Playlist](guide: json).map(\.title) == ["A", "B"])
    }
}
