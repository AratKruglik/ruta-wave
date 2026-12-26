import Foundation
import SharedKernel

public struct SongInfo: Equatable, Sendable {
    public let videoId: VideoID
    public let title: String
    public let artist: String
    public let album: String?
    public let artworkURL: URL?
    public let duration: TimeInterval
    public let elapsed: TimeInterval
    public let isPaused: Bool
    public let playlistId: PlaylistID?
    public let url: URL

    public init(
        videoId: VideoID, title: String, artist: String, album: String? = nil, artworkURL: URL? = nil,
        duration: TimeInterval, elapsed: TimeInterval = 0, isPaused: Bool = false, playlistId: PlaylistID? = nil, url: URL
    ) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkURL = artworkURL
        self.duration = duration
        self.elapsed = elapsed
        self.isPaused = isPaused
        self.playlistId = playlistId
        self.url = url
    }
}
