import Catalog
import SharedKernel

public struct QueueItem: Sendable, Equatable {
    public let song: Track
    public let isCurrent: Bool
    /// The other version of the track (video for a song or the reverse). Only present for signed-in callers in practice.
    public let counterpart: Track?

    public init(song: Track, isCurrent: Bool, counterpart: Track?) {
        self.song = song
        self.isCurrent = isCurrent
        self.counterpart = counterpart
    }
}

/// The Up next queue is for the initial display and chip switching. The bridge stays the source of truth for the live queue.
public struct WatchNext: Sendable, Equatable {
    public let queue: Page<QueueItem>
    public let automix: WatchTarget?
    public let chips: [Chip]
    public let playingFrom: String?
    public let playlistId: String?
    /// `nil` when the Lyrics tab is `unselectable`.
    public let lyricsBrowseId: String?
    public let relatedBrowseId: String?
    /// The player overlay's rating of `ratedVideoId`, the video the server served, which can differ from the one requested.
    public let rating: Rating?
    public let ratedVideoId: VideoID?

    public init(
        queue: Page<QueueItem>, automix: WatchTarget?, chips: [Chip], playingFrom: String?, playlistId: String?,
        lyricsBrowseId: String?, relatedBrowseId: String?, rating: Rating? = nil, ratedVideoId: VideoID? = nil
    ) {
        self.queue = queue
        self.automix = automix
        self.chips = chips
        self.playingFrom = playingFrom
        self.playlistId = playlistId
        self.lyricsBrowseId = lyricsBrowseId
        self.relatedBrowseId = relatedBrowseId
        self.rating = rating
        self.ratedVideoId = ratedVideoId
    }
}

/// The details the player page and the Up next panel show beside the live queue.
public protocol UpNextRepository: Sendable {
    func watchNext(_ target: WatchTarget) async throws -> WatchNext
}
