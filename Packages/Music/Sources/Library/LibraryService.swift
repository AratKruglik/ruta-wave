import Catalog
import Observation
import SharedKernel

public enum LibraryNotice: Equatable, Sendable {
    case ratingFailed
    /// `total` counts the loaded songs, so it is not the list's size when a shortfall says the list is incomplete.
    case ratedAll(Rating, done: Int, total: Int, shortfall: RateAllShortfall?)
}

public enum RateAllShortfall: Equatable, Sendable {
    case rateLimited
    case incompleteList
    case rateLimitedIncompleteList
}

public struct RateAllList: Equatable, Sendable {
    public let ids: [VideoID]
    /// False when some of the list could not be loaded.
    public let isComplete: Bool

    public init(ids: [VideoID], isComplete: Bool = true) {
        self.ids = ids
        self.isComplete = isComplete
    }
}

public struct RatingChange: Equatable, Sendable {
    public let videoId: VideoID
    public let previous: Rating?
    public let rating: Rating

    public init(videoId: VideoID, previous: Rating?, rating: Rating) {
        self.videoId = videoId
        self.previous = previous
        self.rating = rating
    }
}

/// Track ratings set in this session, shown on rows until the pages that carry them reload.
@MainActor @Observable
public final class LibraryService {
    public static let maxRateAllBatch = 500

    public private(set) var rowRatings: [VideoID: Rating] = [:]
    @ObservationIgnored public var onNotice: @MainActor (LibraryNotice) -> Void = { _ in }
    @ObservationIgnored public var onRated: @MainActor (RatingChange) -> Void = { _ in }

    @ObservationIgnored private let isSignedIn: @MainActor () -> Bool
    @ObservationIgnored private let rateVideo: @MainActor (VideoID, Rating) async throws -> Void
    @ObservationIgnored private let pageId: @MainActor () -> String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var bulk: Task<Void, Never>?
    @ObservationIgnored private var actions = 0
    /// The newest single rating still waiting for its answer; `previous` is the rating before the burst of clicks.
    @ObservationIgnored private var pending: [VideoID: (action: Int, previous: Rating?)] = [:]
    /// The newest action the server accepted, by click order, not by answer order.
    @ObservationIgnored private var confirmed: [VideoID: (action: Int, rating: Rating)] = [:]

    /// `pageId` is the channel the session acts as, `nil` the personal profile.
    public init(
        isSignedIn: @escaping @MainActor () -> Bool, pageId: @escaping @MainActor () -> String? = { nil },
        rate: @escaping @MainActor (VideoID, Rating) async throws -> Void
    ) {
        self.isSignedIn = isSignedIn
        self.pageId = pageId
        rateVideo = rate
    }

    /// Optimistic. Only the newest action for a song reports or rolls back, to the last rating the server accepted.
    public func rate(videoId: VideoID, _ rating: Rating, announces: Bool = true) {
        guard isSignedIn() else { return }
        let captured = generation
        let owner = pageId()
        actions += 1
        let action = actions
        let previous = if let burst = pending[videoId] { burst.previous } else { rowRatings[videoId] }
        pending[videoId] = (action, previous)
        rowRatings[videoId] = rating
        Task { [weak self] in
            guard self?.pageId() == owner else { return }
            do {
                try await self?.rateVideo(videoId, rating)
                guard let self, generation == captured, pageId() == owner else { return }
                let isNewest = pending[videoId]?.action == action
                confirm(videoId, rating, action: action)
                if isNewest, announces { onRated(RatingChange(videoId: videoId, previous: previous, rating: rating)) }
            } catch {
                guard let self, generation == captured, pageId() == owner, pending[videoId]?.action == action else { return }
                pending[videoId] = nil
                rowRatings[videoId] = confirmed[videoId]?.rating
                if error.remoteFailure != .sessionEnded { onNotice(.ratingFailed) }
            }
        }
    }

    private func confirm(_ videoId: VideoID, _ rating: Rating, action: Int) {
        if action > confirmed[videoId]?.action ?? 0 { confirmed[videoId] = (action, rating) }
        guard action >= pending[videoId]?.action ?? 0 else { return }
        pending[videoId] = nil
        rowRatings[videoId] = confirmed[videoId]?.rating
    }

    /// Sequential on purpose: the service rate-limits bursts. A new run replaces the previous one and waits for its
    /// request in flight, so an old answer never lands on top of a newer rating.
    public func rateAll(_ rating: Rating, list: @escaping @MainActor () async throws -> RateAllList) {
        guard isSignedIn() else { return }
        let owner = pageId()
        let previous = bulk
        previous?.cancel()
        bulk = Task { [weak self] in
            await previous?.value
            await self?.run(rating, as: owner, list: list)
        }
    }

    /// False once the run is replaced, or the account or channel that started it is gone; checked after every suspension.
    private func isRunLive(as owner: String?) -> Bool { !Task.isCancelled && isSignedIn() && pageId() == owner }

    private func run(_ rating: Rating, as owner: String?, list: @MainActor () async throws -> RateAllList) async {
        guard isRunLive(as: owner) else { return }
        let loaded: RateAllList
        do {
            loaded = try await list()
        } catch {
            if isRunLive(as: owner), error.remoteFailure != .sessionEnded { onNotice(.ratingFailed) }
            return
        }
        var seen = Set<VideoID>()
        let ids = loaded.ids.filter { seen.insert($0).inserted }
        guard isRunLive(as: owner), !ids.isEmpty else { return }
        var done = 0
        var isRateLimited = false
        loop: for videoId in ids.prefix(Self.maxRateAllBatch) {
            actions += 1
            let action = actions
            do {
                try await rateVideo(videoId, rating)
                guard isRunLive(as: owner) else { return }
                confirm(videoId, rating, action: action)
                done += 1
            } catch {
                guard isRunLive(as: owner) else { return }
                switch error.remoteFailure {
                case .sessionEnded: return
                case .unauthorized: break loop
                case .rateLimited:
                    isRateLimited = true
                    break loop
                default: continue
                }
            }
        }
        let shortfall: RateAllShortfall? = switch (isRateLimited, loaded.isComplete) {
        case (true, true): .rateLimited
        case (true, false): .rateLimitedIncompleteList
        case (false, false): .incompleteList
        case (false, true): nil
        }
        onNotice(.ratedAll(rating, done: done, total: ids.count, shortfall: shortfall))
    }

    /// Called when the content identity changes: ratings and pending rating loops belong to the old account.
    public func reset() {
        rowRatings = [:]
        pending = [:]
        confirmed = [:]
        generation += 1
        bulk?.cancel()
    }
}
