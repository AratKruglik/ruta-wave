import Catalog
import Foundation
import Playback
import SharedKernel
import Testing

@MainActor
private final class FakePlayer: PlayerPort {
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
}

private final class FakeSettings: PlaybackSettings {
    var volume = 0.7
    var isMuted = false
    var playbackRepeat: RepeatMode = .off
    var shuffle = false
    var resumeOnStart = true
    var pauseDuringCalls = true
    var resumeAfterCall = true
    var lastPlayback: LastPlayback?
}

private func song(_ id: VideoID, playlist: PlaylistID? = nil) -> SongInfo {
    SongInfo(videoId: id, title: "T", artist: "A", duration: 200, playlistId: playlist, url: URL(string: "https://music.youtube.com")!)
}

private struct FakeCatalog: CatalogRepository {
    let podcastPage: PodcastPage

    private struct Unused: Error {}
    func home(params: String?) async throws -> BrowsePage { throw Unused() }
    func browse(_ target: BrowseTarget) async throws -> BrowsePage { throw Unused() }
    func browseContinuation(_ token: String) async throws -> Page<Shelf> { throw Unused() }
    func album(_ target: BrowseTarget) async throws -> AlbumPage { throw Unused() }
    func artist(_ target: BrowseTarget) async throws -> ArtistPage { throw Unused() }
    func playlist(_ target: BrowseTarget) async throws -> PlaylistPage { throw Unused() }
    func playlistContinuation(_ token: String) async throws -> Page<Track> { throw Unused() }
    func podcast(_ target: BrowseTarget) async throws -> PodcastPage { podcastPage }
    func podcastContinuation(_ token: String) async throws -> Page<Episode> { throw Unused() }
    func charts(country: String?) async throws -> ChartsPage { throw Unused() }
    func search(_ query: String, params: String?) async throws -> SearchResults { throw Unused() }
    func searchContinuation(_ token: String) async throws -> Page<MusicItem> { throw Unused() }
    func searchSuggestions(_ input: String) async throws -> SearchSuggestions { throw Unused() }
}

private func show(_ episodes: [Episode]) -> PodcastPage {
    PodcastPage(header: PageHeader(title: "Show"), playlistId: nil, episodes: Page(items: episodes, continuation: nil))
}

@MainActor
struct PlaybackServiceTests {
    private let player = FakePlayer()
    private let settings = FakeSettings()

    private func service(upNext: (@MainActor (WatchTarget) async throws -> [VideoID])? = nil) -> PlaybackService {
        PlaybackService(player: player, settings: settings, catalog: nil, upNext: upNext)
    }

    @Test func startRestoresTheSavedVolume() {
        service().start()
        #expect(player.sent == [.setVolume(0.7)])
    }

    @Test func resumeBringsBackTheLastTrackOnce() {
        settings.lastPlayback = LastPlayback(videoId: "abc", playlistId: "PL1", elapsed: 42)
        let playback = service()
        playback.resumeLastSession()
        playback.resumeLastSession()
        #expect(player.sent == [.resume(videoId: "abc", playlistId: "PL1", at: 42)])
    }

    @Test func positionsAreNotSavedUntilTheResumedTrackReachesItsPosition() {
        settings.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 42)
        let playback = service()
        playback.resumeLastSession()
        player.song = song("abc")
        playback.handle(.songChanged(song("abc")))
        playback.handle(.playbackChanged(isPaused: true, elapsed: 0))
        #expect(settings.lastPlayback?.elapsed == 42)
        playback.handle(.timeChanged(43))
        playback.handle(.playbackChanged(isPaused: true, elapsed: 43))
        #expect(settings.lastPlayback?.elapsed == 43)
    }

    @Test func timeTicksSaveOnlyEveryFewSeconds() {
        let playback = service()
        player.song = song("abc")
        playback.handle(.songChanged(song("abc")))
        playback.handle(.timeChanged(2))
        #expect(settings.lastPlayback?.elapsed == 0)
        playback.handle(.timeChanged(PlaybackRules.positionSaveInterval))
        #expect(settings.lastPlayback?.elapsed == PlaybackRules.positionSaveInterval)
    }

    @Test func aReadyPlayerIsBroughtToTheSavedRepeatAndShuffle() {
        settings.playbackRepeat = .one
        settings.shuffle = true
        let playback = service()
        playback.handle(.ready)
        playback.handle(.repeatChanged(.off))
        playback.handle(.shuffleChanged(false))
        playback.handle(.repeatChanged(.off))
        #expect(player.sent == [.cycleRepeat, .cycleRepeat, .toggleShuffle])
    }

    @Test func userChangesAreSavedOnlyWhileThePlayerIsReady() {
        let playback = service()
        playback.cycleRepeat()
        #expect(settings.playbackRepeat == .all)
        player.isReady = false
        playback.toggleShuffle()
        #expect(!settings.shuffle)
        #expect(player.sent == [.cycleRepeat, .toggleShuffle])
    }

    @Test func aPlaylistOnlyTargetLoadsItsFirstTrack() async {
        let playback = service(upNext: { _ in ["first", "second"] })
        playback.play(WatchTarget(playlistId: "PL1"))
        await waitUntil { !player.sent.isEmpty }
        #expect(player.sent == [.load(videoId: "first", playlistId: "PL1")])
    }

    @Test func aTargetWithNothingToPlayReportsIt() async {
        var cannotPlay = 0
        let playback = service(upNext: { _ in [] })
        playback.onNotice = { if case .cannotPlay = $0 { cannotPlay += 1 } }
        playback.play(nil)
        playback.play(WatchTarget(playlistId: "PL1"))
        await waitUntil { cannotPlay == 2 }
        #expect(cannotPlay == 2 && player.sent.isEmpty)
    }

    @Test func radioForATrackWithoutAPlaylistUsesTheTrackRadio() {
        service().startRadio(Track(videoId: "abc", title: "T"))
        #expect(player.sent == [.load(videoId: "abc", playlistId: "RDAMVMabc")])
    }

    @Test(arguments: ["LM", "RDEM1"] as [PlaylistID])
    func radioIsSeededFromTheTrackNotTheListItSitsIn(list: PlaylistID) {
        service().startRadio(Track(videoId: "abc", playlistId: list, title: "T"))
        #expect(player.sent == [.load(videoId: "abc", playlistId: "RDAMVMabc")])
    }

    @Test func aTrackWithoutAPlaylistPlaysItsOwnMix() {
        service().play(Track(videoId: "abc", title: "T"))
        #expect(player.sent == [.load(videoId: "abc", playlistId: "RDAMVMabc")])
    }

    @Test func aTrackKeepsThePlaylistItSitsIn() {
        service().play(Track(videoId: "abc", playlistId: "PL1", title: "T"))
        #expect(player.sent == [.load(videoId: "abc", playlistId: "PL1")])
    }

    @Test func anUnavailableTrackIsNotPlayed() {
        service().play(Track(videoId: "abc", title: "T", isAvailable: false))
        #expect(player.sent.isEmpty)
    }

    @Test func resetForgetsTheTrackToResume() {
        settings.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 1)
        let playback = service()
        playback.resetSession()
        playback.resumeLastSession()
        #expect(settings.lastPlayback == nil && player.sent.isEmpty)
    }

    @Test func anEnqueueIsAnnouncedOnlyOnceThePlayerConfirmsIt() {
        var notices: [String] = []
        let playback = service()
        playback.onNotice = { if case .enqueued(let next, _, _, _) = $0 { notices.append(next ? "next" : "end") } }
        player.queue = [QueueEntry(videoId: "a", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: true)]
        playback.enqueue(["b"], playNext: true)
        #expect(player.sent == [.enqueue(videoIds: ["b"], playNext: true)] && notices.isEmpty)
        playback.handle(.queueChanged(player.queue))
        #expect(notices.isEmpty)
        let grown = player.queue + [QueueEntry(videoId: "b", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: false)]
        playback.handle(.queueChanged(grown))
        #expect(notices == ["next"])
    }

    @Test func anAccountSwitchDropsAPendingConfirmation() {
        var notices = 0
        let playback = service()
        playback.onNotice = { _ in notices += 1 }
        player.queue = [QueueEntry(videoId: "a", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: true)]
        playback.enqueue(["b"], playNext: false)
        playback.resetSession()
        playback.handle(.queueChanged(player.queue + [QueueEntry(videoId: "b", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: false)]))
        #expect(notices == 0)
    }

    @Test func undoOfARemovalPutsTheTrackBackWhereItWas() {
        var undo: UndoStep?
        let playback = service()
        playback.onNotice = { if case .removedOne(let action) = $0 { undo = action } }
        let a = QueueEntry(videoId: "a", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: true)
        let b = QueueEntry(videoId: "b", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: false)
        let c = QueueEntry(videoId: "c", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: false)
        player.queue = [a, b, c]
        playback.removeQueueItem(at: 1)
        player.queue = [a, c]
        playback.handle(.queueChanged(player.queue))
        let redo = undo?.run()
        playback.handle(.queueChanged([a, c, b]))
        #expect(player.sent == [.removeQueueItem(index: 1), .enqueue(videoIds: ["b"], playNext: false), .moveQueueItem(from: 2, to: 1)])
        player.queue = [a, b, c]
        #expect(redo?.run() != nil)
        #expect(player.sent.last == .removeQueueItem(index: 1))
    }

    @Test func aMoveCanBeUndoneAndRedoneButNotOnAChangedRow() {
        var undo: UndoStep?
        let playback = service()
        playback.onNotice = { if case .moved(let step) = $0 { undo = step } }
        let ids: [VideoID] = ["a", "b", "c"]
        let rows = ids.enumerated().map {
            QueueEntry(videoId: $0.element, title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: $0.offset == 0)
        }
        player.queue = rows
        playback.moveQueueItem(from: 1, to: 2)
        let moved = [rows[0], rows[2], rows[1]]
        player.queue = moved
        playback.handle(.queueChanged(moved))
        let redo = undo?.run()
        #expect(player.sent.last == .moveQueueItem(from: 2, to: 1))
        player.queue = rows
        #expect(redo?.run() != nil)
        #expect(player.sent.last == .moveQueueItem(from: 1, to: 2))
        player.queue = [rows[0], rows[2], rows[1]]
        #expect(redo?.run() == nil)
    }

    @Test func anEpisodePlaysWithoutAPlaylist() {
        let playback = service()
        playback.play(MusicItem.episode(Episode(videoId: "ep1", title: "E")))
        playback.play(Episode(videoId: "ep2", title: "E", isAvailable: false))
        #expect(player.sent == [.load(videoId: "ep1", playlistId: nil)])
    }

    @Test func aShowCardLoadsTheFirstAvailableEpisodeOfItsPage() async {
        let page = show([Episode(videoId: "gone", title: "G", isAvailable: false), Episode(videoId: "ep1", title: "E")])
        let playback = PlaybackService(player: player, settings: settings, catalog: FakeCatalog(podcastPage: page), upNext: nil)
        playback.play(.podcast(Podcast(browseId: "MPSPPL1", title: "Show")))
        await waitUntil { !player.sent.isEmpty }
        #expect(player.sent == [.load(videoId: "ep1", playlistId: nil)])
    }

    @Test func aShowWithoutEpisodesCannotPlay() async {
        var cannotPlay = 0
        let playback = PlaybackService(player: player, settings: settings, catalog: FakeCatalog(podcastPage: show([])), upNext: nil)
        playback.onNotice = { if case .cannotPlay = $0 { cannotPlay += 1 } }
        playback.play(.podcast(Podcast(browseId: "MPSPPL1", title: "Show")))
        await waitUntil { cannotPlay == 1 }
        #expect(cannotPlay == 1 && player.sent.isEmpty)
    }

    @Test func spokenContentHasNoRadioShuffleOrQueueing() async {
        let playback = PlaybackService(
            player: player, settings: settings, catalog: FakeCatalog(podcastPage: show([Episode(videoId: "ep1", title: "E")])),
            upNext: { _ in ["x"] })
        for item in [MusicItem.episode(Episode(videoId: "ep1", title: "E")), .podcast(Podcast(browseId: "MPSPPL1", title: "Show"))] {
            playback.startRadio(item)
            playback.shuffle(item)
            playback.enqueue(item, playNext: true)
        }
        await Task.yield()
        #expect(player.sent.isEmpty)
    }

    // MARK: Calls

    private func playing(_ id: VideoID = "abc") {
        player.song = song(id)
        player.isPaused = false
    }

    /// A call that paused the player: the pause lands, then the call ends.
    private func pausedByCall(_ playback: PlaybackService) {
        playing()
        playback.callChanged(isInCall: true)
        player.isPaused = true
    }

    @Test func callPausesPlayingMusicAndResumesAfter() {
        let playback = service()
        playing()
        playback.callChanged(isInCall: true)
        #expect(player.sent == [.pause])
        player.isPaused = true
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause, .play])
    }

    @Test func callKeepsThePauseWhenThePageStartsPlaying() {
        let playback = service()
        pausedByCall(playback)
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 3))
        playback.handle(.ready)
        #expect(player.sent == [.pause, .pause, .pause])
    }

    @Test func userPlayDuringACallIsNotPausedAgain() {
        let playback = service()
        pausedByCall(playback)
        playback.perform(.play)
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 3))
        #expect(player.sent == [.pause, .play])
    }

    @Test func callDuringALoadPausesWhenThePageStartsPlaying() {
        let playback = service()
        player.song = nil
        player.isPaused = true
        playback.callChanged(isInCall: true)
        #expect(player.sent.isEmpty)
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 1))
        #expect(player.sent == [.pause])
        player.isPaused = true
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause])
    }

    @Test func userPlayDuringALoadedCallIsNotPausedAgain() {
        let playback = service()
        player.song = nil
        player.isPaused = true
        playback.callChanged(isInCall: true)
        playback.perform(.play)
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 1))
        #expect(player.sent == [.play])
    }

    @Test func pauseIsNotHeldAfterTheCall() {
        let playback = service()
        pausedByCall(playback)
        playback.callChanged(isInCall: false)
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 3))
        #expect(player.sent == [.pause, .play])
    }

    @Test func callLeavesUserPausedMusicAlone() {
        let playback = service()
        player.song = song("abc")
        playback.callChanged(isInCall: true)
        playback.callChanged(isInCall: false)
        #expect(player.sent.isEmpty)
    }

    @Test func callIsIgnoredWhenTheFeatureIsOff() {
        settings.pauseDuringCalls = false
        playing()
        service().callChanged(isInCall: true)
        #expect(player.sent.isEmpty)
    }

    @Test func noResumeWhenResumeAfterCallIsOff() {
        let playback = service()
        pausedByCall(playback)
        settings.resumeAfterCall = false
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause])
    }

    @Test func noResumeWhenTheTrackChanged() {
        let playback = service()
        pausedByCall(playback)
        player.song = song("other")
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause])
    }

    @Test func noResumeWhenTheUserAlreadyPlayed() {
        let playback = service()
        pausedByCall(playback)
        player.isPaused = false
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause])
    }

    @Test(arguments: [
        PlayerCommand.play, .pause, .togglePlay, .next, .previous, .load(videoId: "x", playlistId: nil),
        .resume(videoId: "x", playlistId: nil, at: 0), .playQueueItem(index: 0),
    ])
    func userCommandsCancelTheResume(_ command: PlayerCommand) {
        let playback = service()
        pausedByCall(playback)
        playback.perform(command)
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause, command])
    }

    @Test(arguments: [
        PlayerCommand.setVolume(0.5), .toggleMute, .setLike(.like), .toggleShuffle, .cycleRepeat,
        .enqueue(videoIds: ["x"], playNext: false), .seek(to: 5), .skip(by: 10),
    ])
    func otherCommandsKeepTheResume(_ command: PlayerCommand) {
        let playback = service()
        pausedByCall(playback)
        playback.perform(command)
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause, command, .play])
    }

    @Test func cancelCallResumeKeepsThePause() {
        let playback = service()
        pausedByCall(playback)
        playback.cancelCallResume()
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause])
    }

    @Test func noResumeWhenTheFeatureWasSwitchedOffDuringTheCall() {
        let playback = service()
        pausedByCall(playback)
        settings.pauseDuringCalls = false
        playback.callChanged(isInCall: false)
        #expect(player.sent == [.pause])
    }

    @Test func callWatchReportsOnlyChanges() {
        let playback = service()
        var reports: [Bool] = []
        playback.onCallWatchChanged = { reports.append($0) }
        player.song = song("abc")
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 0))
        playback.handle(.timeChanged(1))
        playback.callChanged(isInCall: true)
        player.isPaused = true
        playback.handle(.playbackChanged(isPaused: true, elapsed: 1))
        #expect(reports == [true])
        playback.cancelCallResume()
        #expect(reports == [true])
        playback.callChanged(isInCall: false)
        #expect(reports == [true, false])
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { await Task.yield() }
    }

    private struct Rejected: ClassifiedFailure { let remoteFailure: RemoteFailure }

    @Test(arguments: [(RemoteFailure.sessionEnded, 0), (.unauthorized, 1), (.transient, 1)])
    func aBatchWithAFailedCollectionSendsNothing(failure: RemoteFailure, notices: Int) async {
        var resolved = 0
        var said = 0
        let playback = service(upNext: { _ in
            resolved += 1
            if resolved == 2 { throw Rejected(remoteFailure: failure) }
            return ["x"]
        })
        playback.onNotice = { if case .cannotEnqueue = $0 { said += 1 } else { Issue.record("unexpected notice") } }
        let targets = [WatchTarget(playlistId: "PL1"), WatchTarget(playlistId: "PL2"), WatchTarget(playlistId: "PL3")]
        playback.enqueueCollection(targets, after: ["a"], playNext: false)
        for _ in 0..<100 { await Task.yield() }
        #expect(resolved == 2 && said == notices)
        #expect(player.sent.isEmpty)
    }

    @Test func aBatchKeepsTheSongsThenEachCollectionInOrder() async {
        let playback = service(upNext: { $0.playlistId == "PL1" ? ["b", "c"] : ["d"] })
        playback.enqueueCollection(
            [WatchTarget(playlistId: "PL1"), WatchTarget(playlistId: "PL2")], after: ["a"], playNext: true)
        await waitUntil { !player.sent.isEmpty }
        #expect(player.sent == [.enqueue(videoIds: ["a", "b", "c", "d"], playNext: true)])
    }

    @Test func aCollectionThatResolvesToNothingSaysSo() async {
        var said = 0
        let playback = service(upNext: { _ in [] })
        playback.onNotice = { if case .cannotEnqueue = $0 { said += 1 } }
        playback.enqueueCollection([WatchTarget(playlistId: "PL1")], playNext: false)
        await waitUntil { said > 0 }
        #expect(said == 1 && player.sent.isEmpty)
    }

    @Test func queueingWhileTheQueueIsLockedSaysSoAndAnEmptyBatchIsSilent() {
        var said = 0
        let playback = service()
        playback.onNotice = { if case .cannotEnqueue = $0 { said += 1 } }
        player.isAd = true
        playback.enqueue([], playNext: false)
        #expect(said == 0)
        playback.enqueue(["a"], playNext: false)
        #expect(said == 1 && player.sent.isEmpty)
    }
}
