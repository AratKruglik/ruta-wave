import Foundation
import Catalog
import Library
import SharedKernel

extension [AddedPlaylistRow] {
    init(editResponse json: JSONValue) {
        self = (json["playlistEditResults"]?.array ?? []).compactMap {
            guard let data = $0["playlistEditVideoAddedResultData"],
                let videoId = data["videoId"]?.string.flatMap(VideoID.init), let setVideoId = data["setVideoId"]?.string
            else { return nil }
            return AddedPlaylistRow(videoId: videoId, setVideoId: setVideoId)
        }
    }
}

extension Rating {
    var endpoint: String {
        switch self {
        case .like: "like/like"
        case .dislike: "like/dislike"
        case .indifferent: "like/removelike"
        }
    }
}

extension PlaylistEdit {
    var action: [String: any Sendable] {
        switch self {
        case .add(let videoId):
            ["action": "ACTION_ADD_VIDEO", "addedVideoId": videoId.rawValue, "dedupeOption": "DEDUPE_OPTION_SKIP"]
        case .remove(let videoId, let setVideoId):
            ["action": "ACTION_REMOVE_VIDEO", "setVideoId": setVideoId, "removedVideoId": videoId.rawValue]
        case .move(let setVideoId, let before):
            ["action": "ACTION_MOVE_VIDEO_BEFORE", "setVideoId": setVideoId].merging(
                before.map { ["movedSetVideoIdSuccessor": $0] } ?? [:]) { $1 }
        case .rename(let title):
            ["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": Self.validTitle(title) ?? title]
        case .setDescription(let description):
            ["action": "ACTION_SET_PLAYLIST_DESCRIPTION", "playlistDescription": description]
        case .setPrivacy(let privacy):
            ["action": "ACTION_SET_PLAYLIST_PRIVACY", "playlistPrivacy": privacy.rawValue]
        }
    }
}
