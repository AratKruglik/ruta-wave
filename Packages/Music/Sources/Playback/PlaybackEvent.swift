import Foundation

public enum PlaybackEvent: Sendable, Equatable {
    case ready
    case songChanged(SongInfo)
    case playbackChanged(isPaused: Bool, elapsed: TimeInterval)
    case timeChanged(TimeInterval)
    /// `volume` is 0…1.
    case volumeChanged(volume: Double, isMuted: Bool)
    case likeChanged(LikeStatus)
    case repeatChanged(RepeatMode)
    case shuffleChanged(Bool)
    case queueChanged([QueueEntry])
    case adChanged(Bool)
    case error(PlayerError)
    case stopped
    /// A Now Playing control (Control Centre, media keys, headphones) asked for this command.
    case remoteCommand(PlayerCommand)
}
