import Foundation

/// The player the app drives. The queue and the current track belong to the player; this is their mirror.
@MainActor
public protocol PlayerPort: AnyObject {
    var song: SongInfo? { get }
    var elapsed: TimeInterval { get }
    var isPaused: Bool { get }
    var isReady: Bool { get }
    var isBuffering: Bool { get }
    var isAd: Bool { get }
    var volume: Double { get }
    var isMuted: Bool { get }
    var like: LikeStatus { get }
    var repeatMode: RepeatMode { get }
    var isShuffled: Bool { get }
    var queue: [QueueEntry] { get }
    func send(_ command: PlayerCommand)
    func events() -> AsyncStream<PlaybackEvent>
}

