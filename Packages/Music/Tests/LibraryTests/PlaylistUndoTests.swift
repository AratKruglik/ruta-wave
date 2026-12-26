import Library
import SharedKernel
import Testing

struct PlaylistUndoTests {
    private let rows: [String?] = ["s0", "s1", "s2", "s3"]

    @Test func eachRemovedRowGoesBackBeforeTheNextSurvivingRow() {
        #expect(PlaylistUndo.placements(of: [1, 2], in: rows) == ["s3", "s3"])
        #expect(PlaylistUndo.placements(of: [0, 2], in: rows) == ["s1", "s3"])
    }

    @Test func aRowWithNothingSurvivingAfterItStaysAtTheEnd() {
        #expect(PlaylistUndo.placements(of: [3], in: rows) == [nil])
        #expect(PlaylistUndo.placements(of: [0, 1, 2, 3], in: rows) == [nil, nil, nil, nil])
    }

    @Test func restoreMovesOnlyRowsThatHadASuccessor() {
        let added = [AddedPlaylistRow(videoId: "a", setVideoId: "n1"), AddedPlaylistRow(videoId: "b", setVideoId: "n2")]
        #expect(PlaylistUndo.restoreMoves(added: added, placements: ["s3", nil]) == [.move(setVideoId: "n1", before: "s3")])
    }

    @Test func restoreGivesUpWhenNotEveryRowCameBack() {
        let added = [AddedPlaylistRow(videoId: "a", setVideoId: "n1")]
        #expect(PlaylistUndo.restoreMoves(added: added, placements: ["s3", nil]) == nil)
    }

    @Test func undoingAnAddRemovesTheAddedRows() {
        let added = [AddedPlaylistRow(videoId: "a", setVideoId: "n1")]
        #expect(PlaylistUndo.removing(added) == [.remove(videoId: "a", setVideoId: "n1")])
    }
}
