import Catalog
import Foundation
import InnerTube
import Library
import SharedKernel
import Testing

private final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [[PlaylistEdit]] = []

    var all: [[PlaylistEdit]] { lock.withLock { requests } }
    func record(_ edits: [PlaylistEdit]) { lock.withLock { requests.append(edits) } }
}

private struct Failure: Error {}

private func ownPage(_ ids: [String]) -> PlaylistPage {
    PlaylistPage(
        header: PageHeader(title: "Mine", description: "d"),
        tracks: Page(items: ids.map { Track(videoId: VideoID(stringLiteral: $0), title: $0, playlistSetVideoId: "s" + $0) }, continuation: nil),
        sectionsContinuation: nil, isOwned: true, privacy: .private)
}

@MainActor
private func loadedModel(_ ids: [String], sent: Sent, toasts: ToastCenter, failing: Bool = false) async -> EntityModel {
    var loader = EntityLoader.stub
    loader.playlist = { _ in ownPage(ids) }
    loader.edit = { _, edits in
        sent.record(edits)
        if failing { throw Failure() }
        return []
    }
    let model = EntityModel(kind: .playlist(browseId: "VLPL1"), loader: loader, isSignedIn: { true }, toasts: toasts, onLibraryChange: { _ in })
    await model.load()
    return model
}

@MainActor
private func order(_ model: EntityModel) -> [String] {
    if case .loaded(let content) = model.state { content.tracks.map(\.videoId.rawValue) } else { [] }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor
struct PlaylistDragReorderTests {
    @Test func droppingTwoSelectedRowsSendsOneRequestOneToastAndOneUndo() async {
        let sent = Sent()
        let toasts = ToastCenter()
        let model = await loadedModel(["a", "b", "c", "d", "e"], sent: sent, toasts: toasts)
        model.moveRows(["sb", "sd"], before: "sa")
        #expect(order(model) == ["b", "d", "a", "c", "e"])
        #expect(await waitUntil { toasts.toast?.undo != nil })
        #expect(sent.all == [[.move(setVideoId: "sb", before: "sa"), .move(setVideoId: "sd", before: "sa")]])
        #expect(toasts.message.map { String(localized: $0) } == "Moved 2 songs")
    }

    @Test func undoOfABlockMoveRestoresTheOrderWithOneRequestAndRedoReplaysIt() async {
        let sent = Sent()
        let toasts = ToastCenter()
        let manager = UndoManager()
        manager.groupsByEvent = false
        toasts.attach(manager)
        let model = await loadedModel(["a", "b", "c", "d", "e"], sent: sent, toasts: toasts)
        model.moveRows(["sb", "sd"], before: "sa")
        #expect(await waitUntil { toasts.toast?.undo != nil })
        toasts.undo()
        #expect(await waitUntil { order(model) == ["a", "b", "c", "d", "e"] && sent.all.count == 2 })
        let undoRequest = sent.all[1]
        #expect(undoRequest.count == 2)
        #expect(undoRequest.compactMap { if case .move(let id, _) = $0 { id } else { nil } } == ["sb", "sd"])
        #expect(manager.canRedo)
        manager.redo()
        #expect(await waitUntil { order(model) == ["b", "d", "a", "c", "e"] && sent.all.count == 3 })
        #expect(sent.all[2].count == 2)
    }

    @Test func rowsThatAreNotInThePlaylistAreIgnored() async {
        let sent = Sent()
        let toasts = ToastCenter()
        let model = await loadedModel(["a", "b", "c"], sent: sent, toasts: toasts)
        model.moveRows(["foreign"], before: "sa")
        model.moveRows(["sb"], before: "missing")
        for _ in 0..<20 { await Task.yield() }
        #expect(order(model) == ["a", "b", "c"])
        #expect(sent.all.isEmpty)
        #expect(toasts.toast == nil)
    }

    @Test func aSingleRowKeepsTheExistingToast() async {
        let toasts = ToastCenter()
        let model = await loadedModel(["a", "b", "c"], sent: Sent(), toasts: toasts)
        model.moveRows(["sc"], before: "sa")
        #expect(await waitUntil { toasts.toast?.undo != nil })
        #expect(toasts.message == "Moved in playlist")
    }

    @Test func droppingOnTheLowerHalfOfARowPlacesTheRowAfterIt() async {
        let sent = Sent()
        let model = await loadedModel(["a", "b", "c", "d"], sent: sent, toasts: ToastCenter())
        model.moveRows(["sa"], before: "sd")
        #expect(order(model) == ["b", "c", "a", "d"])
        #expect(await waitUntil { sent.all.count == 1 })
    }

    @Test func droppingAfterTheLastRowMovesToTheEndOfThePlaylist() async {
        let sent = Sent()
        let model = await loadedModel(["a", "b", "c"], sent: sent, toasts: ToastCenter())
        model.moveRows(["sa"], before: nil)
        #expect(order(model) == ["b", "c", "a"])
        #expect(await waitUntil { sent.all == [[.move(setVideoId: "sa", before: nil)]] })
    }

    @Test func aDropThatKeepsTheOrderSendsNothingAndShowsNoToast() async {
        let sent = Sent()
        let toasts = ToastCenter()
        let model = await loadedModel(["a", "b", "c"], sent: sent, toasts: toasts)
        model.moveRows(["sb"], before: "sc")
        model.moveRows(["sb"], before: "sb")
        model.moveRows(["sa", "sb"], before: "sc")
        for _ in 0..<20 { await Task.yield() }
        #expect(order(model) == ["a", "b", "c"])
        #expect(sent.all.isEmpty)
        #expect(toasts.toast == nil)
    }

    @Test func aNonContiguousSelectionBecomesOneBlockInListOrder() async {
        let model = await loadedModel(["a", "b", "c", "d", "e"], sent: Sent(), toasts: ToastCenter())
        model.moveRows(["sd", "sb"], before: "se")
        #expect(order(model) == ["a", "c", "b", "d", "e"])
    }

    @Test func aFailedBlockMoveRestoresTheWholeBlockAndReportsTheError() async {
        let toasts = ToastCenter()
        let model = await loadedModel(["a", "b", "c", "d", "e"], sent: Sent(), toasts: toasts, failing: true)
        model.moveRows(["sb", "sd"], before: "sa")
        #expect(order(model) == ["b", "d", "a", "c", "e"])
        #expect(await waitUntil { order(model) == ["a", "b", "c", "d", "e"] })
        #expect(toasts.message == "Couldn't update the playlist")
    }
}
