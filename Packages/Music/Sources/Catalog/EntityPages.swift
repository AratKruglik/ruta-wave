import Foundation
import SharedKernel

/// The target of a `watchEndpoint` or `watchPlaylistEndpoint`. It starts playback and is the input of the up-next queue.
public struct WatchTarget: Sendable, Equatable, Hashable {
    public let videoId: VideoID?
    public let playlistId: PlaylistID?
    public let params: String?

    public init(videoId: VideoID? = nil, playlistId: PlaylistID? = nil, params: String? = nil) {
        self.videoId = videoId
        self.playlistId = playlistId
        self.params = params
    }
}

/// The header shared by album and playlist pages.
public struct PageHeader: Sendable, Equatable {
    public let title: String
    public let subtitle: String?
    public let secondSubtitle: String?
    public let description: String?
    public let thumbnailURL: URL?
    /// Album artists, or the playlist owner (`browseId` is `nil` when the owner has no link).
    public let artists: [ItemRef]
    public let play: WatchTarget?
    public let shuffle: WatchTarget?
    public let radio: WatchTarget?
    public let isExplicit: Bool
    /// Whether the signed-in account has the page in its library (the bookmark toggle). A guest gets `false`.
    public let isSaved: Bool

    public init(
        title: String, subtitle: String? = nil, secondSubtitle: String? = nil, description: String? = nil,
        thumbnailURL: URL? = nil, artists: [ItemRef] = [], play: WatchTarget? = nil, shuffle: WatchTarget? = nil,
        radio: WatchTarget? = nil, isExplicit: Bool = false, isSaved: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.secondSubtitle = secondSubtitle
        self.description = description
        self.thumbnailURL = thumbnailURL
        self.artists = artists
        self.play = play
        self.shuffle = shuffle
        self.radio = radio
        self.isExplicit = isExplicit
        self.isSaved = isSaved
    }
}

/// `song.artists` is usually empty on album rows: show `PageHeader.artists`.
public struct AlbumTrack: Sendable, Equatable {
    public let number: Int?
    public let track: Track

    public init(number: Int?, track: Track) {
        self.number = number
        self.track = track
    }
}

public struct AlbumPage: Sendable, Equatable {
    public let header: PageHeader
    /// Display text of the first subtitle run ("Album", "Single").
    public let type: String?
    public let year: String?
    /// The `OLAK5uy_…` audio playlist.
    public let audioPlaylistId: PlaylistID?
    public let tracks: [AlbumTrack]
    public let shelves: [Shelf]

    public init(
        header: PageHeader, type: String?, year: String?, audioPlaylistId: PlaylistID?, tracks: [AlbumTrack], shelves: [Shelf]
    ) {
        self.header = header
        self.type = type
        self.year = year
        self.audioPlaylistId = audioPlaylistId
        self.tracks = tracks
        self.shelves = shelves
    }
}

public struct ArtistPage: Sendable, Equatable {
    public let name: String
    public let thumbnailURL: URL?
    public let subscriberCountText: String?
    /// `nil` only when the page has no subscribe button. A guest gets `false`.
    public let isSubscribed: Bool?
    /// The channel to subscribe to. It differs from the page's `browseId`.
    public let channelId: ChannelID?
    public let shuffle: WatchTarget?
    public let radio: WatchTarget?
    /// In server order. "Top songs" is the `.list` shelf, whose `more` is a `VL…` playlist target.
    public let shelves: [Shelf]
    public let description: String?
    public let viewCountText: String?

    public init(
        name: String, thumbnailURL: URL?, subscriberCountText: String?, isSubscribed: Bool?, channelId: ChannelID?,
        shuffle: WatchTarget?, radio: WatchTarget?, shelves: [Shelf], description: String?, viewCountText: String?
    ) {
        self.name = name
        self.thumbnailURL = thumbnailURL
        self.subscriberCountText = subscriberCountText
        self.isSubscribed = isSubscribed
        self.channelId = channelId
        self.shuffle = shuffle
        self.radio = radio
        self.shelves = shelves
        self.description = description
        self.viewCountText = viewCountText
    }
}

public struct PlaylistPage: Sendable, Equatable {
    public let header: PageHeader
    public let tracks: Page<Track>
    /// Pass to `CatalogRepository.browseContinuation(_:)` for Suggestions or Related playlists.
    public let sectionsContinuation: String?
    /// The signed-in account owns and can edit the playlist.
    public let isOwned: Bool
    /// Only an own playlist has one, and only when the edit header carries it.
    public let privacy: PlaylistPrivacy?

    public init(
        header: PageHeader, tracks: Page<Track>, sectionsContinuation: String?, isOwned: Bool = false, privacy: PlaylistPrivacy? = nil
    ) {
        self.header = header
        self.tracks = tracks
        self.sectionsContinuation = sectionsContinuation
        self.isOwned = isOwned
        self.privacy = privacy
    }
}
