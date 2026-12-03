import Foundation
import SharedKernel

/// The track and position to bring back at the next launch.
public struct LastPlayback: Sendable, Equatable {
    public var videoId: VideoID
    public var playlistId: PlaylistID?
    /// Seconds into the track.
    public var elapsed: TimeInterval

    public init(videoId: VideoID, playlistId: PlaylistID?, elapsed: TimeInterval) {
        self.videoId = videoId
        self.playlistId = playlistId
        self.elapsed = elapsed
    }
}

/// What playback keeps between launches. The player itself forgets everything when it reloads.
public protocol PlaybackSettings {
    var volume: Double { get nonmutating set }
    var isMuted: Bool { get nonmutating set }
    var playbackRepeat: RepeatMode { get nonmutating set }
    var shuffle: Bool { get nonmutating set }
    var resumeOnStart: Bool { get }
    var pauseDuringCalls: Bool { get }
    var resumeAfterCall: Bool { get }
    var lastPlayback: LastPlayback? { get nonmutating set }
}
