import Playback
import SharedKernel
import Testing

private func entry(_ id: VideoID, current: Bool = false) -> QueueEntry {
    QueueEntry(videoId: id, title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: current)
}

private let queue = [entry("a"), entry("b", current: true), entry("c"), entry("d")]

struct PlaybackSessionTests {
    private let session = PlaybackSession(queue: queue, canEdit: true)

    @Test func thePlayingRowIsNeverRemoved() {
        #expect(!session.canRemove(1))
        #expect(session.canRemove(0) && session.canRemove(3))
        #expect(!session.canRemove(4))
        #expect(session.removals([3, 1, 0, 3, 9]) == [3, 0])
    }

    @Test func nothingIsEditableWhileThePlayerCannotTakeEdits() {
        let locked = PlaybackSession(queue: queue, canEdit: false)
        #expect(locked.removals([0]).isEmpty)
        #expect(locked.enqueueable(["x"]) == nil)
        #expect(!locked.canMove(from: 0, to: 2))
    }

    @Test func enqueueTakesTheFirstTwoHundredTracks() {
        #expect(session.enqueueable([]) == nil)
        #expect(session.enqueueable(["x"]) == ["x"])
        let full = (1...PlaybackRules.maxEnqueueBatch).compactMap { VideoID("id\($0)") }
        #expect(session.enqueueable(full)?.count == PlaybackRules.maxEnqueueBatch)
        #expect(session.enqueueable(full + ["over"]) == full)
    }

    @Test func moveNeedsTwoDifferentRows() {
        #expect(session.canMove(from: 0, to: 3))
        #expect(!session.canMove(from: 2, to: 2))
        #expect(!session.canMove(from: 0, to: 4))
    }

    @Test(arguments: [(0, 1), (2, nil), (3, 2), (1, nil)] as [(Int, Int?)])
    func playNextGoesRightAfterThePlayingRow(index: Int, destination: Int?) {
        #expect(session.playNextDestination(of: index) == destination)
    }

    @Test func undoFindsTheAddedRowsByVideoId() {
        let next = PlaybackSession(queue: [entry("a", current: true), entry("x"), entry("y"), entry("b")], canEdit: true)
        #expect(next.rowsAdded(["x", "y"], playNext: true) == [2, 1])
        let end = PlaybackSession(queue: [entry("a", current: true), entry("b"), entry("x")], canEdit: true)
        #expect(end.rowsAdded(["x"], playNext: false) == [2])
        #expect(end.rowsAdded(["z"], playNext: false).isEmpty)
        #expect(end.rowsAdded(["x", "y", "z", "w"], playNext: false).isEmpty)
    }
}
