import Foundation
import Catalog
import InnerTube
import Library
import os
import Testing

private struct Failure: Error {}


private func playlist(_ id: String, title: String = "T") -> Playlist { Playlist(browseId: id, title: title) }

private extension SidebarLoader {
    static let stub = SidebarLoader(
        playlists: { [] }, create: { _ in "NEW" }, edit: { _, _ in [] }, delete: { _ in }, removeFromLibrary: { _ in },
        isOwned: { _ in false })
}

private actor RemovalGate {
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async { await withCheckedContinuation { continuation = $0 } }
    func open() { continuation?.resume(); continuation = nil }
}

@MainActor
private func makeModel(_ loader: SidebarLoader, signedIn isSignedIn: Bool = true, toasts: ToastCenter = ToastCenter()) -> SidebarModel {
    SidebarModel(loader: loader, isSignedIn: { isSignedIn }, toasts: toasts)
}

@MainActor
private func ids(_ model: SidebarModel) -> [String] {
    if case .loaded(let playlists) = model.state { playlists.map(\.browseId) } else { [] }
}

@MainActor
struct SidebarModelTests {
    @Test func anEndedSessionDiscardsACreateAndRollsBackARemovalWithoutAToast() async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VLPL1")] }
        loader.create = { _ in throw InnerTubeError.sessionEnded }
        loader.delete = { _ in throw InnerTubeError.sessionEnded }
        let toasts = ToastCenter()
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        #expect(await model.create(NewPlaylistDraft()) == .discarded)
        #expect(await model.delete("VLPL1") == false)
        #expect(ids(model).contains("VLPL1"))
        #expect(toasts.message == nil)
    }

    @Test func guestLoadsEmptyList() async {
        let model = makeModel(.stub, signedIn: false)
        await model.load()
        guard case .loaded(let playlists) = model.state else { Issue.record("expected loaded"); return }
        #expect(playlists.isEmpty)
    }

    @Test func pinsLikedMusicFirstWithoutDuplicating() {
        let other = playlist("VLother")
        let liked = Playlist(browseId: Route.likedMusicBrowseId, title: "Liked")
        #expect(SidebarModel.pinningLikedMusic([other, liked]) == [liked, other])
    }

    @Test func addsLikedMusicWhenMissing() {
        let other = playlist("VLother")
        let result = SidebarModel.pinningLikedMusic([other])
        #expect(result.count == 2)
        #expect(result[0].browseId == Route.likedMusicBrowseId)
        #expect(result[1] == other)
    }

    @Test func failureShowsFailedAndRefreshFailureKeepsTheList() async {
        var loader = SidebarLoader.stub
        loader.playlists = { throw Failure() }
        let model = makeModel(loader)
        await model.load()
        guard case .failed = model.state else { Issue.record("expected failed"); return }

        let counter = CallLog()
        loader.playlists = {
            counter.record("x")
            if counter.all.count > 1 { throw Failure() }
            return [playlist("VL1")]
        }
        let second = makeModel(loader)
        await second.load()
        await second.load()
        #expect(ids(second) == ["VLLM", "VL1"])
    }

    @Test func refreshKeepsTheLoadedListVisible() async {
        var loader = SidebarLoader.stub
        loader.playlists = {
            try await Task.sleep(for: .milliseconds(40))
            return [playlist("VL1")]
        }
        let model = makeModel(loader)
        await model.load()
        let refresh = Task { await model.load() }
        try? await Task.sleep(for: .milliseconds(10))
        #expect(ids(model) == ["VLLM", "VL1"])
        await refresh.value
    }

    @Test func createInsertsUnderLikedMusicAndSurvivesALaggingList() async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1")] }
        loader.create = { _ in "NEW" }
        let model = makeModel(loader)
        await model.load()
        let result = await model.create(NewPlaylistDraft(title: "  Road trip  "))
        #expect(result == .created("VLNEW"))
        #expect(ids(model) == ["VLLM", "VLNEW", "VL1"])
        guard case .loaded(let list) = model.state else { return }
        #expect(list[1].title == "Road trip")
        await model.load()
        #expect(ids(model) == ["VLLM", "VLNEW", "VL1"])
        #expect(model.ownership(of: "VLNEW") == true)
    }

    @Test func pendingInsertIsDroppedOnceTheServerListHasIt() async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VLNEW", title: "Server name")] }
        let synced = makeModel(loader)
        await synced.load()
        _ = await synced.create(NewPlaylistDraft(title: "A"))
        await synced.load()
        guard case .loaded(let list) = synced.state else { return }
        #expect(list.map(\.browseId) == ["VLLM", "VLNEW"])
        #expect(list[1].title == "Server name")
    }

    @Test func networkErrorOnCreateMeansItMayExistAndIsNeverResent() async {
        let calls = CallLog()
        var loader = SidebarLoader.stub
        loader.create = { _ in
            calls.record("create")
            throw InnerTubeError.network(.timedOut)
        }
        let model = makeModel(loader)
        await model.load()
        #expect(await model.create(NewPlaylistDraft(title: "A")) == .mayExist)
        #expect(calls.all == ["create"])
        #expect(ids(model) == ["VLLM"])
    }

    @Test(arguments: [InnerTubeError.unexpectedResponse, .httpStatus(502)])
    func ambiguousServerErrorsOnCreateMeanItMayExist(error: InnerTubeError) async {
        var loader = SidebarLoader.stub
        loader.create = { _ in throw error }
        let model = makeModel(loader)
        await model.load()
        #expect(await model.create(NewPlaylistDraft(title: "A")) == .mayExist)
    }

    @Test func clientErrorOnCreateFails() async {
        var loader = SidebarLoader.stub
        loader.create = { _ in throw InnerTubeError.httpStatus(400) }
        let model = makeModel(loader)
        await model.load()
        #expect(await model.create(NewPlaylistDraft(title: "A")) == .failed)
    }

    @Test func otherCreateErrorsFail() async {
        var loader = SidebarLoader.stub
        loader.create = { _ in throw Failure() }
        let model = makeModel(loader)
        await model.load()
        #expect(await model.create(NewPlaylistDraft(title: "A")) == .failed)
    }

    @Test func deleteIsNotUndoneByALaggingList() async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1"), playlist("VL2")] }
        let model = makeModel(loader)
        await model.load()
        #expect(await model.delete("VL1"))
        #expect(ids(model) == ["VLLM", "VL2"])
        await model.load()
        #expect(ids(model) == ["VLLM", "VL2"])
        loader.playlists = { [playlist("VL2")] }
        let fresh = makeModel(loader)
        await fresh.load()
        #expect(ids(fresh) == ["VLLM", "VL2"])
    }

    @Test func failedDeleteAndRemoveRollBackWithAToast() async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1"), playlist("VL2")] }
        loader.delete = { _ in throw Failure() }
        loader.removeFromLibrary = { _ in throw Failure() }
        let toasts = ToastCenter()
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        #expect(await model.delete("VL1") == false)
        #expect(ids(model) == ["VLLM", "VL1", "VL2"])
        #expect(toasts.message != nil)
        #expect(await model.removeFromLibrary("VL2") == false)
        #expect(ids(model) == ["VLLM", "VL1", "VL2"])
    }

    @Test func removeFromLibrarySendsTheBrowseId() async {
        let calls = CallLog()
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1")] }
        loader.removeFromLibrary = { id in calls.record(id) }
        let model = makeModel(loader)
        await model.load()
        #expect(await model.removeFromLibrary("VL1"))
        #expect(calls.all == ["VL1"])
        #expect(ids(model) == ["VLLM"])
    }

    @Test func applyLibraryChangeInsertsAndRemoves() async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1")] }
        let model = makeModel(loader)
        await model.load()
        model.applyLibraryChange(playlist("VL9"), saved: true)
        #expect(ids(model) == ["VLLM", "VL9", "VL1"])
        model.applyLibraryChange(playlist("VL1"), saved: false)
        #expect(ids(model) == ["VLLM", "VL9"])
        model.applyLibraryChange(playlist("VL1"), saved: true)
        #expect(ids(model) == ["VLLM", "VL9", "VL1"])
    }

    @Test func listsIsTrueOnlyForALoadedPlaylist() async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1")] }
        let model = makeModel(loader)
        #expect(!model.lists("VL1"))
        await model.load()
        #expect(model.lists("VL1"))
        #expect(!model.lists("VL2"))
    }

    @Test func ownershipPrefixRulesAndCache() async {
        let calls = CallLog()
        var loader = SidebarLoader.stub
        loader.isOwned = { id in
            calls.record(id)
            return id == "VLmine"
        }
        let model = makeModel(loader)
        #expect(model.ownership(of: Route.likedMusicBrowseId) == nil)
        #expect(model.ownership(of: "VLRDCLAK1") == false)
        #expect(model.ownership(of: "VLOLAK5uy_x") == false)
        #expect(model.ownership(of: "VLRDEM1") == false)
        #expect(model.ownership(of: "VLmine") == nil)
        await model.resolveOwnership("VLmine")
        await model.resolveOwnership("VLmine")
        await model.resolveOwnership("VLsaved")
        await model.resolveOwnership("VLRDCLAK1")
        await model.resolveOwnership(Route.likedMusicBrowseId)
        #expect(model.ownership(of: "VLmine") == true)
        #expect(model.ownership(of: "VLsaved") == false)
        #expect(calls.all == ["VLmine", "VLsaved"])
    }

    @Test func failedOwnershipLookupStaysUnknown() async {
        var loader = SidebarLoader.stub
        loader.isOwned = { _ in throw Failure() }
        let model = makeModel(loader)
        await model.resolveOwnership("VL1")
        #expect(model.ownership(of: "VL1") == nil)
    }

    @Test func resetDropsInFlightResultsAndTheCaches() async {
        var loader = SidebarLoader.stub
        loader.playlists = {
            try await Task.sleep(for: .milliseconds(40))
            return [playlist("VLold")]
        }
        let model = makeModel(loader)
        _ = await model.create(NewPlaylistDraft(title: "A"))
        let task = Task { await model.load() }
        try? await Task.sleep(for: .milliseconds(10))
        model.reset()
        await task.value
        guard case .loading = model.state else { Issue.record("expected loading"); return }
        #expect(model.ownership(of: "VLNEW") == nil)
        loader.playlists = { [playlist("VLnew")] }
        let next = makeModel(loader)
        await next.load()
        #expect(ids(next) == ["VLLM", "VLnew"])
    }

    @Test func loadAfterResetEndsLoaded() async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1")] }
        let model = makeModel(loader)
        model.reset()
        await model.load()
        #expect(ids(model) == ["VLLM", "VL1"])
    }

    @Test func mutationResultAfterResetIsDiscarded() async {
        var loader = SidebarLoader.stub
        loader.create = { _ in
            try await Task.sleep(for: .milliseconds(40))
            return "NEW"
        }
        let model = makeModel(loader)
        await model.load()
        let task = Task { await model.create(NewPlaylistDraft(title: "A")) }
        try? await Task.sleep(for: .milliseconds(10))
        model.reset()
        #expect(await task.value == .discarded)
    }

    /// On an account change the toasts reset before the sidebar does; an add landing in between must stay silent.
    @Test(arguments: [false, true]) func addFinishingAfterToastResetShowsNothing(fails: Bool) async {
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1", title: "Mix")] }
        loader.edit = { _, _ in
            try await Task.sleep(for: .milliseconds(40))
            if fails { throw URLError(.badServerResponse) }
            return [AddedPlaylistRow(videoId: "a", setVideoId: "s1")]
        }
        let manager = UndoManager()
        manager.groupsByEvent = false
        let toasts = ToastCenter()
        toasts.attach(manager)
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        let task = Task { await model.add(videoIds: ["a"], to: "VL1") }
        try? await Task.sleep(for: .milliseconds(10))
        toasts.reset()
        await task.value
        #expect(toasts.toast == nil)
        #expect(!manager.canUndo)
    }

    @Test func addSendsOneBatchedEditAndUndoRemovesTheAddedRows() async {
        let calls = CallLog()
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1", title: "Mix")] }
        loader.edit = { id, edits in
            calls.record("\(id) \(edits)")
            return edits.contains { if case .add = $0 { true } else { false } } ? [AddedPlaylistRow(videoId: "a", setVideoId: "s1")] : []
        }
        let toasts = ToastCenter()
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        await model.add(videoIds: ["a", "b"], to: "VL1")
        #expect(calls.all.count == 1)
        #expect(model.ownership(of: "VL1") == true)
        toasts.undo()
        for _ in 0..<20 { await Task.yield() }
        #expect(calls.all.last?.contains("remove") == true)
    }

    @Test func redoAddsAgainAndUndoAfterItRemovesTheNewRows() async {
        let calls = CallLog()
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1", title: "Mix")] }
        loader.edit = { id, edits in
            calls.record("\(edits)")
            return edits.compactMap { if case .add(let id) = $0 { AddedPlaylistRow(videoId: id, setVideoId: "s\(calls.all.count)") } else { nil } }
        }
        let manager = UndoManager()
        manager.groupsByEvent = false
        let toasts = ToastCenter()
        toasts.attach(manager)
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        await model.add(videoIds: ["a"], to: "VL1")
        #expect(manager.undoActionName == "Add to Playlist")
        manager.undo()
        for _ in 0..<20 { await Task.yield() }
        #expect(calls.all.count == 2 && calls.all[1].contains("remove"))
        manager.redo()
        for _ in 0..<20 { await Task.yield() }
        #expect(calls.all.count == 3 && calls.all[2].contains("add"))
        manager.undo()
        for _ in 0..<20 { await Task.yield() }
        #expect(calls.all.count == 4 && calls.all[3].contains("setVideoId: \"s3\""))
    }

    @Test func undoAfterAnIdentityChangeSendsNothing() async {
        let calls = CallLog()
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1", title: "Mix")] }
        loader.edit = { id, edits in calls.record("\(id) \(edits)"); return [AddedPlaylistRow(videoId: "a", setVideoId: "s1")] }
        let toasts = ToastCenter()
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        await model.add(videoIds: ["a"], to: "VL1")
        model.reset()
        toasts.undo()
        for _ in 0..<20 { await Task.yield() }
        #expect(calls.all.count == 1)
    }

    enum Reset: CaseIterable { case none, sidebar, toastsOnly }

    @Test(arguments: Reset.allCases)
    func redoQueuedBehindAnInFlightUndoIsSentOnlyIfTheIdentityIsUnchanged(reset: Reset) async {
        let calls = CallLog()
        let gate = RemovalGate()
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VL1", title: "Mix")] }
        loader.edit = { _, edits in
            calls.record("\(edits)")
            if edits.contains(where: { if case .remove = $0 { true } else { false } }) { await gate.wait() }
            return [AddedPlaylistRow(videoId: "a", setVideoId: "s1")]
        }
        let manager = UndoManager()
        manager.groupsByEvent = false
        let toasts = ToastCenter()
        toasts.attach(manager)
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        await model.add(videoIds: ["a"], to: "VL1")
        manager.undo()
        for _ in 0..<20 { await Task.yield() }
        manager.redo()
        switch reset {
        case .none: break
        case .sidebar: model.reset()
        case .toastsOnly: toasts.reset()
        }
        await gate.open()
        for _ in 0..<20 { await Task.yield() }
        #expect(calls.all.count == (reset == .none ? 3 : 2))
    }

    @Test func addingNothingNewReportsAlreadyThere() async {
        let toasts = ToastCenter()
        let model = makeModel(.stub, toasts: toasts)
        await model.add(videoIds: ["a"], to: "VL1")
        #expect(toasts.toast != nil && toasts.toast?.undo == nil)
    }

    @Test func failedAddShowsAnErrorWithoutUndo() async {
        var loader = SidebarLoader.stub
        loader.edit = { _, _ in throw Failure() }
        let toasts = ToastCenter()
        let model = makeModel(loader, toasts: toasts)
        await model.add(videoIds: ["a"], to: "VL1")
        #expect(toasts.toast != nil && toasts.toast?.undo == nil)
        #expect(model.ownership(of: "VL1") == nil)
    }

    enum RejectedAction: CaseIterable {
        case delete, removeFromLibrary, add, undoAdd, redoAdd

        var failingEdit: Int { self == .redoAdd ? 3 : self == .undoAdd ? 2 : 1 }
        var failure: LocalizedStringResource {
            switch self {
            case .delete, .removeFromLibrary: "Couldn't update your library"
            case .add: "Couldn't add to \("T")"
            case .undoAdd: "Couldn't undo"
            case .redoAdd: "Couldn't redo"
            }
        }
    }

    @Test(arguments: RejectedAction.allCases, [InnerTubeError.sessionEnded, .unauthorized])
    func aRejectedChangeSpeaksOnlyWhenTheSessionSurvived(action: RejectedAction, error: InnerTubeError) async {
        let edits = OSAllocatedUnfairLock(initialState: 0)
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VLPL1")] }
        loader.delete = { _ in throw error }
        loader.removeFromLibrary = { _ in throw error }
        loader.edit = { _, batch in
            if edits.withLock({ $0 += 1; return $0 }) == action.failingEdit { throw error }
            return batch.compactMap { if case .add(let id) = $0 { AddedPlaylistRow(videoId: id, setVideoId: "n" + id.rawValue) } else { nil } }
        }
        let manager = UndoManager()
        manager.groupsByEvent = false
        let toasts = ToastCenter()
        toasts.attach(manager)
        let model = makeModel(loader, toasts: toasts)
        await model.load()

        switch action {
        case .delete: #expect(await model.delete("VLPL1") == false)
        case .removeFromLibrary: #expect(await model.removeFromLibrary("VLPL1") == false)
        case .add: await model.add(videoIds: ["a"], to: "VLPL1")
        case .undoAdd, .redoAdd:
            await model.add(videoIds: ["a"], to: "VLPL1")
            manager.undo()
            if action == .redoAdd {
                for _ in 0..<200 where edits.withLock({ $0 }) < 2 { try? await Task.sleep(for: .milliseconds(10)) }
                manager.redo()
            }
        }
        if action == .add || action == .undoAdd || action == .redoAdd {
            for _ in 0..<200 where edits.withLock({ $0 }) < action.failingEdit { try? await Task.sleep(for: .milliseconds(10)) }
        }
        // Silence has nothing to wait on: give the failure path time to run.
        try? await Task.sleep(for: .milliseconds(100))

        #expect(ids(model).contains("VLPL1"))
        if error != .sessionEnded {
            #expect(toasts.message == action.failure)
        } else if action.failingEdit == 1 {
            #expect(toasts.message == nil)
        } else {
            #expect(toasts.message != action.failure)
        }
    }

    @Test(arguments: [
        (InnerTubeError.sessionEnded, SidebarModel.CreateResult.discarded), (.unauthorized, .failed), (.httpStatus(429), .failed),
    ])
    func aRefusedCreateIsNeverReportedAsPossiblyDone(error: InnerTubeError, result: SidebarModel.CreateResult) async {
        var loader = SidebarLoader.stub
        loader.create = { _ in throw error }
        #expect(await makeModel(loader).create(NewPlaylistDraft()) == result)
    }

    @Test(arguments: [InnerTubeError.sessionEnded, .unauthorized])
    func aFailedOwnershipLookupHandsBackItsError(error: InnerTubeError) async {
        var loader = SidebarLoader.stub
        loader.isOwned = { _ in throw error }
        let model = makeModel(loader)
        #expect(await model.resolveOwnership("VLPL1") as? InnerTubeError == error)
        #expect(model.ownership(of: "VLPL1") == nil)
    }

    @Test func aLookupForTheOldAccountDoesNotReportItsFailure() async {
        let gate = RemovalGate()
        let entered = OSAllocatedUnfairLock(initialState: false)
        var loader = SidebarLoader.stub
        loader.isOwned = { _ in
            entered.withLock { $0 = true }
            await gate.wait()
            throw Failure()
        }
        let model = makeModel(loader)
        let lookup = Task { await model.resolveOwnership("VLPL1") }
        for _ in 0..<200 where !entered.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
        model.reset()
        await gate.open()
        #expect(await lookup.value is CancellationError)
    }

    /// On an account change the toasts reset before the sidebar does. A change that ends in between belongs to the old account.
    @Test(arguments: [false, true]) func changesFinishingAfterToastResetAreDiscarded(fails: Bool) async {
        let toasts = ToastCenter()
        let answer: @Sendable () async throws -> Void = {
            await toasts.reset()
            if fails { throw Failure() }
        }
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VLPL1")] }
        loader.create = { _ in try await answer(); return "NEW" }
        loader.delete = { _ in try await answer() }
        loader.isOwned = { _ in try await answer(); return false }
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        #expect(await model.create(NewPlaylistDraft()) == .discarded)
        #expect(await model.resolveOwnership("VLPL1") is CancellationError)
        #expect(model.ownership(of: "VLPL1") == nil)
        #expect(await model.delete("VLPL1") == false)
        #expect(toasts.message == nil)
    }

    /// A sign-out that fails resets the toasts but keeps the account, so its error must still show.
    @Test func aRejectedChangeAfterAFailedSignOutStillReports() async {
        let toasts = ToastCenter()
        let reject: @Sendable () async throws -> Void = {
            await toasts.reset()
            throw InnerTubeError.unauthorized
        }
        var loader = SidebarLoader.stub
        loader.playlists = { [playlist("VLPL1")] }
        loader.create = { _ in try await reject(); return "NEW" }
        loader.delete = { _ in try await reject() }
        loader.isOwned = { _ in try await reject(); return false }
        let model = makeModel(loader, toasts: toasts)
        await model.load()
        #expect(await model.create(NewPlaylistDraft()) == .failed)
        #expect(await model.resolveOwnership("VLPL1") as? InnerTubeError == .unauthorized)
        #expect(await model.delete("VLPL1") == false)
        #expect(ids(model).contains("VLPL1"))
        #expect(toasts.message != nil)
    }

    /// AC-12: a click while the hover lookup is in flight must learn how that lookup ended, or it shows the generic toast.
    @Test func aLookupThatJoinsOneInFlightLearnsThatTheSessionEnded() async {
        let gate = RemovalGate()
        let entered = OSAllocatedUnfairLock(initialState: false)
        var loader = SidebarLoader.stub
        loader.isOwned = { _ in
            entered.withLock { $0 = true }
            await gate.wait()
            throw InnerTubeError.sessionEnded
        }
        let model = makeModel(loader)
        let hover = Task { await model.resolveOwnership("VLPL1") }
        for _ in 0..<200 where !entered.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
        let click = Task { await model.resolveOwnership("VLPL1") }
        // Lets the click reach the in-flight lookup before it is answered.
        try? await Task.sleep(for: .milliseconds(100))
        await gate.open()
        _ = await hover.value
        #expect(await click.value as? InnerTubeError == .sessionEnded)
    }
}
