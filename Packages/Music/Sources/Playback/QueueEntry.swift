import Foundation
import SharedKernel

public struct QueueEntry: Sendable, Equatable {
    public let videoId: VideoID
    public let title: String
    public let artist: String
    public let artworkURL: URL?
    public let duration: TimeInterval
    public let isCurrent: Bool
    /// The page's id for this row; queue edits send it so the page can refuse a row that moved.
    public let playlistSetVideoId: String?

    public init(videoId: VideoID, title: String, artist: String, artworkURL: URL?, duration: TimeInterval, isCurrent: Bool,
                playlistSetVideoId: String? = nil) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.duration = duration
        self.isCurrent = isCurrent
        self.playlistSetVideoId = playlistSetVideoId
    }
}
