#if DEBUG
import AppSettings
import Auth
import Catalog
import Foundation
import Library
import Lyrics
import Observation
import Playback
import SharedKernel

@MainActor @Observable
final class PreviewPlayer: PlayerPort {
    var song: SongInfo? = PreviewFixtures.song
    var elapsed: TimeInterval = 67
    var isPaused = false
    var isReady = true
    var isBuffering = false
    var isAd = false
    var volume = 0.6
    var isMuted = false
    var like = LikeStatus.indifferent
    var repeatMode = RepeatMode.off
    var isShuffled = false
    var queue: [QueueEntry] = []
    /// UI tests that watch what a row plays; previews and the other tests keep `send` a no-op.
    var appliesCommands = false

    func send(_ command: PlayerCommand) {
        guard appliesCommands else { return }
        switch command {
        case .load(let videoId, _):
            play(PreviewFixtures.songs.first { $0.videoId == videoId })
        case .playQueueItem(let index):
            queue = queue.enumerated().map { offset, entry in
                QueueEntry(
                    videoId: entry.videoId, title: entry.title, artist: entry.artist, artworkURL: nil, duration: entry.duration,
                    isCurrent: offset == index, playlistSetVideoId: entry.playlistSetVideoId)
            }
            play(PreviewFixtures.songs.first { $0.videoId == queue[index].videoId })
        default: break
        }
    }

    private func play(_ track: Track?) {
        guard let track else { return }
        song = SongInfo(
            videoId: track.videoId, title: track.title, artist: "Test Artist", duration: 200,
            url: URL(string: "https://music.youtube.com/watch?v=\(track.videoId.rawValue)")!)
    }

    func seedQueue(_ tracks: [Track]) {
        queue = tracks.enumerated().map {
            QueueEntry(videoId: $1.videoId, title: $1.title, artist: "Test Artist", artworkURL: nil, duration: 200, isCurrent: $0 == 0)
        }
        appliesCommands = true
        isPaused = true  // The playing glyph's endless animation keeps XCUITest from ever seeing the app idle.
    }
    func events() -> AsyncStream<PlaybackEvent> { AsyncStream { $0.finish() } }
}

@MainActor
enum PreviewFixtures {
    static let song = SongInfo(
        videoId: "preview0001", title: "A Very Long Track Title That Must Truncate In The Player Bar",
        artist: "Test Artist", album: "Test Album", duration: 227, elapsed: 67,
        url: URL(string: "https://music.youtube.com/watch?v=preview0001")!)

    static let playlists = [
        Playlist(browseId: "VLLM", title: "Liked music"),
        Playlist(browseId: "VLPL1", title: "Test Playlist 1", subtitle: "Test Owner"),
        Playlist(browseId: "VLPL2", title: "Test Playlist 2", subtitle: "Test Owner"),
    ]

    static let account = AccountInfo(name: "Test User", handle: "@testhandle", avatarURL: nil)

    static let preferences = Preferences(defaults: UserDefaults(suiteName: "RutawavePreview") ?? .standard)

    static func nowPlaying(_ player: PreviewPlayer = PreviewPlayer(), signedIn: Bool = true) -> NowPlayingModel {
        NowPlayingModel(
            player: player, toasts: ToastCenter(), preferences: preferences,
            isSignedIn: { signedIn }, client: nil)
    }

    static func trackTabs() -> TrackTabsModel {
        TrackTabsModel(loader: trackTabsLoader())
    }

    static func trackTabsLoader() -> TrackTabsLoader {
        let shelves = shelves
        return TrackTabsLoader(
                lyrics: { _ in Lyrics(text: "First line\nSecond line\n\nChorus line", source: "Source: LyricFind") },
                timedLyrics: { _ in
                    TimedLyrics(
                        lines: (0..<8).map { TimedLyrics.Line(text: "Preview lyric line \($0 + 1)", start: Double($0) * 10 + 60) },
                        source: "Source: Musixmatch")
                },
                related: { _ in
                    BrowsePage(
                        title: nil, chips: [], shelves: Page(items: shelves, continuation: nil),
                        about: DescriptionShelf(title: "About the artist", text: String(repeating: "A long biography sentence. ", count: 12)))
                })
    }

    static func details(for song: SongInfo = song) -> TrackDetails {
        TrackDetails(
            videoId: song.videoId, artists: [ItemRef(name: "Test Artist", browseId: "UCpreview")],
            album: ItemRef(name: "Test Album", browseId: "MPREbpreview"), isVideo: false,
            lyricsBrowseId: "MPLYtpreview", relatedBrowseId: "MPTRtpreview")
    }

    static let secondArtist = ItemRef(name: "Second Artist", browseId: "UCpreview2")

    static let songs: [Track] = (1...8).map { index in
        Track(
            videoId: VideoID("preview\(index)")!, title: "Track \(index) With A Fairly Long Name",
            artists: [ItemRef(name: "Test Artist", browseId: "UCpreview")] + (index == 2 ? [secondArtist] : []),
            album: ItemRef(name: "Test Album", browseId: "MPREbpreview"), duration: .seconds(190 + index), isExplicit: index % 3 == 0,
            rank: ChartRank(position: index, trend: [.up, .down, .neutral, nil][index % 4]))
    }

    static let cardItems: [MusicItem] = [
        .album(Album(browseId: "MPREb1", title: "Test Album", subtitle: "Album • Test Artist", playTarget: WatchTarget(playlistId: "OLAK1"))),
        .playlist(Playlist(browseId: "RDCLAK1", title: "Test Mix", subtitle: "Mix", playTarget: WatchTarget(playlistId: "RDCLAK1"))),
        .artist(Artist(browseId: "UC1", name: "Test Artist", subtitle: "1.2M subscribers")),
        .track(Track(videoId: "video1", title: "Test Video", subtitle: "Video • Test Artist & Second Artist", artists: [ItemRef(name: "Test Artist", browseId: "UCpreview"), secondArtist], isVideo: true)),
    ]

    static let episodes: [Episode] = (1...5).map { index in
        Episode(
            videoId: VideoID("episode\(index)")!, title: "Episode \(index) With A Fairly Long Title", subtitle: "Nov \(index) • Test Show",
            description: "A long episode description sentence that wraps past the second line of the row. A long episode description sentence.",
            durationText: "\(index * 20) min", playedPercent: [nil, 40, 100, nil, nil][index - 1], isAvailable: index != 4)
    }

    static let podcasts: [Podcast] = (1...6).map { Podcast(browseId: "MPSPPLpreview\($0)", title: "Test Show \($0)", subtitle: "Test Host") }

    static let shelves: [Shelf] = [
        Shelf(
            title: nil, layout: .grid,
            items: [
                .link(NavigationLink(title: "New releases", target: .newReleases)),
                .link(NavigationLink(title: "Charts", target: .charts)),
                .link(NavigationLink(title: "Moods & genres", target: .moodsAndGenres)),
            ]),
        Shelf(title: "Quick picks", strapline: "START RADIO FROM A SONG", layout: .rows, items: songs.map(MusicItem.track)),
        Shelf(title: "Mixed for you", strapline: "TEST USER", more: BrowseTarget(browseId: "FEmusic_mixed_for_you"), layout: .cards, items: cardItems + cardItems + cardItems),
        Shelf(title: "Moods & genres", layout: .grid, items: [
            .link(NavigationLink(title: "Chill", target: .moodCategory(params: "p1"), stripeColor: 4288988671)),
            .link(NavigationLink(title: "Commute", target: .moodCategory(params: "p2"), stripeColor: 4294951424)),
            .link(NavigationLink(title: "Energize", target: .moodCategory(params: "p3"))),
        ]),
        Shelf(title: "Top songs", layout: .list, items: songs.map(MusicItem.track)),
    ]

    static let chips = [Chip(title: "Relax"), Chip(title: "Workout", isSelected: true), Chip(title: "Focus"), Chip(title: "Commute")]

    enum BrowseVariant { case signedIn, guest, loading, failing, empty }

    static func browseModel(_ variant: BrowseVariant) -> BrowseModel {
        BrowseModel(source: .home(chipParams: nil), loader: browseLoader(variant), preferences: preferences)
    }

    static func browseLoader(_ variant: BrowseVariant) -> BrowseLoader {
        let items = switch variant {
        case .signedIn: shelves
        case .guest: Array(shelves.dropFirst())
        default: [Shelf]()
        }
        let pageChips = items.isEmpty ? [] : chips
        return BrowseLoader(
            page: { _ in
                if variant == .loading { try await Task.sleep(for: .seconds(3600)) }
                if variant == .failing { throw PreviewFailure.unreadable }
                return ChartsPage(
                    page: BrowsePage(title: nil, chips: pageChips, shelves: Page(items: items, continuation: nil)),
                    countries: [], selectedCountry: nil)
            },
            more: { _ in Page(items: [], continuation: nil) })
    }

    enum EntityVariant { case album, artist, channel, playlist, podcast, ownPlaylist, guest, loading, notAvailable, partialError }

    static func entityModel(_ variant: EntityVariant) -> EntityModel {
        let kind: EntityModel.Kind = switch variant {
        case .album: .album(BrowseTarget(browseId: "MPREb1"))
        case .artist: .artist(browseId: "UCpreview")
        case .channel: .artist(browseId: "UCpreviewChannel")
        case .podcast: .podcast(browseId: "MPSPPLpreview")
        default: .playlist(browseId: "VLPL1")
        }
        let isGuest = variant == .guest
        return EntityModel(
            kind: kind, loader: entityLoader(variant), isSignedIn: { !isGuest }, toasts: ToastCenter())
    }

    static func entityLoader(_ variant: EntityVariant) -> EntityLoader {
        let tracks = songs.enumerated().map { index, song in
            index == 2 ? Track(videoId: song.videoId, title: song.title, artists: song.artists, album: song.album, duration: song.duration, isAvailable: false) : song
        }
        let cards = cardItems
        let episodeRows = episodes
        let shows = podcasts
        let header = PageHeader(
            title: "Test Playlist With A Fairly Long Title", subtitle: "Playlist • 2026", secondSubtitle: "8 songs • 31 minutes",
            description: String(repeating: "A long description sentence. ", count: 12),
            artists: [ItemRef(name: "Test Owner", browseId: "UCpreview")], play: WatchTarget(playlistId: "PL1"))
        let isOwned = variant == .ownPlaylist
        let isPartial = variant == .partialError
        return EntityLoader(
            album: { _ in
                AlbumPage(
                    header: header, type: "Album", year: "1997", audioPlaylistId: "OLAK1",
                    tracks: tracks.enumerated().map { AlbumTrack(number: $0 + 1, track: $1) },
                    shelves: [Shelf(title: "Other versions", layout: .cards, items: cards)])
            },
            artist: { id in
                if id == "UCpreview2" {
                    return ArtistPage(
                        name: "Second Artist", thumbnailURL: nil, subscriberCountText: "34K subscribers", isSubscribed: false,
                        channelId: "UCpreview2", shuffle: nil, radio: nil, shelves: [], description: nil, viewCountText: nil)
                }
                if variant == .channel {
                    return ArtistPage(
                        name: "Test Channel", thumbnailURL: nil, subscriberCountText: "12K subscribers", isSubscribed: false,
                        channelId: "UCpreviewChannel", shuffle: nil, radio: nil,
                        shelves: [
                            Shelf(
                                title: "Latest episodes", more: BrowseTarget(browseId: "UCpreviewChannel", params: "p"), layout: .cards,
                                items: episodeRows.map(MusicItem.episode)),
                            Shelf(title: "Podcasts", layout: .cards, items: shows.map(MusicItem.podcast)),
                        ],
                        description: nil, viewCountText: nil)
                }
                return ArtistPage(
                    name: "Test Artist", thumbnailURL: nil, subscriberCountText: "1.2M subscribers", isSubscribed: false,
                    channelId: "UCpreview", shuffle: WatchTarget(playlistId: "RDshuffle"), radio: WatchTarget(playlistId: "RDradio"),
                    shelves: [
                        Shelf(title: "Top songs", more: BrowseTarget(browseId: "VLOLAK1"), layout: .list, items: tracks.prefix(5).map(MusicItem.track)),
                        Shelf(title: "Albums", more: BrowseTarget(browseId: "UCpreview", params: "p"), layout: .cards, items: cards),
                    ],
                    description: String(repeating: "A long description sentence. ", count: 12), viewCountText: "12,345,678 views")
            },
            playlist: { _ in
                switch variant {
                case .loading: try await Task.sleep(for: .seconds(3600))
                case .notAvailable: throw PreviewFailure.notAvailable
                default: break
                }
                return PlaylistPage(
                    header: header, tracks: Page(items: tracks, continuation: isPartial ? "t1" : nil), sectionsContinuation: "s1",
                    isOwned: isOwned)
            },
            podcast: { _ in
                PodcastPage(
                    header: PageHeader(
                        title: "Test Podcast With A Fairly Long Title", subtitle: "Podcast", description: "A long podcast description sentence.",
                        artists: [ItemRef(name: "Test Owner", browseId: nil)]),
                    playlistId: "PLpreview", episodes: Page(items: episodeRows, continuation: nil))
            },
            moreEpisodes: { _ in throw PreviewFailure.unreadable },
            moreTracks: { _ in throw PreviewFailure.unreadable },
            sections: { _ in
                Page(items: [Shelf(title: "Suggestions", layout: .list, items: tracks.suffix(3).map(MusicItem.track))], continuation: nil)
            },
            save: { _, _ in }, subscribe: { _, _ in }, edit: { _, _ in [] })
    }

    enum SearchVariant { case all, filtered, loading, empty, failing }

    static let searchChips = [
        Chip(title: "Songs", searchParams: "EgWKAQIIAWoK"),
        Chip(title: "Videos", searchParams: "EgWKAQIQAWoK"),
        Chip(title: "Albums", searchParams: "EgWKAQIYAWoK"),
        Chip(title: "Artists", searchParams: "EgWKAQIgAWoK"),
        Chip(title: "Community playlists", searchParams: "EgeKAQQoAEABag"),
    ]

    static func searchModel(_ variant: SearchVariant) -> SearchModel {
        let filtered = variant == .filtered
        return SearchModel(
            query: "radiohead", filter: filtered ? searchChips[0].searchParams : nil, chips: variant == .loading ? searchChips : [],
            loader: searchLoader(variant), toasts: ToastCenter(), isSignedIn: { false })
    }

    static func searchLoader(_ variant: SearchVariant) -> SearchLoader {
        let filtered = variant == .filtered
        let chips = filtered
            ? searchChips.enumerated().map { Chip(title: $1.title, searchParams: $1.searchParams, isSelected: $0 == 0) }
            : searchChips
        let items = songs.prefix(6).map(MusicItem.track) + cardItems
        let filteredItems = songs.map(MusicItem.track)
        let topResult = MusicItem.artist(
            Artist(browseId: "UC1", name: "Test Artist", subtitle: "1.2M subscribers", isSubscribed: false, channelId: "UCchannel1"))
        return SearchLoader(
            suggestions: { _ in SearchSuggestions() },
            search: { _, params in
                if variant == .loading { try await Task.sleep(for: .seconds(3600)) }
                if variant == .failing { throw PreviewFailure.unreadable }
                let page = variant == .empty ? [] : (filtered || params != nil ? filteredItems : items)
                return SearchResults(
                    chips: chips, topResult: variant == .all ? topResult : nil, items: Page(items: page, continuation: nil),
                    correction: variant == .all
                        ? SearchCorrection(correctedQuery: "radiohead", originalQuery: "radioheed", originalParams: "EgIQAQ%3D%3D") : nil)
            },
            more: { _ in Page(items: [], continuation: nil) }, feedback: { _, _ in },
            subscribe: { _, _ in })
    }

    enum SearchFieldVariant { case empty, history, suggestions }

    static func searchFieldModel(_ variant: SearchFieldVariant) -> SearchFieldModel {
        let suggestions = SearchSuggestions(
            queries: variant == .suggestions ? ["radiohead", "radio ga ga", "radio"] : [],
            items: variant == .suggestions ? [cardItems[2], cardItems[0]] : [],
            history: variant == .history ? ["daft punk", "boards of canada", "burial"].map { SearchHistoryEntry(query: $0, feedbackToken: $0) } : [])
        let loader = SearchLoader(
            suggestions: { _ in suggestions }, search: { _, _ in throw PreviewFailure.unreadable },
            more: { _ in Page(items: [], continuation: nil) }, feedback: { _, _ in },
            subscribe: { _, _ in })
        let model = SearchFieldModel(
            loader: loader, isSignedIn: { true }, pageId: { nil }, toasts: ToastCenter(), sleep: { _ in })
        model.open()
        return model
    }

    enum SidebarVariant { case loaded, loading, failed, guest }

    static func sidebarModel(_ variant: SidebarVariant) -> SidebarModel {
        SidebarModel(
            loader: sidebarLoader(variant), isSignedIn: { variant != .guest }, toasts: ToastCenter())
    }

    static func sidebarLoader(_ variant: SidebarVariant) -> SidebarLoader {
        let list = playlists
        return SidebarLoader(
            playlists: {
                if variant == .loading { try await Task.sleep(for: .seconds(3600)) }
                if variant == .failed { throw PreviewFailure.unreadable }
                return list
            },
            create: { _ in "VLNEW" }, edit: { _, _ in [] }, delete: { _ in }, removeFromLibrary: { _ in }, isOwned: { _ in false })
    }

    enum LibraryVariant { case playlists, songs, albums, artists, empty, loading, failed }

    static func libraryModel(_ variant: LibraryVariant) -> LibraryModel {
        preferences.librarySection = librarySection(variant).browseId
        return LibraryModel(loader: libraryLoader(variant), preferences: preferences)
    }

    private static func librarySection(_ variant: LibraryVariant) -> BrowseTarget {
        switch variant {
        case .playlists, .loading, .failed: .likedPlaylists
        case .albums: .likedAlbums
        case .artists: .libraryArtists
        case .songs, .empty: .likedSongs
        }
    }

    static func libraryLoader(_ variant: LibraryVariant) -> LibraryLoader {
        let chips = [
            Chip(title: "Playlists", target: .likedPlaylists), Chip(title: "Songs", target: .likedSongs),
            Chip(title: "Albums", target: .likedAlbums), Chip(title: "Artists", target: .libraryArtists),
            Chip(title: "Subscriptions", target: .librarySubscriptions),
        ]
        let items: [MusicItem]
        switch variant {
        case .playlists, .loading, .failed:
            items = (1...6).map { .playlist(Playlist(browseId: "VLPL\($0)", title: "Test Playlist \($0)", subtitle: "Test Owner")) }
        case .songs:
            items = songs.map(MusicItem.track)
        case .albums:
            items = (1...6).map { .album(Album(browseId: "MPREb\($0)", title: "Test Album \($0)", subtitle: "Album • Test Artist")) }
        case .artists:
            items = (1...6).map { .artist(Artist(browseId: "UC\($0)", name: "Test Artist \($0)", subtitle: "\($0)M subscribers")) }
        case .empty:
            items = []
        }
        let likedSongs = songs.map(MusicItem.track)
        let history = historyDays
        let sorts = variant == .playlists
            ? ["Recent activity", "A to Z", "Z to A"].enumerated().map {
                LibrarySort(title: $1, continuation: "p\($0)", isSelected: $0 == 0)
            } : []
        return LibraryLoader(
            page: { target in
                if variant == .loading { try await Task.sleep(for: .seconds(3600)) }
                if variant == .failed { throw PreviewFailure.unreadable }
                let items = variant == .playlists && target == .likedSongs ? likedSongs : items
                return LibraryPage(sections: chips, sortOptions: sorts, items: Page(items: items, continuation: nil))
            },
            reload: { _ in LibraryPage(sections: chips, sortOptions: sorts, items: Page(items: items, continuation: nil)) },
            more: { _ in Page(items: [], continuation: nil) }, history: { history },
            episodesForLater: { throw PreviewFailure.unreadable }, moreEpisodesForLater: { _ in throw PreviewFailure.unreadable },
            podcastChannels: { Page(items: [], continuation: nil) }, morePodcastChannels: { _ in throw PreviewFailure.unreadable }, feedback: { _, _ in })
    }

    static let podcastChannels = (1...5).map {
        Artist(browseId: "UCpreviewChannel\($0)", name: "Test Channel \($0)", subtitle: "12K subscribers")
    }

    enum PodcastsVariant { case loaded, empty, loading, failed, episodesFailed }

    static func podcastsModel(_ variant: PodcastsVariant) -> PodcastsModel {
        let shows: [MusicItem] = variant == .empty ? [] : [.playlist(Playlist(browseId: "VLPLcard", title: "Test Playlist"))] + podcasts.map(MusicItem.podcast)
        let episodes = episodes.map { Episode(videoId: $0.videoId, title: $0.title, subtitle: $0.subtitle, thumbnailURL: $0.thumbnailURL) }
        let channels = podcastChannels
        return PodcastsModel(loader: LibraryLoader(
            page: { _ in
                if variant == .loading { try await Task.sleep(for: .seconds(3600)) }
                if variant == .failed { throw PreviewFailure.unreadable }
                return LibraryPage(sections: [], sortOptions: [], items: Page(items: shows, continuation: nil))
            },
            reload: { _ in throw PreviewFailure.unreadable }, more: { _ in throw PreviewFailure.unreadable }, history: { [] },
            episodesForLater: {
                if variant == .loading { try await Task.sleep(for: .seconds(3600)) }
                if variant == .failed || variant == .episodesFailed { throw PreviewFailure.unreadable }
                return Page(items: variant == .empty ? [] : episodes, continuation: nil)
            },
            moreEpisodesForLater: { _ in throw PreviewFailure.unreadable },
            podcastChannels: {
                if variant == .loading { try await Task.sleep(for: .seconds(3600)) }
                if variant == .failed { throw PreviewFailure.unreadable }
                return Page(items: variant == .empty ? [] : channels, continuation: nil)
            },
            morePodcastChannels: { _ in throw PreviewFailure.unreadable }, feedback: { _, _ in }))
    }

    enum HistoryVariant { case loaded, empty, loading, failed }

    /// The first song is in two days: the same video listened to twice must stay two rows.
    /// The older days push the last song far below the window.
    static let historyDays = [
        HistoryDay(title: "Today", entries: songs.prefix(3).map { HistoryEntry(song: $0, feedbackToken: "tok-\($0.videoId)") }),
        HistoryDay(title: "Yesterday", entries: ([songs[0]] + songs.dropFirst(3).prefix(2)).map { HistoryEntry(song: $0, feedbackToken: nil) }),
    ] + (2...7).map { age in
        HistoryDay(title: "\(age) days ago", entries: songs[1...6].map { HistoryEntry(song: $0, feedbackToken: nil) })
    } + [HistoryDay(title: "Last week", entries: [HistoryEntry(song: songs[7], feedbackToken: nil)])]

    static func historyModel(_ variant: HistoryVariant) -> HistoryModel {
        let days = historyDays
        let loader = LibraryLoader(
            page: { _ in throw PreviewFailure.unreadable }, reload: { _ in throw PreviewFailure.unreadable }, more: { _ in throw PreviewFailure.unreadable },
            history: {
                if variant == .loading { try await Task.sleep(for: .seconds(3600)) }
                if variant == .failed { throw PreviewFailure.unreadable }
                return variant == .empty ? [] : days
            },
            episodesForLater: { throw PreviewFailure.unreadable }, moreEpisodesForLater: { _ in throw PreviewFailure.unreadable },
            podcastChannels: { Page(items: [], continuation: nil) }, morePodcastChannels: { _ in throw PreviewFailure.unreadable },
            feedback: { _, _ in })
        return HistoryModel(loader: loader, toasts: ToastCenter(), pageId: nil)
    }
}

private struct PreviewFailure: ClassifiedFailure {
    let remoteFailure: RemoteFailure

    static let unreadable = PreviewFailure(remoteFailure: .unreadableResponse)
    static let notAvailable = PreviewFailure(remoteFailure: .notAvailable)
}
#endif
