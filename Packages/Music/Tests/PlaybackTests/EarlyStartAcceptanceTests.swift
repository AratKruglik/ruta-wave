import Catalog
import Foundation
import Playback
import SharedKernel
import Testing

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

    func send(_ command: PlayerCommand) { sent.append(command) }
    func events() -> AsyncStream<PlaybackEvent> { AsyncStream { $0.finish() } }
}

private final class Settings: PlaybackSettings {
    var volume = 0.7
    var isMuted = false
    var playbackRepeat: RepeatMode = .off
    var shuffle = false
    var resumeOnStart = true
    var pauseDuringCalls = true
    var resumeAfterCall = true
    var lastPlayback: LastPlayback? = LastPlayback(videoId: "last", playlistId: nil, elapsed: 42)
}

private struct PageCatalog: CatalogRepository {
    private struct Unused: Error {}
    func podcast(_ target: BrowseTarget) async throws -> PodcastPage {
        PodcastPage(
            header: PageHeader(title: "Show"), playlistId: nil,
            episodes: Page(items: [Episode(videoId: "episode", title: "E")], continuation: nil))
    }
    func album(_ target: BrowseTarget) async throws -> AlbumPage {
        AlbumPage(
            header: PageHeader(title: "A", shuffle: WatchTarget(videoId: "shuffled", playlistId: "OLAK1")),
            type: nil, year: nil, audioPlaylistId: nil, tracks: [], shelves: [])
    }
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

enum FetchedPick: CaseIterable {
    case podcastCard, albumShuffle
}

/// #305 AC-3, the picks that fetch a page first.
@MainActor
struct EarlyStartAcceptanceTests {
    @Test(arguments: FetchedPick.allCases)
    func ac3_aPickStillBeingFetchedAtTheStartPlaysInsteadOfTheLastSession(_ pick: FetchedPick) async {
        let player = UnreadyPlayer()
        let playback = PlaybackService(player: player, settings: Settings(), catalog: PageCatalog(), upNext: nil)
        let expected: PlayerCommand
        switch pick {
        case .podcastCard:
            playback.play(.podcast(Podcast(browseId: "MPSP1", title: "Show")))
            expected = .load(videoId: "episode", playlistId: nil)
        case .albumShuffle:
            playback.shuffle(.album(Album(browseId: "MPREb1", title: "A")))
            expected = .load(videoId: "shuffled", playlistId: "OLAK1")
        }
        playback.resumeLastSession()
        for _ in 0..<200 where !player.sent.contains(expected) { await Task.yield() }
        #expect(player.sent == [expected])
    }
}
