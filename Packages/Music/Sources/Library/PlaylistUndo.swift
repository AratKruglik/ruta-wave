/// The edits that undo a change to a playlist. The server has no insert-at-index, so a removed row comes back by being
/// re-added at the end and moved in front of the row that followed it.
public enum PlaylistUndo {
    /// For each removed row, the set id of the next row that survives; `nil` when nothing survives after it.
    public static func placements(of removedIndexes: [Int], in setVideoIds: [String?]) -> [String?] {
        let removed = Set(removedIndexes)
        return removedIndexes.map { index in
            setVideoIds[(index + 1)...].enumerated().first { !removed.contains(index + 1 + $0.offset) }?.element
        }
    }

    /// The moves after re-adding removed rows, or nil when the server did not add every row back.
    /// Rows that were last stay where the append put them; first-to-last order keeps rows that shared a successor in order.
    public static func restoreMoves(added: [AddedPlaylistRow], placements: [String?]) -> [PlaylistEdit]? {
        guard added.count == placements.count else { return nil }
        return zip(added, placements).compactMap { row, before in
            before.map { PlaylistEdit.move(setVideoId: row.setVideoId, before: $0) }
        }
    }

    public static func removing(_ added: [AddedPlaylistRow]) -> [PlaylistEdit] {
        added.map { .remove(videoId: $0.videoId, setVideoId: $0.setVideoId) }
    }
}
