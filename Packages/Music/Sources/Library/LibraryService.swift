import Catalog
import Observation
import SharedKernel

public enum LibraryNotice: Equatable, Sendable {
    case ratingFailed
    case ratedAll(Rating, done: Int, total: Int)
}

/// Track ratings set in this session, shown on rows until the pages that carry them reload.
@MainActor @Observable
public final class LibraryService {
    public private(set) var rowRatings: [VideoID: Rating] = [:]
    @ObservationIgnored public var onNotice: @MainActor (LibraryNotice) -> Void = { _ in }

    @ObservationIgnored private let isSignedIn: @MainActor () -> Bool
    @ObservationIgnored private let rateVideo: @MainActor (VideoID, Rating) async throws -> Void
    @ObservationIgnored private var generation = 0

    public init(isSignedIn: @escaping @MainActor () -> Bool, rate: @escaping @MainActor (VideoID, Rating) async throws -> Void) {
        self.isSignedIn = isSignedIn
        rateVideo = rate
    }

    public convenience init(editing: any LibraryEditing, isSignedIn: @escaping @MainActor () -> Bool) {
        self.init(isSignedIn: isSignedIn, rate: { try await editing.rate(videoId: $0, $1) })
    }

    /// Optimistic; a failure restores the previous rating unless the account changed meanwhile.
    public func rate(videoId: VideoID, _ rating: Rating) {
        guard isSignedIn() else { return }
        let previous = rowRatings[videoId]
        let captured = generation
        rowRatings[videoId] = rating
        Task { [weak self] in
            do {
                try await self?.rateVideo(videoId, rating)
            } catch {
                guard let self, generation == captured else { return }
                rowRatings[videoId] = previous
                onNotice(.ratingFailed)
            }
        }
    }

    /// Sequential on purpose: the service rate-limits bursts, and an identity change must stop the loop.
    /// The generation is captured before the ids resolve: paging a long playlist can outlive an account switch.
    public func rateAll(_ rating: Rating, ids: @escaping @MainActor () async -> [VideoID]) {
        guard isSignedIn() else { return }
        let captured = generation
        Task { [weak self] in
            let videoIds = await ids()
            guard self?.generation == captured else { return }
            var done = 0
            for videoId in videoIds {
                guard let self, generation == captured else { return }
                do {
                    try await rateVideo(videoId, rating)
                    guard generation == captured else { return }
                    rowRatings[videoId] = rating
                    done += 1
                } catch {
                    continue
                }
            }
            guard let self, generation == captured else { return }
            onNotice(.ratedAll(rating, done: done, total: videoIds.count))
        }
    }

    /// Called when the content identity changes: ratings and pending rating loops belong to the old account.
    public func reset() {
        rowRatings = [:]
        generation += 1
    }
}
