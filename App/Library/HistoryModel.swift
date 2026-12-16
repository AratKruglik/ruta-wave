import Foundation
import InnerTube
import Library
import Observation
import SharedKernel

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
    @ObservationIgnored private var loadedAttempt: Int?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isRetired = false

    init(loader: LibraryLoader, toasts: ToastCenter, pageId: String?) {
        self.loader = loader
        self.toasts = toasts
        self.pageId = pageId
    }

    var loadKey: Int { attempt }

    func load() async {
        guard !isRetired, loadedAttempt != attempt else { return }
        let captured = generation
        let key = attempt
        if case .loaded = loadState {} else { loadState = .loading }
        do {
            let days = try await loader.history().filter { !$0.entries.isEmpty }
            guard !Task.isCancelled, !isRetired, generation == captured else { return }
            loadState = days.isEmpty ? .empty : .loaded(days)
            loadedAttempt = key
            lastLoadFailed = false
        } catch {
            guard !Task.isCancelled, !isRetired, generation == captured else { return }
            if case .loaded = loadState { lastLoadFailed = true } else { loadState = .failed }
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
        let tokens = entries.compactMap(\.feedbackToken).filter { !hidden.contains($0) }
        guard !tokens.isEmpty else { return }
        hidden.formUnion(tokens)
        let captured = generation
        toasts.show(
            tokens.count == 1 ? "Removed from history" : "Removed \(tokens.count) from history",
            undoName: "Remove from History", owner: self,
            undo: UndoStep { [weak self] in
                self?.hidden.subtract(tokens)
                return nil
            },
            commit: { await self.send(tokens, generation: captured) })
    }

    private func send(_ tokens: [String], generation captured: Int) async {
        guard !isRetired, generation == captured else { return }
        var failed = false
        do {
            try await loader.feedback(tokens, pageId)
        } catch InnerTubeError.identityChanged {
            return
        } catch {
            failed = true
        }
        guard !isRetired, generation == captured, failed else { return }
        hidden.subtract(tokens)
        toasts.show("Couldn't remove from history")
    }

    func cancelInFlight() {
        isRetired = true
        generation += 1
        hidden = []
    }
}
