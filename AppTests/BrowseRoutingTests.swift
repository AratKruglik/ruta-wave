import Catalog
import SharedKernel
import Testing

@MainActor
struct BrowseRoutingTests {
    @Test(arguments: [
        (BrowseTarget(browseId: "FEmusic_new_releases"), Route.explore(.newReleases)),
        (BrowseTarget(browseId: "FEmusic_charts"), Route.explore(.charts)),
        (BrowseTarget(browseId: "FEmusic_moods_and_genres"), Route.explore(.moods)),
        (BrowseTarget(browseId: "FEmusic_moods_and_genres_category", params: "p"), Route.explore(.mood(params: "p"))),
        (BrowseTarget(browseId: "VLPL1"), Route.playlist(browseId: "VLPL1")),
        (BrowseTarget(browseId: "MPREb_x"), Route.album(browseId: "MPREb_x")),
        (BrowseTarget(browseId: "MPREb_x", params: "p"), Route.album(browseId: "MPREb_x", params: "p")),
        (BrowseTarget(browseId: "MPSPPLx"), Route.podcast(browseId: "MPSPPLx")),
        (BrowseTarget(browseId: "UCx"), Route.artist(channelId: "UCx")),
        (BrowseTarget(browseId: "UCx", params: "p"), Route.more(browseId: "UCx", params: "p")),
        (BrowseTarget(browseId: "VLOLAK1", params: "ggMCCAI="), Route.playlist(browseId: "VLOLAK1")),
        (BrowseTarget(browseId: "FEmusic_new_releases_videos"), Route.more(browseId: "FEmusic_new_releases_videos", params: nil)),
        (BrowseTarget(browseId: "FEmusic_moods_and_genres_category"), Route.more(browseId: "FEmusic_moods_and_genres_category", params: nil)),
        (BrowseTarget(browseId: "FEmusic_x", params: "q"), Route.more(browseId: "FEmusic_x", params: "q")),
    ])
    func targetMapsToRoute(target: BrowseTarget, route: Route) {
        #expect(Route(target: target) == route)
    }

    @Test func itemClicksPlayOrOpen() {
        #expect(MusicItem.track(Track(videoId: "v", title: "T")).route == nil)
        #expect(MusicItem.playlist(Playlist(browseId: "RDCLAK1", title: "Mix")).route == nil)
        #expect(MusicItem.playlist(Playlist(browseId: "VLPL1", title: "List")).route == .playlist(browseId: "VLPL1"))
        #expect(MusicItem.album(Album(browseId: "MPREb1", title: "A")).route == .album(browseId: "MPREb1"))
        #expect(
            MusicItem.album(Album(browseId: "MPREb1", title: "A", params: "p")).route == .album(browseId: "MPREb1", params: "p"))
        #expect(MusicItem.artist(Artist(browseId: "UC1", name: "N")).route == .artist(channelId: "UC1"))
    }

    @Test func podcastsOpenTheirPageAndEpisodesPlay() {
        let show = MusicItem.podcast(Podcast(browseId: "MPSPPLx", title: "Show"))
        let episode = MusicItem.episode(Episode(videoId: "e1", title: "E"))
        #expect(show.route == .podcast(browseId: "MPSPPLx"))
        #expect(episode.route == nil)
        #expect(show.id == "MPSPPLx" && episode.id == "e1")
        #expect(!Route.podcast(browseId: "MPSPPLx").requiresAccount)
    }

    private func link(_ id: String, _ title: String = "Localized") -> MusicItem {
        .link(NavigationLink(title: title, target: BrowseTarget(browseId: id)))
    }

    @Test func tileShelfIsKeyedOnTargetsNotTitles() {
        let tiles = Shelf(
            title: nil, layout: .grid,
            items: [link("FEmusic_new_releases", "Нові релізи"), link("FEmusic_charts"), link("FEmusic_moods_and_genres")])
        #expect(tiles.isExploreTiles)
        #expect(!tiles.isLinkGrid)
        let moods = Shelf(title: "Moods", layout: .grid, items: [link("FEmusic_moods_and_genres_category", "New releases")])
        #expect(!moods.isExploreTiles)
        #expect(moods.isLinkGrid)
        #expect(ExploreTile.symbol(for: "FEmusic_charts") != nil)
        #expect(ExploreTile.symbol(for: "FEmusic_moods_and_genres_category") == nil)
    }

    private func episode(_ id: String) -> MusicItem { .episode(Episode(videoId: VideoID(id)!, title: id)) }

    @Test func channelEpisodeShelfDropsTheUncapturedMore() {
        let shelf = Shelf(title: "Latest", more: BrowseTarget(browseId: "UCx", params: "p"), layout: .cards, items: [episode("episode1")])
        #expect(shelf.hidingUncapturedMore.more == nil)
        #expect(shelf.hidingUncapturedMore.items == shelf.items)
    }

    @Test func otherMoreTargetsAreKept() {
        let more = BrowseTarget(browseId: "UCx", params: "p")
        let albums = Shelf(title: "Albums", more: more, layout: .cards, items: [.album(Album(browseId: "MPREb1", title: "A"))])
        #expect(albums.hidingUncapturedMore.more == more)
        let showPage = Shelf(title: "Latest", more: BrowseTarget(browseId: "MPSPx", params: "p"), layout: .cards, items: [episode("episode1")])
        #expect(showPage.hidingUncapturedMore.more != nil)
        let noParams = Shelf(title: "Latest", more: BrowseTarget(browseId: "UCx"), layout: .cards, items: [episode("episode1")])
        #expect(noParams.hidingUncapturedMore.more != nil)
        let empty = Shelf(title: "Latest", more: more, layout: .cards, items: [])
        #expect(empty.hidingUncapturedMore.more == more)
    }

    @Test func showAuthorLinkOpensTheChannelPage() {
        let id = "UC3NDbeN0Jq_InNAhiJtvHcQ"
        #expect(Route(target: BrowseTarget(browseId: id)) == .artist(channelId: id))
    }
}
