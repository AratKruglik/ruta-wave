import Catalog
import Foundation
import Library
import Observation
import SharedKernel

@MainActor @Observable
final class SidebarModel {
    enum State {
        case loading
        case loaded([Playlist])
        case failed
    }

    enum CreateResult: Equatable {
        case created(String)
        /// The request timed out and may have gone through; it is never resent.
        case mayExist
        case failed
        /// The account changed while the request was in flight.
        case discarded
    }

    private(set) var state: State = .loading
    private(set) var ownership: [String: Bool] = [:]

    @ObservationIgnored private let loader: SidebarLoader
    @ObservationIgnored private let isSignedIn: @MainActor () -> Bool
    @ObservationIgnored private let toasts: ToastCenter
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var serverList: [Playlist] = []
    /// Newest first. Kept until the server list contains the id, so a lagging `guide` cannot drop a row that was just added.
    @ObservationIgnored private var pendingInserts: [Playlist] = []
    @ObservationIgnored private var pendingRemovals: Set<String> = []
    @ObservationIgnored private var resolving: [String: Task<(any Error)?, Never>] = [:]

    init(loader: SidebarLoader, isSignedIn: @escaping @MainActor () -> Bool, toasts: ToastCenter) {
        self.loader = loader
        self.isSignedIn = isSignedIn
        self.toasts = toasts
    }

    /// The account a request started under. On an account change `toasts.reset()` runs before `reset()` here,
    /// so the generation alone misses the requests that end in between.
    private struct Account: Equatable {
        let generation: Int
        let epoch: Int
    }

    private var account: Account { Account(generation: generation, epoch: toasts.epoch) }

    /// A sign-out that failed has already bumped the epoch, but the account stays and its error must still show.
    private func canReport(_ error: any Error, since captured: Account) -> Bool {
        account == captured || (generation == captured.generation && error.remoteFailure == .unauthorized)
    }

    func load() async {
        let captured = generation
        guard isSignedIn() else {
            serverList = []
            state = .loaded([])
            return
        }
        if case .loaded = state {} else { state = .loading }
        do {
            let list = try await loader.playlists()
            guard !Task.isCancelled, generation == captured else { return }
            serverList = list
            let ids = Set(list.map(\.browseId))
            pendingInserts.removeAll { ids.contains($0.browseId) }
            pendingRemovals.formIntersection(ids)
            publish()
        } catch {
            guard !Task.isCancelled, generation == captured else { return }
            if case .loaded = state { return }
            state = .failed
        }
    }

    /// Called when the content identity changes: nothing of the old account survives.
    func reset() {
        generation += 1
        serverList = []
        pendingInserts = []
        pendingRemovals = []
        resolving = [:]
        ownership = [:]
        state = .loading
    }

    /// A playlist saved or unsaved from its page.
    func applyLibraryChange(_ playlist: Playlist, saved: Bool) {
        if saved {
            pendingRemovals.remove(playlist.browseId)
            pendingInserts.removeAll { $0.browseId == playlist.browseId }
            pendingInserts.insert(playlist, at: 0)
        } else {
            pendingInserts.removeAll { $0.browseId == playlist.browseId }
            pendingRemovals.insert(playlist.browseId)
        }
        publishIfLoaded()
    }

    func create(_ draft: NewPlaylistDraft) async -> CreateResult {
        guard isSignedIn() else { return .failed }
        let captured = account
        do {
            let id = try await loader.create(draft)
            guard account == captured else { return .discarded }
            let browseId = "VL" + id.rawValue
            let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            ownership[browseId] = true
            pendingRemovals.remove(browseId)
            pendingInserts.insert(Playlist(browseId: browseId, title: title), at: 0)
            publishIfLoaded()
            return .created(browseId)
        } catch {
            guard canReport(error, since: captured), error.remoteFailure != .sessionEnded else { return .discarded }
            return error.remoteFailure.isOutcomeUnknown ? .mayExist : .failed
        }
    }

    /// Adds songs to one of the user's playlists. The server refuses a playlist the user does not own, which shows as an error toast.
    func add(videoIds: [VideoID], to browseId: String) async {
        guard !videoIds.isEmpty, isSignedIn() else { return }
        let captured = account
        let title = playlistTitle(browseId)
        do {
            let added = try await loader.edit(browseId, videoIds.map { .add(videoId: $0) })
            guard account == captured else { return }
            ownership[browseId] = true
            guard !added.isEmpty else {
                toasts.show("Already in \(title)")
                return
            }
            toasts.show(
                "Added to \(title)", undoName: "Add to Playlist", owner: self,
                undo: addStep(rows: Task { added }, videoIds: videoIds, to: browseId, account: captured))
        } catch {
            guard canReport(error, since: captured) else { return }
            toasts.showFailure("Couldn't add to \(title)", error)
        }
    }

    /// Undo removes the rows the add created; redo adds the songs again, and the undo after it removes the new rows.
    /// `rows` is nil when the add did not go through. `captured` is the add's account: after an identity change
    /// the step would go out as another profile.
    private func addStep(
        rows: Task<[AddedPlaylistRow]?, Never>, videoIds: [VideoID], to browseId: String, account captured: Account
    ) -> UndoStep {
        UndoStep { [weak self] in
            guard let self, isSignedIn(), account == captured else { return nil }
            let removal = Task { () -> Bool in
                guard let added = await rows.value else { return false }
                return await edit(browseId, PlaylistUndo.removing(added), failure: "Couldn't undo", account: captured) != nil
            }
            return UndoStep { [weak self] in
                guard let self, isSignedIn(), account == captured else { return nil }
                let readding = Task { () -> [AddedPlaylistRow]? in
                    guard await removal.value else { return nil }
                    return await edit(browseId, videoIds.map { .add(videoId: $0) }, failure: "Couldn't redo", account: captured)
                }
                return addStep(rows: readding, videoIds: videoIds, to: browseId, account: captured)
            }
        }
    }

    private func edit(
        _ browseId: String, _ edits: [PlaylistEdit], failure: LocalizedStringResource, account captured: Account
    ) async -> [AddedPlaylistRow]? {
        guard account == captured, isSignedIn() else { return nil }
        do {
            let rows = try await loader.edit(browseId, edits)
            return account == captured ? rows : nil
        } catch {
            if canReport(error, since: captured) {
                toasts.dropUndo(owner: self)
                toasts.showFailure(failure, error)
            }
            return nil
        }
    }

    private func playlistTitle(_ browseId: String) -> String {
        (pendingInserts + serverList).first { $0.browseId == browseId }?.title ?? String(localized: "the playlist")
    }

    func delete(_ browseId: String) async -> Bool {
        await remove(browseId) { [loader] in try await loader.delete(browseId) }
    }

    func removeFromLibrary(_ browseId: String) async -> Bool {
        await remove(browseId) { [loader] in try await loader.removeFromLibrary(browseId) }
    }

    /// `nil` while unknown. Liked music has no ownership question; editorial, album and radio lists are never owned.
    func ownership(of browseId: String) -> Bool? {
        if browseId == Route.likedMusicBrowseId { return nil }
        if Self.neverOwnedPrefixes.contains(where: browseId.hasPrefix) { return false }
        return ownership[browseId]
    }

    /// True only once the list has loaded and holds the playlist.
    func lists(_ browseId: String) -> Bool {
        if case .loaded(let playlists) = state { playlists.contains { $0.browseId == browseId } } else { false }
    }

    /// Returns why the lookup failed, so the caller can tell whether to say anything.
    /// A call made while the same lookup is in flight waits for it and gets its answer.
    /// `CancellationError` means the account changed meanwhile: there is nothing to report.
    @discardableResult
    func resolveOwnership(_ browseId: String) async -> (any Error)? {
        guard ownership(of: browseId) == nil, browseId != Route.likedMusicBrowseId, isSignedIn() else { return nil }
        if let running = resolving[browseId] { return await running.value }
        let captured = account
        let lookup = Task { () -> (any Error)? in
            defer { if generation == captured.generation { resolving[browseId] = nil } }
            do {
                let owned = try await loader.isOwned(browseId)
                guard account == captured else { return CancellationError() }
                ownership[browseId] = owned
                return nil
            } catch {
                return canReport(error, since: captured) ? error : CancellationError()
            }
        }
        resolving[browseId] = lookup
        return await lookup.value
    }

    static func pinningLikedMusic(_ playlists: [Playlist]) -> [Playlist] {
        let liked = playlists.first { $0.browseId == Route.likedMusicBrowseId }
            ?? Playlist(browseId: Route.likedMusicBrowseId, title: String(localized: "Liked music"))
        return [liked] + playlists.filter { $0.browseId != Route.likedMusicBrowseId }
    }

    private static let neverOwnedPrefixes = ["VLRDCLAK", "VLOLAK5uy", "VLRD"]

    private func remove(_ browseId: String, request: @Sendable () async throws -> Void) async -> Bool {
        guard isSignedIn() else { return false }
        let captured = account
        let previous = pendingInserts.first { $0.browseId == browseId }
        pendingInserts.removeAll { $0.browseId == browseId }
        pendingRemovals.insert(browseId)
        publishIfLoaded()
        do {
            try await request()
            return account == captured
        } catch {
            guard generation == captured.generation else { return false }
            pendingRemovals.remove(browseId)
            if let previous { pendingInserts.insert(previous, at: 0) }
            publishIfLoaded()
            if canReport(error, since: captured) { toasts.showFailure("Couldn't update your library", error) }
            return false
        }
    }

    private func publishIfLoaded() {
        if case .loaded = state { publish() }
    }

    private func publish() {
        let visible = serverList.filter { !pendingRemovals.contains($0.browseId) }
        let known = Set(visible.map(\.browseId))
        let inserts = pendingInserts.filter { !known.contains($0.browseId) }
        state = .loaded(Self.pinningLikedMusic(inserts + visible))
    }
}
