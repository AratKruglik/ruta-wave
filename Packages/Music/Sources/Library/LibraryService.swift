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

/// Track ratings set in this session, shown on rows until the pages that carry them reload.
@MainActor @Observable
public final class LibraryService {
    public static let maxRateAllBatch = 500

    public private(set) var rowRatings: [VideoID: Rating] = [:]
    @ObservationIgnored public var onNotice: @MainActor (LibraryNotice) -> Void = { _ in }

    @ObservationIgnored private let isSignedIn: @MainActor () -> Bool
    @ObservationIgnored private let rateVideo: @MainActor (VideoID, Rating) async throws -> Void
    @ObservationIgnored private let pageId: @MainActor () -> String?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var bulk: Task<Void, Never>?

    /// `pageId` is the channel the session acts as, `nil` the personal profile.
    public init(
        isSignedIn: @escaping @MainActor () -> Bool, pageId: @escaping @MainActor () -> String? = { nil },
        rate: @escaping @MainActor (VideoID, Rating) async throws -> Void
    ) {
        self.isSignedIn = isSignedIn
        self.pageId = pageId
        rateVideo = rate
    }

    /// Optimistic; a failure restores the previous rating unless the account changed meanwhile.
    public func rate(videoId: VideoID, _ rating: Rating) {
        guard isSignedIn() else { return }
        let previous = rowRatings[videoId]
        let captured = generation
        let owner = pageId()
        rowRatings[videoId] = rating
        Task { [weak self] in
            guard self?.pageId() == owner else { return }
            do {
                try await self?.rateVideo(videoId, rating)
            } catch {
                guard let self, generation == captured, pageId() == owner else { return }
                rowRatings[videoId] = previous
                if error.remoteFailure != .sessionEnded { onNotice(.ratingFailed) }
            }
        }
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
            do {
                try await rateVideo(videoId, rating)
                guard isRunLive(as: owner) else { return }
                rowRatings[videoId] = rating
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
        generation += 1
        bulk?.cancel()
    }
}
