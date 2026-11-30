import AppKit
import AppSettings
import Catalog
import Foundation
import InnerTube
import Observation
import Playback
import SharedKernel

struct TrackDetails: Equatable {
    let videoId: VideoID
    let artists: [ItemRef]
    let album: ItemRef?
    let isVideo: Bool
    let lyricsBrowseId: String?
    let relatedBrowseId: String?
}

struct QueueChip: Equatable {
    let title: String
    let target: WatchTarget
    let isSelected: Bool
}

struct QueueInfo: Equatable {
    let playingFrom: String?
    let playlistId: String?
    let chips: [QueueChip]
}

struct QueueRef: Equatable {
    let artists: [ItemRef]
    let album: ItemRef?
}

private struct PendingQueueChange {
    let id: Int
    let isApplied: ([QueueEntry]) -> Bool
    let onApplied: @MainActor ([QueueEntry]) -> Void
}

@MainActor @Observable
final class NowPlayingModel {
    enum LikePrompt { case like, dislike }

    let player: any PlayerPort
    let playback: PlaybackService
    var details: TrackDetails?
    private(set) var detailsFailed = false
    var likePrompt: LikePrompt?
    var timeShowsRemaining = false
    private(set) var rowRatings: [VideoID: Rating] = [:]
    private(set) var queueInfo: QueueInfo?
    private(set) var queueRefs: [VideoID: QueueRef] = [:]

    @ObservationIgnored private let toasts: ToastCenter
    @ObservationIgnored private let signedIn: @MainActor () -> Bool
    @ObservationIgnored private let client: InnerTubeClient?
    @ObservationIgnored private let fetchNext: (@MainActor (WatchTarget) async throws -> WatchNext)?
    @ObservationIgnored private let rateVideo: @MainActor (String, Rating) async throws -> Void
    @ObservationIgnored private var pendingQueueChange: PendingQueueChange?
    @ObservationIgnored private var pendingQueueTask: Task<Void, Never>?
    @ObservationIgnored private var pendingQueueCounter = 0
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored private var detailsTask: Task<Void, Never>?
    @ObservationIgnored private var lastLoad: (key: String, at: ContinuousClock.Instant)?
    @ObservationIgnored private var ratingGeneration = 0
    @ObservationIgnored var albumChanged: (@MainActor (_ videoId: VideoID, _ album: String?) -> Void)?

    init(
        player: any PlayerPort, toasts: ToastCenter, preferences: Preferences = Preferences(),
        isSignedIn: @escaping @MainActor () -> Bool, client: InnerTubeClient?,
        resolveQueue: (@MainActor (WatchTarget) async throws -> [VideoID])? = nil,
        watchNext: (@MainActor (WatchTarget) async throws -> WatchNext)? = nil,
        rateVideo: (@MainActor (String, Rating) async throws -> Void)? = nil,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) {
        self.now = now
        var upNext = resolveQueue
        if upNext == nil, let client {
            upNext = { target in try await client.watchNext(target).queue.items.map(\.song.videoId) }
        }
        playback = PlaybackService(player: player, settings: preferences, catalog: client, upNext: upNext, now: now)
        playback.onCannotPlay = { [toasts] in toasts.show("Couldn't play this") }
        if let watchNext {
            fetchNext = watchNext
        } else if let client {
            fetchNext = { target in try await client.watchNext(target) }
        } else {
            fetchNext = nil
        }
        self.rateVideo = rateVideo ?? { [client] videoId, rating in
            try await client?.rate(videoId: videoId, rating)
        }
        self.player = player
        self.toasts = toasts
        signedIn = isSignedIn
        self.client = client
    }

    var isSignedIn: Bool { signedIn() }

    func run() async {
        playback.start()
        for await event in player.events() {
            playback.handle(event)
            handle(event)
        }
    }

    private func handle(_ event: PlaybackEvent) {
        switch event {
        case .songChanged(let song):
            // Loaded here rather than from a view, so Now Playing gets the album with every window closed (#82).
            detailsTask?.cancel()
            detailsTask = Task { [weak self] in await self?.loadDetails(for: song) }
        case .stopped:
            detailsTask?.cancel()
            detailsTask = nil
            details = nil
            detailsFailed = false
        case .queueChanged(let items):
            if let pending = pendingQueueChange, pending.isApplied(items) {
                clearPendingQueueChange()
                pending.onApplied(items)
            }
        case .error(.unavailable):
            toasts.show("This track is unavailable")
        default:
            break
        }
    }

    func resumeLastSession() { playback.resumeLastSession() }
    func openLink(_ target: WatchTarget) { playback.openLink(target) }
    /// Saves the position as it is now, for quitting.
    func savePosition() { playback.savePosition() }

    func togglePlay() { perform(.togglePlay) }
    func previous() { perform(.previous) }
    func next() { perform(.next) }
    func seek(to seconds: TimeInterval) { perform(.seek(to: seconds)) }
    func skip(by seconds: TimeInterval) { perform(.skip(by: seconds)) }

    func setVolume(_ level: Double) { playback.setVolume(level) }
    func adjustVolume(steps: Int) { playback.adjustVolume(steps: steps) }
    func toggleMute() { playback.toggleMute() }
    func cycleRepeat() { playback.cycleRepeat() }
    func toggleShuffle() { playback.toggleShuffle() }

    func toggleLike() { rate(.like, prompt: .like) }
    func toggleDislike() { rate(.dislike, prompt: .dislike) }

    private func rate(_ status: LikeStatus, prompt: LikePrompt) {
        guard isSignedIn else {
            likePrompt = prompt
            return
        }
        player.send(.setLike(player.like == status ? .indifferent : status))
    }

    func perform(_ command: PlayerCommand) { playback.perform(command) }

    func play(_ item: MusicItem) {
        switch item {
        case .track(let song):
            guard song.isAvailable else { return }
            // A row is a plain button, so a double-click would send the load twice.
            let key = song.videoId.rawValue + (song.playlistId?.rawValue ?? "")
            let instant = now()
            if let lastLoad, lastLoad.key == key, instant - lastLoad.at < .seconds(NSEvent.doubleClickInterval) { return }
            lastLoad = (key, instant)
            playback.play(song)
        case .album, .playlist, .artist, .link:
            playback.play(item)
        }
    }

    func startRadio(_ song: Track) { playback.startRadio(song) }
    func startRadio(_ item: MusicItem) { playback.startRadio(item) }
    func shuffle(_ item: MusicItem) { playback.shuffle(item) }
    func play(_ target: WatchTarget?) { playback.play(target) }

    /// The one row of `songs` that is playing: the queue position when it lines up with the list, else the first match.
    func currentRow(in songs: [Track]) -> Int? {
        guard let current = player.song else { return nil }
        if let position = player.queue.firstIndex(where: \.isCurrent), songs.indices.contains(position),
           songs[position].videoId == current.videoId {
            return position
        }
        return songs.firstIndex { $0.videoId == current.videoId }
    }

    func isPlaying(_ item: MusicItem) -> Bool {
        guard let current = player.song else { return false }
        switch item {
        case .track(let song): return current.videoId == song.videoId
        case .album(let album): return Self.matches(current.playlistId, album.playTarget)
        case .playlist(let playlist):
            return Self.matches(current.playlistId, playlist.playTarget ?? PlaybackService.target(ofPlaylist: playlist.browseId))
        case .artist, .link: return false
        }
    }

    func rate(videoId: VideoID, _ rating: Rating) {
        guard let client, signedIn() else { return }
        let previous = rowRatings[videoId]
        let captured = ratingGeneration
        rowRatings[videoId] = rating
        Task { [weak self] in
            do {
                try await client.rate(videoId: videoId.rawValue, rating)
            } catch {
                guard let self, ratingGeneration == captured else { return }
                rowRatings[videoId] = previous
                toasts.show("Couldn't update the rating")
            }
        }
    }

    func networkChanged(isOnline: Bool) { playback.networkChanged(isOnline: isOnline) }

    /// Called when the content identity changes: ratings, a pending collection play and the track to resume belong to
    /// the old account.
    func resetAccountState() {
        playback.resetSession()
        rowRatings = [:]
        queueInfo = nil
        queueRefs = [:]
        clearPendingQueueChange()
        ratingGeneration += 1
    }

    /// The mirrored queue as rows. A row's `playlistSetVideoId` is `q<index>`, so a repeated video still selects as one row.
    var queueSongs: [Track] {
        player.queue.enumerated().map { index, item in
            let ref = queueRefs[item.videoId]
            return Track(
                videoId: item.videoId, title: item.title, artists: ref?.artists ?? [ItemRef(name: item.artist, browseId: nil)],
                album: ref?.album, duration: .seconds(item.duration), thumbnailURL: item.artworkURL,
                playlistSetVideoId: Self.queueKey(index))
        }
    }

    static func queueKey(_ index: Int) -> String { "q\(index)" }
    static func queueIndex(of key: String) -> Int? { key.hasPrefix("q") ? Int(key.dropFirst()) : nil }

    func removeQueueItems(at indexes: [Int]) {
        if indexes.count == 1, let index = indexes.first { return removeQueueItem(at: index) }
        let queue = player.queue
        let valid = Set(indexes).filter { queue.indices.contains($0) && !queue[$0].isCurrent }.sorted(by: >)
        guard canEditQueue, !valid.isEmpty else { return }
        let before = queue.count
        expectQueueChange(isApplied: { $0.count == before - valid.count }) { [weak self] _ in
            self?.toasts.show("Removed \(valid.count) songs")
        }
        for index in valid { player.send(.removeQueueItem(index: index)) }
    }

    var canEditQueue: Bool { player.isReady && !player.isAd }

    func jump(to index: Int) {
        guard canEditQueue else { return }
        perform(.playQueueItem(index: index))
    }

    func enqueue(_ videoIds: [VideoID], playNext: Bool) {
        guard canEditQueue, !videoIds.isEmpty else { return }
        let before = player.queue.count
        let count = videoIds.count
        expectQueueChange(isApplied: { $0.count == before + count }) { [weak self] _ in
            self?.toasts.show(playNext ? "Playing next" : "Added to queue", undo: { self?.undoEnqueue(videoIds, playNext: playNext) })
        }
        perform(.enqueue(videoIds: videoIds, playNext: playNext))
    }

    func enqueue(_ item: MusicItem, playNext: Bool) {
        switch item {
        case .track(let song):
            guard song.isAvailable else { return }
            enqueue([song.videoId], playNext: playNext)
        case .album(let album):
            enqueueCollection(album.playTarget, playNext: playNext)
        case .playlist(let playlist):
            enqueueCollection(playlist.playTarget ?? PlaybackService.target(ofPlaylist: playlist.browseId), playNext: playNext)
        case .artist, .link:
            break
        }
    }

    // shortcut: only the first `next` page (about 25-50 ids) is queued; fetch every page to queue a whole playlist.
    func enqueue(_ drag: TrackDrag, playNext: Bool) {
        if !drag.videoIds.isEmpty {
            enqueue(drag.videoIds.compactMap(VideoID.init), playNext: playNext)
        } else if let id = drag.playlistId {
            enqueueCollection(WatchTarget(playlistId: PlaylistID(id)), playNext: playNext)
        }
    }

    private func enqueueCollection(_ target: WatchTarget?, playNext: Bool) {
        guard let target else {
            toasts.show("Couldn't add to the queue")
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let captured = ratingGeneration
            let ids = try? await playback.upNextIds(of: target)
            guard ratingGeneration == captured else { return }
            guard let ids, !ids.isEmpty else {
                toasts.show("Couldn't add to the queue")
                return
            }
            enqueue(Array(ids.prefix(PlaybackRules.maxEnqueueBatch)), playNext: playNext)
        }
    }

    private func undoEnqueue(_ videoIds: [VideoID], playNext: Bool) {
        let queue = player.queue
        let start: Int
        if playNext {
            guard let current = queue.firstIndex(where: \.isCurrent) else { return }
            start = current + 1
        } else {
            start = queue.count - videoIds.count
        }
        let range = start..<(start + videoIds.count)
        guard start >= 0, range.upperBound <= queue.count else { return }
        for index in range.reversed() where queue[index].videoId == videoIds[index - start] {
            player.send(.removeQueueItem(index: index))
        }
    }

    func removeQueueItem(at index: Int) {
        guard canEditQueue, player.queue.indices.contains(index), !player.queue[index].isCurrent else { return }
        let removed = player.queue[index]
        let before = player.queue.count
        expectQueueChange(isApplied: { $0.count == before - 1 }) { [weak self] _ in
            self?.toasts.show("Removed from queue", undo: { self?.undoRemove(removed.videoId, from: index) })
        }
        player.send(.removeQueueItem(index: index))
    }

    // The page has no insert-at-index, so Undo appends the track and moves it back once the append is confirmed.
    private func undoRemove(_ videoId: VideoID, from index: Int) {
        let before = player.queue.count
        expectQueueChange(isApplied: { $0.count == before + 1 && $0.last?.videoId == videoId }) { [weak self] items in
            guard index < items.count - 1 else { return }
            self?.player.send(.moveQueueItem(from: items.count - 1, to: index))
        }
        player.send(.enqueue(videoIds: [videoId], playNext: false))
    }

    func moveQueueItem(from: Int, to: Int) {
        let queue = player.queue
        guard canEditQueue, from != to, queue.indices.contains(from), queue.indices.contains(to) else { return }
        let moved = queue[from]
        expectQueueChange(isApplied: { $0.indices.contains(to) && $0[to].videoId == moved.videoId && $0 != queue }) { [weak self] _ in
            self?.toasts.show("Moved in queue", undo: { self?.player.send(.moveQueueItem(from: to, to: from)) })
        }
        player.send(.moveQueueItem(from: from, to: to))
    }

    func playNext(queueIndex index: Int) {
        let queue = player.queue
        guard let current = queue.firstIndex(where: \.isCurrent), index != current else { return }
        let target = index > current ? current + 1 : current
        guard target != index else { return }
        moveQueueItem(from: index, to: target)
    }

    func selectChip(_ chip: QueueChip) {
        guard canEditQueue, let videoId = player.song?.videoId else { return }
        perform(.load(videoId: videoId, playlistId: chip.target.playlistId))
    }

    private func expectQueueChange(
        isApplied: @escaping ([QueueEntry]) -> Bool, onApplied: @escaping @MainActor ([QueueEntry]) -> Void
    ) {
        clearPendingQueueChange()
        pendingQueueCounter += 1
        let id = pendingQueueCounter
        pendingQueueChange = PendingQueueChange(id: id, isApplied: isApplied, onApplied: onApplied)
        pendingQueueTask = Task { [weak self] in
            try? await Task.sleep(for: Motion.toastDuration)
            guard !Task.isCancelled, self?.pendingQueueChange?.id == id else { return }
            self?.pendingQueueChange = nil
        }
    }

    private func clearPendingQueueChange() {
        pendingQueueTask?.cancel()
        pendingQueueTask = nil
        pendingQueueChange = nil
    }

    /// Sequential on purpose: the service rate-limits bursts, and an identity change must stop the loop.
    /// The generation is captured before the ids resolve: paging a long playlist can outlive an account switch.
    func rateAll(_ rating: Rating, ids: @escaping @MainActor () async -> [VideoID]) {
        guard signedIn() else { return }
        let captured = ratingGeneration
        Task { [weak self] in
            let videoIds = await ids()
            guard self?.ratingGeneration == captured else { return }
            var done = 0
            for videoId in videoIds {
                guard let self, ratingGeneration == captured else { return }
                do {
                    try await rateVideo(videoId.rawValue, rating)
                    guard ratingGeneration == captured else { return }
                    rowRatings[videoId] = rating
                    done += 1
                } catch {
                    continue
                }
            }
            guard let self, ratingGeneration == captured else { return }
            let total = videoIds.count
            switch (rating, done == total) {
            case (.like, true): toasts.show("Liked \(done) songs")
            case (.like, false): toasts.show("Liked \(done) of \(total) songs")
            case (_, true): toasts.show("Disliked \(done) songs")
            case (_, false): toasts.show("Disliked \(done) of \(total) songs")
            }
        }
    }

    private static func matches(_ playlistId: PlaylistID?, _ target: WatchTarget?) -> Bool {
        guard let playlistId, let wanted = target?.playlistId else { return false }
        return playlistId == wanted
    }

    func loadDetails(for song: SongInfo) async {
        details = nil
        detailsFailed = false
        queueInfo = nil
        guard let fetchNext else { return }
        let target = WatchTarget(videoId: song.videoId, playlistId: song.playlistId)
        let next: WatchNext
        do {
            next = try await fetchNext(target)
        } catch {
            if !Task.isCancelled, player.song?.videoId == song.videoId { detailsFailed = true }
            return
        }
        guard !Task.isCancelled, player.song?.videoId == song.videoId else { return }
        guard let item = next.queue.items.first(where: { $0.song.videoId == song.videoId }) else {
            detailsFailed = true
            return
        }
        details = TrackDetails(
            videoId: song.videoId, artists: item.song.artists, album: item.song.album, isVideo: item.song.isVideo,
            lyricsBrowseId: next.lyricsBrowseId, relatedBrowseId: next.relatedBrowseId)
        albumChanged?(song.videoId, item.song.album?.name)
        queueInfo = QueueInfo(
            playingFrom: next.playingFrom, playlistId: next.playlistId,
            chips: next.chips.compactMap { chip in
                chip.watchTarget.map { QueueChip(title: chip.title, target: $0, isSelected: chip.isSelected) }
            })
        for entry in next.queue.items {
            queueRefs[entry.song.videoId] = QueueRef(artists: entry.song.artists, album: entry.song.album)
        }
    }
}
