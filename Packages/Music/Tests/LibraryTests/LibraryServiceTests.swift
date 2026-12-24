import Catalog
import Library
import Observation
import SharedKernel
import Testing

private struct Failure: Error {}

private struct Classified: ClassifiedFailure {
    let remoteFailure: RemoteFailure
}

private final class Flag: @unchecked Sendable {
    private(set) var isSet = false
    func set() { isSet = true }
}

@MainActor
struct LibraryServiceTests {
    @Test func aFailedRatingRestoresThePreviousOneAndSaysSo() async {
        var notices: [LibraryNotice] = []
        let library = LibraryService(isSignedIn: { true }, rate: { _, _ in throw Failure() })
        library.onNotice = { notices.append($0) }
        library.rate(videoId: "a", .like)
        #expect(library.rowRatings["a"] == .like)
        await waitUntil { !notices.isEmpty }
        #expect(library.rowRatings["a"] == nil && notices == [.ratingFailed])
    }

    @Test func aGuestCannotRate() {
        let library = LibraryService(isSignedIn: { false }, rate: { _, _ in Issue.record("must not rate") })
        library.rate(videoId: "a", .like)
        library.rateAll(.like) { RateAllList(ids: ["a"]) }
        #expect(library.rowRatings.isEmpty)
    }

    @Test func rateAllCountsWhatWentThrough() async {
        var notices: [LibraryNotice] = []
        let library = LibraryService(isSignedIn: { true }, rate: { id, _ in if id == "bad" { throw Failure() } })
        library.onNotice = { notices.append($0) }
        library.rateAll(.dislike) { RateAllList(ids: ["a", "bad", "c"]) }
        await waitUntil { !notices.isEmpty }
        #expect(notices == [.ratedAll(.dislike, done: 2, total: 3, shortfall: nil)])
        #expect(library.rowRatings == ["a": .dislike, "c": .dislike])
    }

    @Test func aResetDropsRatingsAndALateFailure() async {
        var notices: [LibraryNotice] = []
        var fail: CheckedContinuation<Void, Never>?
        let library = LibraryService(isSignedIn: { true }, rate: { _, _ in
            await withCheckedContinuation { fail = $0 }
            throw Failure()
        })
        library.onNotice = { notices.append($0) }
        library.rate(videoId: "a", .like)
        await waitUntil { fail != nil }
        library.reset()
        fail?.resume()
        for _ in 0..<50 { await Task.yield() }
        #expect(library.rowRatings.isEmpty && notices.isEmpty)
    }

    @Test func rowsAreToldWhenARatingChanges() {
        let library = LibraryService(isSignedIn: { true }, rate: { _, _ in })
        let changed = Flag()
        withObservationTracking { _ = library.rowRatings } onChange: { changed.set() }
        library.rate(videoId: "a", .like)
        #expect(changed.isSet)
    }

    @Test func anIncompleteListIsReportedEvenWhenSomeRatingsFail() async {
        let notices = await noticesAfterRatingAll(RateAllList(ids: ["a", "bad"], isComplete: false)) { id in
            if id == "bad" { throw Failure() }
        }
        #expect(notices == [.ratedAll(.like, done: 1, total: 2, shortfall: .incompleteList)])
    }

    @Test func aRateLimitOnAnIncompleteListKeepsBothReasons() async {
        let notices = await noticesAfterRatingAll(RateAllList(ids: ["a", "b"], isComplete: false)) { _ in
            throw Classified(remoteFailure: .rateLimited)
        }
        #expect(notices == [.ratedAll(.like, done: 0, total: 2, shortfall: .rateLimitedIncompleteList)])
    }

    @Test func a401ThatCouldNotEndTheSessionStopsWithTheCount() async {
        let notices = await noticesAfterRatingAll(RateAllList(ids: ["a", "b", "c"])) { id in
            if id == "b" { throw Classified(remoteFailure: .unauthorized) }
            if id == "c" { Issue.record("must have stopped") }
        }
        #expect(notices == [.ratedAll(.like, done: 1, total: 3, shortfall: nil)])
    }

    @Test(arguments: [(RemoteFailure.unauthorized, [LibraryNotice.ratingFailed]), (.sessionEnded, [])])
    func aListThatCannotBeReadRatesNothing(failure: RemoteFailure, expected: [LibraryNotice]) async {
        var notices: [LibraryNotice] = []
        let library = LibraryService(isSignedIn: { true }, rate: { _, _ in Issue.record("must not rate") })
        library.onNotice = { notices.append($0) }
        library.rateAll(.like) { throw Classified(remoteFailure: failure) }
        for _ in 0..<200 { await Task.yield() }
        #expect(notices == expected)
    }

    @Test func anEmptyListShowsNothing() async {
        #expect(await noticesAfterRatingAll(RateAllList(ids: [])) { _ in }.isEmpty)
    }

    @Test func aReplacedRunWhoseRequestFailsStaysQuiet() async {
        var notices: [LibraryNotice] = []
        var held: CheckedContinuation<Void, Never>?
        let library = LibraryService(isSignedIn: { true }, rate: { id, _ in
            guard id == "old" else { return }
            await withCheckedContinuation { held = $0 }
            throw Classified(remoteFailure: .rateLimited)
        })
        library.onNotice = { notices.append($0) }
        library.rateAll(.like) { RateAllList(ids: ["old"]) }
        await waitUntil { held != nil }
        library.rateAll(.dislike) { RateAllList(ids: ["old2"]) }
        held?.resume()
        await waitUntil { !notices.isEmpty }
        #expect(notices == [.ratedAll(.dislike, done: 1, total: 1, shortfall: nil)])
        #expect(library.rowRatings == ["old2": .dislike])
    }

    @Test func aRatingRejectedWithTheSessionRollsBackQuietly() async {
        var notices: [LibraryNotice] = []
        let library = LibraryService(isSignedIn: { true }, rate: { _, _ in throw Classified(remoteFailure: .sessionEnded) })
        library.onNotice = { notices.append($0) }
        library.rate(videoId: "a", .like)
        await waitUntil { library.rowRatings.isEmpty }
        #expect(library.rowRatings.isEmpty && notices.isEmpty)
    }

    private func noticesAfterRatingAll(
        _ list: RateAllList, rate: @escaping @MainActor (VideoID) async throws -> Void
    ) async -> [LibraryNotice] {
        var notices: [LibraryNotice] = []
        let library = LibraryService(isSignedIn: { true }, rate: { id, _ in try await rate(id) })
        library.onNotice = { notices.append($0) }
        library.rateAll(.like) { list }
        for _ in 0..<200 where notices.isEmpty { await Task.yield() }
        return notices
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { await Task.yield() }
    }

    enum Stage: CaseIterable { case loading, rating, queued }

    @Test(arguments: Stage.allCases, [true, false])
    func anAccountThatGoesAwayMidRunSendsAndSaysNothingMore(stage: Stage, resets: Bool) async {
        var signedIn = true
        var notices: [LibraryNotice] = []
        var rated: [VideoID] = []
        var held: CheckedContinuation<Void, Never>?
        let library = LibraryService(isSignedIn: { signedIn }, rate: { id, _ in
            rated.append(id)
            if id == "a", stage != .loading { await withCheckedContinuation { held = $0 } }
        })
        library.onNotice = { notices.append($0) }
        library.rateAll(.like) {
            if stage == .loading { await withCheckedContinuation { held = $0 } }
            return RateAllList(ids: ["a", "b"])
        }
        await waitUntil { held != nil }
        if stage == .queued {
            library.rateAll(.dislike) {
                Issue.record("a run queued for the old account must not load")
                return RateAllList(ids: ["q"])
            }
        }
        if resets { library.reset() } else { signedIn = false }
        held?.resume()
        for _ in 0..<50 { await Task.yield() }
        signedIn = true
        // Runs wait for the one before, so the sentinel's notice proves the old ones are over.
        library.rateAll(.like) { RateAllList(ids: ["sentinel"]) }
        await waitUntil { !notices.isEmpty }
        #expect(notices == [.ratedAll(.like, done: 1, total: 1, shortfall: nil)])
        #expect(rated == (stage == .loading ? ["sentinel"] : ["a", "sentinel"]))
        #expect(library.rowRatings == ["sentinel": .like])
    }

    @Test(arguments: [Stage.loading, .rating], [true, false])
    func aChannelSwitchBeforeTheResetSendsAndSaysNothingMore(stage: Stage, fails: Bool) async {
        var channel: String? = "old"
        var notices: [LibraryNotice] = []
        var rated: [VideoID] = []
        var held: CheckedContinuation<Void, Never>?
        let library = LibraryService(isSignedIn: { true }, pageId: { channel }, rate: { id, _ in
            rated.append(id)
            if id == "a", stage == .rating {
                await withCheckedContinuation { held = $0 }
                if fails { throw Failure() }
            }
        })
        library.onNotice = { notices.append($0) }
        library.rateAll(.like) {
            if stage == .loading {
                await withCheckedContinuation { held = $0 }
                if fails { throw Failure() }
            }
            return RateAllList(ids: ["a", "b"])
        }
        await waitUntil { held != nil }
        channel = "new"
        held?.resume()
        // No second run here: it would cancel this one and hide a missing channel check.
        for _ in 0..<50 { await Task.yield() }
        #expect(notices.isEmpty && library.rowRatings.isEmpty)
        #expect(rated == (stage == .loading ? [] : ["a"]))
    }

    @Test func aSingleRatingIsNotSentToTheChannelSwitchedToBeforeItStarted() async {
        var channel: String? = "old"
        var rated: [VideoID] = []
        let library = LibraryService(isSignedIn: { true }, pageId: { channel }, rate: { id, _ in rated.append(id) })
        library.rate(videoId: "a", .like)
        channel = "new"
        library.rate(videoId: "sentinel", .like)
        await waitUntil { !rated.isEmpty }
        #expect(rated == ["sentinel"])
    }

    @Test func aRunReplacedBeforeItStartedNeverLoads() async {
        var notices: [LibraryNotice] = []
        var rated: [VideoID] = []
        var held: CheckedContinuation<Void, Never>?
        let library = LibraryService(isSignedIn: { true }, rate: { id, _ in
            rated.append(id)
            if id == "a1" { await withCheckedContinuation { held = $0 } }
        })
        library.onNotice = { notices.append($0) }
        library.rateAll(.like) { RateAllList(ids: ["a1", "a2"]) }
        await waitUntil { held != nil }
        library.rateAll(.dislike) {
            Issue.record("replaced while queued")
            return RateAllList(ids: ["b"])
        }
        library.rateAll(.like) { RateAllList(ids: ["c"]) }
        for _ in 0..<50 { await Task.yield() }
        #expect(rated == ["a1"], "nothing starts while the old request is in flight")
        held?.resume()
        await waitUntil { !notices.isEmpty }
        #expect(rated == ["a1", "c"])
        #expect(notices == [.ratedAll(.like, done: 1, total: 1, shortfall: nil)])
        #expect(library.rowRatings == ["c": .like])
    }

    @Test(arguments: [(1, 0), (500, 499)])
    func aRateLimitOnACutListKeepsTheFullSize(failingAt: Int, done: Int) async {
        var attempts = 0
        let ids = (0..<3000).map { VideoID(stringLiteral: "v\($0)") }
        let notices = await noticesAfterRatingAll(RateAllList(ids: ids)) { _ in
            attempts += 1
            if attempts == failingAt { throw Classified(remoteFailure: .rateLimited) }
        }
        #expect(attempts == failingAt)
        #expect(notices == [.ratedAll(.like, done: done, total: 3000, shortfall: .rateLimited)])
    }

    @Test func aSingleRatingWhoseSessionCouldNotEndStillSaysSo() async {
        var notices: [LibraryNotice] = []
        let library = LibraryService(isSignedIn: { true }, rate: { _, _ in throw Classified(remoteFailure: .unauthorized) })
        library.onNotice = { notices.append($0) }
        library.rate(videoId: "a", .like)
        await waitUntil { !notices.isEmpty }
        #expect(notices == [.ratingFailed] && library.rowRatings.isEmpty)
    }
}

/// Each request waits until the test answers it, so the answer order is the test's choice.
@MainActor
private final class HeldRatings {
    private var held: [CheckedContinuation<Bool, Never>] = []

    var count: Int { held.count }

    func library(pageId: @escaping @MainActor () -> String? = { nil }) -> LibraryService {
        LibraryService(isSignedIn: { true }, pageId: pageId) { _, _ in
            if await withCheckedContinuation({ self.held.append($0) }) == false { throw Failure() }
        }
    }

    func waitFor(_ requests: Int) async {
        for _ in 0..<200 where count < requests { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(count == requests)
    }

    func answer(_ request: Int, succeeds: Bool) async {
        guard held.indices.contains(request) else {
            Issue.record("request \(request) was never sent")
            return
        }
        held[request].resume(returning: succeeds)
        for _ in 0..<50 { await Task.yield() }
    }
}

@MainActor
struct LibraryServiceOverlappingRatingTests {
    @Test func anOlderFailureAfterANewerSuccessChangesNothing() async {
        let server = HeldRatings()
        let library = server.library()
        var notices: [LibraryNotice] = []
        library.onNotice = { notices.append($0) }
        library.rate(videoId: "a", .indifferent)
        library.rate(videoId: "a", .like)
        await server.waitFor(2)
        await server.answer(1, succeeds: true)
        await server.answer(0, succeeds: false)
        #expect(library.rowRatings["a"] == .like)
        #expect(notices.isEmpty)
    }

    @Test(arguments: [[0, 1], [1, 0]], [Rating?.none, .like])
    func whenBothFailTheConfirmedRatingReturns(order: [Int], confirmed: Rating?) async {
        let server = HeldRatings()
        let library = server.library()
        var notices: [LibraryNotice] = []
        library.onNotice = { notices.append($0) }
        var first = 0
        if let confirmed {
            library.rate(videoId: "a", confirmed)
            await server.waitFor(1)
            await server.answer(0, succeeds: true)
            first = 1
        }
        library.rate(videoId: "a", .indifferent)
        library.rate(videoId: "a", .dislike)
        await server.waitFor(first + 2)
        for request in order { await server.answer(first + request, succeeds: false) }
        #expect(library.rowRatings["a"] == confirmed)
        #expect(notices == [.ratingFailed])
    }

    @Test(arguments: [true, false])
    func aNewerFailureReturnsToTheOlderSuccess(olderAnswersLast: Bool) async {
        let server = HeldRatings()
        let library = server.library()
        var notices: [LibraryNotice] = []
        library.onNotice = { notices.append($0) }
        library.rate(videoId: "a", .indifferent)
        library.rate(videoId: "a", .like)
        await server.waitFor(2)
        if olderAnswersLast {
            await server.answer(1, succeeds: false)
            #expect(library.rowRatings["a"] == nil)
            await server.answer(0, succeeds: true)
        } else {
            await server.answer(0, succeeds: true)
            await server.answer(1, succeeds: false)
        }
        #expect(library.rowRatings["a"] == .indifferent)
        #expect(notices == [.ratingFailed])
    }

    @Test func answersOutOfOrderKeepTheNewestRating() async {
        let server = HeldRatings()
        let library = server.library()
        var changes: [RatingChange] = []
        library.onRated = { changes.append($0) }
        library.rate(videoId: "a", .indifferent)
        library.rate(videoId: "a", .dislike)
        await server.waitFor(2)
        await server.answer(1, succeeds: true)
        await server.answer(0, succeeds: true)
        #expect(library.rowRatings["a"] == .dislike)
        #expect(changes == [RatingChange(videoId: "a", previous: nil, rating: .dislike)])
    }

    @Test func aBulkAnswerKeepsANewerClick() async {
        let server = HeldRatings()
        let library = server.library()
        library.rateAll(.dislike) { RateAllList(ids: ["a"]) }
        await server.waitFor(1)
        library.rate(videoId: "a", .like)
        await server.waitFor(2)
        await server.answer(0, succeeds: true)
        #expect(library.rowRatings["a"] == .like)
        await server.answer(1, succeeds: true)
        #expect(library.rowRatings["a"] == .like)
    }

    @Test func aFailedClickReturnsToTheBulkRating() async {
        let server = HeldRatings()
        let library = server.library()
        library.rateAll(.dislike) { RateAllList(ids: ["a"]) }
        await server.waitFor(1)
        library.rate(videoId: "a", .like)
        await server.waitFor(2)
        await server.answer(0, succeeds: true)
        await server.answer(1, succeeds: false)
        #expect(library.rowRatings["a"] == .dislike)
    }

    @Test(arguments: [true, false])
    func aLateSuccessAfterAResetOrChannelSwitchChangesNothing(isReset: Bool) async {
        let server = HeldRatings()
        var channel: String?
        let library = server.library(pageId: { channel })
        library.rate(videoId: "a", .like)
        await server.waitFor(1)
        if isReset { library.reset() } else { channel = "brand" }
        await server.answer(0, succeeds: true)
        if isReset { #expect(library.rowRatings.isEmpty) }
        library.rate(videoId: "a", .dislike)
        await server.waitFor(2)
        await server.answer(1, succeeds: false)
        #expect(library.rowRatings["a"] == nil)
    }
}
