import AppSettings
import Catalog
import Foundation
import InnerTube
import Library
import Playback
import SharedKernel
import Testing

@MainActor
private final class FakePlayer: PlayerPort {
    var song: SongInfo?
    var elapsed: TimeInterval = 0
    var isPaused = false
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
    private var continuation: AsyncStream<PlaybackEvent>.Continuation?

    func send(_ command: PlayerCommand) { sent.append(command) }

    func events() -> AsyncStream<PlaybackEvent> {
        let (stream, continuation) = AsyncStream<PlaybackEvent>.makeStream()
        self.continuation = continuation
        return stream
    }

    func emit(_ event: PlaybackEvent) { continuation?.yield(event) }
}

@MainActor
private final class TestClock {
    var instant = ContinuousClock.now
    func advance(_ duration: Duration) { instant += duration }
}

@MainActor
private struct Harness {
    let player = FakePlayer()
    let toasts = ToastCenter()
    let preferences: Preferences
    let model: NowPlayingModel
    var task: Task<Void, Never>?

    init(
        signedIn: Bool = false, preferences: Preferences? = nil,
        client: InnerTubeClient? = nil, resolve: (@MainActor (WatchTarget) async throws -> String?)? = nil,
        clock: TestClock = TestClock(), rateVideo: (@MainActor (VideoID, Rating) async throws -> Void)? = nil,
        watchNext: (@MainActor (WatchTarget) async throws -> WatchNext)? = nil,
        pendingTimeout: Duration = .seconds(20)
    ) {
        let prefs = preferences ?? Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        self.preferences = prefs
        var resolveQueue: (@MainActor (WatchTarget) async throws -> [VideoID])?
        if let resolve {
            resolveQueue = { target in
                let first = try await resolve(target)
                return first.flatMap(VideoID.init).map { [$0] } ?? []
            }
        }
        model = NowPlayingModel(
            player: player, toasts: toasts, preferences: prefs,
            isSignedIn: { signedIn }, client: client,
            resolveQueue: resolveQueue, watchNext: watchNext,
            rateVideo: rateVideo,
            now: { clock.instant }, pendingTimeout: pendingTimeout)
    }

    mutating func start() async {
        let model = model
        task = Task { await model.run() }
        await settle()
    }

    func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }
}

private func item(_ id: VideoID, current: Bool) -> QueueEntry {
    QueueEntry(videoId: id, title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: current)
}

private func nextResponse(for id: String, lyrics: String?, related: String?, playlistId: String? = nil) -> WatchNext {
    nextResponse(for: Track(videoId: VideoID(stringLiteral: id), title: "T"), lyrics: lyrics, related: related, playlistId: playlistId)
}

private func nextResponse(
    for song: Track, counterpart: Track? = nil, lyrics: String? = nil, related: String? = nil, playlistId: String? = nil
) -> WatchNext {
    WatchNext(
        queue: Page(items: [QueueItem(song: song, isCurrent: true, counterpart: counterpart)], continuation: nil),
        automix: nil, chips: [], playingFrom: nil, playlistId: playlistId, lyricsBrowseId: lyrics, relatedBrowseId: related)
}

@MainActor
private final class FailSwitch {
    var isOn = true
}

private func song(_ id: VideoID) -> SongInfo {
    SongInfo(videoId: id, title: "T", artist: "A", duration: 1, url: URL(string: "https://music.youtube.com/watch?v=\(id)")!)
}

@MainActor
private func waitUntil(timeout: Duration = .seconds(6), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@MainActor
struct NowPlayingModelTests {
    private func details(playing id: VideoID, _ response: WatchNext) async -> TrackDetails? {
        let h = Harness(watchNext: { _ in response })
        h.player.song = song(id)
        await h.model.loadDetails(for: song(id))
        return h.model.details
    }

    @Test func onlyAVideoWithASongCounterpartHasAnAudioVersion() async {
        let clip = Track(videoId: "clip", title: "T", isVideo: true)
        let otherClip = Track(videoId: "clip2", title: "T", isVideo: true)
        let audio = Track(videoId: "audio", title: "T")
        #expect(await details(playing: "clip", nextResponse(for: clip, counterpart: audio))?.hasAudioVersion == true)
        #expect(await details(playing: "clip", nextResponse(for: clip, counterpart: nil))?.hasAudioVersion == false)
        #expect(await details(playing: "clip", nextResponse(for: clip, counterpart: otherClip))?.hasAudioVersion == false)
        #expect(await details(playing: "audio", nextResponse(for: audio, counterpart: clip))?.hasAudioVersion == false)
    }

    @Test func theAudioVersionKeepsItsOwnDetails() async {
        let artist = ItemRef(name: "A", browseId: "UC1")
        let album = ItemRef(name: "Album", browseId: "MPRE1")
        let clip = Track(videoId: "clip", title: "T", isVideo: true)
        let audio = Track(videoId: "audio", title: "T", artists: [artist], album: album)
        let h = Harness(watchNext: { [response = nextResponse(for: clip, counterpart: audio)] _ in response })
        h.player.song = song("audio")
        await h.model.loadDetails(for: song("audio"))
        #expect(h.model.details?.album == album)
        #expect(h.model.details?.artists == [artist])
        #expect(h.model.details?.isVideo == false)
        #expect(h.model.details?.hasAudioVersion == false)
    }

    @Test func sendsSavedVolumeAtLaunch() async {
        var h = Harness()
        h.preferences.volume = 0.3
        await h.start()
        #expect(h.player.sent == [.setVolume(0.3)])
    }

    @Test func setVolumeAboveZeroWhileMutedUnmutesFirst() {
        let h = Harness()
        h.player.isMuted = true
        h.model.setVolume(0.5)
        #expect(h.player.sent == [.unmute, .setVolume(0.5)])
    }

    @Test func setVolumeToZeroWhileMutedDoesNotUnmute() {
        let h = Harness()
        h.player.isMuted = true
        h.model.setVolume(0)
        #expect(h.player.sent == [.setVolume(0)])
    }

    @Test func setVolumeWhileNotMutedDoesNotUnmute() {
        let h = Harness()
        h.model.setVolume(0.5)
        #expect(h.player.sent == [.setVolume(0.5)])
    }

    @Test func unmuteReappliesSavedVolumeOnce() async {
        var h = Harness()
        h.preferences.volume = 0.3
        h.player.isMuted = true
        await h.start()
        h.model.toggleMute()
        h.player.emit(.volumeChanged(volume: 0.5, isMuted: false))
        h.player.emit(.volumeChanged(volume: 0.5, isMuted: false))
        await h.settle()
        #expect(h.player.sent == [.setVolume(0.3), .toggleMute, .setVolume(0.3)])
    }

    @Test func unmuteKeepsVolumeThePageAlreadyRestored() async {
        var h = Harness()
        h.preferences.volume = 0.3
        h.player.isMuted = true
        await h.start()
        h.model.toggleMute()
        h.player.emit(.volumeChanged(volume: 0.3, isMuted: false))
        await h.settle()
        #expect(h.player.sent == [.setVolume(0.3), .toggleMute])
    }

    @Test func muteDoesNotScheduleAVolumeRestore() async {
        var h = Harness()
        h.preferences.volume = 0.3
        await h.start()
        h.model.toggleMute()
        h.player.emit(.volumeChanged(volume: 0.5, isMuted: true))
        await h.settle()
        #expect(h.player.sent == [.setVolume(0.3), .toggleMute])
    }

    @Test func toggleMutePersistsMute() {
        let h = Harness()
        h.model.toggleMute()
        #expect(h.preferences.isMuted)
        h.player.isMuted = true
        h.model.toggleMute()
        #expect(!h.preferences.isMuted)
    }

    @Test func toggleMuteWhileNotReadyDoesNotPersist() {
        let h = Harness()
        h.player.isReady = false
        h.model.toggleMute()
        #expect(!h.preferences.isMuted)
    }

    @Test func reappliesSavedMuteWhenThePageReportsUnmuted() async {
        var h = Harness()
        h.preferences.isMuted = true
        await h.start()
        h.player.emit(.ready)
        h.player.emit(.volumeChanged(volume: 0.5, isMuted: false))
        await h.settle()
        #expect(h.player.sent.last == .mute)
    }

    @Test func reappliesSavedMuteOnSongChange() async {
        var h = Harness()
        h.preferences.isMuted = true
        await h.start()
        h.player.emit(.songChanged(song("a")))
        await h.settle()
        #expect(h.player.sent.last == .mute)
    }

    @Test func songChangeWhileUnmutedSendsNoMuteCommand() async {
        var h = Harness()
        await h.start()
        h.player.emit(.songChanged(song("a")))
        await h.settle()
        #expect(!h.player.sent.contains(.mute))
    }

    @Test func unmutesWhenThePageReportsMutedButSavedStateIsUnmuted() async {
        var h = Harness()
        await h.start()
        h.player.emit(.volumeChanged(volume: 0.5, isMuted: true))
        await h.settle()
        #expect(h.player.sent.last == .unmute)
    }

    @Test func matchingMuteStateSendsNothing() async {
        var h = Harness()
        h.preferences.isMuted = true
        await h.start()
        h.player.emit(.volumeChanged(volume: 0.5, isMuted: true))
        await h.settle()
        #expect(h.player.sent == [.setVolume(1)])
    }

    @Test func dragAboveZeroWhileMutedClearsSavedMute() {
        let h = Harness()
        h.preferences.isMuted = true
        h.player.isMuted = true
        h.model.setVolume(0.5)
        #expect(!h.preferences.isMuted)
    }

    @Test func unmuteAfterRelaunchRestoresSavedVolume() async {
        var h = Harness()
        h.preferences.isMuted = true
        h.preferences.volume = 0.3
        h.player.isMuted = true
        await h.start()
        h.model.toggleMute()
        h.player.emit(.volumeChanged(volume: 0.5, isMuted: false))
        await h.settle()
        #expect(h.player.sent == [.setVolume(0.3), .toggleMute, .setVolume(0.3)])
    }

    @Test func pageReloadCancelsAPendingUnmuteRestore() async {
        var h = Harness()
        h.preferences.volume = 0.3
        h.player.isMuted = true
        await h.start()
        h.model.toggleMute()
        h.player.emit(.ready)
        h.player.emit(.volumeChanged(volume: 0.5, isMuted: false))
        await h.settle()
        #expect(h.player.sent == [.setVolume(0.3), .toggleMute])
    }

    @Test func restoresRepeatAndShuffleOncePerPageLoad() async {
        var h = Harness()
        h.preferences.repeatMode = "one"
        h.preferences.shuffle = true
        await h.start()
        h.player.emit(.ready)
        h.player.emit(.repeatChanged(.off))
        h.player.emit(.shuffleChanged(false))
        h.player.emit(.repeatChanged(.all))
        h.player.emit(.shuffleChanged(true))
        await h.settle()
        #expect(h.player.sent == [.setVolume(1), .cycleRepeat, .cycleRepeat, .toggleShuffle])
    }

    @Test func doesNotRestoreBeforeReady() async {
        var h = Harness()
        h.preferences.repeatMode = "all"
        await h.start()
        h.player.emit(.repeatChanged(.off))
        await h.settle()
        #expect(h.player.sent == [.setVolume(1)])
    }

    @Test func userActionsPersistOnlyWhenReady() {
        let h = Harness()
        h.player.repeatMode = .off
        h.model.cycleRepeat()
        h.model.toggleShuffle()
        h.model.setVolume(0.4)
        #expect(h.preferences.repeatMode == "all")
        #expect(h.preferences.shuffle)
        #expect(h.preferences.volume == 0.4)

        let cold = Harness()
        cold.player.isReady = false
        cold.model.cycleRepeat()
        cold.model.toggleShuffle()
        cold.model.setVolume(0.2)
        #expect(cold.preferences.repeatMode == "off")
        #expect(!cold.preferences.shuffle)
        #expect(cold.preferences.volume == 1)
        #expect(cold.player.sent == [.cycleRepeat, .toggleShuffle, .setVolume(0.2)])
    }

    @Test func guestLikeAndDislikePromptInsteadOfSending() async {
        var rated: [(VideoID, Rating)] = []
        let h = Harness(signedIn: false, rateVideo: { id, rating in rated.append((id, rating)) })
        h.player.song = song("a")
        h.model.toggleLike()
        #expect(h.model.likePrompt == .like)
        h.model.toggleDislike()
        #expect(h.model.likePrompt == .dislike)
        for _ in 0..<20 { await Task.yield() }
        #expect(rated.isEmpty)
        #expect(h.player.sent.isEmpty)
    }

    @Test func signedInLikeTogglesBackToIndifferent() async {
        var rated: [(VideoID, Rating)] = []
        let h = Harness(signedIn: true, rateVideo: { id, rating in rated.append((id, rating)) })
        h.player.song = song("a")
        h.model.toggleLike()
        h.model.toggleLike()
        h.model.toggleDislike()
        #expect(await waitUntil { rated.count == 3 })
        #expect(rated.map(\.0) == ["a", "a", "a"])
        #expect(rated.map(\.1) == [.like, .indifferent, .dislike])
        #expect(!h.player.sent.contains { if case .setLike = $0 { true } else { false } })
        #expect(h.model.likePrompt == nil)
    }

    @Test func adjustVolumeStepsFromCurrentLevel() {
        let h = Harness()
        h.player.volume = 0.5
        h.model.adjustVolume(steps: 2)
        #expect(h.player.sent == [.setVolume(0.6)])
    }

    @Test func queueRowDurationsComeFromThePlayer() {
        let h = Harness()
        h.player.queue = [
            QueueEntry(videoId: "long", title: "T", artist: "A", artworkURL: nil, duration: 3782, isCurrent: true),
            QueueEntry(videoId: "short", title: "T", artist: "A", artworkURL: nil, duration: 185, isCurrent: false)
        ]
        #expect(h.model.queueSongs.map(\.duration) == [.seconds(3782), .seconds(185)])
    }

    @Test func unavailableTrackShowsToastAndSkipsAfterDelay() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false)]
        await h.start()
        h.player.emit(.error(.unavailable(videoId: "a")))
        await h.settle()
        #expect(h.toasts.message != nil)
        #expect(!h.player.sent.contains(.next))
        #expect(await waitUntil { h.player.sent.contains(.next) })
    }

    @Test func unavailableLastTrackShowsToastButDoesNotSkip() async {
        var h = Harness()
        h.player.queue = [item("a", current: false), item("b", current: true)]
        await h.start()
        h.player.emit(.error(.unavailable(videoId: "b")))
        await h.settle()
        #expect(h.toasts.message != nil)
        #expect(await !waitUntil(timeout: .seconds(3.5)) { h.player.sent.contains(.next) })
    }

    @Test func userActionCancelsPendingSkip() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false)]
        await h.start()
        h.player.emit(.error(.unavailable(videoId: "a")))
        await h.settle()
        h.model.togglePlay()
        #expect(await !waitUntil(timeout: .seconds(3.5)) { h.player.sent.contains(.next) })
        #expect(h.player.sent.contains(.togglePlay))
    }

    @Test func performCancelsPendingSkip() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false)]
        await h.start()
        h.player.emit(.error(.unavailable(videoId: "a")))
        await h.settle()
        h.model.perform(.next)
        #expect(await !waitUntil(timeout: .seconds(3.5)) { h.player.sent.filter { $0 == .next }.count > 1 })
        #expect(h.player.sent.filter { $0 == .next }.count == 1)
    }

    @Test func differentSongCancelsPendingSkip() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false)]
        await h.start()
        h.player.emit(.error(.unavailable(videoId: "a")))
        h.player.emit(.songChanged(song("b")))
        await h.settle()
        #expect(await !waitUntil(timeout: .seconds(3.5)) { h.player.sent.contains(.next) })
    }

    @Test func allUnavailableQueueStopsSkippingUnderRepeatAll() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false)]
        h.player.repeatMode = .all
        await h.start()
        h.player.emit(.error(.unavailable(videoId: "a")))
        #expect(await waitUntil { h.player.sent.contains(.next) })
        h.player.emit(.error(.unavailable(videoId: "b")))
        await h.settle()
        #expect(await !waitUntil(timeout: .seconds(3.5)) { h.player.sent.filter { $0 == .next }.count > 1 })
    }

    @Test func songAndVideoLoadWithTheirPlaylist() {
        let h = Harness()
        h.model.play(.track(Track(videoId: "s1", playlistId: "PL1", title: "T")))
        h.model.play(.track(Track(videoId: "v1", title: "V", isVideo: true)))
        #expect(h.player.sent == [.load(videoId: "s1", playlistId: "PL1"), .load(videoId: "v1", playlistId: "RDAMVMv1")])
    }

    @Test func clickedTrackIsPendingUntilThePlayerReportsASong() async {
        var h = Harness()
        await h.start()
        let clicked = MusicItem.track(Track(videoId: "s1", title: "T"))
        h.model.play(clicked)
        #expect(h.model.pendingItem == clicked)
        #expect(h.model.isPending(clicked))
        h.player.emit(.songChanged(song("s1")))
        #expect(await waitUntil { h.model.pendingItem == nil })
    }

    @Test func pendingClearsWhenNothingCanPlay() async {
        let h = Harness(resolve: { _ in nil })
        h.model.play(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1"))))
        #expect(h.model.pendingItem != nil)
        #expect(await waitUntil { h.model.pendingItem == nil })
    }

    @Test func pendingExpiresWhenThePlayerStaysSilent() async {
        let h = Harness(pendingTimeout: .milliseconds(50))
        h.model.play(.track(Track(videoId: "s1", title: "T")))
        #expect(h.model.pendingItem != nil)
        #expect(await waitUntil { h.model.pendingItem == nil })
        #expect(h.toasts.message != nil)
    }

    @Test func aHeaderTargetWaitsWithoutATitleAndAnIdentityChangeDropsItSilently() {
        let h = Harness()
        h.model.play(WatchTarget(videoId: "v"))
        #expect(h.model.isStarting)
        #expect(h.model.pendingItem == nil)
        h.model.resetAccountState()
        #expect(!h.model.isStarting)
        #expect(h.toasts.message == nil)
    }

    @Test func playingReportedBeforeTheNewSongKeepsTheSpinner() async {
        var h = Harness()
        await h.start()
        h.player.song = song("old")
        h.model.play(.track(Track(videoId: "s1", title: "T")))
        h.player.emit(.playbackChanged(isPaused: false, elapsed: 1))
        await h.settle()
        #expect(h.model.isStarting)
    }

    @Test func reloadingThePlayingTrackClearsTheSpinner() async {
        var h = Harness()
        await h.start()
        h.player.song = song("s1")
        h.model.play(.track(Track(videoId: "s1", title: "T")))
        h.player.emit(.playbackChanged(isPaused: false, elapsed: 1))
        #expect(await waitUntil { !h.model.isStarting })
    }

    @Test func onlyPlaylistAndAlbumQueuesHaveASourcePage() {
        #expect(NowPlayingModel.sourceRoute(playlistId: "PL1") == .playlist(browseId: "VLPL1"))
        #expect(NowPlayingModel.sourceRoute(playlistId: "OLAK1") == .playlist(browseId: "VLOLAK1"))
        #expect(NowPlayingModel.sourceRoute(playlistId: "RDAMVM1") == nil)
        #expect(NowPlayingModel.sourceRoute(playlistId: nil) == nil)
    }

    @Test func unavailableSongIsNeverPending() {
        let h = Harness()
        h.model.play(.track(Track(videoId: "x", title: "x", isAvailable: false)))
        #expect(h.model.pendingItem == nil)
    }

    @Test func unavailableSongNeverLoads() {
        let h = Harness()
        let song = Track(videoId: "x", title: "x", isAvailable: false)
        h.model.play(.track(song))
        h.model.startRadio(song)
        #expect(h.player.sent.isEmpty)
    }

    @Test func startRadioAlwaysLoadsTheSongRadio() {
        let h = Harness()
        h.model.startRadio(Track(videoId: "s1", title: "T"))
        h.model.startRadio(Track(videoId: "s2", playlistId: "RDX", title: "T"))
        #expect(h.player.sent == [.load(videoId: "s1", playlistId: "RDAMVMs1"), .load(videoId: "s2", playlistId: "RDAMVMs2")])
    }

    @Test func doubleClickOnARowLoadsOnce() {
        let clock = TestClock()
        let h = Harness(clock: clock)
        let song = Track(videoId: "s1", playlistId: "PL1", title: "T")
        h.model.play(.track(song))
        clock.advance(.milliseconds(100))
        h.model.play(.track(song))
        #expect(h.player.sent == [.load(videoId: "s1", playlistId: "PL1")])
        clock.advance(.seconds(10))
        h.model.play(.track(song))
        #expect(h.player.sent.count == 2)
    }

    @Test func doubleClickStartsRadioAndJumpsOnce() {
        let clock = TestClock()
        let h = Harness(clock: clock)
        h.player.queue = [item("a", current: true), item("b", current: false)]
        let song = Track(videoId: "s1", title: "T")
        h.model.startRadio(song)
        h.model.startRadio(song)
        h.model.jump(to: 1)
        h.model.jump(to: 1)
        #expect(h.player.sent.count == 2)
        clock.advance(.seconds(10))
        h.model.startRadio(song)
        h.model.jump(to: 1)
        #expect(h.player.sent.count == 4)
    }

    @Test func aDifferentRowIsNeverSuppressed() {
        let h = Harness()
        h.model.play(.track(Track(videoId: "s1", playlistId: "PL1", title: "T")))
        h.model.play(.track(Track(videoId: "s2", playlistId: "PL1", title: "T")))
        #expect(h.player.sent.count == 2)
    }

    @Test func watchTargetWithAVideoLoadsDirectly() {
        let h = Harness()
        h.model.play(WatchTarget(videoId: "v1", playlistId: "PL1"))
        #expect(h.player.sent == [.load(videoId: "v1", playlistId: "PL1")])
    }

    @Test func playlistOnlyWatchTargetResolvesItsFirstTrack() async {
        let h = Harness(resolve: { _ in "first" })
        h.model.play(WatchTarget(playlistId: "PL1"))
        #expect(await waitUntil { !h.player.sent.isEmpty })
        #expect(h.player.sent == [.load(videoId: "first", playlistId: "PL1")])
    }

    @Test func playlistOnlyAlbumResolvesItsFirstTrack() async {
        var requested: WatchTarget?
        let h = Harness(resolve: { target in
            requested = target
            return "first"
        })
        h.model.play(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1", params: "wAEB"))))
        #expect(await waitUntil { !h.player.sent.isEmpty })
        #expect(h.player.sent == [.load(videoId: "first", playlistId: "OLAK1")])
        #expect(requested == WatchTarget(playlistId: "OLAK1", params: "wAEB"))
    }

    @Test func playlistCardFallsBackToItsBrowseId() async {
        var requested: WatchTarget?
        let h = Harness(resolve: { target in
            requested = target
            return "first"
        })
        h.model.play(.playlist(Playlist(browseId: "VLPL1", title: "P")))
        #expect(await waitUntil { !h.player.sent.isEmpty })
        #expect(requested == WatchTarget(playlistId: "PL1"))
    }

    @Test func resetClearsRowRatings() {
        let h = Harness(signedIn: true, client: InnerTubeClient.sessionless())
        h.model.rate(videoId: "v1", .like)
        #expect(h.model.rowRatings["v1"] == .like)
        h.model.resetAccountState()
        #expect(h.model.rowRatings.isEmpty)
    }

    @Test func rateAsGuestDoesNotWrite() {
        let h = Harness(signedIn: false, client: InnerTubeClient.sessionless())
        h.model.rate(videoId: "v1", .like)
        #expect(h.model.rowRatings.isEmpty)
    }

    @Test func resetCancelsAPendingCollectionPlay() async {
        let h = Harness(resolve: { _ in
            try? await Task.sleep(for: .milliseconds(50))
            return "first"
        })
        h.model.play(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1"))))
        h.model.resetAccountState()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(h.player.sent.isEmpty)
    }

    @Test func targetWithAVideoLoadsDirectly() {
        let h = Harness(resolve: { _ in Issue.record("resolver must not run"); return nil })
        h.model.play(.playlist(Playlist(browseId: "RD1", title: "Mix", playTarget: WatchTarget(videoId: "v9", playlistId: "RD1"))))
        #expect(h.player.sent == [.load(videoId: "v9", playlistId: "RD1")])
    }

    @Test func failedOrEmptyResolveShowsAToastAndSendsNothing() async {
        let empty = Harness(resolve: { _ in nil })
        empty.model.play(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1"))))
        #expect(await waitUntil { empty.toasts.message != nil })
        #expect(empty.player.sent.isEmpty)

        let failing = Harness(resolve: { _ in throw URLError(.notConnectedToInternet) })
        failing.model.play(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1"))))
        #expect(await waitUntil { failing.toasts.message != nil })
        #expect(failing.player.sent.isEmpty)

        let noTarget = Harness()
        noTarget.model.play(.album(Album(browseId: "MPREb1", title: "A")))
        #expect(noTarget.toasts.message != nil)
    }

    @Test func artistAndLinkDoNotPlay() {
        let h = Harness()
        h.model.play(.artist(Artist(browseId: "UC1", name: "N")))
        h.model.play(.link(NavigationLink(title: "L", target: BrowseTarget(browseId: "FEx"))))
        #expect(h.player.sent.isEmpty)
    }

    @Test func enqueueShowsItsToastOnlyAfterTheQueueChanges() async {
        var h = Harness()
        h.player.queue = [item("a", current: true)]
        await h.start()
        h.model.enqueue(["x", "y"], playNext: false)
        #expect(h.player.sent.last == .enqueue(videoIds: ["x", "y"], playNext: false))
        #expect(h.toasts.toast == nil)
        h.player.queue = [item("a", current: true), item("x", current: false), item("y", current: false)]
        h.player.emit(.queueChanged(h.player.queue))
        #expect(await waitUntil { h.toasts.toast?.undo != nil })
    }

    @Test func undoOfPlayNextRemovesTheInsertedRowsDescending() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false)]
        await h.start()
        h.model.enqueue(["x", "y"], playNext: true)
        h.player.queue = [item("a", current: true), item("x", current: false), item("y", current: false), item("b", current: false)]
        h.player.emit(.queueChanged(h.player.queue))
        #expect(await waitUntil { h.toasts.toast != nil })
        h.toasts.undo()
        #expect(h.player.sent.suffix(2) == [.removeQueueItem(index: 2), .removeQueueItem(index: 1)])
    }

    @Test func removeUndoAppendsThenMovesBack() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false), item("c", current: false)]
        await h.start()
        h.model.removeQueueItem(at: 1)
        h.player.queue = [item("a", current: true), item("c", current: false)]
        h.player.emit(.queueChanged(h.player.queue))
        #expect(await waitUntil { h.toasts.toast != nil })
        h.toasts.undo()
        #expect(h.player.sent.last == .enqueue(videoIds: ["b"], playNext: false))
        h.player.queue = [item("a", current: true), item("c", current: false), item("b", current: false)]
        h.player.emit(.queueChanged(h.player.queue))
        #expect(await waitUntil { h.player.sent.last == .moveQueueItem(from: 2, to: 1) })
    }

    @Test func removingTheCurrentRowIsRefused() {
        let h = Harness()
        h.player.queue = [item("a", current: true)]
        h.model.removeQueueItem(at: 0)
        #expect(h.player.sent.isEmpty)
    }

    @Test func rateAllReportsPartialFailure() async {
        let h = Harness(signedIn: true, rateVideo: { id, _ in if id == "bad" { throw URLError(.badServerResponse) } })
        h.model.rateAll(.like) { RateAllList(ids: ["a", "bad", "c"]) }
        #expect(await waitUntil { h.toasts.toast != nil })
        #expect(h.model.rowRatings["a"] == .like && h.model.rowRatings["bad"] == nil)
    }

    @Test(arguments: [true, false])
    func rateAllNeverGivesTheLoadedCountAsTheSize(succeeds: Bool) async {
        let h = Harness(signedIn: true, rateVideo: { _, _ in if !succeeds { throw InnerTubeError.httpStatus(429) } })
        h.model.rateAll(.like) { RateAllList(ids: ["a", "b"], isComplete: false) }
        #expect(await waitUntil { h.toasts.toast != nil })
        let message: LocalizedStringResource = succeeds
            ? "Liked \(2) songs. The rest couldn't be loaded"
            : "Liked \(0) songs. YouTube Music is limiting requests, try again later"
        #expect(h.toasts.message == message)
    }

    struct BulkToast: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var rating = Rating.like
        var songs = 600
        var isComplete = true
        var rateLimitedAt: Int?
        var failingAt: Int?
        let expected: @Sendable () -> LocalizedStringResource
    }

    @Test(arguments: [
        BulkToast(testDescription: "cut", expected: { "Liked \(500) of \(600) songs" }),
        BulkToast(testDescription: "cut dislike", rating: .dislike, expected: { "Disliked \(500) of \(600) songs" }),
        BulkToast(testDescription: "cut, one failed", failingAt: 3, expected: { "Liked \(499) of \(600) songs" }),
        BulkToast(testDescription: "exactly 500", songs: 500, expected: { "Liked \(500) songs" }),
        BulkToast(testDescription: "cut, incomplete", isComplete: false, expected: { "Liked \(500) songs. The rest couldn't be loaded" }),
        BulkToast(
            testDescription: "cut, incomplete dislike", rating: .dislike, isComplete: false,
            expected: { "Disliked \(500) songs. The rest couldn't be loaded" }),
        BulkToast(
            testDescription: "cut, rate limited", rateLimitedAt: 121,
            expected: { "Liked \(120) of \(600) songs. YouTube Music is limiting requests, try again later" }),
        BulkToast(
            testDescription: "rate limited at once", rating: .dislike, rateLimitedAt: 1,
            expected: { "Disliked \(0) of \(600) songs. YouTube Music is limiting requests, try again later" }),
        BulkToast(
            testDescription: "cut, incomplete, rate limited", rating: .dislike, isComplete: false, rateLimitedAt: 121,
            expected: { "Disliked \(120) songs. YouTube Music is limiting requests, try again later" }),
    ])
    func aBulkRatingToastNamesEveryReason(example: BulkToast) async {
        var attempts = 0
        let h = Harness(signedIn: true, rateVideo: { _, _ in
            attempts += 1
            if attempts == example.rateLimitedAt { throw InnerTubeError.httpStatus(429) }
            if attempts == example.failingAt { throw InnerTubeError.httpStatus(400) }
        })
        h.model.rateAll(example.rating) { RateAllList(ids: acceptanceIds(example.songs), isComplete: example.isComplete) }
        #expect(await waitUntil { h.toasts.toast != nil })
        #expect(h.toasts.message == example.expected())
    }

    @Test(arguments: [200, 201])
    func theCutIsMentionedOnlyPast200(count: Int) async {
        let player = AcceptancePlayer()
        let toasts = ToastCenter()
        let model = await acceptanceModel(player: player, toasts: toasts)
        model.enqueue(acceptanceIds(count), playNext: false)
        player.apply(acceptanceIds(200))
        #expect(await acceptanceWait { toasts.message != nil })
        let expected: LocalizedStringResource = count == 200 ? "Added to queue" : "Added the first \(200) of \(201) songs to the queue"
        #expect(toasts.message == expected)
    }

    @Test func aDropWithNothingToQueueIsRefused() async {
        let player = AcceptancePlayer()
        let model = await acceptanceModel(player: player, toasts: ToastCenter())
        #expect(!model.enqueue([TrackDrag](), playNext: false))
        #expect(!model.enqueue([TrackDrag(videoIds: [])], playNext: false))
        #expect(player.enqueued.isEmpty)
    }

    @Test func aDropOfSongsAndAPlaylistIsOneBatch() async {
        let player = AcceptancePlayer()
        let model = await acceptanceModel(player: player, toasts: ToastCenter(), resolve: { _ in ["p1", "p2"] })
        #expect(model.enqueue([TrackDrag(videoIds: ["a"]), TrackDrag(videoIds: [], playlistId: "PL1")], playNext: true))
        #expect(await acceptanceWait { !player.enqueued.isEmpty })
        #expect(player.enqueued == [["a", "p1", "p2"]])
    }

    @Test func anAlbumOver200SaysHowManyWereLeftOut() async {
        let player = AcceptancePlayer()
        let toasts = ToastCenter()
        let model = await acceptanceModel(player: player, toasts: toasts, resolve: { _ in acceptanceIds(250) })
        model.enqueue(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1"))), playNext: true)
        #expect(await acceptanceWait { !player.enqueued.isEmpty })
        player.apply(acceptanceIds(200))
        #expect(await acceptanceWait { toasts.message != nil })
        #expect(toasts.message == "Playing the first \(200) of \(250) songs next")
    }

    @Test func queueRowsKeyRepeatedVideosByIndex() {
        let h = Harness()
        h.player.queue = [item("a", current: true), item("a", current: false)]
        let keys = h.model.queueSongs.map(\.playlistSetVideoId)
        #expect(keys == ["q0", "q1"])
        #expect(NowPlayingModel.queueIndex(of: "q1") == 1)
        #expect(NowPlayingModel.queueIndex(of: "x1") == nil)
    }

    @Test func queueEditsAreRefusedWhileAnAdPlaysOrNotReady() {
        let h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false)]
        h.player.isAd = true
        h.model.enqueue(["x"], playNext: false)
        h.model.removeQueueItem(at: 1)
        h.model.moveQueueItem(from: 1, to: 0)
        h.model.jump(to: 1)
        h.player.isAd = false
        h.player.isReady = false
        h.model.enqueue(["x"], playNext: true)
        #expect(h.player.sent.isEmpty)
    }

    @Test func enqueueingNothingSendsNothing() {
        let h = Harness()
        h.model.enqueue([VideoID](), playNext: false)
        #expect(h.player.sent.isEmpty)
    }

    @Test func undoOfAddToQueueRemovesTheTailDescending() async {
        var h = Harness()
        h.player.queue = [item("a", current: true)]
        await h.start()
        h.model.enqueue(["x", "y"], playNext: false)
        h.player.queue = [item("a", current: true), item("x", current: false), item("y", current: false)]
        h.player.emit(.queueChanged(h.player.queue))
        #expect(await waitUntil { h.toasts.toast != nil })
        h.toasts.undo()
        #expect(h.player.sent.suffix(2) == [.removeQueueItem(index: 2), .removeQueueItem(index: 1)])
    }

    @Test func undoSkipsRowsThatNoLongerMatch() async {
        var h = Harness()
        h.player.queue = [item("a", current: true)]
        await h.start()
        h.model.enqueue(["x"], playNext: false)
        h.player.queue = [item("a", current: true), item("x", current: false)]
        h.player.emit(.queueChanged(h.player.queue))
        #expect(await waitUntil { h.toasts.toast != nil })
        h.player.queue = [item("a", current: true), item("other", current: false)]
        let sentBefore = h.player.sent.count
        h.toasts.undo()
        #expect(h.player.sent.count == sentBefore)
    }

    @Test func removingSeveralRowsSkipsTheCurrentAndShowsOneToastWithoutUndo() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false), item("c", current: false), item("d", current: false)]
        await h.start()
        h.model.removeQueueItems(at: [0, 1, 3])
        #expect(h.player.sent.suffix(2) == [.removeQueueItem(index: 3), .removeQueueItem(index: 1)])
        #expect(h.toasts.toast == nil)
        h.player.queue = [item("a", current: true), item("c", current: false)]
        h.player.emit(.queueChanged(h.player.queue))
        #expect(await waitUntil { h.toasts.toast != nil })
        #expect(h.toasts.toast?.undo == nil)
    }

    @Test func movingARowShowsUndoThatMovesItBack() async {
        var h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false), item("c", current: false)]
        await h.start()
        h.model.moveQueueItem(from: 2, to: 1)
        #expect(h.player.sent.last == .moveQueueItem(from: 2, to: 1))
        h.player.queue = [item("a", current: true), item("c", current: false), item("b", current: false)]
        h.player.emit(.queueChanged(h.player.queue))
        #expect(await waitUntil { h.toasts.toast?.undo != nil })
        h.toasts.undo()
        #expect(h.player.sent.last == .moveQueueItem(from: 1, to: 2))
    }

    @Test func playNextMovesARowRightAfterTheCurrentOne() {
        let h = Harness()
        h.player.queue = [item("a", current: false), item("b", current: true), item("c", current: false), item("d", current: false)]
        h.model.playNext(queueIndex: 3)
        #expect(h.player.sent.last == .moveQueueItem(from: 3, to: 2))
        h.model.playNext(queueIndex: 0)
        #expect(h.player.sent.last == .moveQueueItem(from: 0, to: 1))
    }

    @Test func playNextIsANoOpForTheCurrentOrAlreadyNextRow() {
        let h = Harness()
        h.player.queue = [item("a", current: true), item("b", current: false)]
        h.model.playNext(queueIndex: 0)
        h.model.playNext(queueIndex: 1)
        #expect(h.player.sent.isEmpty)
    }

    @Test func aStaleQueueChangeDoesNotFireTheToast() async {
        var h = Harness()
        h.player.queue = [item("a", current: true)]
        await h.start()
        h.model.enqueue(["x"], playNext: false)
        h.player.emit(.queueChanged([item("a", current: true)]))
        await h.settle()
        #expect(h.toasts.toast == nil)
    }

    @Test func draggedTrackIdsAreEnqueuedDirectly() {
        let h = Harness()
        h.player.queue = [item("a", current: true)]
        _ = h.model.enqueue([TrackDrag(videoIds: ["x", "y"])], playNext: true)
        #expect(h.player.sent.last == .enqueue(videoIds: ["x", "y"], playNext: true))
    }

    @Test func aDraggedCardIsResolvedToItsTracksFirst() async {
        var h = Harness(resolve: { target in target.playlistId == "PL9" ? "first" : nil })
        h.player.queue = [item("a", current: true)]
        await h.start()
        _ = h.model.enqueue([TrackDrag(playlistId: "PL9")], playNext: false)
        #expect(await waitUntil { h.player.sent.last == .enqueue(videoIds: ["first"], playNext: false) })
    }

    @Test func aCardThatResolvesToNothingShowsAnError() async {
        let h = Harness(resolve: { _ in nil })
        _ = h.model.enqueue([TrackDrag(playlistId: "PL9")], playNext: false)
        #expect(await waitUntil { h.toasts.toast != nil })
        #expect(h.player.sent.isEmpty)
    }

    @Test func anUnavailableSongIsNotEnqueued() {
        let h = Harness()
        h.player.queue = [item("a", current: true)]
        h.model.enqueue(.track(Track(videoId: "u", title: "T", isAvailable: false)), playNext: false)
        #expect(h.player.sent.isEmpty)
    }

    @Test func selectingAChipReloadsTheCurrentSongWithTheChipPlaylist() {
        let h = Harness()
        h.player.song = song("cur")
        h.model.selectChip(QueueChip(title: "Chill", target: WatchTarget(playlistId: "RDX"), isSelected: false))
        #expect(h.player.sent.last == .load(videoId: "cur", playlistId: "RDX"))
    }

    @Test func aToggleDuringAChipReloadCancelsIt() {
        let h = Harness()
        h.player.song = song("cur")
        h.model.selectChip(QueueChip(title: "Chill", target: WatchTarget(playlistId: "RDX"), isSelected: false))
        #expect(h.model.isStarting)
        h.model.togglePlay()
        #expect(h.player.sent.last == .pause)
        #expect(!h.model.isStarting)
    }

    @Test func aRefusedChipLeavesTheWaitingTrackAlone() {
        let h = Harness()
        let clicked = MusicItem.track(Track(videoId: "s1", title: "T"))
        h.model.play(clicked)
        h.model.selectChip(QueueChip(title: "Chill", target: WatchTarget(playlistId: "RDX"), isSelected: false))
        #expect(h.model.pendingItem == clicked)
    }

    @Test func rateAllAnnouncesFullSuccess() async {
        let h = Harness(signedIn: true, rateVideo: { _, _ in })
        h.model.rateAll(.dislike) { RateAllList(ids: ["a", "b"]) }
        #expect(await waitUntil { h.model.rowRatings.count == 2 && h.toasts.toast != nil })
    }

    @Test func rateAllDoesNothingForAGuest() async {
        let h = Harness(rateVideo: { _, _ in Issue.record("must not rate") })
        h.model.rateAll(.like) { RateAllList(ids: ["a"]) }
        await h.settle()
        #expect(h.model.rowRatings.isEmpty && h.toasts.toast == nil)
    }

    @Test func rateAllStopsWhenTheAccountChangesWhileIdsResolve() async {
        var rated = 0
        let h = Harness(signedIn: true, rateVideo: { _, _ in rated += 1 })
        var release: CheckedContinuation<Void, Never>?
        h.model.rateAll(.like) {
            await withCheckedContinuation { release = $0 }
            return RateAllList(ids: ["a", "b"])
        }
        #expect(await waitUntil { release != nil })
        h.model.resetAccountState()
        release?.resume()
        await h.settle()
        #expect(rated == 0 && h.toasts.toast == nil)
    }

    @Test func detailsKeepTheLyricsAndRelatedBrowseIds() async {
        let h = Harness(watchNext: { _ in nextResponse(for: "a", lyrics: "MPLYt_a", related: "MPTRt_a") })
        h.player.song = song("a")
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.details?.videoId == "a")
        #expect(h.model.details?.lyricsBrowseId == "MPLYt_a")
        #expect(h.model.details?.relatedBrowseId == "MPTRt_a")
        #expect(!h.model.detailsFailed)
    }

    @Test func unselectableLyricsLeaveDetailsWithoutAnId() async {
        let h = Harness(watchNext: { _ in nextResponse(for: "a", lyrics: nil, related: "MPTRt_a") })
        h.player.song = song("a")
        var before: TrackDetails?
        let task = Task { await h.model.loadDetails(for: song("a")) }
        before = h.model.details
        await task.value
        #expect(before == nil)
        #expect(h.model.details != nil && h.model.details?.lyricsBrowseId == nil)
    }

    @Test func lyricsAreUnavailableOnlyForCurrentDetailsWithoutALyricsId() async {
        let h = Harness(watchNext: { _ in nextResponse(for: "a", lyrics: nil, related: "MPTRt_a") })
        h.player.song = song("a")
        #expect(!h.model.isLyricsUnavailable)
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.isLyricsUnavailable)
        h.player.song = song("b")
        #expect(!h.model.isLyricsUnavailable)
    }

    @Test func aSongChangeBeforeTheResponseLeavesNothingBehind() async {
        let h = Harness(watchNext: { _ in nextResponse(for: "a", lyrics: "x", related: "y") })
        h.player.song = song("b")
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.details == nil && !h.model.detailsFailed)
    }

    @Test func aSongChangeLoadsDetailsWithoutAnyView() async {
        var requests: [String] = []
        var h = Harness(watchNext: { target in
            requests.append(target.videoId?.rawValue ?? "")
            return nextResponse(for: target.videoId?.rawValue ?? "", lyrics: nil, related: nil)
        })
        var albums: [String] = []
        h.model.albumChanged = { videoId, _ in albums.append(videoId.rawValue) }
        await h.start()
        h.player.song = song("a")
        h.player.emit(.songChanged(song("a")))
        #expect(await waitUntil { h.model.details?.videoId == "a" })
        #expect(albums == ["a"])
        #expect(requests == ["a"])
    }

    @Test func aNewSongDropsTheEarlierDetailsLoad() async {
        var release: CheckedContinuation<Void, Never>?
        var h = Harness(watchNext: { target in
            if target.videoId == "a" { await withCheckedContinuation { release = $0 } }
            return nextResponse(for: target.videoId?.rawValue ?? "", lyrics: nil, related: nil)
        })
        await h.start()
        h.player.song = song("a")
        h.player.emit(.songChanged(song("a")))
        #expect(await waitUntil { release != nil })
        h.player.song = song("b")
        h.player.emit(.songChanged(song("b")))
        #expect(await waitUntil { h.model.details?.videoId == "b" })
        release?.resume()
        await h.settle()
        #expect(h.model.details?.videoId == "b")
    }

    @Test func stoppingThePlayerClearsTheDetails() async {
        var h = Harness(watchNext: { target in nextResponse(for: target.videoId?.rawValue ?? "", lyrics: nil, related: nil) })
        await h.start()
        h.player.song = song("a")
        h.player.emit(.songChanged(song("a")))
        #expect(await waitUntil { h.model.details != nil })
        h.player.song = nil
        h.player.emit(.stopped)
        #expect(await waitUntil { h.model.details == nil })
        #expect(!h.model.detailsFailed)
    }

    @Test func aFailedNextSetsTheFlagAndTheNextLoadClearsIt() async {
        struct Boom: Error {}
        let fails = FailSwitch()
        let h = Harness(watchNext: { _ in
            if fails.isOn { throw Boom() }
            return nextResponse(for: "a", lyrics: "x", related: "y")
        })
        h.player.song = song("a")
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.detailsFailed && h.model.details == nil)
        fails.isOn = false
        await h.model.loadDetails(for: song("a"))
        #expect(!h.model.detailsFailed && h.model.details != nil)
    }
}


@MainActor
struct NetworkRecoveryTests {
    private func harness(paused: Bool, clock: TestClock = TestClock()) -> Harness {
        let harness = Harness(clock: clock)
        harness.player.song = song("a")
        harness.player.isPaused = paused
        return harness
    }

    @Test func playbackResumesOnceAfterAnOutage() {
        let harness = harness(paused: false)
        harness.model.networkChanged(isOnline: false)
        harness.model.networkChanged(isOnline: true)
        harness.model.networkChanged(isOnline: true)
        #expect(harness.player.sent == [.recover])
    }

    @Test func aPausedPlayerStaysPaused() {
        let harness = harness(paused: true)
        harness.model.networkChanged(isOnline: false)
        harness.model.networkChanged(isOnline: true)
        #expect(harness.player.sent.isEmpty)
    }

    @Test func nothingLoadedMeansNothingToRecover() {
        let harness = Harness()
        harness.model.networkChanged(isOnline: false)
        harness.model.networkChanged(isOnline: true)
        #expect(harness.player.sent.isEmpty)
    }

    @Test func aSecondOutageRecoversAgain() {
        let clock = TestClock()
        let harness = harness(paused: false, clock: clock)
        for _ in 0..<2 {
            harness.model.networkChanged(isOnline: false)
            harness.model.networkChanged(isOnline: true)
            clock.advance(.seconds(31))
        }
        #expect(harness.player.sent == [.recover, .recover])
    }

    @Test func reconnectsWithinThirtySecondsRecoverOnce() {
        let clock = TestClock()
        let harness = harness(paused: false, clock: clock)
        for _ in 0..<2 {
            harness.model.networkChanged(isOnline: false)
            harness.model.networkChanged(isOnline: true)
            clock.advance(.seconds(5))
        }
        #expect(harness.player.sent == [.recover])
    }

    @Test func pausingDuringTheOutageSendsNothing() {
        let harness = harness(paused: false)
        harness.model.networkChanged(isOnline: false)
        harness.player.isPaused = true
        harness.model.networkChanged(isOnline: true)
        #expect(harness.player.sent.isEmpty)
    }

    @Test func anAccountSwitchDuringTheOutageSendsNothing() {
        let harness = harness(paused: false)
        harness.model.networkChanged(isOnline: false)
        harness.model.resetAccountState()
        harness.model.networkChanged(isOnline: true)
        #expect(harness.player.sent.isEmpty)
    }

    @Test func goingOnlineWithoutAnOutageSendsNothing() {
        let harness = harness(paused: false)
        harness.model.networkChanged(isOnline: true)
        #expect(harness.player.sent.isEmpty)
    }
}

@MainActor
struct ResumeOnStartTests {
    private func playing(_ id: VideoID, playlistId: PlaylistID? = "PL1") -> SongInfo {
        SongInfo(videoId: id, title: "T", artist: "A", duration: 300, playlistId: playlistId,
                 url: URL(string: "https://music.youtube.com/watch?v=\(id)")!)
    }

    private func change(_ h: Harness, to song: SongInfo) async {
        h.player.song = song
        h.player.emit(.songChanged(song))
        await h.settle()
    }

    @Test func resumesTheLastTrackPausedAtItsPosition() async {
        var h = Harness()
        h.preferences.lastPlayback = LastPlayback(videoId: "abc", playlistId: "PL1", elapsed: 42)
        await h.start()
        h.model.resumeLastSession()
        #expect(h.player.sent.last == .resume(videoId: "abc", playlistId: "PL1", at: 42))
    }

    @Test func anAccountChangeForgetsTheLastTrack() async {
        var h = Harness()
        h.preferences.lastPlayback = LastPlayback(videoId: "abc", playlistId: "LM", elapsed: 42)
        h.player.song = playing("abc", playlistId: "LM")
        await h.start()
        h.model.resetAccountState()
        #expect(h.preferences.lastPlayback == nil)
        h.player.emit(.timeChanged(60))
        h.player.emit(.playbackChanged(isPaused: true, elapsed: 61))
        await h.settle()
        h.model.savePosition()
        #expect(h.preferences.lastPlayback == nil, "saving a position never brings the old account's track back")
        h.player.song = nil
        h.model.resumeLastSession()
        #expect(!h.player.sent.contains { if case .resume = $0 { true } else { false } })
    }

    @Test func aLinkOpenedBeforeTheStartReplacesTheResume() async {
        var h = Harness()
        h.preferences.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 42)
        h.player.isReady = false
        await h.start()
        h.model.play(WatchTarget(videoId: "v", playlistId: "PL1"))
        #expect(h.player.sent == [.setVolume(1)])
        h.model.resumeLastSession()
        #expect(h.player.sent.last == .load(videoId: "v", playlistId: "PL1"))
        #expect(!h.player.sent.contains { if case .resume = $0 { true } else { false } })
    }

    @Test func aLinkOpenedAfterTheStartLoadsAtOnce() async {
        var h = Harness()
        await h.start()
        h.model.resumeLastSession()
        h.model.play(WatchTarget(videoId: "v"))
        #expect(h.player.sent.last == .load(videoId: "v", playlistId: nil))
    }

    @Test func aPlaylistLinkResolvesItsFirstTrack() async {
        var h = Harness(resolve: { _ in "first" })
        await h.start()
        h.model.resumeLastSession()
        h.model.play(WatchTarget(playlistId: "RD1"))
        await h.settle()
        #expect(h.player.sent.last == .load(videoId: "first", playlistId: "RD1"))
    }

    @Test func resumesOnlyOncePerLaunch() async {
        var h = Harness()
        h.preferences.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 42)
        await h.start()
        h.model.resumeLastSession()
        h.model.resumeLastSession()
        #expect(h.player.sent.filter { if case .resume = $0 { true } else { false } }.count == 1)
    }

    @Test func doesNotResumeWhenSwitchedOff() async {
        var h = Harness()
        h.preferences.resumeOnStart = false
        h.preferences.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 42)
        await h.start()
        h.model.resumeLastSession()
        #expect(h.player.sent == [.setVolume(1)])
    }

    @Test func doesNotReplaceATrackThatIsAlreadyPlaying() async {
        var h = Harness()
        h.preferences.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 42)
        h.player.song = playing("xyz")
        await h.start()
        h.model.resumeLastSession()
        #expect(h.player.sent == [.setVolume(1)])
    }

    @Test func remembersTheTrackAndItsPosition() async {
        var h = Harness()
        await h.start()
        await change(h, to: playing("abc"))
        #expect(h.preferences.lastPlayback == LastPlayback(videoId: "abc", playlistId: "PL1", elapsed: 0))
        h.player.emit(.timeChanged(3))
        await h.settle()
        #expect(h.preferences.lastPlayback?.elapsed == 0, "saved every few seconds, not on every tick")
        h.player.emit(.timeChanged(6))
        await h.settle()
        #expect(h.preferences.lastPlayback?.elapsed == 6)
        h.player.emit(.playbackChanged(isPaused: true, elapsed: 7.5))
        await h.settle()
        #expect(h.preferences.lastPlayback?.elapsed == 7.5)
        await change(h, to: playing("def", playlistId: nil))
        #expect(h.preferences.lastPlayback == LastPlayback(videoId: "def", playlistId: nil, elapsed: 0))
    }

    @Test func savePositionWritesTheCurrentTime() async {
        var h = Harness()
        await h.start()
        await change(h, to: playing("abc"))
        h.player.elapsed = 12
        h.model.savePosition()
        #expect(h.preferences.lastPlayback?.elapsed == 12)
    }

    @Test func adTimeIsNotSaved() async {
        var h = Harness()
        await h.start()
        await change(h, to: playing("abc"))
        h.player.isAd = true
        h.player.emit(.timeChanged(20))
        await h.settle()
        #expect(h.preferences.lastPlayback?.elapsed == 0)
    }

    @Test func positionBeforeTheResumeSeekIsNotSaved() async {
        var h = Harness()
        h.preferences.lastPlayback = LastPlayback(videoId: "abc", playlistId: "PL1", elapsed: 42)
        await h.start()
        h.model.resumeLastSession()
        await change(h, to: playing("abc"))
        #expect(h.preferences.lastPlayback?.elapsed == 42, "the resumed track keeps its saved position")
        h.player.emit(.playbackChanged(isPaused: true, elapsed: 0.4))
        await h.settle()
        #expect(h.preferences.lastPlayback?.elapsed == 42)
        h.player.emit(.playbackChanged(isPaused: true, elapsed: 42))
        h.player.emit(.timeChanged(50))
        await h.settle()
        #expect(h.preferences.lastPlayback?.elapsed == 50)
    }

    @Test func currentRowFollowsTheQueuePositionAmongDuplicates() {
        let h = Harness()
        let songs = [Track(videoId: "a", title: "T"), Track(videoId: "b", title: "T"), Track(videoId: "a", title: "T")]
        h.player.song = song("a")
        h.player.queue = [item("a", current: false), item("b", current: false), item("a", current: true)]
        #expect(h.model.currentRow(in: songs) == 2)
    }

    @Test func currentRowFallsBackToTheFirstMatch() {
        let h = Harness()
        let songs = [Track(videoId: "a", title: "T"), Track(videoId: "b", title: "T"), Track(videoId: "a", title: "T")]
        h.player.song = song("a")
        h.player.queue = [item("b", current: true)]
        #expect(h.model.currentRow(in: songs) == 0)
        h.player.queue = [item("x", current: false), item("y", current: false), item("z", current: false), item("a", current: true)]
        #expect(h.model.currentRow(in: songs) == 0)
    }

    @Test func currentRowIsNilWithoutASong() {
        let h = Harness()
        #expect(h.model.currentRow(in: [Track(videoId: "a", title: "T")]) == nil)
    }

    @Test func theClickedTrackIsRevealedBeforeItStarts() {
        let h = Harness()
        h.player.song = song("a")
        #expect(h.model.trackToReveal == "a")
        h.model.play(.track(Track(videoId: "b", title: "T")))
        #expect(h.model.trackToReveal == "b")
        #expect(h.model.currentRow(in: [Track(videoId: "a", title: "T"), Track(videoId: "b", title: "T")]) == 0, "the highlight stays")
        h.model.playback.callChanged(isInCall: true)
        #expect(h.model.isStartHeld)
        #expect(h.model.trackToReveal == "b", "the bar still shows the held track")
    }

    @Test func aStartingAlbumKeepsThePlayingTrackRevealed() {
        let h = Harness()
        h.player.song = song("a")
        h.model.play(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1"))))
        #expect(h.model.pendingItem != nil)
        #expect(h.model.trackToReveal == "a")
    }

    @Test func theClickedRowIsRevealedAmongDuplicatesBeforeItStarts() {
        let h = Harness()
        let songs = [
            Track(videoId: "a", title: "T", playlistSetVideoId: "1"), Track(videoId: "b", title: "T", playlistSetVideoId: "2"),
            Track(videoId: "b", title: "T", playlistSetVideoId: "3"),
        ]
        h.player.song = song("a")
        h.player.queue = [item("a", current: true)]
        #expect(h.model.rowToReveal(in: songs) == 0)
        h.model.play(.track(songs[2]))
        #expect(h.model.rowToReveal(in: songs) == 2)
        #expect(h.model.currentRow(in: songs) == 0, "the highlight stays")
    }

    @Test func aTrackClickedElsewhereIsRevealedByItsVideo() {
        let h = Harness()
        h.player.song = song("a")
        h.model.play(.track(Track(videoId: "b", title: "T")))
        #expect(h.model.rowToReveal(in: [Track(videoId: "a", title: "T"), Track(videoId: "b", title: "T", playlistSetVideoId: "2")]) == 1)
        #expect(h.model.rowToReveal(in: [Track(videoId: "a", title: "T")]) == nil)
    }

    @Test func theClickedEpisodeIsRevealedBeforeItStarts() {
        let h = Harness()
        let episodes = [Episode(videoId: "e1", title: "E"), Episode(videoId: "e2", title: "E")]
        #expect(h.model.rowToReveal(in: episodes) == nil)
        h.player.song = song("e1")
        #expect(h.model.rowToReveal(in: episodes) == 0)
        h.model.play(.episode(episodes[1]))
        #expect(h.model.rowToReveal(in: episodes) == 1)
        #expect(h.model.isPlaying(.episode(episodes[0])), "the highlight stays")
        h.model.play(.track(Track(videoId: "b", title: "T")))
        #expect(h.model.rowToReveal(in: episodes) == nil, "the clicked track is not on this page")
    }

    @Test func aClickedEpisodeReplacesThePlayingTrackInSongLists() {
        let h = Harness()
        h.player.song = song("a")
        h.model.play(.episode(Episode(videoId: "e1", title: "E")))
        #expect(h.model.trackToReveal == "e1")
        #expect(h.model.rowToReveal(in: [Track(videoId: "a", title: "T")]) == nil)
        #expect(h.model.rowToReveal(in: [Track(videoId: "a", title: "T"), Track(videoId: "e1", title: "E")]) == 1)
    }

    @Test(arguments: [MusicItem.track(Track(videoId: "b", title: "T")), .episode(Episode(videoId: "e1", title: "E"))])
    func theEarlierTracksPlaylistIsNotTheSourceOfAClickedOne(clicked: MusicItem) async {
        let h = Harness(watchNext: { _ in nextResponse(for: "a", lyrics: nil, related: nil, playlistId: "PL1") })
        h.player.song = song("a")
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.sourceToReveal == .playlist(browseId: "VLPL1"))
        h.model.play(clicked)
        #expect(h.model.sourceToReveal == nil)
        #expect(h.model.sourceRoute == .playlist(browseId: "VLPL1"), "Up Next still names the playing queue")
    }

    @Test func anEpisodeMissingFromUpNextHasDetailsNotAFailure() async {
        let h = Harness(watchNext: { _ in nextResponse(for: "other", lyrics: "MPLYt", related: "MPTRt") })
        h.player.song = song("a")
        await h.model.loadDetails(for: song("a"))
        #expect(!h.model.detailsFailed)
        #expect(h.model.details?.artists.isEmpty == true && h.model.details?.album == nil)
        #expect(h.model.details?.lyricsBrowseId == "MPLYt" && h.model.details?.relatedBrowseId == "MPTRt")
    }

    @Test func episodesMatchTheCurrentVideoAndLoadOnceOnADoubleClick() {
        let clock = TestClock()
        let h = Harness(clock: clock)
        let episode = Episode(videoId: "e1", title: "E")
        h.player.song = song("e1")
        #expect(h.model.isPlaying(.episode(episode)))
        #expect(!h.model.isPlaying(.episode(Episode(videoId: "e2", title: "E"))))
        h.model.play(.episode(episode))
        clock.advance(.milliseconds(100))
        h.model.play(.episode(episode))
        #expect(h.player.sent == [.load(videoId: "e1", playlistId: nil)])
        h.model.play(.episode(Episode(videoId: "e3", title: "E", isAvailable: false)))
        #expect(h.player.sent.count == 1)
    }

    @Test func albumsAndPlaylistsMatchTheCurrentCollectionByPlaylistId() {
        let h = Harness()
        let liked = WatchTarget(playlistId: "LM")
        let playlist = MusicItem.playlist(Playlist(browseId: "VLLM", title: "Liked", playTarget: liked))
        let album = MusicItem.album(Album(browseId: "MPREb", title: "A", playTarget: WatchTarget(playlistId: "OLAK")))
        #expect(!h.model.isPlaying(playlist))
        h.player.song = SongInfo(
            videoId: "a", title: "T", artist: "A", duration: 1, playlistId: "LM", url: URL(string: "https://music.youtube.com/watch?v=a")!)
        #expect(h.model.isPlaying(playlist))
        #expect(!h.model.isPlaying(album))
    }
}

private func nextResponse(for id: String, rating: Rating?, servedId: String? = nil) -> WatchNext {
    WatchNext(
        queue: Page(items: [QueueItem(song: Track(videoId: VideoID(stringLiteral: id), title: "T"), isCurrent: true, counterpart: nil)], continuation: nil),
        automix: nil, chips: [], playingFrom: nil, playlistId: nil, lyricsBrowseId: nil, relatedBrowseId: nil, rating: rating,
        ratedVideoId: VideoID(stringLiteral: servedId ?? id))
}

@MainActor
struct NowPlayingLikeStateTests {
    @Test func ratingForAnotherServedVideoIsIgnored() async {
        let h = Harness(signedIn: true, watchNext: { _ in nextResponse(for: "a", rating: .like, servedId: "b") })
        h.model.noteStartingRating(.indifferent, for: "a")
        h.player.song = song("a")
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.likeRating == .indifferent)
    }

    @Test func likedPlayerStatusShowsLikedEvenWhenTheEngineSaysNeutral() async {
        let h = Harness(signedIn: true, watchNext: { _ in nextResponse(for: "a", rating: .like) })
        h.player.song = song("a")
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.likeRating == .like)
    }

    @Test func playerStatusBeatsAStaleStartingValue() async {
        let h = Harness(signedIn: true, watchNext: { _ in nextResponse(for: "a", rating: .indifferent) })
        h.model.noteStartingRating(.like, for: "a")
        h.player.song = song("a")
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.likeRating == .indifferent)
    }

    @Test func playerStatusBeatsAStaleStartingValueTheOtherWay() async {
        let h = Harness(signedIn: true, watchNext: { _ in nextResponse(for: "a", rating: .like) })
        h.model.noteStartingRating(.indifferent, for: "a")
        h.player.song = song("a")
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.likeRating == .like)
    }

    @Test func startingValueShowsUntilTheStatusArrives() {
        let h = Harness(signedIn: true)
        h.model.noteStartingRating(.like, for: "a")
        h.player.song = song("a")
        #expect(h.model.likeRating == .like)
    }

    @Test func startingValueIsIgnoredForAnotherTrack() {
        let h = Harness(signedIn: true)
        h.model.noteStartingRating(.like, for: "a")
        h.player.song = song("b")
        #expect(h.model.likeRating == .indifferent)
    }

    @Test func detailsFailureFallsBackToTheEngineStatus() async {
        let h = Harness(signedIn: true, watchNext: { _ in throw URLError(.badServerResponse) })
        h.player.song = song("a")
        h.player.like = .like
        await h.model.loadDetails(for: song("a"))
        #expect(h.model.likeRating == .like)
    }

    @Test func rowLikeOnTheCurrentTrackReachesTheBar() {
        let h = Harness(signedIn: true, client: InnerTubeClient.sessionless())
        h.player.song = song("a")
        h.model.rate(videoId: "a", .like)
        #expect(h.model.likeRating == .like)
    }

    @Test func barLikeWritesThroughRateAndTogglesBack() async {
        var rated: [(VideoID, Rating)] = []
        let h = Harness(signedIn: true, rateVideo: { id, rating in rated.append((id, rating)) })
        h.player.song = song("a")
        h.model.toggleLike()
        #expect(h.model.likeRating == .like)
        h.model.toggleLike()
        #expect(h.model.likeRating == .indifferent)
        h.model.toggleDislike()
        #expect(await waitUntil { rated.count == 3 })
        #expect(rated.map(\.1) == [.like, .indifferent, .dislike])
        #expect(!h.player.sent.contains(.setLike(.like)))
    }

    @Test func failedBarLikeRollsBackAndToasts() async {
        let h = Harness(signedIn: true, rateVideo: { _, _ in throw URLError(.badServerResponse) })
        h.player.song = song("a")
        h.model.toggleLike()
        #expect(await waitUntil { h.toasts.toast != nil })
        #expect(h.model.likeRating == .indifferent)
    }

    @Test func resetAccountStateClearsTheStartingValue() {
        let h = Harness(signedIn: true)
        h.model.noteStartingRating(.like, for: "a")
        h.model.resetAccountState()
        h.player.song = song("a")
        #expect(h.model.likeRating == .indifferent)
    }
}

/// #305: what the 20 s start limit does to a start that is not stuck.
@MainActor
struct StartLimitTests {
    private let limit = Duration.milliseconds(200)

    /// Whether the limit fired, watching well past it.
    private func limitFires(_ h: Harness) async -> Bool {
        await waitUntil(timeout: .seconds(1)) { h.toasts.message != nil }
    }

    /// DEFECT (BA E9): the page reports no song while an ad shows, so the start still counts as waiting.
    @Test func aPreRollAdLongerThanTheLimitIsNotAFailedStart() async {
        var h = Harness(pendingTimeout: limit)
        await h.start()
        h.player.song = song("old")
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.player.isAd = true
        h.player.emit(.adChanged(true))
        h.player.emit(.playbackChanged(isPaused: false, elapsed: 0))
        await h.settle()
        #expect(await limitFires(h) == false)
        #expect(!h.player.sent.contains(.pause))
    }

    /// DEFECT, if the page confirms another id that is already current: the engine then emits no `songChanged`.
    @Test func aPageThatAnswersWithTheCurrentTrackDoesNotGetItPaused() async {
        var h = Harness(pendingTimeout: limit)
        await h.start()
        h.player.song = song("y")
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.player.emit(.playbackChanged(isPaused: false, elapsed: 0))
        await h.settle()
        #expect(await limitFires(h) == false)
        #expect(!h.player.sent.contains(.pause))
    }

    @Test func aPageThatAnswersWithAnotherNewTrackEndsTheWait() async {
        var h = Harness(pendingTimeout: limit)
        await h.start()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.player.emit(.songChanged(song("other")))
        #expect(await waitUntil { !h.model.isStarting })
        #expect(await limitFires(h) == false)
    }

    @Test func aCollectionStillFetchingAtTheLimitIsDroppedAndTheCurrentTrackKeepsPlaying() async {
        var h = Harness(
            resolve: { _ in
                try await Task.sleep(for: .seconds(60))
                return nil
            }, pendingTimeout: limit)
        await h.start()
        h.player.song = song("old")
        h.model.play(WatchTarget(playlistId: "RD1"))
        #expect(await limitFires(h))
        #expect(!h.model.isStarting)
        #expect(!h.player.sent.contains(.pause))
    }

    @Test func aStartHeldByACallShowsPlayAndTheSpinnerReturnsAfterIt() {
        let h = Harness()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.model.playback.callChanged(isInCall: true)
        #expect(h.model.showsPlay)
        #expect(!h.model.showsSpinner)
        h.model.playback.callChanged(isInCall: false)
        #expect(h.model.showsSpinner)
    }

    @Test func aPreRollAdThatOutlivesTheCallGetsTheLimitOnlyOnceItEnds() async {
        var h = Harness(pendingTimeout: limit)
        h.preferences.pauseDuringCalls = true
        h.preferences.resumeAfterCall = true
        await h.start()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.player.isAd = true
        h.player.emit(.adChanged(true))
        await h.settle()
        h.model.playback.callChanged(isInCall: true)
        h.model.playback.callChanged(isInCall: false)
        #expect(h.player.sent.last == .play)
        #expect(await limitFires(h) == false)
        h.player.isAd = false
        h.player.emit(.adChanged(false))
        #expect(await limitFires(h))
    }

    @Test func anAdThatEndsDuringTheCallStartsNoLimit() async {
        var h = Harness(pendingTimeout: limit)
        h.preferences.pauseDuringCalls = true
        await h.start()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.player.isAd = true
        h.player.emit(.adChanged(true))
        await h.settle()
        h.model.playback.callChanged(isInCall: true)
        h.player.isAd = false
        h.player.emit(.adChanged(false))
        #expect(await limitFires(h) == false)
        #expect(h.model.isStartHeld)
    }

    @Test func aHeldTrackConfirmedDuringTheCallGivesUpItsPendingTitleAndStaysHeld() async {
        var h = Harness()
        h.preferences.pauseDuringCalls = true
        await h.start()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.model.playback.callChanged(isInCall: true)
        h.player.isPaused = true
        h.player.song = song("x")
        h.player.emit(.songChanged(song("x")))
        #expect(await waitUntil { !h.model.isStarting })
        #expect(h.model.pendingItem == nil)
        #expect(h.model.isStartHeld)
    }

    @Test(arguments: [false, true])
    func pausingOrSwitchingTheFeatureOffDropsAHeldStart(featureOff: Bool) {
        let h = Harness()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.model.playback.callChanged(isInCall: true)
        if featureOff {
            h.preferences.pauseDuringCalls = false
            h.model.playback.cancelCallResume()
        } else {
            h.model.perform(.pause)
        }
        #expect(!h.model.isStarting)
        #expect(!h.model.isStartHeld)
        h.model.playback.callChanged(isInCall: false)
        #expect(!h.player.sent.contains(.play))
    }

    @Test func anAccountChangeClearsAHeldStartFromTheBar() {
        let h = Harness()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.model.playback.callChanged(isInCall: true)
        h.model.resetAccountState()
        #expect(!h.model.isStartHeld)
        #expect(!h.model.isStarting)
        #expect(h.model.pendingItem == nil)
        h.model.playback.callChanged(isInCall: false)
        #expect(!h.player.sent.contains(.play))
    }

    @Test(arguments: [false, true])
    func cancellingAHeldStartStartsNothingAfterTheCall(confirmed: Bool) async {
        var h = Harness()
        await h.start()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.model.playback.callChanged(isInCall: true)
        if confirmed {
            h.player.song = song("x")
            h.player.emit(.songChanged(song("x")))
            await h.settle()
        }
        #expect(h.model.isStartHeld)
        h.model.perform(.pause)
        #expect(!h.model.isStartHeld)
        #expect(!h.model.isStarting)
        h.model.playback.callChanged(isInCall: false)
        #expect(!h.player.sent.contains(.play))
    }

    @Test func aMediaKeyPlayWhileStartingNeitherCancelsNorRepeatsTheStart() {
        let h = Harness()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.model.perform(.play)
        #expect(h.model.isStarting)
        #expect(h.player.sent.last == .load(videoId: "x", playlistId: "RDAMVMx"))
    }

    @Test func playAfterATimeoutWaitsAndCanTimeOutAgain() async {
        let h = Harness(pendingTimeout: limit)
        h.model.resumeLastSession()
        h.player.isReady = false
        h.model.play(.track(Track(videoId: "x", title: "T")))
        #expect(await limitFires(h))
        h.model.togglePlay()
        #expect(h.model.isStarting)
        #expect(await waitUntil { !h.model.isStarting })
        #expect(h.player.sent.filter { $0 == .pause }.count == 2)
    }

    @Test func theLimitStillAppliesOnceTheAdIsOver() async {
        var h = Harness(pendingTimeout: limit)
        await h.start()
        h.model.play(.track(Track(videoId: "x", title: "T")))
        h.player.isAd = true
        h.player.emit(.adChanged(true))
        #expect(await limitFires(h) == false)
        h.player.isAd = false
        h.player.emit(.adChanged(false))
        #expect(await limitFires(h))
        #expect(!h.model.isStarting)
    }

    @Test func theLimitStartsOverWhenACollectionFetchBecomesALoad() async throws {
        var h = Harness(
            resolve: { _ in
                try await Task.sleep(for: .milliseconds(600))
                return "x"
            }, pendingTimeout: .seconds(1))
        await h.start()
        h.model.play(WatchTarget(playlistId: "RD1"))
        try await Task.sleep(for: .milliseconds(1300))
        #expect(h.toasts.message == nil)
        #expect(await waitUntil { h.toasts.message != nil })
    }

    @Test func aFetchThatFailsEndsTheWaitWithOneMessage() async {
        let h = Harness(resolve: { _ in nil })
        h.model.play(WatchTarget(playlistId: "RD1"))
        #expect(await waitUntil { !h.model.isStarting })
        #expect(h.toasts.message.map { String(localized: $0) } == String(localized: "Couldn't play this"))
    }
}

@MainActor
struct LikedMusicPlayerRatingTests {
    @Test(arguments: [true, false])
    func thePlayerBarAndARowRemoveTheSameRowWithoutTouchingPlayback(fromPlayerBar: Bool) async {
        let h = Harness(signedIn: true, client: InnerTubeClient.sessionless(), rateVideo: { _, _ in })
        h.player.song = song("b")
        h.player.like = .like
        var loader = EntityLoader.stub
        let tracks = ["a", "b", "c"].map { Track(videoId: VideoID(stringLiteral: $0), title: $0) }
        loader.playlist = { _ in
            PlaylistPage(
                header: PageHeader(title: "Liked music"), tracks: Page(items: tracks, continuation: nil),
                sectionsContinuation: nil, isOwned: false)
        }
        let page = EntityModel(
            kind: .playlist(browseId: Route.likedMusicBrowseId), loader: loader, isSignedIn: { true }, toasts: h.toasts,
            library: h.model.library)
        await page.load()
        #expect(h.model.likeRating == .like)

        if fromPlayerBar { h.model.toggleLike() } else { h.model.rate(videoId: "b", .indifferent) }

        guard case .loaded(let content) = page.visibleState else {
            Issue.record("not loaded")
            return
        }
        #expect(content.tracks.map(\.videoId.rawValue) == ["a", "c"])
        #expect(h.player.sent.isEmpty)
    }
}
