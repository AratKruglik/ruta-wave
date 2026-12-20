import Foundation
import Testing
@testable import InnerTube
import Catalog

private func json(_ text: String) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

private func browse(_ id: String, _ pageType: String) -> String {
    #"{"browseEndpoint":{"browseId":"\#(id)","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"\#(pageType)"}}}}"#
}

private func watch(_ id: String, type: String? = nil) -> String {
    let config = type.map { #","watchEndpointMusicSupportedConfigs":{"watchEndpointMusicConfig":{"musicVideoType":"\#($0)"}}"# } ?? ""
    return #"{"watchEndpoint":{"videoId":"\#(id)"\#(config)}}"#
}

private func twoRow(endpoint: String, title: String = "Title", extra: String = "") -> String {
    #"{"musicTwoRowItemRenderer":{"navigationEndpoint":\#(endpoint),"title":{"runs":[{"text":"\#(title)"}]}\#(extra)}}"#
}

private func row(endpoint: String? = nil, titleRun: String = #"{"text":"Title"}"#, extra: String = "") -> String {
    let nav = endpoint.map { #""navigationEndpoint":\#($0),"# } ?? ""
    return #"{"musicResponsiveListItemRenderer":{\#(nav)"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[\#(titleRun)]}}}]\#(extra)}}"#
}

@Suite struct ItemParserTests {
    @Test func greyedOutRowIsKeptButUnavailable() throws {
        let policy = #","musicItemRendererDisplayPolicy":"MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT""#
        let ids = #","playlistItemData":{"videoId":"v9","playlistSetVideoId":"s9"}"#
        guard case .track(let grey)? = try ItemParser.item(json(row(extra: ids + policy))) else {
            Issue.record("expected song")
            return
        }
        #expect(grey.videoId == "v9" && !grey.isAvailable)
        guard case .track(let normal)? = try ItemParser.item(json(row(endpoint: watch("v1")))) else {
            Issue.record("expected song")
            return
        }
        #expect(normal.isAvailable)
    }

    private func likedRow(menu: String?, endpoint: String? = watch("v1", type: "MUSIC_VIDEO_TYPE_ATV")) throws -> Track? {
        let extra = menu.map { #","menu":{"menuRenderer":\#($0)}"# } ?? ""
        guard case .track(let track)? = try ItemParser.item(json(row(endpoint: endpoint, extra: extra))) else { return nil }
        return track
    }

    private func buttons(_ status: String) -> String {
        #"{"topLevelButtons":[{"likeButtonRenderer":{"likeStatus":"\#(status)"}}]}"#
    }

    @Test func likeStatusIsReadFromTheRowMenu() throws {
        #expect(try likedRow(menu: buttons("LIKE"))?.rating == .like)
        #expect(try likedRow(menu: buttons("DISLIKE"))?.rating == .dislike)
        #expect(try likedRow(menu: buttons("INDIFFERENT"))?.rating == .indifferent)
    }

    @Test func missingOrUnknownLikeStatusLeavesRatingNil() throws {
        let noMenu = try #require(try likedRow(menu: nil))
        #expect(noMenu.rating == nil)
        #expect(try likedRow(menu: #"{"items":[]}"#)?.rating == nil)
        #expect(try likedRow(menu: buttons("SOMETHING_NEW"))?.rating == nil)
    }

    @Test func likeButtonNeedNotBeTheFirstTopLevelButton() throws {
        let menu = #"{"topLevelButtons":[{"buttonRenderer":{}},{"likeButtonRenderer":{"likeStatus":"LIKE"}}]}"#
        #expect(try likedRow(menu: menu)?.rating == .like)
    }

    @Test func nonSongRowsDoNotCarryARating() throws {
        let extra = #","menu":{"menuRenderer":\#(buttons("LIKE"))}"#
        let item = try ItemParser.item(json(row(endpoint: browse("MPREb_1", "MUSIC_PAGE_TYPE_ALBUM"), extra: extra)))
        guard case .album? = item else {
            Issue.record("expected album")
            return
        }
    }

    @Test func browsePageTypeDecidesAlbumArtistPlaylist() throws {
        guard case .album(let album) = try ItemParser.item(json(twoRow(endpoint: browse("MPREb_1", "MUSIC_PAGE_TYPE_ALBUM")))) else {
            Issue.record("expected album")
            return
        }
        #expect(album.browseId == "MPREb_1")
        #expect(try ItemParser.item(json(twoRow(endpoint: browse("UC1", "MUSIC_PAGE_TYPE_ARTIST")))) == .artist(Artist(browseId: "UC1", name: "Title")))
        #expect(try ItemParser.item(json(twoRow(endpoint: browse("VLPL1", "MUSIC_PAGE_TYPE_PLAYLIST")))) == .playlist(Playlist(browseId: "VLPL1", title: "Title")))
    }

    @Test func thumbnailSchemeIsHttpsOnly() throws {
        func cover(_ url: String) throws -> URL? {
            let extra = #","thumbnailRenderer":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"\#(url)"}]}}}"#
            guard case .playlist(let playlist)? = try ItemParser.item(json(twoRow(endpoint: browse("VLPL1", "MUSIC_PAGE_TYPE_PLAYLIST"), extra: extra))) else {
                Issue.record("expected playlist")
                return nil
            }
            return playlist.thumbnailURL
        }
        #expect(try cover("//lh3.googleusercontent.com/a=w226") == URL(string: "https://lh3.googleusercontent.com/a=w226"))
        #expect(try cover("http://lh3.googleusercontent.com/a=w226") == nil)
    }

    @Test func albumCardKeepsItsBrowseParams() throws {
        let endpoint = #"{"browseEndpoint":{"browseId":"MPREb_1","params":"p1","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"MUSIC_PAGE_TYPE_ALBUM"}}}}"#
        guard case .album(let album)? = try ItemParser.item(json(twoRow(endpoint: endpoint))) else {
            Issue.record("expected album")
            return
        }
        #expect(album.params == "p1")
    }

    @Test func userChannelsAreSkipped() throws {
        #expect(try ItemParser.item(json(twoRow(endpoint: browse("X", "MUSIC_PAGE_TYPE_USER_CHANNEL")))) == nil)
    }

    @Test func channelReadsAUserChannelRow() throws {
        let columns = #","flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Name"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"10 subscribers"}]}}}]"#
        let block = #"{"musicResponsiveListItemRenderer":{"navigationEndpoint":\#(browse("UCabc123", "MUSIC_PAGE_TYPE_USER_CHANNEL"))\#(columns)}}"#
        let channel = try #require(ItemParser.channel(json(block)))
        #expect(channel == Artist(browseId: "UCabc123", name: "Name", subtitle: "10 subscribers"))
        #expect(try ItemParser.item(json(block)) == nil)
    }

    @Test func channelRejectsArtistAndNonChannelRows() throws {
        #expect(try ItemParser.channel(json(row(endpoint: browse("UCabc123", "MUSIC_PAGE_TYPE_ARTIST")))) == nil)
        #expect(try ItemParser.channel(json(row(endpoint: browse("X1", "MUSIC_PAGE_TYPE_USER_CHANNEL")))) == nil)
        #expect(try ItemParser.channel(json(twoRow(endpoint: browse("UCabc123", "MUSIC_PAGE_TYPE_USER_CHANNEL")))) == nil)
    }

    @Test func showAndEpisodePagesAreRecognised() throws {
        #expect(try ItemParser.item(json(twoRow(endpoint: browse("MPSPPL1", "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE")))) == .podcast(Podcast(browseId: "MPSPPL1", title: "Title")))
        #expect(try ItemParser.item(json(twoRow(endpoint: browse("MPEDabc", "MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE")))) == .episode(Episode(videoId: "abc", title: "Title")))
        #expect(try ItemParser.item(json(twoRow(endpoint: browse("MPEDa b", "MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE")))) == nil)
    }

    @Test func podcastIdHelpersStripTheirPrefix() {
        #expect(Episode.videoId(fromBrowseId: "MPED_JTOeHJLkhM") == "_JTOeHJLkhM")
        #expect(Episode.videoId(fromBrowseId: "MPSPPL1") == nil)
        #expect(Podcast(browseId: "MPSPPL1", title: "T").playlistId == "PL1")
        #expect(Podcast(browseId: "VLPL1", title: "T").playlistId == nil)
    }

    @Test func watchEndpointDecidesSongOrVideo() throws {
        #expect(try ItemParser.item(json(twoRow(endpoint: watch("v1", type: "MUSIC_VIDEO_TYPE_ATV")))) == .track(Track(videoId: "v1", title: "Title")))
        #expect(try ItemParser.item(json(twoRow(endpoint: watch("v2")))) == .track(Track(videoId: "v2", title: "Title")))
        for type in ["MUSIC_VIDEO_TYPE_OMV", "MUSIC_VIDEO_TYPE_UGC"] {
            #expect(try ItemParser.item(json(twoRow(endpoint: watch("v3", type: type)))) == .track(Track(videoId: "v3", title: "Title", isVideo: true)))
        }
        #expect(try ItemParser.item(json(twoRow(endpoint: watch("v4", type: "MUSIC_VIDEO_TYPE_PODCAST_EPISODE")))) == .episode(Episode(videoId: "v4", title: "Title")))
    }

    @Test func radioCardIsAPlaylist() throws {
        let endpoint = #"{"watchPlaylistEndpoint":{"playlistId":"RD1"}}"#
        #expect(try ItemParser.item(json(twoRow(endpoint: endpoint))) == .playlist(Playlist(browseId: "RD1", title: "Title", playTarget: WatchTarget(playlistId: "RD1"))))
    }

    @Test func overlayPlayButtonIsTheCardsPlayTarget() throws {
        let overlay = #","thumbnailOverlay":{"musicItemThumbnailOverlayRenderer":{"content":{"musicPlayButtonRenderer":{"playNavigationEndpoint":{"watchPlaylistEndpoint":{"playlistId":"OLAK5uy_x","params":"wAEB"}}}}}}"#
        let album = try ItemParser.item(json(twoRow(endpoint: browse("MPREb1", "MUSIC_PAGE_TYPE_ALBUM"), extra: overlay)))
        guard case .album(let value)? = album else {
            Issue.record("expected album")
            return
        }
        #expect(value.playTarget == WatchTarget(playlistId: "OLAK5uy_x", params: "wAEB"))
    }

    @Test func menuEndpointsDoNotChangeTheKind() throws {
        let menu = #","menu":{"menuRenderer":{"items":[{"menuNavigationItemRenderer":{"navigationEndpoint":\#(browse("UCmenu", "MUSIC_PAGE_TYPE_ARTIST"))}},{"menuNavigationItemRenderer":{"navigationEndpoint":\#(browse("MPREbmenu", "MUSIC_PAGE_TYPE_ALBUM"))}}]}}"#
        let song = try ItemParser.item(json(row(titleRun: #"{"text":"Title","navigationEndpoint":\#(watch("v1", type: "MUSIC_VIDEO_TYPE_ATV"))}"#, extra: menu)))
        #expect(song == .track(Track(videoId: "v1", title: "Title")))
    }

    @Test func listRowUsesItsOwnEndpointsInOrder() throws {
        let overlay = #","overlay":{"musicItemThumbnailOverlayRenderer":{"content":{"musicPlayButtonRenderer":{"playNavigationEndpoint":\#(watch("ov", type: "MUSIC_VIDEO_TYPE_PODCAST_EPISODE"))}}}}"#
        #expect(try ItemParser.item(json(row(extra: overlay))) == .episode(Episode(videoId: "ov", title: "Title")))
        #expect(try ItemParser.item(json(row(endpoint: browse("UC1", "MUSIC_PAGE_TYPE_ARTIST"), extra: overlay))) == .artist(Artist(browseId: "UC1", name: "Title")))
        #expect(try ItemParser.item(json(row(extra: #","playlistItemData":{"videoId":"pl"}"#))) == .track(Track(videoId: "pl", title: "Title")))
        #expect(try ItemParser.item(json(row())) == nil)
    }

    @Test func podcastEpisodeRowIsAnEpisodeAndNeverASongOrPlaylistRow() throws {
        let overlay = #","overlay":{"musicItemThumbnailOverlayRenderer":{"content":{"musicPlayButtonRenderer":{"playNavigationEndpoint":\#(watch("ep", type: "MUSIC_VIDEO_TYPE_PODCAST_EPISODE"))}}}},"playlistItemData":{"videoId":"ep","playlistSetVideoId":"s1"}"#
        let titleRun = #"{"text":"Episode","navigationEndpoint":\#(browse("MPEDep", "MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE"))}"#
        let block = try json(row(titleRun: titleRun, extra: overlay))
        #expect(ItemParser.item(block) == .episode(Episode(videoId: "ep", title: "Episode")))
        #expect(ItemParser.song(block) == nil)
        #expect(ItemParser.playlistRow(block) == nil)
        #expect(ItemParser.libraryItem(block) == nil)
    }

    private func episodeRow(progress: String, policy: String = "") throws -> JSONValue {
        try json(#"""
        {"musicMultiRowListItemRenderer":{"title":{"runs":[{"text":"Ep","navigationEndpoint":\#(browse("MPEDep", "MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE"))}]},
        "onTap":\#(watch("ep", type: "MUSIC_VIDEO_TYPE_PODCAST_EPISODE")),
        "subtitle":{"runs":[{"text":"626K views"},{"text":" \u2022 "},{"text":"2d ago"}]},
        "description":{"runs":[{"text":"About it"}]}\#(policy),
        "playbackProgress":{"musicPlaybackProgressRenderer":{\#(progress),
        "durationText":{"runs":[{"text":" \u2022 "},{"text":"2 hr 53 min"}]},"playedText":{"runs":[{"text":" \u2022 "},{"text":"Played"}]}}}}}
        """#)
    }

    @Test func showPageRowCarriesDurationTextDescriptionAndProgress() throws {
        let block = try episodeRow(progress: #""playbackProgressPercentage":40"#)
        #expect(ItemParser.episode(block) == Episode(
            videoId: "ep", title: "Ep", subtitle: "626K views \u{2022} 2d ago", description: "About it", durationText: "2 hr 53 min", playedPercent: 40))
    }

    @Test(arguments: [(-5.0, 0), (0, 0), (100, 100), (250, 100)])
    func progressIsClampedToAPercentage(raw: Double, expected: Int) throws {
        let block = try episodeRow(progress: #""playbackProgressPercentage":\#(raw)"#)
        #expect(ItemParser.episode(block)?.playedPercent == expected)
    }

    @Test func rowWithoutProgressHasNoPercentAndAGreyedRowIsUnavailable() throws {
        let grey = #","musicItemRendererDisplayPolicy":"MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT""#
        let block = try episodeRow(progress: #""videoPlaybackPositionFeedbackToken":"PLACEHOLDER_FEEDBACK_1""#, policy: grey)
        #expect(ItemParser.episode(block)?.playedPercent == nil)
        #expect(ItemParser.episode(block)?.isAvailable == false)
    }

    @Test func itemWithoutTitleOrIdentityIsDropped() throws {
        #expect(try ItemParser.item(json(#"{"musicTwoRowItemRenderer":{"navigationEndpoint":\#(watch("v1"))}}"#)) == nil)
        #expect(try ItemParser.item(json(twoRow(endpoint: #"{"watchEndpoint":{"videoId":""}}"#))) == nil)
        #expect(try ItemParser.item(json(twoRow(endpoint: browse("", "MUSIC_PAGE_TYPE_ALBUM")))) == nil)
        #expect(try ItemParser.item(json(#"{"somethingElseRenderer":{}}"#)) == nil)
    }

    @Test func explicitBadgeAndDuration() throws {
        let badge = #","badges":[{"musicInlineBadgeRenderer":{"icon":{"iconType":"MUSIC_EXPLICIT_BADGE"}}}]"#
        let renderer = #"""
        {"musicResponsiveListItemRenderer":{"navigationEndpoint":\#(watch("v1")),"flexColumns":[
        {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Title"}]}}},
        {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Artist"},{"text":" • "},{"text":"12M plays"},{"text":" • "},{"text":"1:02:03"}]}}}]\#(badge)}}
        """#
        guard case .track(let song) = try ItemParser.item(json(renderer)) else {
            Issue.record("expected song")
            return
        }
        #expect(song.isExplicit)
        #expect(song.duration == .seconds(3723))
        #expect(song.subtitle == "Artist • 12M plays • 1:02:03")
    }

    @Test(arguments: [("0:59", 59), ("4:48", 288), ("1:02:03", 3723), ("9999:59:59", 35_999_999)])
    func durationTextBecomesSeconds(text: String, seconds: Int) {
        #expect(ItemParser.parseDuration(text) == .seconds(seconds))
    }

    @Test(arguments: ["", "12M plays", "4:8", "1:2:3:4:5", "99999:00", "1:02:03:04"])
    func textThatIsNotADurationIsIgnored(text: String) {
        #expect(ItemParser.parseDuration(text) == nil)
    }

    @Test func rowWithAnInvalidVideoIdIsDropped() throws {
        #expect(try ItemParser.item(json(row(endpoint: watch("bad id")))) == nil)
        #expect(try ItemParser.item(json(row(endpoint: watch(String(repeating: "a", count: 65))))) == nil)
    }

    @Test func subtitleLinksBecomeArtistsAndAlbum() throws {
        let subtitle = #"""
        ,"subtitle":{"runs":[
        {"text":"Single"},{"text":" • "},
        {"text":"Ann","navigationEndpoint":\#(browse("UCa", "MUSIC_PAGE_TYPE_ARTIST"))},{"text":" & "},
        {"text":"Bob","navigationEndpoint":\#(browse("UCb", "MUSIC_PAGE_TYPE_ARTIST"))},{"text":" • "},
        {"text":"Disc","navigationEndpoint":\#(browse("MPREb_d", "MUSIC_PAGE_TYPE_ALBUM"))}]}
        """#
        guard case .track(let song) = try ItemParser.item(json(twoRow(endpoint: watch("v1"), extra: subtitle))) else {
            Issue.record("expected song")
            return
        }
        #expect(song.artists == [ItemRef(name: "Ann", browseId: "UCa"), ItemRef(name: "Bob", browseId: "UCb")])
        #expect(song.album == ItemRef(name: "Disc", browseId: "MPREb_d"))
        #expect(song.subtitle == "Single • Ann & Bob • Disc")
    }

    @Test func thumbnailOutsideTheAllowlistBecomesNil() throws {
        func thumbnail(_ url: String) -> String {
            #","thumbnailRenderer":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"\#(url)"}]}}}"#
        }
        func url(_ value: String) throws -> URL? {
            guard case .playlist(let playlist) = try ItemParser.item(json(twoRow(endpoint: browse("VL1", "MUSIC_PAGE_TYPE_PLAYLIST"), extra: thumbnail(value)))) else {
                Issue.record("expected playlist")
                return nil
            }
            return playlist.thumbnailURL
        }
        #expect(try url("https://yt3.googleusercontent.com/a=w226") == URL(string: "https://yt3.googleusercontent.com/a=w226"))
        #expect(try url("https://www.youtube.com/img/music/x.png") == nil)
        #expect(try url("http://yt3.googleusercontent.com/a") == nil)
    }

    @Test(arguments: [("ARROW_DROP_UP", ChartRank.Trend.up), ("ARROW_DROP_DOWN", .down), ("ARROW_CHART_NEUTRAL", .neutral)])
    func rankTrendFromIcon(_ icon: String, _ trend: ChartRank.Trend) throws {
        let index = #","customIndexColumn":{"musicCustomIndexColumnRenderer":{"text":{"runs":[{"text":"7"}]},"icon":{"iconType":"\#(icon)"}}}"#
        guard case .track(let song) = try ItemParser.item(json(row(endpoint: watch("v1"), extra: index))) else {
            Issue.record("expected song")
            return
        }
        #expect(song.rank == ChartRank(position: 7, trend: trend))
    }

    @Test func rankWithoutIconHasNoTrend() throws {
        let index = #","customIndexColumn":{"musicCustomIndexColumnRenderer":{"text":{"runs":[{"text":"3"}]}}}"#
        guard case .track(let song) = try ItemParser.item(json(row(endpoint: watch("v1"), extra: index))) else {
            Issue.record("expected song")
            return
        }
        #expect(song.rank == ChartRank(position: 3, trend: nil))
    }

    @Test func navigationButtonBecomesALink() throws {
        let button = #"{"musicNavigationButtonRenderer":{"buttonText":{"runs":[{"text":"Chill"}]},"clickCommand":{"browseEndpoint":{"browseId":"FEmusic_moods_and_genres_category","params":"p1"}}}}"#
        #expect(try ItemParser.item(json(button)) == .link(NavigationLink(title: "Chill", target: BrowseTarget(browseId: "FEmusic_moods_and_genres_category", params: "p1"))))
        let colored = button.replacingOccurrences(of: #""clickCommand""#, with: #""solid":{"leftStripeColor":4288988671},"clickCommand""#)
        #expect(try ItemParser.item(json(colored)) == .link(NavigationLink(title: "Chill", target: BrowseTarget(browseId: "FEmusic_moods_and_genres_category", params: "p1"), stripeColor: 4288988671)))
    }

    @Test func playAllButtonIsNotAMoreTarget() throws {
        let shelf = #"""
        {"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"T"}]},
        "moreContentButton":{"buttonRenderer":{"navigationEndpoint":\#(watch("v1"))}}}},
        "contents":[\#(twoRow(endpoint: watch("v1")))]}}
        """#
        #expect(try ItemParser.section(json(shelf))?.more == nil)
    }

    @Test func titleRunEndpointIsTheMoreFallback() throws {
        let shelf = #"""
        {"musicCarouselShelfRenderer":{"header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"T","navigationEndpoint":{"browseEndpoint":{"browseId":"FEx","params":"p"}}}]}}},
        "contents":[\#(twoRow(endpoint: watch("v1")))]}}
        """#
        #expect(try ItemParser.section(json(shelf))?.more == BrowseTarget(browseId: "FEx", params: "p"))
    }

    @Test func shelfWhoseItemsAllDropIsDropped() throws {
        let shelf = #"{"musicCarouselShelfRenderer":{"contents":[\#(twoRow(endpoint: browse("X", "MUSIC_PAGE_TYPE_USER_CHANNEL")))]}}"#
        #expect(try ItemParser.section(json(shelf)) == nil)
    }
}
