import Catalog
import Foundation
import InnerTube
import Library
import SharedKernel
import Testing

private struct Failure: Error {}


private func entry(_ id: String, token: String? = "tok") -> HistoryEntry {
    HistoryEntry(song: Track(videoId: VideoID(stringLiteral: id), title: id), feedbackToken: token.map { "\($0)-\(id)" })
}

@MainActor
private func makeModel(_ loader: LibraryLoader, toasts: ToastCenter = ToastCenter(), pageId: String? = nil) -> HistoryModel {
    HistoryModel(loader: loader, toasts: toasts, pageId: pageId)
}

@MainActor
private func days(_ model: HistoryModel) -> [HistoryDay] {
    if case .loaded(let days) = model.state { days } else { [] }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private final class BatchLog: @unchecked Sendable {
    private let lock = NSLock()
    private var batches: [[String]] = []
    func record(_ tokens: [String]) { lock.withLock { batches.append(tokens) } }
    var all: [[String]] { lock.withLock { batches } }
}

@MainActor
private final class Gate {
    var isOpen = false
    private(set) var toasts: ToastCenter!

    init() {
        toasts = ToastCenter { [weak self] _ in
            while self?.isOpen == false, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }

    func close() { isOpen = true }
}

@MainActor
struct HistoryModelTests {
    private func loaded(
        feedback: @escaping @Sendable ([String]) async throws -> Void = { _ in },
        toasts: ToastCenter = ToastCenter(),
        pageId: String? = nil,
        sentPageIds: BatchLog? = nil
    ) async -> HistoryModel {
        var loader = LibraryLoader.stub
        loader.history = {
            [HistoryDay(title: "Today", entries: [entry("a"), entry("b"), entry("c", token: nil)]),
             HistoryDay(title: "Yesterday", entries: [entry("d")]),
             HistoryDay(title: "Empty", entries: [])]
        }
        loader.feedback = { tokens, pageId in
            sentPageIds?.record([pageId ?? "personal"])
            try await feedback(tokens)
        }
        let model = makeModel(loader, toasts: toasts, pageId: pageId)
        await model.load()
        return model
    }

    @Test func reconnectReloadsAFailedHistory() async {
        var loader = LibraryLoader.stub
        loader.history = { throw Failure() }
        let model = makeModel(loader)
        await model.load()
        guard case .failed = model.state else { Issue.record("expected failed"); return }
        let before = model.loadKey
        model.reloadIfFailed()
        #expect(model.loadKey != before)
    }

    @Test func daysWithoutEntriesAreDropped() async {
        let model = await loaded()
        #expect(days(model).map(\.title) == ["Today", "Yesterday"])
    }

    @Test func noDaysIsEmptyAndAFailureCanBeRetried() async {
        var loader = LibraryLoader.stub
        loader.history = { [] }
        let model = makeModel(loader)
        await model.load()
        guard case .empty = model.state else { Issue.record("expected empty"); return }

        let calls = CallLog()
        loader.history = {
            calls.record("history")
            if calls.all.count == 1 { throw Failure() }
            return [HistoryDay(title: "Today", entries: [entry("a")])]
        }
        let retried = makeModel(loader)
        await retried.load()
        guard case .failed = retried.state else { Issue.record("expected failed"); return }
        retried.retry()
        await retried.load()
        #expect(days(retried).count == 1)
    }

    @Test func removalHidesRowsAtOnceAndSendsOneRequestWhenTheToastCloses() async {
        let gate = Gate()
        let sent = BatchLog()
        let model = await loaded(feedback: { sent.record($0) }, toasts: gate.toasts)
        model.remove([entry("a"), entry("d")])
        #expect(days(model).map { $0.entries.map(\.song.videoId) } == [["b", "c"]])
        try? await Task.sleep(for: .milliseconds(30))
        #expect(sent.all.isEmpty)
        gate.close()
        #expect(await waitUntil { sent.all == [["tok-a", "tok-d"]] })
    }

    @Test func undoRestoresRowsAcrossDaysAndSendsNothing() async {
        let gate = Gate()
        let sent = BatchLog()
        let model = await loaded(feedback: { sent.record($0) }, toasts: gate.toasts)
        model.remove([entry("a"), entry("d")])
        gate.toasts.undo()
        #expect(days(model).map { $0.entries.map(\.song.videoId) } == [["a", "b", "c"], ["d"]])
        gate.close()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(sent.all.isEmpty)
    }

    @Test func aMixedSelectionSkipsRowsWithoutATokenAndCountsTheRest() async {
        let gate = Gate()
        let model = await loaded(toasts: gate.toasts)
        model.remove([entry("a"), entry("c", token: nil)])
        #expect(String(localized: gate.toasts.message!) == "Removed from history")
        #expect(days(model)[0].entries.map(\.song.videoId) == ["b", "c"])
    }

    @Test func aSelectionWithoutTokensShowsNoToastAndSendsNothing() async {
        let sent = BatchLog()
        let toasts = ToastCenter()
        let model = await loaded(feedback: { sent.record($0) }, toasts: toasts)
        model.remove([entry("c", token: nil)])
        #expect(toasts.toast == nil)
        #expect(days(model)[0].entries.count == 3)
        #expect(sent.all.isEmpty)
    }

    @Test func aSecondRemovalSendsTheFirstAtOnce() async {
        let gate = Gate()
        let sent = BatchLog()
        let model = await loaded(feedback: { sent.record($0) }, toasts: gate.toasts)
        model.remove([entry("a")])
        model.remove([entry("b")])
        #expect(await waitUntil { sent.all == [["tok-a"]] })
        gate.close()
        #expect(await waitUntil { sent.all == [["tok-a"], ["tok-b"]] })
    }

    @Test func aFailureBringsEveryRowOfItsBatchBackWithOneToast() async {
        let toasts = ToastCenter { duration in
            if duration != Motion.toastActionDuration { try? await Task.sleep(for: .seconds(60)) }
        }
        let model = await loaded(feedback: { _ in throw Failure() }, toasts: toasts)
        model.remove([entry("b"), entry("d")])
        #expect(await waitUntil { days(model).count == 2 })
        #expect(days(model).map { $0.entries.map(\.song.videoId) } == [["a", "b", "c"], ["d"]])
        #expect(toasts.message != nil)
    }

    @Test func aFailureToastSendsANewerPendingBatchAndKeepsItsRowsHidden() async {
        let gate = Gate()
        let sent = BatchLog()
        let model = await loaded(feedback: { tokens in
            sent.record(tokens)
            if tokens == ["tok-a"] { throw Failure() }
        }, toasts: gate.toasts)
        model.remove([entry("a")])
        model.remove([entry("b")])
        #expect(await waitUntil { sent.all == [["tok-a"], ["tok-b"]] })
        #expect(days(model)[0].entries.map(\.song.videoId) == ["a", "c"])
        #expect(String(localized: gate.toasts.message!) == "Couldn't remove from history")
    }

    @Test func aReloadWhilePendingKeepsTheRowsHidden() async {
        let gate = Gate()
        let model = await loaded(toasts: gate.toasts)
        model.remove([entry("a")])
        model.retry()
        await model.load()
        #expect(days(model)[0].entries.map(\.song.videoId) == ["b", "c"])
    }

    @Test func removingEverythingShowsTheEmptyStateAndUndoRestoresTheDay() async {
        let gate = Gate()
        var loader = LibraryLoader.stub
        loader.history = { [HistoryDay(title: "Today", entries: [entry("a")])] }
        let model = makeModel(loader, toasts: gate.toasts)
        await model.load()
        model.remove([entry("a")])
        guard case .empty = model.state else { Issue.record("expected empty"); return }
        gate.toasts.undo()
        #expect(days(model).map(\.title) == ["Today"])
    }

    @Test func aSentRowIsNotSentTwice() async {
        let sent = BatchLog()
        let toasts = ToastCenter { _ in }
        let model = await loaded(feedback: { sent.record($0) }, toasts: toasts)
        model.remove([entry("a")])
        #expect(await waitUntil { sent.all.count == 1 })
        model.remove([entry("a")])
        try? await Task.sleep(for: .milliseconds(30))
        #expect(sent.all.count == 1)
        #expect(toasts.toast == nil)
    }

    @Test func anIdentityChangeWhileARemovalIsPendingSendsNothing() async {
        let gate = Gate()
        let sent = BatchLog()
        let model = await loaded(feedback: { sent.record($0) }, toasts: gate.toasts)
        model.remove([entry("a")])
        model.cancelInFlight()
        gate.close()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(sent.all.isEmpty)
        model.remove([entry("b")])
        #expect(gate.toasts.toast == nil)
    }

    @Test func anIdentityChangeWhileAFailureIsPendingAppliesNothing() async {
        let toasts = ToastCenter { _ in }
        let model = await loaded(feedback: { _ in
            try await Task.sleep(for: .milliseconds(30))
            throw Failure()
        }, toasts: toasts)
        model.remove([entry("a")])
        model.cancelInFlight()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(toasts.message == nil)
    }

    @Test func theRequestCarriesTheChannelTheModelWasMadeFor() async {
        let pageIds = BatchLog()
        let model = await loaded(toasts: ToastCenter { _ in }, pageId: "123", sentPageIds: pageIds)
        model.remove([entry("a")])
        #expect(await waitUntil { pageIds.all == [["123"]] })
    }

    @Test func aRequestRefusedForAnotherChannelKeepsTheRowsHiddenWithoutAToast() async {
        let sent = BatchLog()
        let toasts = ToastCenter { _ in }
        let model = await loaded(feedback: { tokens in
            sent.record(tokens)
            throw InnerTubeError.identityChanged
        }, toasts: toasts)
        model.remove([entry("a")])
        #expect(await waitUntil { sent.all.count == 1 })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(toasts.toast == nil)
        #expect(days(model)[0].entries.map(\.song.videoId) == ["b", "c"])
    }

    @Test func commandZUndoesAPendingRemovalButNotASentOne() async {
        let manager = UndoManager()
        manager.groupsByEvent = false
        let gate = Gate()
        gate.toasts.attach(manager)
        let sent = BatchLog()
        let model = await loaded(feedback: { sent.record($0) }, toasts: gate.toasts)
        model.remove([entry("a")])
        manager.undo()
        #expect(days(model)[0].entries.map(\.song.videoId) == ["a", "b", "c"])
        model.remove([entry("b")])
        gate.close()
        #expect(await waitUntil { sent.all == [["tok-b"]] })
        #expect(!manager.canUndo)
    }

    @Test func aRetiredModelDoesNotLoad() async {
        var loader = LibraryLoader.stub
        loader.history = { [HistoryDay(title: "Today", entries: [entry("a")])] }
        let model = makeModel(loader)
        model.cancelInFlight()
        await model.load()
        guard case .loading = model.state else { Issue.record("a retired model must not load"); return }
    }
}
