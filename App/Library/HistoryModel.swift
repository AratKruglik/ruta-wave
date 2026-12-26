import Foundation
import InnerTube
import Library
import Observation
import SharedKernel

extension [HistoryEntry] {
    /// Keyed by token, so a refresh never moves a selection onto another play of the same song.
    var selectionKeys: [String] { TrackSelection.distinctKeys(map { $0.feedbackToken ?? $0.song.rowKey }) }
}

@MainActor @Observable
final class HistoryModel {
    enum State {
        case loading
        case loaded([HistoryDay])
        case empty
        case failed
    }

    private var loadState: State = .loading
    private var hidden: Set<String> = []
    /// Removals the server has not answered yet.
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private var sending: Set<String> = []
    @ObservationIgnored private var pendingEpoch = 0

    var state: State {
        guard case .loaded(let days) = loadState, !hidden.isEmpty else { return loadState }
        let visible = days.compactMap { day -> HistoryDay? in
            let entries = day.entries.filter { $0.feedbackToken.map { !hidden.contains($0) } ?? true }
            return entries.isEmpty ? nil : HistoryDay(title: day.title, entries: entries)
        }
        return visible.isEmpty ? .empty : .loaded(visible)
    }

    @ObservationIgnored private let loader: LibraryLoader
    @ObservationIgnored private let toasts: ToastCenter
    /// The channel this model's tokens were fetched under; `nil` is the personal profile.
    @ObservationIgnored private let pageId: String?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var lastLoadFailed = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isRetired = false
    /// Bumped by a removal, so a refresh that started before it cannot bring the row back.
    @ObservationIgnored private var removals = 0

    init(loader: LibraryLoader, toasts: ToastCenter, pageId: String?) {
        self.loader = loader
        self.toasts = toasts
        self.pageId = pageId
    }

    var loadKey: Int { attempt }

    func load() async {
        // Every visit refreshes; a pending removal waits, because a new response can carry new tokens for its rows.
        guard !isRetired else { return }
        releaseDropped()
        guard pending.isEmpty else { return }
        let captured = generation
        let knownRemovals = removals
        if case .failed = loadState { loadState = .loading }
        do {
            let days = try await loader.history().filter { !$0.entries.isEmpty }
            guard !Task.isCancelled, !isRetired, generation == captured, removals == knownRemovals else { return }
            loadState = days.isEmpty ? .empty : .loaded(days)
            lastLoadFailed = false
        } catch {
            guard !Task.isCancelled, !isRetired, generation == captured else { return }
            switch loadState {
            case .loaded, .empty: lastLoadFailed = true
            case .loading, .failed: loadState = .failed
            }
        }
    }

    func retry() {
        attempt += 1
    }

    /// Called when the network comes back.
    func reloadIfFailed() {
        if case .failed = loadState { attempt += 1 } else if lastLoadFailed { attempt += 1 }
    }

    /// Hides the rows at once and sends one request when the toast closes; Undo drops it. The client refuses the request when the session is no longer the channel this model was made for, and an account switch passes through signed-out, so the tokens never go out with another account or channel.
    func remove(_ entries: [HistoryEntry]) {
        guard !isRetired else { return }
        releaseDropped()
        let tokens = entries.compactMap(\.feedbackToken).filter { !hidden.contains($0) }
        guard !tokens.isEmpty else { return }
        hidden.formUnion(tokens)
        pending.formUnion(tokens)
        removals += 1
        let captured = generation
        toasts.show(
            tokens.count == 1 ? "Removed from history" : "Removed \(tokens.count) from history",
            undoName: "Remove from History", owner: self,
            undo: UndoStep { [weak self] in
                self?.hidden.subtract(tokens)
                self?.pending.subtract(tokens)
                return nil
            },
            commit: { await self.send(tokens, generation: captured) })
    }

    /// `ToastCenter.reset()` drops a removal without sending it, so its rows come back.
    private func releaseDropped() {
        guard pendingEpoch != toasts.epoch else { return }
        let dropped = pending.subtracting(sending)
        hidden.subtract(dropped)
        pending.subtract(dropped)
        pendingEpoch = toasts.epoch
    }

    private func send(_ tokens: [String], generation captured: Int) async {
        guard !isRetired, generation == captured else { return }
        sending.formUnion(tokens)
        defer { sending.subtract(tokens) }
        var failure: (any Error)?
        do {
            try await loader.feedback(tokens, pageId)
        } catch InnerTubeError.identityChanged {
            return
        } catch {
            failure = error
        }
        guard !isRetired, generation == captured else { return }
        pending.subtract(tokens)
        guard failure != nil else { return }
        hidden.subtract(tokens)
        toasts.showFailure("Couldn't remove from history", failure)
    }

    func cancelInFlight() {
        isRetired = true
        generation += 1
        hidden = []
    }
}
