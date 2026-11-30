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
        playback.onNotice = { if case .enqueued(let next, _) = $0 { notices.append(next ? "next" : "end") } }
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
        var undo: (@MainActor () -> Void)?
        let playback = service()
        playback.onNotice = { if case .removedOne(let action) = $0 { undo = action } }
        let a = QueueEntry(videoId: "a", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: true)
        let b = QueueEntry(videoId: "b", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: false)
        let c = QueueEntry(videoId: "c", title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: false)
        player.queue = [a, b, c]
        playback.removeQueueItem(at: 1)
        player.queue = [a, c]
        playback.handle(.queueChanged(player.queue))
        undo?()
        playback.handle(.queueChanged([a, c, b]))
        #expect(player.sent == [.removeQueueItem(index: 1), .enqueue(videoIds: ["b"], playNext: false), .moveQueueItem(from: 2, to: 1)])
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

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { await Task.yield() }
    }
}
