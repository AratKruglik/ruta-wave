import Catalog
import Foundation
import Library
import Observation
import SharedKernel

@MainActor @Observable
final class EntityModel {
    enum Kind: Hashable, Sendable {
        case album(BrowseTarget)
        case artist(browseId: String)
        case playlist(browseId: String)
        case podcast(browseId: String)
    }

    enum Entity {
        case album(AlbumPage)
        case artist(ArtistPage)
        case playlist(PlaylistPage)
        case podcast(PodcastPage)
    }

    enum Paging: Equatable { case idle, loading, failed, done }

    /// A successful save or unsave, for the sidebar and the Library.
    enum LibraryChange: Equatable {
        case playlist(Playlist, saved: Bool)
        case album(browseId: String, saved: Bool)
        case podcast
    }

    struct Content {
        var entity: Entity
        /// The playlist rows; empty for an album and an artist.
        var tracks: [Track]
        /// The podcast rows; empty for everything else.
        var episodes: [Episode] = []
        var paging: Paging
        /// Suggestions for an own playlist, Related for any other; playlist only.
        var sections: [Shelf]
        var isSaved: Bool
        var isSubscribed: Bool?
    }

    enum State {
        case loading
        case loaded(Content)
        case notAvailable
        case failed
    }

    struct LoadKey: Hashable {
        let kind: Kind
        let attempt: Int
        let isReady: Bool
    }

    private(set) var state: State = .loading
    let kind: Kind
    /// A guest loads only after the guest visitor is connected, so a page and its continuation share one visitor.
    var isReady = true
    /// While a filter has text the track list pages to its end, one page at a time. Playlists only.
    var loadsAll = false { didSet { continueLoadingAll() } }

    @ObservationIgnored private let loader: EntityLoader
    @ObservationIgnored private let isSignedIn: @MainActor () -> Bool
    @ObservationIgnored private let toasts: ToastCenter
    @ObservationIgnored private let library: LibraryService?
    @ObservationIgnored private let onLibraryChange: @MainActor (LibraryChange) -> Void
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var lastLoadFailed = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isRetired = false
    @ObservationIgnored private var loadedKey: LoadKey?
    @ObservationIgnored private var continuation: String?
    @ObservationIgnored private var sectionsToken: String?
    @ObservationIgnored private var seen: Set<String> = []
    @ObservationIgnored private var moreTask: Task<Void, Never>?
    @ObservationIgnored private var sectionsTask: Task<Void, Never>?
    /// False once the page left the screen: its undo entries are gone, so an edit that finishes later offers no Undo.
    @ObservationIgnored var isOnScreen = true
    @ObservationIgnored private var saveIntent = 0
    @ObservationIgnored private var subscribeIntent = 0

    init(
        kind: Kind, loader: EntityLoader, isSignedIn: @escaping @MainActor () -> Bool, toasts: ToastCenter,
        library: LibraryService? = nil, onLibraryChange: @escaping @MainActor (LibraryChange) -> Void = { _ in }
    ) {
        self.kind = kind
        self.loader = loader
        self.isSignedIn = isSignedIn
        self.toasts = toasts
        self.library = library
        self.onLibraryChange = onLibraryChange
        if isLikedMusic { library?.onRated = { [weak self] in self?.rated($0) } }
    }

    var loadKey: LoadKey { LoadKey(kind: kind, attempt: attempt, isReady: isReady) }

    /// `notBefore` holds the answer back until the push animation is over: building the page mid-slide drops frames.
    func load(notBefore: ContinuousClock.Instant? = nil) async {
        let key = loadKey
        guard !isRetired, key.isReady, loadedKey != key else { return }
        let captured = generation
        if case .loaded = state {} else { state = .loading }
        do {
            let content = try await fetch()
            if let notBefore { try? await Task.sleep(until: notBefore, clock: .continuous) }
            guard !Task.isCancelled, !isRetired, generation == captured else { return }
            moreTask?.cancel()
            sectionsTask?.cancel()
            prime(content)
            state = .loaded(content)
            loadedKey = key
            lastLoadFailed = false
            continueLoadingAll()
        } catch {
            guard !Task.isCancelled, generation == captured else { return }
            if error.remoteFailure == .notAvailable { state = .notAvailable } else if case .loaded = state { lastLoadFailed = true } else { state = .failed }
        }
    }

    func retry() {
        attempt += 1
    }

    /// Called when the network comes back: reloads a failed page, or lets the footer retry a failed continuation.
    func reloadIfFailed() {
        if case .failed = state { attempt += 1 } else if lastLoadFailed { attempt += 1 } else { if case .loaded(let content) = state, content.paging == .failed { update { $0.paging = .idle }; continueLoadingAll() } }
    }

    func loadMore() {
        guard !isRetired, case .loaded(var content) = state, content.paging == .idle, let token = continuation else { return }
        content.paging = .loading
        state = .loaded(content)
        let captured = generation
        moreTask = Task { [loader] in
            do {
                if case .podcast = kind {
                    let page = try await loader.moreEpisodes(token)
                    guard !Task.isCancelled, generation == captured else { return }
                    appendEpisodes(page, requestedWith: token)
                } else {
                    let page = try await loader.moreTracks(token)
                    guard !Task.isCancelled, generation == captured else { return }
                    append(page, requestedWith: token)
                }
            } catch {
                guard !Task.isCancelled, generation == captured, continuation == token else { return }
                update { $0.paging = .failed }
            }
        }
    }

    func retryMore() {
        update { $0.paging = .idle }
        loadMore()
    }

    /// Suggestions or Related: non-essential, so a failure leaves the shelves out. Starts once, after the last track page.
    func loadSections() {
        guard !isRetired, case .loaded(let content) = state, content.paging == .done, let token = sectionsToken else { return }
        sectionsToken = nil
        let captured = generation
        sectionsTask = Task { [loader] in
            guard let page = try? await loader.sections(token), !Task.isCancelled, generation == captured else { return }
            update { $0.sections = page.items }
        }
    }

    func cancelInFlight() {
        isRetired = true
        generation += 1
        moreTask?.cancel()
        sectionsTask?.cancel()
        continuation = nil
        sectionsToken = nil
    }

    // MARK: Mutations

    /// Optimistic; the last intent wins, so an older failure never reverts a newer toggle.
    /// A card elsewhere saved or removed this page's item. It counts as the newest intent, so a pending header toggle cannot revert it.
    func libraryChanged(saved: Bool) {
        guard !isRetired, case .loaded = state else { return }
        saveIntent += 1
        update { $0.isSaved = saved }
    }

    func toggleSaved() {
        guard !isRetired, case .loaded(let content) = state, let id = saveId, isSignedIn() else { return }
        let saved = !content.isSaved
        update { $0.isSaved = saved }
        saveIntent += 1
        let intent = saveIntent
        let captured = generation
        let change = libraryChange(saved: saved)
        Task { [loader] in
            do {
                try await loader.save(id, saved)
                guard generation == captured, saveIntent == intent, let change else { return }
                onLibraryChange(change)
            } catch {
                guard generation == captured, saveIntent == intent else { return }
                update { $0.isSaved = !saved }
                toasts.showFailure("Couldn't update your library", error)
            }
        }
    }

    /// The playlist was deleted or removed from the library elsewhere (the sidebar).
    func playlistRemoved(deleted: Bool) {
        guard case .playlist = kind else { return }
        if deleted {
            toasts.dropUndo(owner: self)
            cancelInFlight()
            state = .notAvailable
        } else {
            update { $0.isSaved = false }
        }
    }

    func toggleSubscribed() {
        guard !isRetired, case .loaded(let content) = state, case .artist(let page) = content.entity, let subscribed = content.isSubscribed,
              let channelId = page.channelId, isSignedIn() else { return }
        update { $0.isSubscribed = !subscribed }
        subscribeIntent += 1
        let intent = subscribeIntent
        let captured = generation
        Task { [loader] in
            do {
                try await loader.subscribe(channelId, !subscribed)
            } catch {
                guard generation == captured, subscribeIntent == intent else { return }
                update { $0.isSubscribed = subscribed }
                toasts.showFailure("Couldn't update the subscription", error)
            }
        }
    }

    /// The new row is appended with the `setVideoId` from the response; a skipped duplicate appends nothing.
    /// An empty response for a song not in the list means the response wasn't understood, so the page reloads.
    /// shortcut: "not in the list" trusts `tracks` to be complete, which holds while Suggestions load only after the last page.
    func add(_ song: Track) {
        guard !isRetired, case .playlist(let browseId) = kind, isSignedIn() else { return }
        let captured = generation
        Task { [loader] in
            do {
                let added = try await loader.edit(browseId, [.add(videoId: song.videoId)])
                guard generation == captured else { return }
                var needsReload = false
                update { content in
                    if let row = added.first(where: { $0.videoId == song.videoId }) {
                        let newSong = song.withPlaylistSetVideoId(row.setVideoId)
                        if seen.insert(newSong.rowKey).inserted { content.tracks.append(newSong) }
                    } else if !content.tracks.contains(where: { $0.videoId == song.videoId }) {
                        needsReload = true
                    }
                    content.sections = content.sections.removing(videoId: song.videoId)
                }
                toasts.show("Added to playlist")
                if needsReload { retry() }
            } catch {
                guard generation == captured else { return }
                toasts.showFailure("Couldn't add to the playlist", error)
            }
        }
    }

    // MARK: Liked music

    var isLikedMusic: Bool { kind == .playlist(browseId: Route.likedMusicBrowseId) }

    /// A song unliked in this session stays in `state`, so it returns to its place when the like does.
    private func isHidden(_ videoId: VideoID) -> Bool {
        guard isLikedMusic, let rating = library?.rowRatings[videoId] else { return false }
        return rating != .like
    }

    var visibleState: State {
        guard isLikedMusic, case .loaded(var content) = state else { return state }
        content.tracks.removeAll { isHidden($0.videoId) }
        return .loaded(content)
    }

    /// The server's "117 songs • 7+ hours" minus the hidden rows; nil when the count in it cannot be read.
    func secondSubtitle(_ header: PageHeader) -> String? {
        guard case .loaded(let content) = state, let subtitle = header.secondSubtitle else { return header.secondSubtitle }
        let hidden = content.tracks.count { isHidden($0.videoId) }
        guard hidden > 0 else { return subtitle }
        var parts = subtitle.components(separatedBy: " • ")
        guard let match = parts[0].wholeMatch(of: /(\d{1,3}(?:[,. \u{00A0}\u{202F}]\d{3})+|\d+)[ \u{00A0}]\p{L}+/),
              let count = Int(match.1.filter(\.isNumber)) else { return nil }
        parts[0] = String(localized: "\(count - hidden) songs")
        return parts.joined(separator: " • ")
    }

    private func rated(_ change: RatingChange) {
        guard !isRetired, isOnScreen, change.previous == nil || change.previous == .like,
              case .loaded(let content) = state, content.tracks.contains(where: { $0.videoId == change.videoId }),
              isHidden(change.videoId), library?.rowRatings[change.videoId] == change.rating else { return }
        toasts.show(
            "Removed from Liked music", undoName: "Remove from Liked Music", owner: self,
            undo: rateStep(change.videoId, .like, inverse: change.rating))
    }

    /// Silent: an announced redo would add a second entry and wipe the redo stack.
    private func rateStep(_ videoId: VideoID, _ rating: Rating, inverse: Rating) -> UndoStep {
        UndoStep { [weak self] in
            guard let self, !isRetired, isSignedIn(), let library else { return nil }
            library.rate(videoId: videoId, rating, announces: false)
            return rateStep(videoId, inverse, inverse: rating)
        }
    }

    // MARK: Own-playlist editing

    var canEdit: Bool {
        if case .playlist(let playlist) = page { playlist.isOwned && kind != .playlist(browseId: Route.likedMusicBrowseId) } else { false }
    }

    var playlistBrowseId: String? {
        if case .playlist(let browseId) = kind { browseId } else { nil }
    }

    var canEditPrivacy: Bool {
        if case .playlist(let playlist) = page { playlist.privacy != nil } else { false }
    }

    var editDraft: NewPlaylistDraft? {
        if case .playlist(let playlist) = page { NewPlaylistDraft(page: playlist) } else { nil }
    }

    /// Sends only the changed fields. Undo sends the previous values.
    func editDetails(_ draft: NewPlaylistDraft) async -> Bool {
        guard canEdit, let original = editDraft, case .playlist(let browseId) = kind, isSignedIn() else { return false }
        let edits = draft.edits(from: original)
        guard !edits.isEmpty else { return true }
        let captured = generation
        do {
            _ = try await loader.edit(browseId, edits)
            guard generation == captured else { return false }
            showUndoable("Playlist updated", name: "Edit Playlist Details", step: editStep(original.edits(from: draft), inverse: edits))
            retry()
            return true
        } catch {
            guard generation == captured else { return false }
            toasts.showFailure("Couldn't update the playlist", error)
            return false
        }
    }

    /// Optimistic; a failure restores the rows. Rows without a set id (not loaded from this playlist) cannot be removed.
    func removeRows(_ keys: [String]) {
        guard canEdit, case .playlist(let browseId) = kind, case .loaded(let content) = state, isSignedIn() else { return }
        let wanted = Set(keys)
        let removed = content.tracks.enumerated().filter { wanted.contains($0.element.rowKey) && $0.element.playlistSetVideoId != nil }
        guard !removed.isEmpty else { return }
        let before = content.tracks
        let removedKeys = Set(removed.map(\.element.rowKey))
        let captured = generation
        update { $0.tracks.removeAll { removedKeys.contains($0.rowKey) } }
        let edits = removed.compactMap { entry in
            entry.element.playlistSetVideoId.map { PlaylistEdit.remove(videoId: entry.element.videoId, setVideoId: $0) }
        }
        let placements = PlaylistUndo.placements(of: removed.map(\.offset), in: before.map(\.playlistSetVideoId))
        Task { [weak self, loader] in
            guard let self else { return }
            do {
                _ = try await loader.edit(browseId, edits)
                guard generation == captured else { return }
                let count = removed.count
                showUndoable(
                    count == 1 ? "Removed from the playlist" : "Removed \(count) songs", name: "Remove from Playlist",
                    step: restoreStep(removed.map(\.element.videoId), placements: placements))
            } catch {
                guard generation == captured else { return }
                rollBack(to: before)
                toasts.showFailure("Couldn't update the playlist", error)
            }
        }
    }

    /// Rows added from Suggestions while the edit was in flight stay at the end instead of vanishing until a reload.
    private func rollBack(to before: [Track]) {
        let known = Set(before.map(\.rowKey))
        update { $0.tracks = before + $0.tracks.filter { !known.contains($0.rowKey) } }
    }

    /// Undo of a removal puts the rows back; redo removes the rows that undo added, by their new `setVideoId`s.
    /// `prior` is the step before this one, still running: this one waits for it.
    private func restoreStep(_ videoIds: [VideoID], placements: [String?], after prior: Task<Bool, Never>? = nil) -> UndoStep {
        UndoStep { [weak self] in
            // A retired model belongs to an earlier identity: its undo must not go out as the current one.
            guard let self, !isRetired, case .playlist = kind, isSignedIn() else { return nil }
            let restoring = Task { () -> [AddedPlaylistRow]? in
                if let prior, await prior.value == false { return nil }
                return await restore(videoIds, placements: placements)
            }
            return UndoStep { [weak self] in
                guard let self, !isRetired, case .playlist = kind, isSignedIn() else { return nil }
                let removal = Task { () -> Bool in
                    guard let added = await restoring.value else { return false }
                    return await remove(added)
                }
                return restoreStep(videoIds, placements: placements, after: removal)
            }
        }
    }

    private func restore(_ videoIds: [VideoID], placements: [String?]) async -> [AddedPlaylistRow]? {
        guard !isRetired, case .playlist(let browseId) = kind else { return nil }
        let captured = generation
        do {
            let added = try await loader.edit(browseId, videoIds.map { .add(videoId: $0) })
            guard generation == captured else { return nil }
            guard let moves = PlaylistUndo.restoreMoves(added: added, placements: placements) else {
                fail("Couldn't undo", nil)
                return nil
            }
            if !moves.isEmpty { _ = try await loader.edit(browseId, moves) }
            guard generation == captured else { return nil }
            retry()
            return added
        } catch {
            guard generation == captured else { return nil }
            fail("Couldn't undo", error)
            return nil
        }
    }

    private func remove(_ added: [AddedPlaylistRow]) async -> Bool {
        guard !isRetired, case .playlist(let browseId) = kind else { return false }
        let captured = generation
        do {
            _ = try await loader.edit(browseId, PlaylistUndo.removing(added))
            guard generation == captured else { return false }
            retry()
            return true
        } catch {
            guard generation == captured else { return false }
            fail("Couldn't redo", error)
            return false
        }
    }

    /// The page reloads, so older entries would point at rows that may have changed: they go too.
    /// An ended session is not reloaded: the identity change does that.
    private func fail(_ message: LocalizedStringResource, _ error: (any Error)?) {
        toasts.dropUndo(owner: self)
        toasts.showFailure(message, error)
        if error?.remoteFailure != .sessionEnded { retry() }
    }

    private func showUndoable(_ message: LocalizedStringResource, name: LocalizedStringResource, step: @autoclosure () -> UndoStep) {
        if isOnScreen { toasts.show(message, undoName: name, owner: self, undo: step()) } else { toasts.show(message) }
    }

    /// Moves own-playlist rows as one block in front of another row (`nil` = to the end). Optimistic, with rollback.
    func moveRows(_ keys: [String], before beforeKey: String?) {
        guard canEdit, case .playlist(let browseId) = kind, isSignedIn(), let move = reorder(keys, before: beforeKey) else { return }
        let captured = generation
        let count = move.undo.count
        Task { [weak self, loader] in
            guard let self else { return }
            do {
                _ = try await loader.edit(browseId, move.edits)
                guard generation == captured else { return }
                showUndoable(
                    count == 1 ? "Moved in playlist" : "Moved \(count) songs", name: "Move in Playlist", step: moveStep(move.undo))
            } catch {
                guard generation == captured else { return }
                rollBack(to: move.previous)
                toasts.showFailure("Couldn't update the playlist", error)
            }
        }
    }

    private struct Reordering {
        let edits: [PlaylistEdit]
        let previous: [Track]
        /// Puts each moved row back, in list order, in front of the row that followed it.
        let undo: [(key: String, before: String?)]
    }

    /// The rows named by `keys` become one block in list order in front of the first row from `beforeKey` on that is not moving.
    /// Nil when nothing is loaded to move, the target is not there, or nothing would move.
    private func reorder(_ keys: [String], before beforeKey: String?) -> Reordering? {
        guard case .loaded(let content) = state else { return nil }
        let wanted = Set(keys)
        let tracks = content.tracks
        let movingIndexes = tracks.indices.filter { wanted.contains(tracks[$0].rowKey) && tracks[$0].playlistSetVideoId != nil }
        guard !movingIndexes.isEmpty else { return nil }
        var anchor: String?
        if let beforeKey {
            guard let target = tracks.firstIndex(where: { $0.rowKey == beforeKey }) else { return nil }
            anchor = tracks[target...].first { !wanted.contains($0.rowKey) || $0.playlistSetVideoId == nil }?.rowKey
        }
        let moving = movingIndexes.map { tracks[$0] }
        let movingKeys = Set(moving.map(\.rowKey))
        var reordered = tracks.filter { !movingKeys.contains($0.rowKey) }
        reordered.insert(contentsOf: moving, at: anchor.flatMap { id in reordered.firstIndex { $0.rowKey == id } } ?? reordered.count)
        guard reordered != tracks else { return nil }
        let places = PlaylistUndo.placements(of: movingIndexes, in: tracks.map(\.playlistSetVideoId))
        update { $0.tracks = reordered }
        return Reordering(
            edits: moving.compactMap { $0.playlistSetVideoId.map { PlaylistEdit.move(setVideoId: $0, before: anchor) } },
            previous: tracks, undo: zip(moving, places).map { (key: $0.rowKey, before: $1) })
    }

    /// Applies the moves one row at a time, as the server does, in one request.
    private func moveStep(_ moves: [(key: String, before: String?)], isUndo: Bool = true) -> UndoStep {
        UndoStep { [weak self] in
            guard let self, !isRetired, canEdit, isSignedIn(), case .loaded(let content) = state else { return nil }
            let wanted = Set(moves.map(\.key))
            let indexes = content.tracks.indices.filter { wanted.contains(content.tracks[$0].rowKey) }
            let places = PlaylistUndo.placements(of: indexes, in: content.tracks.map(\.playlistSetVideoId))
            let applied = moves.compactMap { reorder([$0.key], before: $0.before) }
            guard !applied.isEmpty, send(applied.flatMap(\.edits), isUndo: isUndo) else { return nil }
            return moveStep(zip(indexes, places).map { (key: content.tracks[$0].rowKey, before: $1) }, isUndo: !isUndo)
        }
    }

    private func editStep(_ edits: [PlaylistEdit], inverse: [PlaylistEdit], isUndo: Bool = true) -> UndoStep {
        UndoStep { [weak self] in
            guard let self, send(edits, isUndo: isUndo) else { return nil }
            return editStep(inverse, inverse: edits, isUndo: !isUndo)
        }
    }

    /// False when nothing was sent.
    private func send(_ edits: [PlaylistEdit], isUndo: Bool) -> Bool {
        guard !isRetired, !edits.isEmpty, case .playlist(let browseId) = kind, isSignedIn() else { return false }
        let captured = generation
        Task { [weak self, loader] in
            guard let self else { return }
            do {
                _ = try await loader.edit(browseId, edits)
                guard generation == captured else { return }
                retry()
            } catch {
                guard generation == captured else { return }
                fail(isUndo ? "Couldn't undo" : "Couldn't redo", error)
            }
        }
        return true
    }

    /// Every track id for Like all: an album has them all, a playlist is paged to the end first. A page that fails
    /// leaves the loaded ones; a rejected session throws, since no rating could go through.
    func allTrackIds() async throws -> RateAllList {
        guard !isRetired else { return RateAllList(ids: []) }
        let captured = generation
        var isComplete = true
        while let token = continuation {
            do {
                let page = try await loader.moreTracks(token)
                guard generation == captured, !Task.isCancelled else { break }
                append(page, requestedWith: token)
            } catch {
                guard generation == captured, !Task.isCancelled else { break }
                if error.remoteFailure == .sessionEnded || error.remoteFailure == .unauthorized { throw error }
                // The scroll's own request may have brought this page in meanwhile.
                if continuation != token { continue }
                isComplete = false
                break
            }
        }
        guard !isRetired, generation == captured, !Task.isCancelled, case .loaded(let content) = state else {
            return RateAllList(ids: [])
        }
        if case .album(let album) = content.entity {
            return RateAllList(ids: album.tracks.map(\.track.videoId), isComplete: isComplete)
        }
        return RateAllList(ids: content.tracks.map(\.videoId).filter { !isHidden($0) }, isComplete: isComplete)
    }

    // MARK: Derived

    private var page: Entity? {
        if case .loaded(let content) = state { content.entity } else { nil }
    }

    var saveId: String? {
        switch page {
        case .album(let album): album.audioPlaylistId?.rawValue
        case .playlist: canSave ? playlistId : nil
        case .podcast(let podcast): podcast.playlistId?.rawValue
        default: nil
        }
    }

    private func libraryChange(saved: Bool) -> LibraryChange? {
        switch (kind, page) {
        case (.album(let target), _): return .album(browseId: target.browseId, saved: saved)
        case (.podcast, _): return .podcast
        case (.playlist(let browseId), .playlist(let playlist)?):
            return .playlist(Playlist(browseId: browseId, title: playlist.header.title, thumbnailURL: playlist.header.thumbnailURL), saved: saved)
        default: return nil
        }
    }

    private var playlistId: String? {
        if case .playlist(let browseId) = kind { browseId.hasPrefix("VL") ? String(browseId.dropFirst(2)) : browseId } else { nil }
    }

    /// Not for Liked music or an own playlist; an album needs its audio playlist.
    var canSave: Bool {
        switch page {
        case .album(let album): album.audioPlaylistId != nil
        case .playlist(let playlist): kind != .playlist(browseId: Route.likedMusicBrowseId) && !playlist.isOwned
        case .podcast(let podcast): podcast.playlistId != nil
        default: false
        }
    }

    var canAddSuggestions: Bool {
        if case .playlist(let playlist) = page { playlist.isOwned } else { false }
    }

    var playTarget: WatchTarget? {
        switch page {
        case .album(let album): album.header.play
        case .playlist(let playlist): playlist.header.play ?? playlistId.map { WatchTarget(playlistId: PlaylistID($0)) }
        case .podcast(let podcast): podcast.episodes.items.first(where: \.isAvailable).map { WatchTarget(videoId: $0.videoId) }
        default: nil
        }
    }

    var isPodcast: Bool {
        if case .podcast = kind { true } else { false }
    }

    var shuffleTarget: WatchTarget? {
        switch page {
        case .album(let album): album.header.shuffle ?? playTarget
        case .playlist(let playlist): playlist.header.shuffle ?? playTarget
        case .artist(let artist): artist.shuffle
        case .podcast, nil: nil
        }
    }

    /// Nil when the page has no public URL (Liked music, an album without an audio playlist).
    var shareURL: URL? {
        var components = URLComponents(string: "https://music.youtube.com")
        switch kind {
        case .artist(let browseId):
            components?.path = "/channel/" + browseId
        case .album:
            guard case .album(let album) = page, let id = album.audioPlaylistId else { return nil }
            components?.path = "/playlist"
            components?.queryItems = [URLQueryItem(name: "list", value: id.rawValue)]
        case .playlist(let browseId):
            return PlaylistLink.shareURL(browseId: browseId)
        case .podcast(let browseId):
            components?.path = "/browse/" + browseId
        }
        return components?.url
    }

    // MARK: Loading

    private func fetch() async throws -> Content {
        switch kind {
        case .album(let target):
            let album = try await loader.album(target)
            return Content(entity: .album(album), tracks: [], paging: .done, sections: [], isSaved: album.header.isSaved, isSubscribed: nil)
        case .artist(let browseId):
            let artist = try await loader.artist(browseId)
            return Content(entity: .artist(artist), tracks: [], paging: .done, sections: [], isSaved: false, isSubscribed: artist.isSubscribed)
        case .playlist(let browseId):
            let playlist = try await loader.playlist(browseId)
            return Content(
                entity: .playlist(playlist), tracks: playlist.tracks.items, paging: playlist.tracks.continuation == nil ? .done : .idle,
                sections: [],
                isSaved: playlist.header.isSaved, isSubscribed: nil)
        case .podcast(let browseId):
            let podcast = try await loader.podcast(browseId)
            return Content(
                entity: .podcast(podcast), tracks: [], episodes: podcast.episodes.items,
                paging: podcast.episodes.continuation == nil ? .done : .idle, sections: [],
                isSaved: podcast.header.isSaved, isSubscribed: nil)
        }
    }

    private func prime(_ content: Content) {
        if case .playlist(let playlist) = content.entity {
            continuation = playlist.tracks.continuation
            sectionsToken = playlist.sectionsContinuation
            seen = Set(content.tracks.map(\.rowKey))
        } else if case .podcast(let podcast) = content.entity {
            continuation = podcast.episodes.continuation
            sectionsToken = nil
            seen = Set(content.episodes.map(\.videoId.rawValue))
        } else {
            continuation = nil
            sectionsToken = nil
        }
    }

    // The `seen` set also catches the guest continuation that silently returns page 1 again.

    private func append(_ page: Page<Track>, requestedWith token: String) {
        // `loadMore` and `allTrackIds` can ask for the same page; the late copy would read as the end of the list.
        guard continuation == token else { return }
        var fresh: [Track] = []
        for song in page.items where seen.insert(song.rowKey).inserted { fresh.append(song) }
        let finished = fresh.isEmpty || page.continuation == nil || page.continuation == token
        continuation = finished ? nil : page.continuation
        update {
            $0.tracks += fresh
            $0.paging = finished ? .done : .idle
        }
        continueLoadingAll()
    }

    private func continueLoadingAll() {
        if loadsAll { loadMore() }
    }

    private func appendEpisodes(_ page: Page<Episode>, requestedWith token: String) {
        let fresh = page.items.filter { seen.insert($0.videoId.rawValue).inserted }
        let finished = fresh.isEmpty || page.continuation == nil || page.continuation == token
        continuation = finished ? nil : page.continuation
        update {
            $0.episodes += fresh
            $0.paging = finished ? .done : .idle
        }
    }

    private func update(_ change: (inout Content) -> Void) {
        guard case .loaded(var content) = state else { return }
        change(&content)
        state = .loaded(content)
    }
}

private extension [Shelf] {
    func removing(videoId: VideoID) -> [Shelf] {
        map { shelf in
            Shelf(
                title: shelf.title, strapline: shelf.strapline, more: shelf.more, layout: shelf.layout,
                items: shelf.items.filter { if case .track(let song) = $0 { song.videoId != videoId } else { true } })
        }
    }
}

enum PlaylistLink {
    /// Nil for Liked music, which has no public URL.
    static func shareURL(browseId: String) -> URL? {
        guard browseId != Route.likedMusicBrowseId else { return nil }
        let id = browseId.hasPrefix("VL") ? String(browseId.dropFirst(2)) : browseId
        var components = URLComponents(string: "https://music.youtube.com")
        components?.path = "/playlist"
        components?.queryItems = [URLQueryItem(name: "list", value: id)]
        return components?.url
    }
}
