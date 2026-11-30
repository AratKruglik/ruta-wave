import Catalog
import Foundation
import SharedKernel

public enum Rating: Sendable {
    case like, dislike, indifferent
}

public enum PlaylistEdit: Sendable, Equatable {
    /// A duplicate of a song already in the playlist is skipped.
    case add(videoId: VideoID)
    /// `setVideoId` is the row's id in the playlist; it is only valid for the account that fetched the playlist.
    case remove(videoId: VideoID, setVideoId: String)
    /// `before` is the `setVideoId` of the row to move in front of; `nil` moves to the end.
    case move(setVideoId: String, before: String?)
    case rename(String)
    case setDescription(String)
    case setPrivacy(PlaylistPrivacy)

    public static let maxTitleLength = 150

    /// The trimmed title, or `nil` when it is empty or longer than 150 characters.
    public static func validTitle(_ title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed.count > maxTitleLength ? nil : trimmed
    }

    /// Checked before sending; a request with one invalid edit is not sent.
    public var isValid: Bool {
        switch self {
        case .add: true
        case .remove(_, let setVideoId): !setVideoId.isEmpty
        case .move(let setVideoId, let before): !setVideoId.isEmpty && before?.isEmpty != true
        case .rename(let title): Self.validTitle(title) != nil
        case .setDescription, .setPrivacy: true
        }
    }
}

/// A row an `.add` created, with the id the playlist gave it.
public struct AddedPlaylistRow: Sendable, Equatable {
    public let videoId: VideoID
    public let setVideoId: String

    public init(videoId: VideoID, setVideoId: String) {
        self.videoId = videoId
        self.setVideoId = setVideoId
    }
}
