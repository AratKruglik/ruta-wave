import Library
import Observation
import SharedKernel
import Testing

private struct Failure: Error {}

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
        library.rateAll(.like) { ["a"] }
        #expect(library.rowRatings.isEmpty)
    }

    @Test func rateAllCountsWhatWentThrough() async {
        var notices: [LibraryNotice] = []
        let library = LibraryService(isSignedIn: { true }, rate: { id, _ in if id == "bad" { throw Failure() } })
        library.onNotice = { notices.append($0) }
        library.rateAll(.dislike) { ["a", "bad", "c"] }
        await waitUntil { !notices.isEmpty }
        #expect(notices == [.ratedAll(.dislike, done: 2, total: 3)])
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

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { await Task.yield() }
    }
}
