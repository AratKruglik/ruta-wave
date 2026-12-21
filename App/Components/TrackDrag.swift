import CoreTransferable
import Foundation
import SharedKernel
import UniformTypeIdentifiers

extension UTType {
    static let rutawaveTracks = UTType(exportedAs: "dev.kruhlyk.rutawave.tracks")
    /// Exported only by rows of an own playlist, so row drop targets can tell a reorder from a foreign track while hovering.
    static let rutawavePlaylistRows = UTType(exportedAs: "dev.kruhlyk.rutawave.playlist-rows")
}

/// What a row or card carries when dragged. In-process drops read the ids; any other app receives the public URL.
struct TrackDrag: Codable, Transferable, Equatable {
    var videoIds: [String] = []
    /// A card drag: the album or playlist, without its tracks.
    var playlistId: String?
    /// An own-playlist row drag: the playlist the rows came from, and the rows' ids in it (for reorder).
    var sourcePlaylistId: String?
    var setVideoIds: [String] = []

    var externalURL: URL {
        var components = URLComponents(string: "https://music.youtube.com")
        if let playlistId {
            components?.path = "/playlist"
            components?.queryItems = [URLQueryItem(name: "list", value: playlistId)]
        } else if let first = videoIds.first {
            components?.path = "/watch"
            components?.queryItems = [URLQueryItem(name: "v", value: first)]
        }
        return components?.url ?? URL(string: "https://music.youtube.com")!
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .rutawaveTracks).visibility(.ownProcess)
        CodableRepresentation(contentType: .rutawavePlaylistRows).visibility(.ownProcess).exportingCondition { $0.sourcePlaylistId != nil }
        ProxyRepresentation(exporting: \.externalURL)
    }
}

extension TrackDrag {
    static let maxRows = 500

    /// A drop is untrusted input: ids must pass the SharedKernel rule and the batch must stay bounded.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let videoIds = try container.decodeIfPresent([String].self, forKey: .videoIds) ?? []
        let playlistId = try container.decodeIfPresent(String.self, forKey: .playlistId)
        let sourcePlaylistId = try container.decodeIfPresent(String.self, forKey: .sourcePlaylistId)
        let setVideoIds = try container.decodeIfPresent([String].self, forKey: .setVideoIds) ?? []
        let idsAreValid =
            videoIds.allSatisfy { VideoID($0) != nil }
            && setVideoIds.allSatisfy { BrowseID($0) != nil }
            && [playlistId, sourcePlaylistId].allSatisfy { $0.map { BrowseID($0) != nil } ?? true }
        guard idsAreValid, videoIds.count <= Self.maxRows, setVideoIds.count <= videoIds.count else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid track drag payload"))
        }
        self.init(videoIds: videoIds, playlistId: playlistId, sourcePlaylistId: sourcePlaylistId, setVideoIds: setVideoIds)
    }
}
