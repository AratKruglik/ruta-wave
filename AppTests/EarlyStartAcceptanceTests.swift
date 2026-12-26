import AppSettings
import Catalog
import Foundation
import Playback
import SharedKernel
import Testing

/// A player that has not loaded its page yet: `isReady` is false until a test says otherwise.
@MainActor
private final class UnreadyPlayer: PlayerPort {
    var song: SongInfo?
    var elapsed: TimeInterval = 0
    var isPaused = true
    var isReady = false
    var isBuffering = false
    var isAd = false
    var volume = 0.5
    var isMuted = false
    var like: LikeStatus = .indifferent
    var repeatMode: RepeatMode = .off
    var isShuffled = false
    var queue: [QueueEntry] = []
    private(set) var sent: [PlayerCommand] = []
    private var continuation: AsyncStream<PlaybackEvent>.Continuation?

    func send(_ command: PlayerCommand) { sent.append(command) }

    func events() -> AsyncStream<PlaybackEvent> {
        let (stream, continuation) = AsyncStream<PlaybackEvent>.makeStream()
        self.continuation = continuation
        return stream
    }

    func emit(_ event: PlaybackEvent) { continuation?.yield(event) }

    var loads: [PlayerCommand] {
        sent.filter { if case .load = $0 { true } else { false } }
    }

    /// Everything that could make music come out.
    var starts: [PlayerCommand] {
        sent.filter {
            switch $0 {
            case .load, .resume, .play: true
            default: false
            }
        }
    }
}

@MainActor
private final class Gate {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var passed = false

    func wait() async {
        await withCheckedContinuation { continuation = $0 }
        passed = true
    }

    var isHolding: Bool { continuation != nil }

    func open() {
        continuation?.resume()
        continuation = nil
    }
}

@MainActor
private struct Harness {
    let player = UnreadyPlayer()
    let toasts = ToastCenter()
    let preferences = Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let model: NowPlayingModel

    init(
        saved: LastPlayback? = nil, pendingTimeout: Duration = .seconds(20),
        resolve: (@MainActor (WatchTarget) async throws -> [VideoID])? = nil
    ) {
        preferences.lastPlayback = saved
        model = NowPlayingModel(
            player: player, toasts: toasts, preferences: preferences, isSignedIn: { false }, client: nil,
            resolveQueue: resolve, pendingTimeout: pendingTimeout)
    }

    func listen() async -> Task<Void, Never> {
        let task = Task { [model] in await model.run() }
        await settle()
        return task
    }

    func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }
}

@MainActor
private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

private let saved = LastPlayback(videoId: "last", playlistId: "PL0", elapsed: 42)
private let restore = PlayerCommand.resume(videoId: "last", playlistId: "PL0", at: 42)

private func track(_ id: VideoID) -> MusicItem { .track(Track(videoId: id, playlistId: "PL1", title: "T")) }
private func load(_ id: VideoID) -> PlayerCommand { .load(videoId: id, playlistId: "PL1") }

private func song(_ id: VideoID) -> SongInfo {
    SongInfo(videoId: id, title: "T", artist: "A", duration: 200, url: URL(string: "https://music.youtube.com/watch?v=\(id)")!)
}

enum EarlyEntryPoint: CaseIterable {
    case row, headerButton, startRadio
}

/// Acceptance criteria of #305: a command given before the player is ready.
@MainActor
struct EarlyStartAcceptanceTests {
    @Test func ac1_aTrackPlayedBeforeThePlayerStartsIsLoadedOnceAfterTheStart() {
        let h = Harness()
        h.model.play(track("a"))
        #expect(h.player.sent.isEmpty, "nothing can be loaded before the player starts")
        h.model.resumeLastSession()
        #expect(h.player.loads == [load("a")])
    }

    @Test func ac2_aTrackPickedDuringTheStartIsNotReplacedByTheLastSession() {
        let h = Harness(saved: saved)
        h.model.play(track("a"))
        h.model.resumeLastSession()
        #expect(h.player.starts == [load("a")])
    }

    @Test(arguments: EarlyEntryPoint.allCases)
    func ac3_everyWayOfPickingStartsTheItemAfterTheStart(_ entry: EarlyEntryPoint) {
        let h = Harness(saved: saved)
        let expected: PlayerCommand
        switch entry {
        case .row:
            h.model.play(track("a"))
            expected = load("a")
        case .headerButton:
            h.model.play(WatchTarget(videoId: "a", playlistId: "PL1"))
            expected = load("a")
        case .startRadio:
            h.model.startRadio(Track(videoId: "a", title: "T"))
            expected = .load(videoId: "a", playlistId: "RDAMVMa")
        }
        #expect(h.player.sent.isEmpty, "nothing can be loaded before the player starts")
        h.model.resumeLastSession()
        #expect(h.player.starts == [expected])
    }

    @Test func ac4_playBeforeTheStartPlaysTheLastTrackFromItsSavedPosition() {
        let h = Harness(saved: saved)
        h.model.togglePlay()
        h.model.resumeLastSession()
        #expect(h.player.sent == [restore, .play])
    }

    @Test func ac5_playWhileTheLastTrackLoadsKeepsTheSavedPosition() async {
        let h = Harness(saved: saved)
        let run = await h.listen()
        defer { run.cancel() }
        h.model.resumeLastSession()
        h.model.togglePlay()
        h.player.song = song("last")
        h.player.emit(.songChanged(song("last")))
        h.player.emit(.playbackChanged(isPaused: true, elapsed: 0))
        await h.settle()
        #expect(h.preferences.lastPlayback?.elapsed == 42)
    }

    /// Guard: passes before the feature.
    @Test(arguments: [false, true])
    func ac6_playWithNothingToRestoreLoadsNothingAndSaysNothing(restoringSwitchedOff: Bool) {
        let h = Harness(saved: restoringSwitchedOff ? saved : nil)
        h.preferences.resumeOnStart = !restoringSwitchedOff
        h.model.togglePlay()
        h.model.resumeLastSession()
        #expect(h.player.loads.isEmpty)
        #expect(!h.player.sent.contains(restore))
        #expect(h.toasts.message == nil)
    }

    /// Guard: passes before the feature.
    @Test func ac7_withNoCommandTheLastTrackIsRestoredPaused() {
        let h = Harness(saved: saved)
        h.model.resumeLastSession()
        #expect(h.player.sent == [restore])
    }

    @Test func ac8_ofTwoEarlyPicksOnlyTheLastIsLoaded() {
        let h = Harness()
        h.model.play(track("a"))
        h.model.play(track("b"))
        h.model.resumeLastSession()
        #expect(h.player.loads == [load("b")])
    }

    @Test func ac9_anAlbumThatAnswersLateDoesNotReplaceTheTrackClickedAfterIt() async {
        let gate = Gate()
        let h = Harness(resolve: { _ in
            await gate.wait()
            return ["album"]
        })
        h.model.play(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1"))))
        #expect(await waitUntil { gate.isHolding })
        h.model.play(track("a"))
        gate.open()
        #expect(await waitUntil { gate.passed })
        await h.settle()
        h.model.resumeLastSession()
        await h.settle()
        #expect(h.player.loads == [load("a")])
    }

    @Test func ac10_pausingBeforeReadinessCancelsTheWaitingStart() {
        let h = Harness()
        h.model.play(track("a"))
        h.model.togglePlay()
        h.model.resumeLastSession()
        #expect(h.player.starts.isEmpty)
        #expect(h.model.pendingItem == nil)
    }

    @Test func ac10_pausingAfterAnEarlyPlayRestoresTheLastTrackPaused() {
        let h = Harness(saved: saved)
        h.model.togglePlay()
        h.model.togglePlay()
        h.model.resumeLastSession()
        #expect(h.player.sent == [restore])
    }

    @Test func ac11_nextAndPreviousBeforeReadinessLeaveTheRememberedPlayAlone() {
        let h = Harness(saved: saved)
        h.model.togglePlay()
        h.model.next()
        h.model.previous()
        h.model.resumeLastSession()
        #expect(h.player.sent == [restore, .play])
    }

    @Test(arguments: [PlaybackEvent.stopped, .error(.pageLoadFailed), .error(.playerTimeout)])
    func ac12_thePendingStateSurvivesTheFirstStartAndRetriedLoads(_ event: PlaybackEvent) async {
        let h = Harness()
        let run = await h.listen()
        defer { run.cancel() }
        h.model.play(track("a"))
        h.player.emit(event)
        await h.settle()
        #expect(h.model.pendingItem == track("a"))
    }

    @Test func ac13_whenTheLimitPassesTheSpinnerClearsAndAMessageAppears() async {
        let h = Harness(pendingTimeout: .milliseconds(50))
        h.model.play(track("a"))
        #expect(await waitUntil { h.toasts.message != nil })
        #expect(h.model.pendingItem == nil)
    }

    @Test func ac14_afterTheMessageALateStartPlaysNothing() async {
        let h = Harness(pendingTimeout: .milliseconds(50))
        let run = await h.listen()
        defer { run.cancel() }
        h.model.play(track("a"))
        #expect(await waitUntil { h.model.pendingItem == nil })
        await h.settle()
        h.model.resumeLastSession()
        h.player.isReady = true
        h.player.emit(.ready)
        await h.settle()
        #expect(h.player.starts.isEmpty)
    }

    @Test func ac14_aLoadAlreadySentIsPausedWhenTheLimitPasses() async {
        let h = Harness(pendingTimeout: .milliseconds(50))
        h.model.resumeLastSession()
        h.model.play(track("a"))
        #expect(await waitUntil { h.model.pendingItem == nil })
        await h.settle()
        #expect(h.player.sent == [load("a"), .pause])
    }

    /// Media keys reach the model as `perform`, once the Now Playing entry (a first song) exists.
    @Test func ac15_aMediaKeyPauseCancelsTheStartThatIsWaiting() {
        let h = Harness()
        h.player.isReady = true
        h.player.song = song("old")
        h.player.isPaused = false
        h.model.play(track("a"))
        h.model.perform(.pause)
        #expect(h.player.sent.last == .pause)
        #expect(h.model.pendingItem == nil)
    }
}
