import Catalog
import Foundation
import InnerTube
import Library
import SharedKernel
import Testing

private func track(_ id: String) -> Track { Track(videoId: VideoID(stringLiteral: id), title: id) }

/// A two-song first page whose next page fails with `error`.
@MainActor
private func pagedPlaylist(failingWith error: any Error & Sendable) async -> EntityModel {
    var loader = EntityLoader.stub
    loader.playlist = { _ in
        PlaylistPage(
            header: PageHeader(title: "P"), tracks: Page(items: [track("a"), track("b")], continuation: "t1"),
            sectionsContinuation: nil, isOwned: false)
    }
    loader.moreTracks = { _ in throw error }
    let model = EntityModel(
        kind: .playlist(browseId: "VLPL1"), loader: loader, isSignedIn: { true }, toasts: ToastCenter(),
        onLibraryChange: { _ in })
    await model.load()
    return model
}

@MainActor
struct HardeningAcceptanceTests {
    /// AC-6
    @Test func aRateLimitedLikeAllTellsTheCountAndTheReason() async {
        var attempts = 0
        let toasts = ToastCenter()
        let model = await acceptanceModel(player: AcceptancePlayer(), toasts: toasts, rate: { _, _ in
            attempts += 1
            if attempts == 121 { throw InnerTubeError.httpStatus(429) }
        })
        model.rateAll(.like) { RateAllList(ids: acceptanceIds(500)) }
        #expect(await acceptanceWait { toasts.message != nil })
        #expect(toasts.message == "Liked \(120) of \(500) songs. YouTube Music is limiting requests, try again later")
        #expect(attempts == 121)
    }

    /// AC-10
    @Test func likeAllRatesTheLoadedSongsAndSaysTheRestCouldNotBeLoaded() async {
        var rated: [VideoID] = []
        let toasts = ToastCenter()
        let player = await acceptanceModel(player: AcceptancePlayer(), toasts: toasts, rate: { id, _ in rated.append(id) })
        let playlist = await pagedPlaylist(failingWith: URLError(.timedOut))
        player.rateAll(.like) { try await playlist.allTrackIds() }
        #expect(await acceptanceWait { toasts.message != nil })
        #expect(rated == ["a", "b"])
        #expect(toasts.message == "Liked \(2) songs. The rest couldn't be loaded")
    }

    /// AC-11
    @Test func a401WhileLoadingPagesRatesNothingAndShowsNoToast() async {
        var rated: [VideoID] = []
        var loaded = false
        let toasts = ToastCenter()
        let player = await acceptanceModel(player: AcceptancePlayer(), toasts: toasts, rate: { id, _ in rated.append(id) })
        let playlist = await pagedPlaylist(failingWith: InnerTubeError.sessionEnded)
        player.rateAll(.like) {
            defer { loaded = true }
            return try await playlist.allTrackIds()
        }
        #expect(await acceptanceWait { loaded })
        for _ in 0..<50 { await Task.yield() }
        #expect(rated.isEmpty)
        #expect(toasts.message == nil)
    }

    /// AC-12: the sign-in sheet explains the failure, so saving to the library shows no error toast.
    @Test func savingWithAnEndedSessionRollsBackWithoutAToast() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in
            PlaylistPage(header: PageHeader(title: "P"), tracks: Page(items: [track("a")], continuation: nil),
                sectionsContinuation: nil, isOwned: false)
        }
        loader.save = { _, _ in throw InnerTubeError.sessionEnded }
        let toasts = ToastCenter()
        let model = EntityModel(
            kind: .playlist(browseId: "VLPL1"), loader: loader, isSignedIn: { true }, toasts: toasts,
            onLibraryChange: { _ in })
        await model.load()
        func isSaved() -> Bool? {
            if case .loaded(let content) = model.state { content.isSaved } else { nil }
        }
        model.toggleSaved()
        #expect(isSaved() == true)
        #expect(await acceptanceWait { isSaved() == false })
        #expect(toasts.message == nil)
    }

    /// AC-12: the same for adding songs to a playlist from the sidebar.
    @Test func addingToAPlaylistWithAnEndedSessionShowsNoToast() async {
        let loader = SidebarLoader(
            playlists: { [] }, create: { _ in "NEW" }, edit: { _, _ in throw InnerTubeError.sessionEnded },
            delete: { _ in }, removeFromLibrary: { _ in }, isOwned: { _ in false })
        let toasts = ToastCenter()
        let model = SidebarModel(loader: loader, isSignedIn: { true }, toasts: toasts)
        await model.add(videoIds: ["a"], to: "VLPL1")
        #expect(toasts.message == nil)
    }

    /// AC-20
    @Test(arguments: [true, false])
    func aDropOnTheQueueIsRefusedWhileItIsLocked(duringAd: Bool) async {
        let player = AcceptancePlayer()
        if duringAd { player.isAd = true } else { player.isReady = false }
        let toasts = ToastCenter()
        let model = await acceptanceModel(player: player, toasts: toasts)
        #expect(!model.enqueue([TrackDrag(videoIds: ["a"])], playNext: false))
        #expect(player.enqueued.isEmpty)
        player.isAd = false
        player.isReady = true
        #expect(model.enqueue([TrackDrag(videoIds: ["a"])], playNext: false))
        #expect(player.enqueued == [["a"]])
    }

    /// AC-22
    @Test func aDropWithSeveralPayloadsIsOneBatchWithOneUndo() async {
        let player = AcceptancePlayer()
        let toasts = ToastCenter()
        let model = await acceptanceModel(player: player, toasts: toasts)
        let ids = acceptanceIds(240)
        let drags = [TrackDrag(videoIds: ids[..<120].map(\.rawValue)), TrackDrag(videoIds: ids[120...].map(\.rawValue))]
        #expect(model.enqueue(drags, playNext: false))
        #expect(player.enqueued == [Array(ids.prefix(200))])
        player.apply(Array(ids.prefix(200)))
        #expect(await acceptanceWait { toasts.message != nil })
        #expect(toasts.message == "Added the first \(200) of \(240) songs to the queue")
        toasts.undo()
        #expect(player.removals == 200)
    }
}
