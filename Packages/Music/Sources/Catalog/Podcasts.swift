import Foundation
import SharedKernel

/// A podcast show card or row. `browseId` is `MPSP…`.
public struct Podcast: Sendable, Equatable {
    public let browseId: String
    public let title: String
    public let subtitle: String?
    public let thumbnailURL: URL?
    /// What the card's play button starts. Informational: episodes play through `PlaybackService`, which fetches the show.
    public let playTarget: WatchTarget?

    public init(browseId: String, title: String, subtitle: String? = nil, thumbnailURL: URL? = nil, playTarget: WatchTarget? = nil) {
        self.browseId = browseId
        self.title = title
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.playTarget = playTarget
    }

    /// The bare `PL…` id behind the page, the target of save and remove.
    public var playlistId: PlaylistID? {
        browseId.hasPrefix("MPSP") ? PlaylistID(String(browseId.dropFirst(4))) : nil
    }
}

/// A podcast episode. It only appears on podcast surfaces: playlists, Liked music, History and Up next never hold one.
public struct Episode: Sendable, Equatable {
    public let videoId: VideoID
    public let title: String
    /// Server text such as "Nov 22 • Show" or "626K views • 2d ago". Localised, so display only.
    public let subtitle: String?
    /// The show (`MPSP…`), when the row names it.
    public let podcast: ItemRef?
    /// Show-page rows only.
    public let description: String?
    /// Show-page rows only. Localised display text such as "2 hr 53 min", never parse it.
    public let durationText: String?
    public let thumbnailURL: URL?
    /// 0 to 100. `nil` when the row carries no progress.
    public let playedPercent: Int?
    /// False for a greyed-out row: shown dimmed, never played.
    public let isAvailable: Bool

    public init(
        videoId: VideoID, title: String, subtitle: String? = nil, podcast: ItemRef? = nil, description: String? = nil,
        durationText: String? = nil, thumbnailURL: URL? = nil, playedPercent: Int? = nil, isAvailable: Bool = true
    ) {
        self.videoId = videoId
        self.title = title
        self.subtitle = subtitle
        self.podcast = podcast
        self.description = description
        self.durationText = durationText
        self.thumbnailURL = thumbnailURL
        self.playedPercent = playedPercent
        self.isAvailable = isAvailable
    }

    /// `MPED<videoId>` to the video id; `nil` for any other id.
    public static func videoId(fromBrowseId browseId: String) -> VideoID? {
        browseId.hasPrefix("MPED") ? VideoID(String(browseId.dropFirst(4))) : nil
    }
}

public struct PodcastPage: Sendable, Equatable {
    /// `artists` holds the author, with its `UC…` channel id when the strapline links one (opens with `CatalogRepository.artist(_:)`). `play`, `shuffle` and `radio` are `nil`.
    public let header: PageHeader
    /// Pass to `LibraryEditing.rate(playlistId:)` to save (`.like`) or remove (`.indifferent`) the show.
    public let playlistId: PlaylistID?
    /// In server order, newest first.
    public let episodes: Page<Episode>

    public init(header: PageHeader, playlistId: PlaylistID?, episodes: Page<Episode>) {
        self.header = header
        self.playlistId = playlistId
        self.episodes = episodes
    }
}
