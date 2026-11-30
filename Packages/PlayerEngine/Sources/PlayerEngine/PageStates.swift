import Playback

extension LikeStatus {
    init?(page: String) {
        switch page {
        case "LIKE": self = .like
        case "DISLIKE": self = .dislike
        case "INDIFFERENT": self = .indifferent
        default: return nil
        }
    }
}

extension RepeatMode {
    init?(page: String) {
        switch page {
        case "NONE": self = .off
        case "ALL": self = .all
        case "ONE": self = .one
        default: return nil
        }
    }
}
