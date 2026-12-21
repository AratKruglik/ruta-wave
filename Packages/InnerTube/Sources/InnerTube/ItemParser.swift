import Foundation
import Catalog
import SharedKernel

enum ItemParser {
    private enum Destination {
        case song(videoId: VideoID, playlistId: PlaylistID?, isVideo: Bool)
        case album(browseId: String, params: String?)
        case artist(String)
        case playlist(String)
        case podcast(String)
        case episode(VideoID)
    }

    static func item(_ block: JSONValue) -> MusicItem? {
        if let renderer = block["musicTwoRowItemRenderer"] { return twoRow(renderer) }
        if let renderer = block["musicResponsiveListItemRenderer"] { return listRow(renderer) }
        if let renderer = block["musicNavigationButtonRenderer"] { return link(renderer) }
        if let renderer = block["musicMultiRowListItemRenderer"] { return multiRow(renderer) }
        return nil
    }

    /// A library list holds music only: an episode would play, but it is not a song to like or queue.
    static func libraryItem(_ block: JSONValue) -> MusicItem? {
        let parsed = item(block)
        if case .episode? = parsed { return nil }
        // "New episodes" is an auto-playlist of episode rows only, which a playlist page drops: it would open empty.
        if case .playlist(let playlist)? = parsed, playlist.browseId == "VLRDPN" { return nil }
        return parsed
    }

    /// A subscribed podcast channel row. User channels are skipped everywhere else (profiles of private individuals).
    static func channel(_ block: JSONValue) -> Artist? {
        guard let renderer = block["musicResponsiveListItemRenderer"],
              let browse = renderer["navigationEndpoint"]?["browseEndpoint"], pageType(browse) == "MUSIC_PAGE_TYPE_USER_CHANNEL",
              let browseId = browse["browseId"]?.string, browseId.hasPrefix("UC"), ChannelID(browseId) != nil
        else { return nil }
        let columns = (renderer["flexColumns"]?.array ?? []).compactMap { $0["musicResponsiveListItemFlexColumnRenderer"]?["text"] }
        guard let name = columns.first.flatMap(text) else { return nil }
        let subtitle = columns.dropFirst().compactMap(text).joined(separator: " • ")
        return Artist(
            browseId: browseId, name: name, subtitle: subtitle.isEmpty ? nil : subtitle,
            thumbnailURL: thumbnail(renderer["thumbnail"]).flatMap(lastThumbnailURL))
    }

    static func episode(_ block: JSONValue) -> Episode? {
        guard case .episode(let episode)? = item(block) else { return nil }
        return episode
    }

    static func song(_ block: JSONValue) -> Track? {
        guard case .track(let song)? = item(block) else { return nil }
        return song
    }

    static func playlistRow(_ block: JSONValue) -> Track? {
        guard var song = song(block) else { return nil }
        if let setVideoId = block["musicResponsiveListItemRenderer"]?["playlistItemData"]?["playlistSetVideoId"]?.string {
            song = song.withPlaylistSetVideoId(setVideoId)
        }
        return song
    }

    static func section(_ block: JSONValue) -> Shelf? {
        let shelf: Shelf
        if let renderer = block["musicCarouselShelfRenderer"] {
            let contents = renderer["contents"]?.array ?? []
            let header = renderer["header"]?["musicCarouselShelfBasicHeaderRenderer"]
            shelf = makeShelf(
                title: header?["title"], strapline: header?["strapline"], moreCandidates: moreCandidates(header),
                layout: contents.first?["musicResponsiveListItemRenderer"] != nil ? .rows : .cards, contents: contents)
        } else if let renderer = block["gridRenderer"] {
            shelf = makeShelf(
                title: renderer["header"]?["gridHeaderRenderer"]?["title"], strapline: nil, moreCandidates: [],
                layout: .grid, contents: renderer["items"]?.array ?? [])
        } else if let renderer = block["musicShelfRenderer"] {
            shelf = makeShelf(
                title: renderer["title"], strapline: nil,
                moreCandidates: [renderer["bottomEndpoint"], renderer["title"]?["runs"]?[0]?["navigationEndpoint"]],
                layout: .list, contents: renderer["contents"]?.array ?? [])
        } else {
            return nil
        }
        guard !shelf.items.isEmpty else {
            parserLog.notice("Skipped shelf without supported items")
            return nil
        }
        return shelf
    }

    /// An artist, album or playlist from a search card's `onTap`, or any other item that has no row renderer.
    static func card(_ renderer: JSONValue) -> MusicItem? {
        build(
            destination: destination(renderer["onTap"]), title: renderer["title"].flatMap(text),
            subtitleRuns: renderer["subtitle"]?["runs"]?.array ?? [],
            thumbnail: thumbnail(renderer["thumbnail"]), renderer: renderer,
            subscribe: renderer["buttons"]?.array?.lazy.compactMap { $0["subscribeButtonRenderer"] }.first)
    }

    /// A cover sits in a `musicThumbnailRenderer`, or a `croppedSquareThumbnailRenderer` on generated mixes.
    static func thumbnail(_ container: JSONValue?) -> JSONValue? {
        container?["musicThumbnailRenderer"]?["thumbnail"] ?? container?["croppedSquareThumbnailRenderer"]?["thumbnail"]
    }

    static func chips(_ chipCloud: JSONValue?) -> [Chip] {
        (chipCloud?["chips"]?.array ?? []).compactMap { block in
            guard let chip = block["chipCloudChipRenderer"], let title = chip["text"].flatMap(text) else { return nil }
            let endpoint = chip["navigationEndpoint"]
            return Chip(
                title: title,
                target: endpoint?["browseEndpoint"].flatMap(browseTarget),
                searchParams: endpoint?["searchEndpoint"]?["params"]?.string,
                isSelected: chip["isSelected"]?.bool ?? false,
                watchTarget: endpoint?["queueUpdateCommand"]?["fetchContentsCommand"].flatMap(watchTarget))
        }
    }

    /// Reads a `watchEndpoint` or a `watchPlaylistEndpoint` held by `parent`, or by the endpoint itself.
    static func watchTarget(_ parent: JSONValue) -> WatchTarget? {
        guard let endpoint = parent["watchEndpoint"] ?? parent["watchPlaylistEndpoint"] else { return nil }
        let target = WatchTarget(
            videoId: endpoint["videoId"]?.string.flatMap(VideoID.init), playlistId: endpoint["playlistId"]?.string.flatMap(PlaylistID.init),
            params: endpoint["params"]?.string)
        return target.videoId == nil && target.playlistId == nil ? nil : target
    }

    /// A row of the Up next queue (`playlistPanelVideoRenderer`).
    static func queueItem(_ renderer: JSONValue) -> Track? {
        guard renderer["unplayableText"] == nil, let title = renderer["title"].flatMap(text), case .song(let videoId, let playlistId, let isVideo)? = destination(renderer["navigationEndpoint"])
        else { return nil }
        let byline = renderer["longBylineText"]
        let (artists, album) = refs(byline?["runs"]?.array ?? [])
        return Track(
            videoId: videoId, playlistId: playlistId, title: title, subtitle: byline.flatMap(text), artists: artists, album: album,
            duration: renderer["lengthText"]?["runs"]?.array.flatMap(duration), thumbnailURL: renderer["thumbnail"].flatMap(lastThumbnailURL),
            isExplicit: isExplicit(renderer), isVideo: isVideo)
    }

    static func browseTarget(_ endpoint: JSONValue) -> BrowseTarget? {
        guard let browseId = endpoint["browseId"]?.string, !browseId.isEmpty else { return nil }
        return BrowseTarget(browseId: browseId, params: endpoint["params"]?.string)
    }

    private static func makeShelf(
        title: JSONValue?, strapline: JSONValue?, moreCandidates: [JSONValue?], layout: Shelf.Layout, contents: [JSONValue]
    ) -> Shelf {
        Shelf(
            title: title.flatMap(text),
            strapline: strapline.flatMap(text),
            more: moreCandidates.lazy.compactMap { $0?["browseEndpoint"].flatMap(browseTarget) }.first,
            layout: layout,
            items: parseBlocks(contents, item))
    }

    // "Play all" buttons carry a watch endpoint and are not a More target.
    private static func moreCandidates(_ header: JSONValue?) -> [JSONValue?] {
        [
            header?["moreContentButton"]?["buttonRenderer"]?["navigationEndpoint"],
            header?["title"]?["runs"]?[0]?["navigationEndpoint"],
        ]
    }

    private static func twoRow(_ renderer: JSONValue) -> MusicItem? {
        let endpoint = renderer["navigationEndpoint"] ?? renderer["title"]?["runs"]?[0]?["navigationEndpoint"]
        let overlay = renderer["thumbnailOverlay"]?["musicItemThumbnailOverlayRenderer"]?["content"]?["musicPlayButtonRenderer"]?["playNavigationEndpoint"]
        // A signed-in mix card has an empty overlay: its own endpoint is the play target.
        let playTarget = overlay.flatMap(watchTarget) ?? endpoint.flatMap { $0["watchPlaylistEndpoint"] == nil ? nil : watchTarget($0) }
        return build(
            destination: destination(endpoint), title: renderer["title"].flatMap(text),
            subtitleRuns: renderer["subtitle"]?["runs"]?.array ?? [],
            thumbnail: thumbnail(renderer["thumbnailRenderer"]), renderer: renderer,
            playTarget: playTarget)
    }

    private static func listRow(_ renderer: JSONValue) -> MusicItem? {
        let columns = (renderer["flexColumns"]?.array ?? []).compactMap { $0["musicResponsiveListItemFlexColumnRenderer"]?["text"] }
        // Only the item's own endpoints decide its kind. Menus hold unrelated artist and album endpoints.
        let own = renderer["navigationEndpoint"]
            ?? columns.first?["runs"]?[0]?["navigationEndpoint"]
            ?? renderer["overlay"]?["musicItemThumbnailOverlayRenderer"]?["content"]?["musicPlayButtonRenderer"]?["playNavigationEndpoint"]
        let destination: Destination?
        if let own {
            destination = Self.destination(own)
        } else {
            destination = renderer["playlistItemData"]?["videoId"]?.string.flatMap(VideoID.init).map { .song(videoId: $0, playlistId: nil, isVideo: false) }
        }
        let details = columns.dropFirst()
        let fixed = (renderer["fixedColumns"]?.array ?? []).flatMap {
            $0["musicResponsiveListItemFixedColumnRenderer"]?["text"]?["runs"]?.array ?? []
        }
        return build(
            destination: destination, title: columns.first.flatMap(text),
            subtitleRuns: details.flatMap { $0["runs"]?.array ?? [] },
            subtitle: details.compactMap(text).joined(separator: " • "), durationRuns: fixed,
            thumbnail: thumbnail(renderer["thumbnail"]), renderer: renderer)
    }

    // A show-page episode row: the whole row taps to play, and its title run opens the episode page, which the app has no screen for.
    private static func multiRow(_ renderer: JSONValue) -> MusicItem? {
        build(
            destination: destination(renderer["onTap"] ?? renderer["title"]?["runs"]?[0]?["navigationEndpoint"]),
            title: renderer["title"].flatMap(text), subtitleRuns: renderer["subtitle"]?["runs"]?.array ?? [],
            thumbnail: thumbnail(renderer["thumbnail"]), renderer: renderer)
    }

    private static func link(_ renderer: JSONValue) -> MusicItem? {
        guard let title = renderer["buttonText"].flatMap(text),
              let target = renderer["clickCommand"]?["browseEndpoint"].flatMap(browseTarget)
        else { return nil }
        let stripe = renderer["solid"]?["leftStripeColor"]?.double.flatMap { UInt32(exactly: $0) }
        return .link(NavigationLink(title: title, target: target, stripeColor: stripe))
    }

    private static func rating(_ renderer: JSONValue) -> Rating? {
        let status = renderer["menu"]?["menuRenderer"]?["topLevelButtons"]?.array?.lazy
            .compactMap { $0["likeButtonRenderer"]?["likeStatus"]?.string }.first
        return rating(likeStatus: status)
    }

    static func rating(likeStatus: String?) -> Rating? {
        switch likeStatus {
        case "LIKE": return .like
        case "DISLIKE": return .dislike
        case "INDIFFERENT": return .indifferent
        default: return nil
        }
    }

    private static func build(
        destination: Destination?, title: String?, subtitleRuns: [JSONValue], subtitle: String? = nil,
        durationRuns: [JSONValue] = [], thumbnail: JSONValue?, renderer: JSONValue, playTarget: WatchTarget? = nil,
        subscribe: JSONValue? = nil
    ) -> MusicItem? {
        guard let destination, let title else { return nil }
        let subtitle = (subtitle ?? text(.object(["runs": .array(subtitleRuns)]))).flatMap { $0.isEmpty ? nil : $0 }
        let (artists, album) = refs(subtitleRuns)
        let url = thumbnail.flatMap(lastThumbnailURL)
        let isExplicit = isExplicit(renderer)
        let rank = rank(renderer)
        switch destination {
        case .song(let videoId, let playlistId, let isVideo):
            return .track(Track(
                videoId: videoId, playlistId: playlistId, title: title, subtitle: subtitle, artists: artists, album: album,
                duration: duration(subtitleRuns + durationRuns), thumbnailURL: url, isExplicit: isExplicit, isVideo: isVideo, rank: rank,
                isAvailable: renderer["musicItemRendererDisplayPolicy"]?.string != "MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT",
                rating: rating(renderer)))
        case .album(let browseId, let params):
            return .album(Album(
                browseId: browseId, title: title, subtitle: subtitle, artists: artists, thumbnailURL: url, isExplicit: isExplicit,
                playTarget: playTarget, params: params))
        case .artist(let browseId):
            return .artist(Artist(browseId: browseId, name: title, subtitle: subtitle, thumbnailURL: url, rank: rank,
                isSubscribed: subscribe?["subscribed"]?.bool, channelId: subscribe?["channelId"]?.string.flatMap(ChannelID.init)))
        case .playlist(let browseId):
            return .playlist(Playlist(browseId: browseId, title: title, subtitle: subtitle, thumbnailURL: url, playTarget: playTarget))
        case .podcast(let browseId):
            return .podcast(Podcast(browseId: browseId, title: title, subtitle: subtitle, thumbnailURL: url, playTarget: playTarget))
        case .episode(let videoId):
            let progress = renderer["playbackProgress"]?["musicPlaybackProgressRenderer"]
            return .episode(Episode(
                videoId: videoId, title: title, subtitle: subtitle, podcast: podcastRef(subtitleRuns),
                description: renderer["description"].flatMap(text).flatMap { $0.isEmpty ? nil : $0 },
                durationText: progress?["durationText"].flatMap(text)?.trimmingCharacters(in: separators).nilIfEmpty,
                thumbnailURL: url,
                playedPercent: progress?["playbackProgressPercentage"]?.double.map { Int(min(max($0, 0), 100)) },
                isAvailable: renderer["musicItemRendererDisplayPolicy"]?.string != "MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT"))
        }
    }

    private static func destination(_ endpoint: JSONValue?) -> Destination? {
        if let browse = endpoint?["browseEndpoint"], let browseId = browse["browseId"]?.string, !browseId.isEmpty {
            switch pageType(browse) {
            case "MUSIC_PAGE_TYPE_ALBUM": return .album(browseId: browseId, params: browse["params"]?.string)
            case "MUSIC_PAGE_TYPE_ARTIST": return .artist(browseId)
            // A library artist (`MPLA` + channel id) opens the public artist page.
            case "MUSIC_PAGE_TYPE_LIBRARY_ARTIST" where browseId.hasPrefix("MPLAUC"): return .artist(String(browseId.dropFirst(4)))
            case "MUSIC_PAGE_TYPE_PLAYLIST": return .playlist(browseId)
            case "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE": return .podcast(browseId)
            case "MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE": return Episode.videoId(fromBrowseId: browseId).map { .episode($0) }
            default: return nil
            }
        }
        if let watch = endpoint?["watchEndpoint"], let videoId = watch["videoId"]?.string.flatMap(VideoID.init) {
            let type = watch["watchEndpointMusicSupportedConfigs"]?["watchEndpointMusicConfig"]?["musicVideoType"]?.string
            let playlistId = watch["playlistId"]?.string.flatMap(PlaylistID.init)
            switch type {
            case nil, "MUSIC_VIDEO_TYPE_ATV", "MUSIC_VIDEO_TYPE_OFFICIAL_SOURCE_MUSIC":
                return .song(videoId: videoId, playlistId: playlistId, isVideo: false)
            case "MUSIC_VIDEO_TYPE_OMV", "MUSIC_VIDEO_TYPE_UGC":
                return .song(videoId: videoId, playlistId: playlistId, isVideo: true)
            case "MUSIC_VIDEO_TYPE_PODCAST_EPISODE": return .episode(videoId)
            default: return nil
            }
        }
        if let playlistId = endpoint?["watchPlaylistEndpoint"]?["playlistId"]?.string, !playlistId.isEmpty {
            return .playlist(playlistId)
        }
        return nil
    }

    static func pageType(_ browse: JSONValue) -> String? {
        browse["browseEndpointContextSupportedConfigs"]?["browseEndpointContextMusicConfig"]?["pageType"]?.string
    }

    static func refs(_ runs: [JSONValue]) -> (artists: [ItemRef], album: ItemRef?) {
        var artists: [ItemRef] = []
        var album: ItemRef?
        for run in runs {
            guard let browse = run["navigationEndpoint"]?["browseEndpoint"], let name = run["text"]?.string,
                  let browseId = browse["browseId"]?.string
            else { continue }
            switch pageType(browse) {
            case "MUSIC_PAGE_TYPE_ARTIST": artists.append(ItemRef(name: name, browseId: browseId))
            // A video's or episode's uploader; a `UC…` channel opens as an artist-shaped page (#230).
            case "MUSIC_PAGE_TYPE_USER_CHANNEL" where browseId.hasPrefix("UC"): artists.append(ItemRef(name: name, browseId: browseId))
            case "MUSIC_PAGE_TYPE_ALBUM": album = album ?? ItemRef(name: name, browseId: browseId)
            default: continue
            }
        }
        return (artists, album)
    }

    private static let separators = CharacterSet(charactersIn: " \u{2022}")

    static func podcastRef(_ runs: [JSONValue]) -> ItemRef? {
        runs.lazy.compactMap { run -> ItemRef? in
            guard let browse = run["navigationEndpoint"]?["browseEndpoint"], let name = run["text"]?.string,
                  let browseId = browse["browseId"]?.string, pageType(browse) == "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE"
            else { return nil }
            return ItemRef(name: name, browseId: browseId)
        }.first
    }

    private static func duration(_ runs: [JSONValue]) -> Duration? {
        runs.compactMap { $0["text"]?.string }.lazy.compactMap(parseDuration).last
    }

    /// "4:48" or "1:02:03". The server shows these strings, so anything else is not a duration.
    static func parseDuration(_ text: String) -> Duration? {
        guard text.wholeMatch(of: /\d{1,4}(:\d{2}){1,2}/) != nil else { return nil }
        let seconds = text.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
        return .seconds(seconds)
    }

    static func isExplicit(_ renderer: JSONValue) -> Bool {
        ["badges", "subtitleBadges"].contains { key in
            (renderer[key]?.array ?? []).contains {
                $0["musicInlineBadgeRenderer"]?["icon"]?["iconType"]?.string == "MUSIC_EXPLICIT_BADGE"
            }
        }
    }

    private static func rank(_ renderer: JSONValue) -> ChartRank? {
        guard let column = renderer["customIndexColumn"]?["musicCustomIndexColumnRenderer"],
              let position = column["text"].flatMap(text).flatMap(Int.init)
        else { return nil }
        let trend: ChartRank.Trend? = switch column["icon"]?["iconType"]?.string {
        case "ARROW_DROP_UP": .up
        case "ARROW_DROP_DOWN": .down
        case "ARROW_CHART_NEUTRAL": .neutral
        default: nil
        }
        return ChartRank(position: position, trend: trend)
    }
}

extension String {
    fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}
