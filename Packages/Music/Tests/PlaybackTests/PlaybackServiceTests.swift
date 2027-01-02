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
    var albumShuffle: WatchTarget? = nil

    private struct Unused: Error {}
    func home(params: String?) async throws -> BrowsePage { throw Unused() }
    func browse(_ target: BrowseTarget) async throws -> BrowsePage { throw Unused() }
    func browseContinuation(_ token: String) async throws -> Page<Shelf> { throw Unused() }
    func album(_ target: BrowseTarget) async throws -> AlbumPage {
        guard let albumShuffle else { throw Unused() }
        return AlbumPage(
            header: PageHeader(title: "A", shuffle: albumShuffle),
            type: nil, year: nil, audioPlaylistId: nil, tracks: [], shelves: [])
    }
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

    @Test func aFetchBegunOverALoadingTrackPausesItAndATimeoutThenLeavesPlaybackAlone() async {
        settings.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 42)
        player.isReady = false
        let playback = service { _ in
            try await Task.sleep(for: .seconds(60))
            return []
        }
        playback.resumeLastSession()
        playback.play(WatchTarget(playlistId: "RD1"))
        #expect(player.sent.last == .pause)
        let sent = player.sent
        playback.startTimedOut()
        #expect(player.sent == sent)
    }

    @Test func anIdentityChangeDropsTheWaitingPick() {
        player.isReady = false
        let playback = service()
        playback.perform(.load(videoId: "abc", playlistId: nil))
        playback.resetSession()
        playback.resumeLastSession()
        #expect(player.sent.isEmpty)
        #expect(!playback.isStartWaiting)
    }

    @Test func theWaitingPickKeepsTheHoldOfACallThatBeganAfterIt() {
        player.isReady = false
        let playback = service()
        playback.perform(.load(videoId: "abc", playlistId: nil))
        playback.callChanged(isInCall: true)
        playback.resumeLastSession()
        playback.handle(.playbackChanged(isPaused: false, elapsed: 0))
        #expect(player.sent == [.load(videoId: "abc", playlistId: nil), .pause, .pause])
    }

    @Test(arguments: [PlayerCommand.next, .previous, .playQueueItem(index: 1), .playAudioVersion])
    func queueMovesBeforeThePlayerIsReadyAreDropped(_ command: PlayerCommand) {
        player.isReady = false
        let playback = service()
        playback.perform(.load(videoId: "abc", playlistId: nil))
        playback.perform(command)
        playback.resumeLastSession()
        #expect(player.sent == [.load(videoId: "abc", playlistId: nil)])
    }

    @Test func aLoadStopsWaitingOnlyForItsOwnPlayingReportOrAnUnavailableTrack() {
        let playback = service()
        playback.resumeLastSession()
        player.song = song("old")
        playback.perform(.load(videoId: "abc", playlistId: nil))
        playback.handle(.playbackChanged(isPaused: false, elapsed: 1))
        #expect(playback.isStartWaiting)
        playback.handle(.error(.unavailable(videoId: "abc")))
        #expect(!playback.isStartWaiting)
    }

    @Test func playOffersNothingToStartWhenRestoringIsSwitchedOff() {
        settings.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 42)
        settings.resumeOnStart = false
        player.isReady = false
        #expect(!service().canStartWaitingTrack)
    }

    @Test func aPodcastWithNoCatalogLeavesNothingWaiting() {
        let playback = service()
        playback.play(.podcast(Podcast(browseId: "MPSP1", title: "Show")))
        #expect(!playback.isStartWaiting)
    }

    @Test func pausingWhileOfflineCancelsTheReconnectRecovery() {
        let playback = service()
        player.song = song("abc")
        player.isPaused = false
        playback.networkChanged(isOnline: false)
        playback.perform(.pause)
        playback.networkChanged(isOnline: true)
        #expect(player.sent == [.pause])
    }

    /// DEFECT: `startTimedOut` leaves the abandoned id as loading, so the next fetch pauses whatever plays.
    @Test func afterATimeoutTheNextFetchDoesNotPauseTheResumedTrack() {
        let playback = service { _ in
            try await Task.sleep(for: .seconds(60))
            return []
        }
        player.song = song("y")
        playback.perform(.load(videoId: "x", playlistId: nil))
        playback.startTimedOut()
        playback.perform(.play)
        playback.handle(.playbackChanged(isPaused: false, elapsed: 1))
        let sent = player.sent
        playback.play(WatchTarget(playlistId: "RD1"))
        #expect(player.sent == sent)
    }

    @Test func aTimeoutAfterALateFetchPausesTheLoadItLedTo() async {
        let playback = service { _ in ["abc"] }
        playback.play(WatchTarget(playlistId: "RD1"))
        for _ in 0..<200 where player.sent.isEmpty { await Task.yield() }
        playback.startTimedOut()
        #expect(player.sent == [.load(videoId: "abc", playlistId: "RD1"), .pause])
    }

    @Test(arguments: [false, true])
    func aCancelledOrTimedOutStartThatIsUnavailableSkipsNothing(timedOut: Bool) async throws {
        let playback = service()
        playback.resumeLastSession()
        player.queue = ["a", "b"].map {
            QueueEntry(videoId: $0, title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: $0 == "a")
        }
        playback.perform(.load(videoId: "x", playlistId: nil))
        if timedOut { playback.startTimedOut() } else { playback.perform(.pause) }
        playback.handle(.error(.unavailable(videoId: "x")))
        try await Task.sleep(for: PlaybackRules.unavailableSkipDelay + .milliseconds(300))
        #expect(!player.sent.contains(.next))
    }

    @Test func aRestoredTrackResumedByToggleSkipsAgainWhenUnavailable() async throws {
        settings.lastPlayback = LastPlayback(videoId: "a", playlistId: nil, elapsed: 0)
        player.isReady = false
        let playback = service()
        playback.resumeLastSession()
        player.isReady = true
        player.isPaused = true
        player.queue = ["a", "b"].map {
            QueueEntry(videoId: $0, title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: $0 == "a")
        }
        playback.handle(.songChanged(song("a")))
        playback.perform(.togglePlay)
        playback.handle(.error(.unavailable(videoId: "a")))
        try await Task.sleep(for: PlaybackRules.unavailableSkipDelay + .milliseconds(300))
        #expect(player.sent.last == .next)
    }

    @Test func aTimeoutDuringACallKeepsTheCallHold() {
        let playback = service()
        playback.resumeLastSession()
        playback.perform(.load(videoId: "x", playlistId: nil))
        playback.callChanged(isInCall: true)
        playback.startTimedOut()
        let sent = player.sent
        playback.handle(.playbackChanged(isPaused: false, elapsed: 0))
        #expect(player.sent == sent + [.pause])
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

    @Test func aShuffleThatResolvesStraightToATrackKeepsTheCallsHold() async {
        let catalog = FakeCatalog(podcastPage: show([]), albumShuffle: WatchTarget(videoId: "abc"))
        let playback = PlaybackService(player: player, settings: settings, catalog: catalog, upNext: nil)
        playback.shuffle(.album(Album(browseId: "MPREb1", title: "A")))
        playback.callChanged(isInCall: true)
        for _ in 0..<500 where player.sent.count < 3 { await Task.yield() }
        #expect(player.sent == [.pause, .load(videoId: "abc", playlistId: nil), .pause])
        #expect(playback.isStartHeld)
    }

    @Test func aSkipScheduledBeforeACallDoesNotStartMusicInIt() async throws {
        player.queue = ["a", "b"].map {
            QueueEntry(videoId: $0, title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: $0 == "a")
        }
        let playback = service()
        playback.handle(.error(.unavailable(videoId: "a")))
        playback.callChanged(isInCall: true)
        try await Task.sleep(for: PlaybackRules.unavailableSkipDelay + .milliseconds(300))
        #expect(!player.sent.contains(.next))
    }

    @Test func aHeldPickFoundUnavailableAfterTheCallDoesNotSkipOn() async throws {
        settings.resumeAfterCall = false
        player.queue = ["a", "b"].map {
            QueueEntry(videoId: $0, title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: $0 == "a")
        }
        let playback = service()
        playback.perform(.load(videoId: "a", playlistId: nil))
        playback.callChanged(isInCall: true)
        playback.callChanged(isInCall: false)
        playback.handle(.error(.unavailable(videoId: "a")))
        try await Task.sleep(for: PlaybackRules.unavailableSkipDelay + .milliseconds(300))
        #expect(!player.sent.contains(.next))
        #expect(!playback.isStartHeld)
    }

    @Test func anOlderLoadFoundUnavailableKeepsAHeldFetchHeld() {
        let playback = service { _ in
            try await Task.sleep(for: .seconds(60))
            return []
        }
        playback.perform(.load(videoId: "old", playlistId: nil))
        playback.play(WatchTarget(playlistId: "PL1"))
        playback.callChanged(isInCall: true)
        playback.handle(.error(.unavailable(videoId: "old")))
        #expect(playback.isStartHeld)
    }

    @Test(arguments: [false, true])
    func theCallWatchRunsWhileAStartIsWaiting(isFetching: Bool) {
        let playback = service { _ in
            try await Task.sleep(for: .seconds(60))
            return []
        }
        var needed = false
        playback.onCallWatchChanged = { needed = $0 }
        if isFetching {
            playback.play(WatchTarget(playlistId: "PL1"))
        } else {
            playback.perform(.load(videoId: "abc", playlistId: nil))
        }
        #expect(needed)
    }

    @Test func aTrackThatPlaysOnAfterAPreRollAdIsNotHeldByALaterCall() {
        let playback = service()
        playback.perform(.load(videoId: "abc", playlistId: nil))
        player.isAd = true
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 0))
        player.isAd = false
        player.song = song("abc")
        playback.handle(.songChanged(song("abc")))
        playback.handle(.timeChanged(1))
        playback.callChanged(isInCall: true)
        #expect(!playback.isStartHeld)
    }

    enum HeldBeforeSound: CaseIterable { case earlyPick, earlyPlayOnRestored, confirmedSilent, playedIntoHold }

    @Test(arguments: HeldBeforeSound.allCases)
    func aStartHeldBeforeItSoundedGetsOnePlayAfterTheCall(_ start: HeldBeforeSound) {
        player.isReady = start == .confirmedSilent || start == .playedIntoHold
        settings.lastPlayback = LastPlayback(videoId: "abc", playlistId: nil, elapsed: 42)
        let playback = service()
        playback.perform(start == .earlyPlayOnRestored ? .togglePlay : .load(videoId: "abc", playlistId: nil))
        if start == .confirmedSilent {
            player.song = song("abc")
            playback.handle(.songChanged(song("abc")))
        }
        playback.callChanged(isInCall: true)
        playback.resumeLastSession()
        if start == .playedIntoHold {
            player.song = song("abc")
            playback.handle(.playbackChanged(isPaused: false, elapsed: 1))
        }
        #expect(!player.sent.contains(.play))
        playback.callChanged(isInCall: false)
        #expect(player.sent.filter { $0 == .play }.count == 1)
    }

    @Test(arguments: [false, true])
    func aSecondCallBeforeTheReleasedStartSoundsHoldsItAgain(confirmed: Bool) {
        let playback = service()
        playback.perform(.load(videoId: "abc", playlistId: nil))
        playback.callChanged(isInCall: true)
        player.isPaused = true
        if confirmed {
            player.song = song("abc")
            playback.handle(.songChanged(song("abc")))
        }
        playback.callChanged(isInCall: false)
        #expect(player.sent.last == .play)
        playback.callChanged(isInCall: true)
        #expect(playback.isStartHeld)
        #expect(player.sent.last == .pause)
        let secondEnd = player.sent.count
        playback.callChanged(isInCall: false)
        #expect(Array(player.sent.dropFirst(secondEnd)) == [.play])
    }

    @Test func aCallThatEndsBetweenAShufflesTwoFetchesLetsTheTrackPlay() async {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        var secondStageStarted = false
        let catalog = FakeCatalog(podcastPage: show([]), albumShuffle: WatchTarget(playlistId: "OLAK1"))
        let playback = PlaybackService(player: player, settings: settings, catalog: catalog, upNext: { _ in
            secondStageStarted = true
            for await _ in gate { break }
            return ["abc"]
        })
        playback.shuffle(.album(Album(browseId: "MPREb1", title: "A")))
        playback.callChanged(isInCall: true)
        for _ in 0..<500 where !secondStageStarted { await Task.yield() }
        playback.callChanged(isInCall: false)
        open.yield()
        for _ in 0..<500 where playback.isStartWaiting && player.sent.count < 2 { await Task.yield() }
        #expect(player.sent == [.pause, .load(videoId: "abc", playlistId: "OLAK1")])
        #expect(!playback.isStartHeld)
    }

    @Test func nextOnAHeldPickReleasesItBeforeSkipping() {
        let playback = service()
        playing()
        playback.perform(.load(videoId: "new", playlistId: nil))
        playback.callChanged(isInCall: true)
        player.isPaused = true
        let mark = player.sent.count
        playback.perform(.next)
        #expect(Array(player.sent.dropFirst(mark)) == [.play, .next])
        #expect(!playback.isStartHeld)
    }

    enum HeldFetchEnd: CaseIterable { case next, pause, accountChange }

    @Test(arguments: HeldFetchEnd.allCases)
    func aHeldFetchAfterACommandOrAnAccountChange(_ end: HeldFetchEnd) async {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        var resolved = false
        let playback = service { _ in
            for await _ in gate { break }
            resolved = true
            return ["abc"]
        }
        playing()
        playback.play(WatchTarget(playlistId: "PL1"))
        playback.callChanged(isInCall: true)
        player.isPaused = true
        let mark = player.sent.count
        switch end {
        case .next: playback.perform(.next)
        case .pause: playback.perform(.pause)
        case .accountChange: playback.resetSession()
        }
        playback.callChanged(isInCall: false)
        open.yield()
        for _ in 0..<500 where !resolved { await Task.yield() }
        for _ in 0..<50 { await Task.yield() }
        let after = Array(player.sent.dropFirst(mark))
        switch end {
        // As without a call: Next acts on the track that is up, and the fetch still lands.
        case .next: #expect(after == [.next, .load(videoId: "abc", playlistId: "PL1")])
        case .pause: #expect(after == [.pause])
        case .accountChange: #expect(after.isEmpty)
        }
        #expect(!playback.isStartHeld)
    }

    @Test func anAccountChangeDropsAHeldPickMadeBeforeReadiness() {
        player.isReady = false
        let playback = service()
        playback.perform(.load(videoId: "abc", playlistId: nil))
        playback.callChanged(isInCall: true)
        playback.resetSession()
        playback.callChanged(isInCall: false)
        playback.resumeLastSession()
        #expect(player.sent.isEmpty)
        #expect(!playback.isStartHeld)
    }

    @Test func aTrackThatSoundedAndWasPausedAgainBeforeConfirmationStillTimesOut() {
        let playback = service()
        playback.perform(.load(videoId: "abc", playlistId: nil))
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 0))
        player.isPaused = true
        playback.handle(.playbackChanged(isPaused: true, elapsed: 0))
        #expect(playback.startTimedOut())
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
        .resume(videoId: "x", playlistId: nil, at: 0), .playQueueItem(index: 0), .playAudioVersion,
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

    @Test(arguments: [false, true])
    func aStartThatNeverSoundedDoesNotPlayAfterALaterCall(released: Bool) async throws {
        var watched: [Bool] = []
        let playback = PlaybackService(
            player: player, settings: settings, catalog: nil, upNext: nil, silentStartLimit: .milliseconds(20))
        playback.onCallWatchChanged = { watched.append($0) }
        playback.perform(.load(videoId: "abc", playlistId: nil))
        if released { playback.callChanged(isInCall: true) }
        player.isPaused = true
        player.song = song("abc")
        playback.handle(.songChanged(song("abc")))
        if released { playback.callChanged(isInCall: false) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(watched.last == false)
        let mark = player.sent.count
        playback.callChanged(isInCall: true)
        playback.callChanged(isInCall: false)
        #expect(player.sent.count == mark)
    }

    @Test func aCancelledReloadDoesNotPlayAfterTheCall() {
        let playback = service()
        player.song = song("abc")
        player.isPaused = false
        playback.perform(.load(videoId: "abc", playlistId: nil))
        playback.perform(.pause)
        let mark = player.sent.count
        playback.callChanged(isInCall: true)
        #expect(player.sent.last == .pause)
        player.isPaused = true
        playback.handle(.playbackChanged(isPaused: true, elapsed: 0))
        playback.callChanged(isInCall: false)
        #expect(Array(player.sent.dropFirst(mark)) == [.pause])
    }

    @Test func switchingTheFeatureOffMidCallReleasesTheHold() {
        var watched: [Bool] = []
        let playback = service()
        playback.onCallWatchChanged = { watched.append($0) }
        playback.callChanged(isInCall: true)
        settings.pauseDuringCalls = false
        playback.cancelCallResume()
        #expect(watched.last == false)
    }
}
