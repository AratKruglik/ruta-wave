import AppSettings
import Catalog
import Foundation
import Playback
import SharedKernel
import Testing

@MainActor
private final class CallPlayer: PlayerPort {
    var song: SongInfo?
    var elapsed: TimeInterval = 0
    var isPaused = true
    var isReady = true
    var isBuffering = false
    var isAd = false
    var volume = 0.5
    var isMuted = false
    var like: LikeStatus = .indifferent
    var repeatMode: RepeatMode = .off
    var isShuffled = false
    var queue: [QueueEntry] = []
    private(set) var sent: [PlayerCommand] = []

    func send(_ command: PlayerCommand) { sent.append(command) }
    func events() -> AsyncStream<PlaybackEvent> { AsyncStream { $0.finish() } }

    func starts(since mark: Int) -> [PlayerCommand] {
        sent.dropFirst(mark).filter {
            switch $0 {
            case .load, .resume, .play, .togglePlay: true
            default: false
            }
        }
    }
}

@MainActor
private struct Harness {
    let player = CallPlayer()
    let toasts = ToastCenter()
    let preferences = Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    let model: NowPlayingModel

    init(pendingTimeout: Duration = .seconds(20)) {
        preferences.pauseDuringCalls = true
        preferences.resumeAfterCall = true
        model = NowPlayingModel(
            player: player, toasts: toasts, preferences: preferences, isSignedIn: { false }, client: nil,
            pendingTimeout: pendingTimeout)
    }

    func call(_ isInCall: Bool) { model.playback.callChanged(isInCall: isInCall) }
}

@MainActor
private func waitUntil(timeout: Duration, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private let item = MusicItem.track(Track(videoId: "a", playlistId: "PL1", title: "T"))

/// #310: what the bar does with a start that a call holds.
@MainActor
struct CallDuringLoadAcceptanceTests {
    @Test(arguments: [PlayerCommand.togglePlay, .play])
    func ac9_playInTheBarOrOnAMediaKeyStartsTheHeldTrack(_ command: PlayerCommand) {
        let h = Harness()
        h.player.song = SongInfo(
            videoId: "old", title: "Old", artist: "A", duration: 200,
            url: URL(string: "https://music.youtube.com/watch?v=old")!)
        h.model.play(item)
        h.call(true)
        let mark = h.player.sent.count
        h.model.perform(command)
        #expect(h.player.starts(since: mark) == [.play])
        h.player.isPaused = false
        h.model.playback.handle(.playbackChanged(isPaused: false, elapsed: 1))
        #expect(h.player.sent.last == .play, "the call does not pause it again")
    }

    @Test func ac11_theHeldTrackKeepsItsTitleAndItsRowStopsSpinning() {
        let h = Harness()
        h.model.play(item)
        h.call(true)
        #expect(h.model.pendingItem == item)
        #expect(!h.model.isPending(item))
    }

    @Test func ac12_aCallLongerThanTheLimitKeepsTheStartAndSaysNothing() async {
        let h = Harness(pendingTimeout: .milliseconds(50))
        h.model.play(item)
        h.call(true)
        #expect(!(await waitUntil(timeout: .milliseconds(300)) { h.toasts.message != nil }))
        #expect(h.model.pendingItem == item)
        let mark = h.player.sent.count
        h.call(false)
        #expect(h.player.starts(since: mark) == [.play])
    }

    @Test func ac13_afterTheCallTheSpinnerReturnsWithAFreshLimit() async {
        let h = Harness(pendingTimeout: .milliseconds(100))
        h.model.play(item)
        h.call(true)
        #expect(!(await waitUntil(timeout: .milliseconds(300)) { h.toasts.message != nil }))
        h.call(false)
        #expect(h.model.isPending(item))
        #expect(await waitUntil(timeout: .seconds(3)) { h.toasts.message != nil })
        #expect(h.model.pendingItem == nil)
    }
}
