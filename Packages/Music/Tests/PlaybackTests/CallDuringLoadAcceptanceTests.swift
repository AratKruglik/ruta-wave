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

    /// Whether the last playback command leaves the page free to make sound.
    var wouldSound: Bool {
        for command in sent.reversed() {
            switch command {
            case .load, .play, .togglePlay, .next, .previous, .playQueueItem: return true
            case .pause, .resume: return false
            default: continue
            }
        }
        return false
    }

    var loads: [PlayerCommand] { sent.filter { if case .load = $0 { true } else { false } } }

    func starts(since mark: Int) -> [PlayerCommand] {
        sent.dropFirst(mark).filter {
            switch $0 {
            case .load, .resume, .play, .togglePlay: true
            default: false
            }
        }
    }
}

private final class CallSettingsDouble: PlaybackSettings {
    var volume = 0.7
    var isMuted = false
    var playbackRepeat: RepeatMode = .off
    var shuffle = false
    var resumeOnStart = true
    var pauseDuringCalls = true
    var resumeAfterCall = true
    var lastPlayback: LastPlayback?
}

private struct ShuffleCatalog: CatalogRepository {
    private struct Unused: Error {}
    func album(_ target: BrowseTarget) async throws -> AlbumPage {
        AlbumPage(
            header: PageHeader(title: "A", shuffle: WatchTarget(playlistId: "OLAK1")),
            type: nil, year: nil, audioPlaylistId: nil, tracks: [], shelves: [])
    }
    func podcast(_ target: BrowseTarget) async throws -> PodcastPage { throw Unused() }
    func home(params: String?) async throws -> BrowsePage { throw Unused() }
    func browse(_ target: BrowseTarget) async throws -> BrowsePage { throw Unused() }
    func browseContinuation(_ token: String) async throws -> Page<Shelf> { throw Unused() }
    func artist(_ target: BrowseTarget) async throws -> ArtistPage { throw Unused() }
    func playlist(_ target: BrowseTarget) async throws -> PlaylistPage { throw Unused() }
    func playlistContinuation(_ token: String) async throws -> Page<Track> { throw Unused() }
    func podcastContinuation(_ token: String) async throws -> Page<Episode> { throw Unused() }
    func charts(country: String?) async throws -> ChartsPage { throw Unused() }
    func search(_ query: String, params: String?) async throws -> SearchResults { throw Unused() }
    func searchContinuation(_ token: String) async throws -> Page<MusicItem> { throw Unused() }
    func searchSuggestions(_ input: String) async throws -> SearchSuggestions { throw Unused() }
}

enum EarlierSong: CaseIterable {
    case none, paused, playing
}

enum CollectionFetch: CaseIterable {
    case playlist, albumShuffle
}

enum SilentStart: CaseIterable {
    case confirmedNotPlaying, preRollAd
}

enum RememberedStart: CaseIterable {
    case pick, playOnRestoredTrack
}

enum NotAskedFor: CaseIterable {
    case restoredPaused, pausedByUser, cancelledLoad
}

enum NewPick: CaseIterable {
    case track, collection
}

enum DropReason: CaseIterable {
    case accountChange, featureOff, unavailable, fetchFailed
}

private let pickA = PlayerCommand.load(videoId: "a", playlistId: nil)

private func info(_ id: VideoID) -> SongInfo {
    SongInfo(videoId: id, title: "T", artist: "A", duration: 200, url: URL(string: "https://music.youtube.com/watch?v=\(id)")!)
}

/// #310: a call that starts while a track is still on its way.
@MainActor
struct CallDuringLoadAcceptanceTests {
    private let player = CallPlayer()
    private let settings = CallSettingsDouble()

    private func service(fetched: [VideoID] = ["b"]) -> PlaybackService {
        PlaybackService(player: player, settings: settings, catalog: ShuffleCatalog(), upNext: { _ in fetched })
    }

    private func have(_ earlier: EarlierSong) {
        guard earlier != .none else { return }
        player.song = info("old")
        player.isPaused = earlier == .paused
    }

    private func startCall(_ playback: PlaybackService) {
        playback.callChanged(isInCall: true)
        // The page obeys the pause.
        if player.sent.last == .pause { player.isPaused = true }
    }

    private func confirm(_ id: VideoID, _ playback: PlaybackService) {
        player.song = info(id)
        player.isPaused = true
        playback.handle(.songChanged(info(id)))
        playback.handle(.playbackChanged(isPaused: true, elapsed: 0))
    }

    private func reportPlaying(_ playback: PlaybackService) {
        player.isPaused = false
        playback.handle(.playbackChanged(isPaused: false, elapsed: 1))
    }

    private func waitForLoad(_ command: PlayerCommand) async {
        for _ in 0..<500 where !player.loads.contains(command) { await Task.yield() }
    }

    @Test(arguments: EarlierSong.allCases)
    func ac1_aLoadingTrackIsHeldForTheWholeCall(_ earlier: EarlierSong) {
        let playback = service()
        have(earlier)
        playback.perform(pickA)
        startCall(playback)
        #expect(!player.wouldSound)
        reportPlaying(playback)
        #expect(!player.wouldSound)
    }

    @Test(arguments: CollectionFetch.allCases)
    func ac2_aCollectionFetchedDuringTheCallDoesNotStart(_ fetch: CollectionFetch) async {
        let playback = service()
        let expected: PlayerCommand
        switch fetch {
        case .playlist:
            playback.play(WatchTarget(playlistId: "PL1"))
            expected = .load(videoId: "b", playlistId: "PL1")
        case .albumShuffle:
            playback.shuffle(.album(Album(browseId: "MPREb1", title: "A")))
            expected = .load(videoId: "b", playlistId: "OLAK1")
        }
        startCall(playback)
        await waitForLoad(expected)
        #expect(player.loads == [expected])
        #expect(!player.wouldSound)
    }

    @Test(arguments: RememberedStart.allCases)
    func ac3_aStartRememberedBeforeReadinessIsLoadedButHeld(_ start: RememberedStart) {
        player.isReady = false
        if start == .playOnRestoredTrack {
            settings.lastPlayback = LastPlayback(videoId: "last", playlistId: nil, elapsed: 42)
        }
        let playback = service()
        playback.perform(start == .pick ? pickA : .togglePlay)
        startCall(playback)
        playback.resumeLastSession()
        let expected: PlayerCommand = start == .pick ? pickA : .resume(videoId: "last", playlistId: nil, at: 42)
        #expect(player.sent.contains(expected))
        #expect(!player.wouldSound)
    }

    @Test(arguments: SilentStart.allCases)
    func ac4_aStartThatHasNotSoundedYetIsPaused(_ start: SilentStart) {
        let playback = service()
        playback.perform(pickA)
        switch start {
        case .confirmedNotPlaying:
            player.song = info("a")
            playback.handle(.songChanged(info("a")))
        case .preRollAd:
            player.isAd = true
            player.isPaused = false
            playback.handle(.playbackChanged(isPaused: false, elapsed: 0))
        }
        startCall(playback)
        #expect(!player.wouldSound)
    }

    @Test(arguments: EarlierSong.allCases, [false, true])
    func ac5_theHeldTrackStartsExactlyOnceAfterTheCall(_ earlier: EarlierSong, hasLoaded: Bool) {
        let playback = service()
        have(earlier)
        playback.perform(pickA)
        let callStart = player.sent.count
        startCall(playback)
        if hasLoaded { confirm("a", playback) }
        #expect(player.starts(since: callStart).isEmpty)
        let callEnd = player.sent.count
        playback.callChanged(isInCall: false)
        #expect(player.starts(since: callEnd) == [.play])
    }

    @Test func ac5_aCollectionFetchedDuringTheCallStartsAfterIt() async {
        let playback = service()
        playback.play(WatchTarget(playlistId: "PL1"))
        startCall(playback)
        await waitForLoad(.load(videoId: "b", playlistId: "PL1"))
        let callEnd = player.sent.count
        playback.callChanged(isInCall: false)
        #expect(player.starts(since: callEnd) == [.play])
    }

    @Test func ac5_aCollectionStillBeingFetchedAtTheEndOfTheCallStartsWhenItArrives() async {
        let playback = service()
        have(.playing)
        playback.play(WatchTarget(playlistId: "PL1"))
        startCall(playback)
        let callEnd = player.sent.count
        playback.callChanged(isInCall: false)
        let expected = PlayerCommand.load(videoId: "b", playlistId: "PL1")
        await waitForLoad(expected)
        #expect(player.starts(since: callEnd) == [expected])
        #expect(player.wouldSound)
    }

    @Test func ac6_withResumeOffACollectionThatArrivesAfterTheCallStaysPaused() async {
        settings.resumeAfterCall = false
        let playback = service()
        playback.play(WatchTarget(playlistId: "PL1"))
        startCall(playback)
        playback.callChanged(isInCall: false)
        let expected = PlayerCommand.load(videoId: "b", playlistId: "PL1")
        await waitForLoad(expected)
        #expect(player.loads == [expected])
        #expect(!player.wouldSound)
        playback.perform(.play)
        #expect(player.wouldSound)
    }

    @Test func ac6_withResumeOffTheTrackStaysPausedUntilPlay() {
        settings.resumeAfterCall = false
        let playback = service()
        playback.perform(pickA)
        startCall(playback)
        confirm("a", playback)
        playback.callChanged(isInCall: false)
        #expect(!player.wouldSound)
        playback.perform(.play)
        reportPlaying(playback)
        #expect(player.wouldSound)
    }

    /// Guard: passes before the feature.
    @Test(arguments: NotAskedFor.allCases)
    func ac7_aCallStartsNothingTheUserDidNotAskFor(_ state: NotAskedFor) {
        let playback: PlaybackService
        switch state {
        case .restoredPaused:
            player.isReady = false
            settings.lastPlayback = LastPlayback(videoId: "last", playlistId: nil, elapsed: 42)
            playback = service()
            playback.resumeLastSession()
        case .pausedByUser:
            playback = service()
            have(.playing)
            playback.perform(.pause)
            player.isPaused = true
        case .cancelledLoad:
            playback = service()
            playback.perform(pickA)
            playback.perform(.pause)
        }
        let mark = player.sent.count
        startCall(playback)
        playback.callChanged(isInCall: false)
        #expect(player.starts(since: mark).isEmpty)
    }

    /// Guard: passes before the feature.
    @Test func ac8_pauseDuringTheCallCancelsTheStart() {
        let playback = service()
        playback.perform(pickA)
        startCall(playback)
        playback.perform(.pause)
        let mark = player.sent.count
        playback.callChanged(isInCall: false)
        #expect(player.starts(since: mark).isEmpty)
    }

    @Test func ac9_playWhileACollectionIsHeldDoesNotPlayTheEarlierTrack() async {
        let playback = service()
        have(.paused)
        playback.play(WatchTarget(playlistId: "PL1"))
        startCall(playback)
        let mark = player.sent.count
        playback.perform(.play)
        #expect(player.starts(since: mark).isEmpty, "the earlier track must not start")
        let expected = PlayerCommand.load(videoId: "b", playlistId: "PL1")
        await waitForLoad(expected)
        #expect(player.loads == [expected])
        #expect(player.wouldSound)
    }

    @Test func ac10_aNewCollectionPickedDuringTheCallReplacesTheHeldTrack() async {
        let playback = service()
        have(.playing)
        playback.perform(pickA)
        startCall(playback)
        let mark = player.sent.count
        playback.play(WatchTarget(playlistId: "PL1"))
        playback.callChanged(isInCall: false)
        #expect(player.starts(since: mark).isEmpty, "neither the earlier nor the replaced track starts")
        let expected = PlayerCommand.load(videoId: "b", playlistId: "PL1")
        await waitForLoad(expected)
        #expect(player.starts(since: mark) == [expected])
        #expect(player.wouldSound)
    }

    /// Guard: passes before the feature.
    @Test(arguments: NewPick.allCases)
    func ac10_aNewPickDuringTheCallPlaysAtOnce(_ pick: NewPick) async {
        let playback = service()
        playback.perform(pickA)
        startCall(playback)
        let expected: PlayerCommand
        switch pick {
        case .track:
            expected = .load(videoId: "c", playlistId: nil)
            playback.perform(expected)
        case .collection:
            expected = .load(videoId: "b", playlistId: "PL1")
            playback.play(WatchTarget(playlistId: "PL1"))
        }
        await waitForLoad(expected)
        #expect(player.wouldSound)
        reportPlaying(playback)
        #expect(player.wouldSound)
        let callEnd = player.sent.count
        playback.callChanged(isInCall: false)
        #expect(player.starts(since: callEnd).isEmpty)
    }

    /// `featureOff` is a guard: it passes before the feature.
    @Test(arguments: DropReason.allCases)
    func ac14_nothingStartsOnceTheHeldStartIsDropped(_ reason: DropReason) async {
        var notices = 0
        let playback = service(fetched: [])
        playback.onNotice = { _ in notices += 1 }
        have(.playing)
        if reason == .fetchFailed {
            playback.play(WatchTarget(playlistId: "PL1"))
        } else {
            playback.perform(pickA)
        }
        startCall(playback)
        let mark = player.sent.count
        switch reason {
        case .accountChange: playback.resetSession()
        case .featureOff:
            settings.pauseDuringCalls = false
            playback.cancelCallResume()
        case .unavailable: playback.handle(.error(.unavailable(videoId: "a")))
        case .fetchFailed:
            for _ in 0..<500 where notices == 0 { await Task.yield() }
            #expect(notices == 1)
        }
        playback.callChanged(isInCall: false)
        #expect(player.starts(since: mark).isEmpty)
    }
}
