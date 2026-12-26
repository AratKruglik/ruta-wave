import AppSettings
import Catalog
import Library
import Observation
import SharedKernel

@MainActor @Observable
final class BrowseStore {
    struct PlaylistChange: Equatable {
        let playlist: Playlist
        let saved: Bool
        /// Bumps on every change so two equal changes in a row still fire `onChange`.
        let id: Int
    }

    private(set) var home: BrowseModel
    private(set) var explore: BrowseModel
    private(set) var library: LibraryModel
    private(set) var history: HistoryModel
    private(set) var podcasts: PodcastsModel
    private(set) var lastPlaylistChange: PlaylistChange?
    /// Albums saved or removed this session, by browse id; it outranks the loaded Library section.
    private(set) var albumOverrides: [String: Bool] = [:]
    private(set) var isReady = true

    @ObservationIgnored private let loader: BrowseLoader
    @ObservationIgnored private let searchLoader: SearchLoader
    @ObservationIgnored private let entityLoader: EntityLoader
    @ObservationIgnored private let libraryLoader: LibraryLoader
    @ObservationIgnored private let toasts: ToastCenter
    @ObservationIgnored private let isSignedIn: @MainActor () -> Bool
    /// The session's channel, read when the identity's models are made; `nil` is the personal profile.
    @ObservationIgnored private let pageId: @MainActor () -> String?
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let ratings: LibraryService?
    // shortcut: route models are kept for the whole identity; prune by live paths if memory shows up in Instruments.
    @ObservationIgnored private var routeModels: [Route: BrowseModel] = [:]
    @ObservationIgnored private var searchModels: [Route: SearchModel] = [:]
    @ObservationIgnored private var entityModels: [Route: EntityModel] = [:]
    private(set) var generation = 0

    init(
        loader: BrowseLoader, searchLoader: SearchLoader, entityLoader: EntityLoader, libraryLoader: LibraryLoader,
        toasts: ToastCenter, isSignedIn: @escaping @MainActor () -> Bool, pageId: @escaping @MainActor () -> String?,
        preferences: Preferences = Preferences(), library: LibraryService? = nil
    ) {
        self.loader = loader
        self.searchLoader = searchLoader
        self.entityLoader = entityLoader
        self.libraryLoader = libraryLoader
        self.toasts = toasts
        self.isSignedIn = isSignedIn
        self.pageId = pageId
        self.preferences = preferences
        ratings = library
        home = BrowseModel(source: .home(chipParams: nil), loader: loader, preferences: preferences)
        explore = BrowseModel(source: .browse(.explore), loader: loader, preferences: preferences)
        self.library = LibraryModel(loader: libraryLoader, preferences: preferences)
        history = HistoryModel(loader: libraryLoader, toasts: toasts, pageId: pageId())
        podcasts = PodcastsModel(loader: libraryLoader)
    }

    func setReady(_ ready: Bool) {
        isReady = ready
        for model in [home, explore] + Array(routeModels.values) { model.isReady = ready }
        for model in searchModels.values { model.isReady = ready }
        for model in entityModels.values { model.isReady = ready }
    }

    /// Reloads the Library section on screen after a playlist or album was saved, removed, created or deleted.
    func libraryChanged() {
        library.invalidate()
        podcasts.invalidate()
    }

    /// A playlist deleted or removed from the library in the sidebar.
    func playlistRemoved(_ browseId: String, deleted: Bool) {
        library.remove(browseId: browseId)
        entityModels[.playlist(browseId: browseId)]?.playlistRemoved(deleted: deleted)
        library.invalidate()
        podcasts.invalidate()
    }

    /// Saves or removes an album or playlist card's item, then keeps the sidebar, Library and open pages in step.
    func setSaved(_ item: MusicItem, _ saved: Bool) async {
        guard isSignedIn(), saveId(of: item) != nil else { return }
        let captured = generation
        let epoch = toasts.epoch
        switch await send(item, saved, generation: captured, epoch: epoch) {
        case true?:
            toasts.show(
                saved ? "Saved to library" : "Removed from library", undoName: saved ? "Save to Library" : "Remove from Library",
                owner: self, undo: libraryStep(item, !saved, isUndo: true, generation: captured, epoch: epoch))
        case false?: toasts.show("Couldn't update your library")
        case nil: break
        }
    }

    /// `nil` when there is nothing to say: the account changed while the request was in flight, or the session ended.
    private func send(_ item: MusicItem, _ saved: Bool, generation captured: Int, epoch: Int) async -> Bool? {
        guard let id = saveId(of: item) else { return false }
        let albumId = albumBrowseId(of: item)
        let previous = albumId.flatMap { albumOverrides[$0] }
        if let albumId { albumOverrides[albumId] = saved }
        do {
            try await entityLoader.save(id, saved)
            guard generation == captured, toasts.epoch == epoch else { return nil }
            propagate(item, id: id, saved)
            return true
        } catch {
            // A sign-out that failed has already bumped the epoch, and this error must still show.
            let failure = error.remoteFailure
            let rejected = failure == .unauthorized || failure == .sessionEnded
            guard generation == captured, toasts.epoch == epoch || rejected else { return nil }
            if let albumId { albumOverrides[albumId] = previous }
            return failure == .sessionEnded ? nil : false
        }
    }

    private func propagate(_ item: MusicItem, id: String, _ saved: Bool) {
        switch item {
        case .playlist(let playlist):
            lastPlaylistChange = PlaylistChange(playlist: playlist, saved: saved, id: (lastPlaylistChange?.id ?? 0) + 1)
            if !saved { library.remove(browseId: playlist.browseId) }
        case .album(let album):
            if !saved { library.remove(browseId: album.browseId) }
        default:
            break
        }
        libraryChanged()
        for model in entityModels.values where model.saveId == id { model.libraryChanged(saved: saved) }
    }

    private func libraryStep(_ item: MusicItem, _ saved: Bool, isUndo: Bool, generation captured: Int, epoch: Int) -> UndoStep {
        UndoStep { [weak self] in
            guard let self, isSignedIn(), generation == captured, toasts.epoch == epoch else { return nil }
            Task { [weak self] in
                guard let self, await send(item, saved, generation: captured, epoch: epoch) == false else { return }
                toasts.dropUndo(owner: self)
                toasts.show(isUndo ? "Couldn't undo" : "Couldn't redo")
            }
            return libraryStep(item, !saved, isUndo: !isUndo, generation: captured, epoch: epoch)
        }
    }

    private func saveId(of item: MusicItem) -> String? {
        switch item {
        case .album(let album): album.playTarget?.playlistId?.rawValue
        case .playlist(let playlist): playlist.browseId.hasPrefix("VL") ? String(playlist.browseId.dropFirst(2)) : playlist.browseId
        default: nil
        }
    }

    private func albumBrowseId(of item: MusicItem) -> String? {
        if case .album(let album) = item { album.browseId } else { nil }
    }

    func entityModel(for route: Route) -> EntityModel? {
        if let cached = entityModels[route] { return cached }
        let kind: EntityModel.Kind
        switch route {
        case .album(let browseId, let params): kind = .album(BrowseTarget(browseId: browseId, params: params))
        case .artist(let channelId): kind = .artist(browseId: channelId)
        case .playlist(let browseId): kind = .playlist(browseId: browseId)
        case .podcast(let browseId): kind = .podcast(browseId: browseId)
        default: return nil
        }
        let model = EntityModel(
            kind: kind, loader: entityLoader, isSignedIn: isSignedIn, toasts: toasts, library: ratings,
            onLibraryChange: { [weak self] change in self?.apply(change) })
        model.isReady = isReady
        entityModels[route] = model
        return model
    }

    /// A chip change opens a new route for the same query; the old chips seed the new model so the row stays put.
    func searchModel(for route: Route) -> SearchModel? {
        guard case .search(let query, let filter) = route else { return nil }
        if let cached = searchModels[route] { return cached }
        let chips = searchModels.first { $0.key.searchQuery == query }?.value.chips ?? []
        let model = SearchModel(query: query, filter: filter, chips: chips, loader: searchLoader, toasts: toasts, isSignedIn: isSignedIn)
        model.isReady = isReady
        searchModels[route] = model
        return model
    }

    func model(for route: Route) -> BrowseModel? {
        if let cached = routeModels[route] { return cached }
        guard let source = source(for: route) else { return nil }
        let model = makeModel(source)
        routeModels[route] = model
        return model
    }

    /// Called when the content identity changes: every model, continuation token and cached page is dropped.
    func reset() {
        for model in [home, explore] + Array(routeModels.values) { model.cancelInFlight() }
        for model in searchModels.values { model.cancelInFlight() }
        for model in entityModels.values { model.cancelInFlight() }
        library.cancelInFlight()
        history.cancelInFlight()
        podcasts.cancelInFlight()
        routeModels = [:]
        searchModels = [:]
        entityModels = [:]
        generation += 1
        home = makeModel(.home(chipParams: nil))
        explore = makeModel(.browse(.explore))
        library = LibraryModel(loader: libraryLoader, preferences: preferences)
        history = HistoryModel(loader: libraryLoader, toasts: toasts, pageId: pageId())
        podcasts = PodcastsModel(loader: libraryLoader)
        lastPlaylistChange = nil
        albumOverrides = [:]
    }

    private func apply(_ change: EntityModel.LibraryChange) {
        switch change {
        case .playlist(let playlist, let saved):
            lastPlaylistChange = PlaylistChange(playlist: playlist, saved: saved, id: (lastPlaylistChange?.id ?? 0) + 1)
        case .album(let browseId, let saved): albumOverrides[browseId] = saved
        case .podcast: break
        }
        library.invalidate()
        podcasts.invalidate()
    }

    private func makeModel(_ source: BrowseModel.Source) -> BrowseModel {
        let model = BrowseModel(source: source, loader: loader, preferences: preferences)
        model.isReady = isReady
        return model
    }

    private func source(for route: Route) -> BrowseModel.Source? {
        switch route {
        case .explore(.newReleases): .browse(.newReleases)
        case .explore(.moods): .browse(.moodsAndGenres)
        case .explore(.mood(let params)): .browse(.moodCategory(params: params))
        case .explore(.charts): BrowseModel.chartsSource(preferences: preferences)
        case .more(let browseId, let params): .browse(BrowseTarget(browseId: browseId, params: params))
        default: nil
        }
    }
}

private extension Route {
    var searchQuery: String? {
        if case .search(let query, _) = self { query } else { nil }
    }
}
