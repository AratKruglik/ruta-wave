import Catalog

extension BrowseTarget {
    static let moodCategoryId = "FEmusic_moods_and_genres_category"

    static let libraryPodcasts = BrowseTarget(browseId: "FEmusic_library_non_music_audio_list")

    static func moodCategory(params: String) -> BrowseTarget {
        BrowseTarget(browseId: moodCategoryId, params: params)
    }
}

extension Route {
    init(target: BrowseTarget) {
        let id = target.browseId
        if id == BrowseTarget.moodCategoryId, let params = target.params {
            self = .explore(.mood(params: params))
            return
        }
        switch id {
        case BrowseTarget.newReleases.browseId: self = .explore(.newReleases)
        case BrowseTarget.charts.browseId: self = .explore(.charts)
        case BrowseTarget.moodsAndGenres.browseId: self = .explore(.moods)
        case _ where id.hasPrefix("VL"): self = .playlist(browseId: id)
        case _ where id.hasPrefix("MPSP"): self = .podcast(browseId: id)
        case _ where id.hasPrefix("MPREb"): self = .album(browseId: id, params: target.params)
        // "Live performances" and "Playlists by …" Show all carry params and are browse pages, not the artist page.
        case _ where id.hasPrefix("UC") && target.params == nil: self = .artist(channelId: id)
        default: self = .more(browseId: id, params: target.params)
        }
    }
}

extension MusicItem {
    /// Nil when a click plays the item: songs, videos, episodes and radio cards (`RD…`, which have no page).
    var route: Route? {
        switch self {
        case .track: nil
        case .album(let album): .album(browseId: album.browseId, params: album.params)
        case .artist(let artist): .artist(channelId: artist.browseId)
        case .playlist(let playlist): playlist.browseId.hasPrefix("VL") ? .playlist(browseId: playlist.browseId) : nil
        case .link(let link): Route(target: link.target)
        case .podcast(let podcast): .podcast(browseId: podcast.browseId)
        case .episode: nil
        }
    }

    /// Unique per item kind; two items can still share one inside a shelf, so views add the offset.
    var id: String {
        switch self {
        case .track(let song): song.videoId.rawValue
        case .album(let album): album.browseId
        case .artist(let artist): artist.browseId
        case .playlist(let playlist): playlist.browseId
        case .link(let link): link.target.browseId + (link.target.params ?? "")
        case .podcast(let podcast): podcast.browseId
        case .episode(let episode): episode.videoId.rawValue
        }
    }
}

enum ExploreTile {
    static func symbol(for browseId: String) -> String? {
        switch browseId {
        case BrowseTarget.newReleases.browseId: "music.note.list"
        case BrowseTarget.charts.browseId: "chart.line.uptrend.xyaxis"
        case BrowseTarget.moodsAndGenres.browseId: "face.smiling"
        default: nil
        }
    }
}

extension Shelf {
    private var links: [NavigationLink] {
        items.compactMap { if case .link(let link) = $0 { link } else { nil } }
    }

    private var isAllLinks: Bool { !items.isEmpty && links.count == items.count }

    /// Keyed on the targets, never on a localized title.
    var isExploreTiles: Bool {
        isAllLinks && links.allSatisfy { ExploreTile.symbol(for: $0.target.browseId) != nil }
    }

    var isLinkGrid: Bool { isAllLinks && !isExploreTiles }

    /// A channel's latest-episodes "More" page (`UC…` + params) was never captured, so it is not offered.
    var hidingUncapturedMore: Shelf {
        guard let more, more.browseId.hasPrefix("UC"), more.params != nil, !items.isEmpty,
            items.allSatisfy({ if case .episode = $0 { true } else { false } })
        else { return self }
        return Shelf(title: title, strapline: strapline, more: nil, layout: layout, items: items)
    }
}
