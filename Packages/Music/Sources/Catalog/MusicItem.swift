import Foundation
import SharedKernel

public struct BrowseTarget: Sendable, Equatable, Hashable {
    public let browseId: String
    public let params: String?

    public init(browseId: String, params: String? = nil) {
        self.browseId = browseId
        self.params = params
    }

    public static let home = BrowseTarget(browseId: "FEmusic_home")
    public static let explore = BrowseTarget(browseId: "FEmusic_explore")
    public static let newReleases = BrowseTarget(browseId: "FEmusic_new_releases")
    public static let moodsAndGenres = BrowseTarget(browseId: "FEmusic_moods_and_genres")
    public static let charts = BrowseTarget(browseId: "FEmusic_charts")
    public static let libraryLanding = BrowseTarget(browseId: "FEmusic_library_landing")
    public static let likedPlaylists = BrowseTarget(browseId: "FEmusic_liked_playlists")
    public static let likedSongs = BrowseTarget(browseId: "FEmusic_liked_videos")
    public static let likedAlbums = BrowseTarget(browseId: "FEmusic_liked_albums")
    public static let libraryArtists = BrowseTarget(browseId: "FEmusic_library_corpus_track_artists")
    public static let librarySubscriptions = BrowseTarget(browseId: "FEmusic_library_corpus_artists")
    public static let history = BrowseTarget(browseId: "FEmusic_history")
    public static let likedMusic = BrowseTarget(browseId: "VLLM")
    /// "Episodes for Later": the account's auto-playlist of saved episodes. Never a sidebar playlist.
    public static let episodesForLater = BrowseTarget(browseId: "VLSE")
    /// Podcasts › Channels: the channel chip's `params`, forwarded verbatim.
    public static let podcastChannels = BrowseTarget(browseId: "FEmusic_library_non_music_audio_channels_list", params: "ggMCCAQ%3D")
}

/// An artist (`UC…`) or album (`MPREb…`) link inside a subtitle.
public struct ItemRef: Sendable, Equatable {
    public let name: String
    public let browseId: String?

    public init(name: String, browseId: String?) {
        self.name = name
        self.browseId = browseId
    }
}

public struct ChartRank: Sendable, Equatable {
    public enum Trend: Sendable, Equatable { case up, down, neutral }

    public let position: Int
    public let trend: Trend?

    public init(position: Int, trend: Trend?) {
        self.position = position
        self.trend = trend
    }
}

public enum Rating: Sendable {
    case like, dislike, indifferent
}

public struct Track: Sendable, Equatable {
    public let videoId: VideoID
    public let playlistId: PlaylistID?
    public let title: String
    public let subtitle: String?
    public let artists: [ItemRef]
    public let album: ItemRef?
    public let duration: Duration?
    public let thumbnailURL: URL?
    public let isExplicit: Bool
    public let isVideo: Bool
    public let rank: ChartRank?
    /// The row's id inside its playlist, needed to remove or move it. Only rows from `playlist(_:)` and `playlistContinuation(_:)` carry it
    /// (also on Liked music, which cannot be edited). Only valid for the account that fetched the playlist.
    public internal(set) var playlistSetVideoId: String?
    /// False for a greyed-out row: shown dimmed, never played.
    public let isAvailable: Bool
    /// The server's like status for the fetching account; nil when the response carries none.
    public let rating: Rating?

    public init(
        videoId: VideoID, playlistId: PlaylistID? = nil, title: String, subtitle: String? = nil,
        artists: [ItemRef] = [], album: ItemRef? = nil, duration: Duration? = nil, thumbnailURL: URL? = nil,
        isExplicit: Bool = false, isVideo: Bool = false, rank: ChartRank? = nil, isAvailable: Bool = true,
        playlistSetVideoId: String? = nil, rating: Rating? = nil
    ) {
        self.isAvailable = isAvailable
        self.rating = rating
        self.videoId = videoId
        self.playlistId = playlistId
        self.title = title
        self.subtitle = subtitle
        self.artists = artists
        self.album = album
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.isExplicit = isExplicit
        self.isVideo = isVideo
        self.rank = rank
        self.playlistSetVideoId = playlistSetVideoId
    }

    /// For a row the add-to-playlist response just created.
    public func withPlaylistSetVideoId(_ setVideoId: String) -> Track {
        var song = self
        song.playlistSetVideoId = setVideoId
        return song
    }
}

public struct Album: Sendable, Equatable {
    public let browseId: String
    public let title: String
    public let subtitle: String?
    public let artists: [ItemRef]
    public let thumbnailURL: URL?
    public let isExplicit: Bool
    /// What the card's play button starts. Usually a playlist-only target: the first track is not in the card.
    public let playTarget: WatchTarget?
    /// The `browseEndpoint.params` the card carries ("Other versions" cards do).
    public let params: String?

    public init(
        browseId: String, title: String, subtitle: String? = nil, artists: [ItemRef] = [],
        thumbnailURL: URL? = nil, isExplicit: Bool = false, playTarget: WatchTarget? = nil, params: String? = nil
    ) {
        self.browseId = browseId
        self.title = title
        self.subtitle = subtitle
        self.artists = artists
        self.thumbnailURL = thumbnailURL
        self.isExplicit = isExplicit
        self.playTarget = playTarget
        self.params = params
    }
}

public struct Artist: Sendable, Equatable {
    public let browseId: String
    public let name: String
    public let subtitle: String?
    public let thumbnailURL: URL?
    public let rank: ChartRank?
    /// Only a search top-result card carries these. `nil` when the card has no subscribe button.
    public let isSubscribed: Bool?
    /// The channel to subscribe to. It differs from `browseId`.
    public let channelId: ChannelID?

    public init(
        browseId: String, name: String, subtitle: String? = nil, thumbnailURL: URL? = nil, rank: ChartRank? = nil,
        isSubscribed: Bool? = nil, channelId: ChannelID? = nil
    ) {
        self.browseId = browseId
        self.name = name
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.rank = rank
        self.isSubscribed = isSubscribed
        self.channelId = channelId
    }
}

/// `browseId` is `VL…` (or `RD…` for radio cards).
public struct Playlist: Sendable, Equatable {
    public let browseId: String
    public let title: String
    public let subtitle: String?
    public let thumbnailURL: URL?
    /// What the card's play button starts. A radio card (`RD…`) has no page, so this is its only action.
    public let playTarget: WatchTarget?

    public init(
        browseId: String, title: String, subtitle: String? = nil, thumbnailURL: URL? = nil, playTarget: WatchTarget? = nil
    ) {
        self.browseId = browseId
        self.title = title
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.playTarget = playTarget
    }
}

/// Explore tiles and mood / genre buttons.
public struct NavigationLink: Sendable, Equatable {
    public let title: String
    public let target: BrowseTarget
    /// ARGB edge colour of a mood / genre button.
    public let stripeColor: UInt32?

    public init(title: String, target: BrowseTarget, stripeColor: UInt32? = nil) {
        self.title = title
        self.target = target
        self.stripeColor = stripeColor
    }
}

public enum MusicItem: Sendable, Equatable {
    case track(Track)
    case album(Album)
    case artist(Artist)
    case playlist(Playlist)
    case link(NavigationLink)
    case podcast(Podcast)
    case episode(Episode)
}
