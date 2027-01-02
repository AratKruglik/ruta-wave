import Foundation
import SharedKernel

public enum PlayerCommand: Sendable, Equatable {
    case play, pause, togglePlay, next, previous
    case seek(to: TimeInterval)
    /// Distinct from `seek(to:)` because Swift cannot pattern-match two cases that differ only by label.
    case skip(by: TimeInterval)
    /// 0…1, clamped. NaN and infinity are refused.
    case setVolume(Double)
    case toggleMute, mute, unmute, toggleShuffle, cycleRepeat
    /// Signed-in only: sent as a rating request, never through the page.
    case setLike(LikeStatus)
    /// An index refers to a position in the last `queueChanged`.
    case playQueueItem(index: Int)
    /// Switches the rest of the queue too, and starts a paused player.
    case playAudioVersion
    case enqueue(videoIds: [VideoID], playNext: Bool)
    case removeQueueItem(index: Int)
    case moveQueueItem(from: Int, to: Int)
    case load(videoId: VideoID, playlistId: PlaylistID?)
    /// Loads a track and holds it paused at `at` seconds, for bringing back the last session at launch.
    case resume(videoId: VideoID, playlistId: PlaylistID?, at: TimeInterval)
    /// Reloads the current target after a network outage, keeping position and queue. Does nothing without a target.
    case recover
}
