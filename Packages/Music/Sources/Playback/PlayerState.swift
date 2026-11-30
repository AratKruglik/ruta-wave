import Foundation
import SharedKernel

public enum LikeStatus: Sendable, Equatable {
    case like, dislike, indifferent
}

public enum RepeatMode: Sendable, Equatable {
    case off, all, one
}

public enum PlayerError: Sendable, Equatable {
    case pageLoadFailed, playerTimeout, unavailable(videoId: VideoID), contentProcessCrashed, signInRequired
}
