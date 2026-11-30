import Foundation
import Playback
import SharedKernel

extension QueueEntry {
    struct Raw: Decodable {
        let videoId: String
        let title: String
        let artist: String
        let artwork: String?
        let length: String?
        let selected: Bool?
        let setId: String?
    }

    private static let maxNameBytes = 1024
    private static let maxSetIdLength = 128

    static func make(_ raw: Raw) -> QueueEntry? {
        guard let videoId = VideoID(raw.videoId), (raw.setId?.count ?? 0) <= maxSetIdLength else { return nil }
        // A live stream or a localized label has no m:ss length; the row still counts, or every later index would shift.
        let duration = raw.length.flatMap(PlayerRules.parseDuration) ?? 0
        return QueueEntry(
            videoId: videoId,
            title: String(decoding: raw.title.utf8.prefix(maxNameBytes), as: UTF8.self),
            artist: String(decoding: raw.artist.utf8.prefix(maxNameBytes), as: UTF8.self),
            artworkURL: raw.artwork.flatMap(PlayerRules.artworkURL(from:)),
            duration: duration,
            isCurrent: raw.selected ?? false,
            playlistSetVideoId: raw.setId
        )
    }

    /// A single invalid row rejects the whole list: dropping it would shift every later index.
    static func parse(_ raws: [Raw]) -> [QueueEntry]? {
        guard raws.count <= PlayerRules.maxQueueItems else { return nil }
        var items: [QueueEntry] = []
        items.reserveCapacity(raws.count)
        for raw in raws {
            guard let item = make(raw) else { return nil }
            items.append(item)
        }
        return items
    }
}
