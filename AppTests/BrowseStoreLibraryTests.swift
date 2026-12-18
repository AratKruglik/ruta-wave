import Catalog
import Foundation
import Library
import Testing

private struct Failure: Error {}

private let album = MusicItem.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1")))
private let playlist = Playlist(browseId: "VLPL1", title: "P")

private final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var all: [String] { lock.withLock { recorded } }
    func record(_ call: String) { lock.withLock { recorded.append(call) } }
}

@MainActor
private func makeStore(
    sent: Sent, toasts: ToastCenter = ToastCenter(), fails: Bool = false, signedIn: Bool = true, delay: Duration? = nil
) -> BrowseStore {
    var entities = EntityLoader.stub
    entities.save = { id, saved in
        sent.record("\(id):\(saved)")
        if let delay { try? await Task.sleep(for: delay) }
        if fails { throw Failure() }
    }
    return BrowseStore(
        loader: BrowseLoader(page: { _ in throw Failure() }, more: { _ in throw Failure() }),
        searchLoader: .stub, entityLoader: entities, libraryLoader: .stub, toasts: toasts, isSignedIn: { signedIn }, pageId: { nil })
}

@MainActor
struct BrowseStoreLibraryTests {
    @Test func savingAnAlbumSendsItsAudioPlaylistAndOffersUndo() async {
        let sent = Sent()
        let toasts = ToastCenter()
        let store = makeStore(sent: sent, toasts: toasts)
        await store.setSaved(album, true)
        #expect(sent.all == ["OLAK1:true"])
        #expect(store.albumOverrides["MPREb1"] == true)
        #expect(toasts.toast?.undo != nil)
    }

    @Test func undoSendsTheInverse() async {
        let sent = Sent()
        let toasts = ToastCenter()
        let store = makeStore(sent: sent, toasts: toasts)
        await store.setSaved(album, true)
        toasts.undo()
        for _ in 0..<200 where sent.all.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(sent.all == ["OLAK1:true", "OLAK1:false"])
        #expect(store.albumOverrides["MPREb1"] == false)
    }

    @Test func aFailureRevertsTheOverrideAndShowsAnError() async {
        let sent = Sent()
        let toasts = ToastCenter()
        let store = makeStore(sent: sent, toasts: toasts, fails: true)
        await store.setSaved(album, true)
        #expect(store.albumOverrides["MPREb1"] == nil)
        #expect(toasts.toast?.undo == nil)
        #expect(toasts.toast != nil)
    }

    @Test func removingAPlaylistUpdatesTheSidebarChange() async {
        let sent = Sent()
        let store = makeStore(sent: sent)
        await store.setSaved(.playlist(playlist), false)
        #expect(sent.all == ["PL1:false"])
        #expect(store.lastPlaylistChange?.saved == false)
        #expect(store.lastPlaylistChange?.playlist == playlist)
    }

    @Test func aResetBeforeTheResponseLeavesNothing() async {
        let sent = Sent()
        let toasts = ToastCenter()
        let store = makeStore(sent: sent, toasts: toasts, delay: .milliseconds(50))
        let task = Task { await store.setSaved(album, true) }
        await Task.yield()
        store.reset()
        await task.value
        #expect(toasts.toast == nil)
        #expect(store.albumOverrides.isEmpty)
    }

    @Test func aGuestSendsNothing() async {
        let sent = Sent()
        let store = makeStore(sent: sent, signedIn: false)
        await store.setSaved(album, true)
        #expect(sent.all.isEmpty)
    }
}
