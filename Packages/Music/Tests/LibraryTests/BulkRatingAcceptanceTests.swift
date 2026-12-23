import Library
import SharedKernel
import Testing

private struct Rejected: ClassifiedFailure {
    let remoteFailure: RemoteFailure
}

@MainActor
private final class Run {
    var rated: [VideoID] = []
    var notices: [LibraryNotice] = []
    /// Attempt number (from 1) that fails, and how.
    var failure: (attempt: Int, kind: RemoteFailure)?
    /// Attempt number that waits for `release()`.
    var heldAttempt: Int?
    private var held: CheckedContinuation<Void, Never>?
    lazy var library: LibraryService = {
        let library = LibraryService(isSignedIn: { true }, rate: { [unowned self] id, _ in
            rated.append(id)
            let attempt = rated.count
            if attempt == heldAttempt { await hold() }
            if let failure, failure.attempt == attempt { throw Rejected(remoteFailure: failure.kind) }
        })
        library.onNotice = { [unowned self] in notices.append($0) }
        return library
    }()

    var isHolding: Bool { held != nil }
    func hold() async { await withCheckedContinuation { held = $0 } }
    func release() {
        held?.resume()
        held = nil
    }
}

private func ids(_ count: Int, _ prefix: String = "v") -> [VideoID] {
    (0..<count).map { VideoID(stringLiteral: "\(prefix)\($0)") }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor
struct BulkRatingAcceptanceTests {
    /// AC-3
    @Test func dislikingAListOf3000SendsExactly500AndReportsBothNumbers() async {
        let run = Run()
        let all = ids(3000)
        run.library.rateAll(.dislike) { RateAllList(ids: all) }
        #expect(await waitUntil { !run.notices.isEmpty })
        #expect(run.rated == Array(all.prefix(500)))
        #expect(run.notices == [.ratedAll(.dislike, done: 500, total: 3000, shortfall: nil)])
    }

    /// AC-4: the limit is the same for Like all. That it starts without a confirmation is UI.
    @Test func likingAListOf501StopsAt500() async {
        let run = Run()
        run.library.rateAll(.like) { RateAllList(ids: ids(501)) }
        #expect(await waitUntil { !run.notices.isEmpty })
        #expect(run.rated.count == 500)
        #expect(run.notices == [.ratedAll(.like, done: 500, total: 501, shortfall: nil)])
    }

    /// AC-5: songs repeated across the dropped payloads count once towards the limit and the total.
    @Test func repeatedSongsAreCountedOnce() async {
        let run = Run()
        let songs = ids(501)
        run.library.rateAll(.like) { RateAllList(ids: songs.flatMap { [$0, $0] }) }
        #expect(await waitUntil { !run.notices.isEmpty })
        #expect(run.rated == Array(songs.prefix(500)))
        #expect(run.notices == [.ratedAll(.like, done: 500, total: 501, shortfall: nil)])
    }

    /// AC-6
    @Test func a429StopsTheRunWithTheCountAndTheReason() async {
        let run = Run()
        run.failure = (121, .rateLimited)
        run.library.rateAll(.like) { RateAllList(ids: ids(500)) }
        #expect(await waitUntil { !run.notices.isEmpty })
        #expect(run.rated.count == 121)
        #expect(run.notices == [.ratedAll(.like, done: 120, total: 500, shortfall: .rateLimited)])
    }

    /// AC-7: the sign-in sheet explains it, so there is no result notice.
    @Test func anEndedSessionStopsTheRunWithoutANotice() async {
        let run = Run()
        run.failure = (3, .sessionEnded)
        run.library.rateAll(.like) { RateAllList(ids: ids(10)) }
        #expect(await waitUntil { run.rated.count >= 3 })
        for _ in 0..<50 { await Task.yield() }
        #expect(run.rated.count == 3)
        #expect(run.notices.isEmpty)
    }

    /// AC-9
    @Test func aNewRunReplacesOneThatIsRating() async {
        let run = Run()
        run.heldAttempt = 1
        run.library.rateAll(.like) { RateAllList(ids: ids(3, "old")) }
        #expect(await waitUntil { run.isHolding })
        run.library.rateAll(.dislike) { RateAllList(ids: ["new"]) }
        run.release()
        #expect(await waitUntil { !run.notices.isEmpty })
        #expect(run.rated == ["old0", "new"])
        #expect(run.notices == [.ratedAll(.dislike, done: 1, total: 1, shortfall: nil)])
    }

    /// AC-9
    @Test func aNewRunReplacesOneThatIsStillLoading() async {
        let run = Run()
        run.library.rateAll(.like) {
            await run.hold()
            return RateAllList(ids: ids(3, "old"))
        }
        #expect(await waitUntil { run.isHolding })
        run.library.rateAll(.dislike) { RateAllList(ids: ["new"]) }
        run.release()
        #expect(await waitUntil { !run.notices.isEmpty })
        #expect(run.rated == ["new"])
        #expect(run.notices == [.ratedAll(.dislike, done: 1, total: 1, shortfall: nil)])
    }
}
