import Catalog
import Foundation
import Library
import Observation
import SharedKernel

/// The Podcasts page: saved shows, Episodes for Later and subscribed channels. The three sections settle independently, so one failing never blanks the other.
@MainActor @Observable
final class PodcastsModel {
    typealias Paging = LibraryModel.Paging

    struct Feed<Item: Sendable> {
        fileprivate(set) var items: [Item] = []
        fileprivate(set) var paging: Paging = .done
        fileprivate var seen: Set<String> = []
        fileprivate var requested: Set<String> = []
        fileprivate var continuation: String?

        fileprivate mutating func replace(_ new: [Item], token: String?, key: (Item) -> String) {
            seen = []
            requested = []
            items = fresh(new, key: key)
            continuation = token
            paging = token == nil ? .done : .idle
        }

        /// Ends on an empty raw page or a token already requested in this walk; de-duplication never ends paging early.
        fileprivate mutating func append(_ new: [Item], rawCount: Int, token: String?, requestedWith: String, key: (Item) -> String) {
            items += fresh(new, key: key)
            requested.insert(requestedWith)
            let finished = rawCount == 0 || token.map(requested.contains) ?? true
            continuation = finished ? nil : token
            paging = finished ? .done : .idle
        }

        private mutating func fresh(_ new: [Item], key: (Item) -> String) -> [Item] {
            new.filter { seen.insert(key($0)).inserted }
        }
    }

    enum Section<Item: Sendable> {
        case loading
        case loaded(Feed<Item>)
        case failed
    }

    private(set) var shows: Section<Podcast> = .loading
    private(set) var episodes: Section<Episode> = .loading
    private(set) var channels: Section<Artist> = .loading

    @ObservationIgnored private let loader: LibraryLoader
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var loadedAttempt: Int?
    @ObservationIgnored private var lastLoadFailed = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isRetired = false
    @ObservationIgnored private var showsTask: Task<Void, Never>?
    @ObservationIgnored private var episodesTask: Task<Void, Never>?
    @ObservationIgnored private var channelsTask: Task<Void, Never>?

    init(loader: LibraryLoader) {
        self.loader = loader
    }

    var loadKey: Int { attempt }

    var allFailed: Bool {
        if case .failed = shows, case .failed = episodes, case .failed = channels { true } else { false }
    }

    // MARK: Loading

    func load() async {
        let key = attempt
        guard !isRetired, loadedAttempt != key else { return }
        let captured = generation
        if case .loaded = shows {} else { shows = .loading }
        if case .loaded = episodes {} else { episodes = .loading }
        if case .loaded = channels {} else { channels = .loading }
        async let showsResult = Self.capture { [loader] in try await loader.page(.libraryPodcasts) }
        async let episodesResult = Self.capture { [loader] in try await loader.episodesForLater() }
        async let channelsResult = Self.capture { [loader] in try await loader.podcastChannels() }
        let (fetchedShows, fetchedEpisodes, fetchedChannels) = await (showsResult, episodesResult, channelsResult)
        guard !Task.isCancelled, !isRetired, generation == captured else { return }
        showsTask?.cancel()
        episodesTask?.cancel()
        channelsTask?.cancel()
        var failed = false
        switch fetchedShows {
        case .success(let page):
            var feed = Feed<Podcast>()
            feed.replace(Self.podcasts(in: page.items.items), token: page.items.continuation, key: \.browseId)
            shows = .loaded(feed)
        case .failure:
            if case .loaded = shows { failed = true } else { shows = .failed }
        }
        switch fetchedEpisodes {
        case .success(let page):
            var feed = Feed<Episode>()
            feed.replace(page.items, token: page.continuation, key: { $0.videoId.rawValue })
            episodes = .loaded(feed)
        case .failure(let error) where error.remoteFailure == .notAvailable:
            episodes = .loaded(Feed())
        case .failure:
            if case .loaded = episodes { failed = true } else { episodes = .failed }
        }
        switch fetchedChannels {
        case .success(let page):
            var feed = Feed<Artist>()
            feed.replace(page.items, token: page.continuation, key: \.browseId)
            channels = .loaded(feed)
        case .failure:
            if case .loaded = channels { failed = true } else { channels = .failed }
        }
        lastLoadFailed = failed
        loadedAttempt = key
    }

    func retry() {
        attempt += 1
    }

    /// Network is back: reloads a failed section or lets a failed footer retry.
    func reloadIfFailed() {
        var footerFailed = false
        if case .loaded(var feed) = shows, feed.paging == .failed { feed.paging = .idle; shows = .loaded(feed); footerFailed = true }
        if case .loaded(var feed) = episodes, feed.paging == .failed { feed.paging = .idle; episodes = .loaded(feed); footerFailed = true }
        if case .loaded(var feed) = channels, feed.paging == .failed { feed.paging = .idle; channels = .loaded(feed); footerFailed = true }
        let sectionFailed: Bool = {
            if case .failed = shows { return true }
            if case .failed = episodes { return true }
            if case .failed = channels { return true }
            return lastLoadFailed
        }()
        if sectionFailed { attempt += 1 } else if footerFailed { loadMoreShows(); loadMoreEpisodes(); loadMoreChannels() }
    }

    func loadMoreShows() {
        guard !isRetired, case .loaded(var feed) = shows, feed.paging == .idle, let token = feed.continuation else { return }
        feed.paging = .loading
        shows = .loaded(feed)
        let captured = generation
        showsTask = Task { [loader] in
            let result = await Self.capture { try await loader.more(token) }
            guard !Task.isCancelled, generation == captured, case .loaded(var feed) = shows else { return }
            switch result {
            case .success(let page):
                feed.append(Self.podcasts(in: page.items), rawCount: page.items.count, token: page.continuation, requestedWith: token, key: \.browseId)
            case .failure:
                feed.paging = .failed
            }
            shows = .loaded(feed)
        }
    }

    func loadMoreEpisodes() {
        guard !isRetired, case .loaded(var feed) = episodes, feed.paging == .idle, let token = feed.continuation else { return }
        feed.paging = .loading
        episodes = .loaded(feed)
        let captured = generation
        episodesTask = Task { [loader] in
            let result = await Self.capture { try await loader.moreEpisodesForLater(token) }
            guard !Task.isCancelled, generation == captured, case .loaded(var feed) = episodes else { return }
            switch result {
            case .success(let page):
                feed.append(page.items, rawCount: page.items.count, token: page.continuation, requestedWith: token, key: { $0.videoId.rawValue })
            case .failure:
                feed.paging = .failed
            }
            episodes = .loaded(feed)
        }
    }

    func loadMoreChannels() {
        guard !isRetired, case .loaded(var feed) = channels, feed.paging == .idle, let token = feed.continuation else { return }
        feed.paging = .loading
        channels = .loaded(feed)
        let captured = generation
        channelsTask = Task { [loader] in
            let result = await Self.capture { try await loader.morePodcastChannels(token) }
            guard !Task.isCancelled, generation == captured, case .loaded(var feed) = channels else { return }
            switch result {
            case .success(let page):
                feed.append(page.items, rawCount: page.items.count, token: page.continuation, requestedWith: token, key: \.browseId)
            case .failure:
                feed.paging = .failed
            }
            channels = .loaded(feed)
        }
    }

    func retryMoreShows() {
        if case .loaded(var feed) = shows { feed.paging = .idle; shows = .loaded(feed) }
        loadMoreShows()
    }

    func retryMoreEpisodes() {
        if case .loaded(var feed) = episodes { feed.paging = .idle; episodes = .loaded(feed) }
        loadMoreEpisodes()
    }

    func retryMoreChannels() {
        if case .loaded(var feed) = channels { feed.paging = .idle; channels = .loaded(feed) }
        loadMoreChannels()
    }

    /// Reloads whatever is loaded while the content stays on screen.
    func invalidate() {
        attempt += 1
    }

    func cancelInFlight() {
        isRetired = true
        generation += 1
        showsTask?.cancel()
        episodesTask?.cancel()
        channelsTask?.cancel()
    }

    // MARK: Internals

    private static func podcasts(in items: [MusicItem]) -> [Podcast] {
        items.compactMap { if case .podcast(let podcast) = $0 { podcast } else { nil } }
    }

    private static func capture<T: Sendable>(_ body: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await body()) } catch { return .failure(error) }
    }
}
