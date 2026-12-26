import Foundation
import Playback
import SharedKernel
import PlayerEngine

public enum NotificationAuthorization: Sendable, Equatable {
    case notDetermined, denied, authorized
}

public struct TrackNotificationState: Sendable, Equatable {
    public var announcedVideoId: VideoID?
    public var isAd = false
    public var isPaused = false
    /// A track that has not sounded yet, under an ad or paused, announced once it can be heard.
    public var pending: SongInfo?

    public init() {}
}

public enum TrackNotificationRules {
    public static let maxArtworkBytes = 1_000_000

    /// A suppressed announce still counts as announced, so the track is not announced later.
    public static func reduce(_ state: TrackNotificationState, _ event: PlaybackEvent) -> (state: TrackNotificationState, announce: SongInfo?) {
        var state = state
        switch event {
        case .songChanged(let song):
            guard song.isPaused, song.videoId != state.announcedVideoId else { return announce(song, in: state) }
            state.pending = song
            return (state, nil)
        case .playbackChanged(let isPaused, _):
            state.isPaused = isPaused
            guard !isPaused, !state.isAd, let pending = state.pending else { return (state, nil) }
            return announce(pending, in: state)
        case .adChanged(let isAd):
            state.isAd = isAd
            // A track held paused waits for its playing report, even when an ad came and went meanwhile.
            if !isAd, let pending = state.pending, !(pending.isPaused && state.isPaused) { return announce(pending, in: state) }
            return (state, nil)
        case .stopped:
            state.pending = nil
            state.isAd = false
            return (state, nil)
        default:
            return (state, nil)
        }
    }

    public static func shouldPost(isEnabled: Bool, isFrontmost: Bool, authorization: NotificationAuthorization) -> Bool {
        isEnabled && !isFrontmost && authorization == .authorized
    }

    public static func isAcceptableArtwork(_ url: URL) -> Bool {
        PlayerRules.isAllowedArtworkHost(url)
    }

    public static func isAcceptableImage(mimeType: String?, byteCount: Int) -> Bool {
        guard let mimeType, mimeType.lowercased().hasPrefix("image/") else { return false }
        return (1...maxArtworkBytes).contains(byteCount)
    }

    private static func announce(_ song: SongInfo, in state: TrackNotificationState) -> (state: TrackNotificationState, announce: SongInfo?) {
        var state = state
        if song.videoId == state.announcedVideoId {
            state.pending = nil
            return (state, nil)
        }
        if state.isAd {
            state.pending = song
            return (state, nil)
        }
        state.announcedVideoId = song.videoId
        state.pending = nil
        return (state, song)
    }
}
