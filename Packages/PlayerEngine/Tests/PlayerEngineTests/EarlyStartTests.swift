import Foundation
import Playback
import SharedKernel
import Testing
@testable import PlayerEngine

@MainActor
struct EarlyStartTests {
    private func makeEngine() -> PlayerEngine {
        let engine = PlayerEngine { _ in true }
        engine.target = ("abc", nil)
        return engine
    }

    @Test func pauseOnAWaitingLoadHoldsItEvenIfThePageStarts() {
        let engine = makeEngine()
        engine.startsPlayback = true
        engine.send(.pause)
        #expect(!engine.startsPlayback)
        #expect(engine.holdsPause)
        engine.send(.play)
        #expect(engine.startsPlayback)
        #expect(!engine.holdsPause)
    }

    @Test func aPageStartingUnderTheHoldKeepsTheIntent() {
        let engine = makeEngine()
        engine.resumeAt = 42
        engine.holdsPause = true
        engine.send(.play)
        _ = engine.handle(.playback(isPaused: false, elapsed: 0))
        #expect(engine.startsPlayback)
    }

    @Test func aSnapshotUnderTheHoldSetsNoIntent() {
        let engine = makeEngine()
        _ = engine.handle(.playback(isPaused: false, elapsed: 5))
        engine.holdsPause = true
        engine.snapshotForRestore()
        #expect(!engine.startsPlayback)
    }

    @Test func reportsFromTheReplacedPageAreIgnored() {
        let engine = makeEngine()
        engine.awaitsDocument = true
        engine.startsPlayback = true
        engine.holdsPause = true
        #expect(engine.handle(.unavailable(videoId: "old")) == nil)
        #expect(engine.handle(.playback(isPaused: false, elapsed: 3)) == nil)
        _ = engine.handle(.playback(isPaused: true, elapsed: 3))
        #expect(engine.startsPlayback)
        #expect(engine.holdsPause)
        engine.navigationCommitted()
        #expect(engine.handle(.playback(isPaused: false, elapsed: 0)) != nil)
    }

    private func song(_ id: VideoID) -> SongInfo {
        SongInfo(videoId: id, title: "T", artist: "A", duration: 100, url: URL(string: "https://music.youtube.com/watch?v=\(id)")!)
    }

    @Test func aRememberedPlayIsReleasedOnlyWhenTheSongCommits() {
        let engine = makeEngine()
        engine.resumeAt = 42
        engine.holdsPause = true
        engine.send(.play)
        _ = engine.handle(.ready)
        #expect(engine.holdsPause)
        engine.commit(song("abc"))
        #expect(engine.resumeAt == nil)
        #expect(!engine.holdsPause)
    }

    @Test func givingUpRecoveryLeavesNoWatchdogAndStopsIgnoringThePage() {
        let engine = makeEngine()
        engine.watchdog = Task {}
        engine.awaitsDocument = true
        engine.attempts = PlayerRules.maxReloadAttempts
        #expect(engine.nextRecoveryURL() == nil)
        #expect(engine.watchdog == nil)
        #expect(!engine.awaitsDocument)
    }

    @Test func aSongFromTheReplacedPageIsNeverCommitted() async {
        let engine = makeEngine()
        engine.awaitsDocument = true
        #expect(engine.handle(.song(song("old"), artworkWithQuery: nil)) == nil)
        for _ in 0..<50 { await Task.yield() }
        #expect(engine.song == nil)
    }

    @Test func onlyACancelledLoadKeepsWaitingForTheNewPage() {
        let engine = makeEngine()
        engine.awaitsDocument = true
        engine.navigationFailed(URLError(.cancelled))
        #expect(engine.awaitsDocument)
        engine.navigationFailed(URLError(.notConnectedToInternet))
        #expect(!engine.awaitsDocument)
    }

    @Test func onlyTheAwaitedNavigationEndsTheWait() {
        let engine = makeEngine()
        let awaited = NSObject()
        engine.awaitedNavigation = awaited
        engine.awaitsDocument = true
        engine.navigationCommitted(NSObject())
        engine.navigationFailed(URLError(.notConnectedToInternet), navigation: NSObject())
        #expect(engine.awaitsDocument)
        engine.navigationCommitted(awaited)
        #expect(!engine.awaitsDocument)
    }

    @Test func aPauseAfterAPreRollAdHoldsThroughALaterReload() {
        let engine = makeEngine()
        engine.startsPlayback = true
        _ = engine.handle(.ready)
        _ = engine.handle(.ad(true))
        _ = engine.handle(.playback(isPaused: false, elapsed: 0))
        _ = engine.handle(.ad(false))
        engine.send(.pause)
        engine.navigationCommitted()
        #expect(engine.holdsPause)
    }

    @Test func pauseWithNoWaitingStartSetsNoHold() {
        let engine = makeEngine()
        _ = engine.handle(.ready)
        engine.send(.pause)
        #expect(!engine.holdsPause)
    }

    @Test(arguments: [false, true])
    func playBeforeThePageIsReadyWaitsAndReloadsOnlyAfterRecoveryGaveUp(loadInFlight: Bool) {
        let engine = makeEngine()
        engine.attempts = PlayerRules.maxReloadAttempts
        if loadInFlight { engine.watchdog = Task {} }
        engine.send(.play)
        #expect(engine.startsPlayback)
        #expect(engine.attempts == (loadInFlight ? PlayerRules.maxReloadAttempts : 0))
    }

    @Test func stopForgetsTheNavigationUnderWay() {
        let engine = makeEngine()
        engine.awaitsDocument = true
        engine.stop()
        #expect(!engine.awaitsDocument)
    }

    /// DEFECT (BA AC-14): the ad's playing report ends the waiting start, so a Pause that lands while the
    /// timed-out page reloads is neither sent nor held.
    @Test func aPauseDuringTheReloadThatFollowsAnAdIsHeld() {
        let engine = makeEngine()
        engine.startsPlayback = true
        _ = engine.handle(.ad(true))
        _ = engine.handle(.playback(isPaused: false, elapsed: 0))
        engine.awaitsDocument = true
        engine.navigationCommitted()
        engine.send(.pause)
        #expect(engine.holdsPause)
    }
}
