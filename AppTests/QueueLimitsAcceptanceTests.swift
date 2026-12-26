import AppSettings
import Catalog
import Foundation
import InnerTube
import Library
import Playback
import SharedKernel
import Testing

@MainActor
final class AcceptancePlayer: PlayerPort {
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
    var queue: [QueueEntry] = [acceptanceEntry("playing", current: true)]
    private(set) var sent: [PlayerCommand] = []
    private var continuation: AsyncStream<PlaybackEvent>.Continuation?

    func send(_ command: PlayerCommand) { sent.append(command) }

    func events() -> AsyncStream<PlaybackEvent> {
        let (stream, continuation) = AsyncStream<PlaybackEvent>.makeStream()
        self.continuation = continuation
        return stream
    }

    func emit(_ event: PlaybackEvent) { continuation?.yield(event) }

    /// What the page reports once the sent ids are appended.
    func apply(_ ids: [VideoID]) {
        queue += ids.map { acceptanceEntry($0, current: false) }
        emit(.queueChanged(queue))
    }

    var enqueued: [[VideoID]] {
        sent.compactMap { if case .enqueue(let ids, _) = $0 { ids } else { nil } }
    }

    var removals: Int {
        sent.filter { if case .removeQueueItem = $0 { true } else { false } }.count
    }
}

func acceptanceEntry(_ id: VideoID, current: Bool) -> QueueEntry {
    QueueEntry(videoId: id, title: "T", artist: "A", artworkURL: nil, duration: 1, isCurrent: current)
}

func acceptanceIds(_ count: Int) -> [VideoID] { (0..<count).map { VideoID(stringLiteral: "v\($0)") } }

@MainActor
func acceptanceWait(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor
func acceptanceModel(
    player: AcceptancePlayer, toasts: ToastCenter,
    rate: (@MainActor (VideoID, Rating) async throws -> Void)? = nil,
    resolve: (@MainActor (WatchTarget) async throws -> [VideoID])? = nil
) async -> NowPlayingModel {
    let model = NowPlayingModel(
        player: player, toasts: toasts, preferences: Preferences(defaults: UserDefaults(suiteName: UUID().uuidString)!),
        isSignedIn: { true }, client: nil, resolveQueue: resolve, watchNext: nil, rateVideo: rate)
    Task { await model.run() }
    for _ in 0..<20 { await Task.yield() }
    return model
}

@MainActor
struct QueueLimitsAcceptanceTests {
    /// AC-17
    @Test func aSelectionOver200QueuesTheFirst200AndSaysSo() async {
        let player = AcceptancePlayer()
        let toasts = ToastCenter()
        let model = await acceptanceModel(player: player, toasts: toasts)
        let ids = acceptanceIds(350)
        model.enqueue(ids, playNext: false)
        #expect(player.enqueued == [Array(ids.prefix(200))])
        player.apply(Array(ids.prefix(200)))
        #expect(await acceptanceWait { toasts.message != nil })
        #expect(toasts.message == "Added the first \(200) of \(350) songs to the queue")
        toasts.undo()
        #expect(player.removals == 200)
    }

    /// AC-21
    @Test func anAlbumWhoseSongsArriveDuringAnAdSaysItCouldNotBeAdded() async {
        let player = AcceptancePlayer()
        let toasts = ToastCenter()
        let model = await acceptanceModel(player: player, toasts: toasts, resolve: { _ in
            player.isAd = true
            return ["a", "b"]
        })
        model.enqueue(.album(Album(browseId: "MPREb1", title: "A", playTarget: WatchTarget(playlistId: "OLAK1"))), playNext: false)
        #expect(await acceptanceWait { toasts.message != nil })
        #expect(toasts.message == "Couldn't add to the queue")
        #expect(player.enqueued.isEmpty)
    }

    /// AC-15: the sign-out that failed had already cleared the toasts, and the action's own error must still show.
    @Test func a401ThatCouldNotEndTheSessionStillShowsTheActionsError() async {
        let toasts = ToastCenter()
        let loader = SidebarLoader(
            playlists: { [] }, create: { _ in "NEW" },
            edit: { _, _ in
                await toasts.reset()
                throw InnerTubeError.unauthorized
            },
            delete: { _ in }, removeFromLibrary: { _ in }, isOwned: { _ in false })
        let model = SidebarModel(loader: loader, isSignedIn: { true }, toasts: toasts)
        await model.add(videoIds: ["a"], to: "VLPL1")
        #expect(toasts.message != nil)
    }
}
