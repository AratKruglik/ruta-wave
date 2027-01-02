import AppKit
import AppSettings
import Catalog
import Foundation
import Library
import Observation
import Playback
import SharedKernel

/// The adapter the player bar reads up-next details, catalog pages and ratings from.
typealias NowPlayingClient = CatalogRepository & UpNextRepository & LibraryEditing

struct TrackDetails: Equatable {
    let videoId: VideoID
    let artists: [ItemRef]
    let album: ItemRef?
    let isVideo: Bool
    var hasAudioVersion = false
    let lyricsBrowseId: String?
    let relatedBrowseId: String?
    var rating: Rating? = nil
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

@MainActor @Observable
final class NowPlayingModel {
    enum LikePrompt { case like, dislike }

    let player: any PlayerPort
    let playback: PlaybackService
    var details: TrackDetails?

    var currentDetails: TrackDetails? { details.flatMap { $0.videoId == player.song?.videoId ? $0 : nil } }
    var isLyricsUnavailable: Bool { currentDetails.map { $0.lyricsBrowseId == nil } ?? false }
    private(set) var detailsFailed = false
    var likePrompt: LikePrompt?
    var timeShowsRemaining = false
    let library: LibraryService
    private(set) var queueInfo: QueueInfo?
    private(set) var queueRefs: [VideoID: QueueRef] = [:]
    /// What a click asked to play, until the player reports a song or gives up, so the bar answers at once (#228).
    private(set) var pendingItem: MusicItem?
    /// A start is waiting for the player; `pendingItem` is nil when the request carried no title.
    private(set) var isStarting = false
    /// A call is holding the start back; mirrors the service, which is not observable.
    private(set) var isStartHeld = false
    /// The rating the clicked row showed, until the player reports its own for that track (#285).
    private(set) var startingRating: (videoId: VideoID, rating: Rating)?

    @ObservationIgnored private let toasts: ToastCenter
    @ObservationIgnored private let signedIn: @MainActor () -> Bool
    @ObservationIgnored private let client: (any NowPlayingClient)?
    @ObservationIgnored private let fetchNext: (@MainActor (WatchTarget) async throws -> WatchNext)?
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored private var detailsTask: Task<Void, Never>?
    @ObservationIgnored private var lastLoad: (key: String, at: ContinuousClock.Instant)?
    @ObservationIgnored private var pendingExpiry: Task<Void, Never>?
    @ObservationIgnored private let pendingTimeout: Duration
    @ObservationIgnored var albumChanged: (@MainActor (_ videoId: VideoID, _ album: String?) -> Void)?

    init(
        player: any PlayerPort, toasts: ToastCenter, preferences: Preferences = Preferences(),
        isSignedIn: @escaping @MainActor () -> Bool, client: (any NowPlayingClient)?,
        pageId: @escaping @MainActor () -> String? = { nil },
        resolveQueue: (@MainActor (WatchTarget) async throws -> [VideoID])? = nil,
        watchNext: (@MainActor (WatchTarget) async throws -> WatchNext)? = nil,
        rateVideo: (@MainActor (VideoID, Rating) async throws -> Void)? = nil,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        pendingTimeout: Duration = .seconds(20)
    ) {
        self.now = now
        self.pendingTimeout = pendingTimeout
        var upNext = resolveQueue
        if upNext == nil, let client {
            upNext = { target in try await client.watchNext(target).queue.items.map(\.song.videoId) }
        }
        playback = PlaybackService(
            player: player, settings: preferences, catalog: client, upNext: upNext, confirmationWindow: Motion.toastDuration, now: now)
        if let watchNext {
            fetchNext = watchNext
        } else if let client {
            fetchNext = { target in try await client.watchNext(target) }
        } else {
            fetchNext = nil
        }
        library = LibraryService(isSignedIn: isSignedIn, pageId: pageId, rate: rateVideo ?? { [client] videoId, rating in
            try await client?.rate(videoId: videoId, rating, pageId: pageId())
        })
        self.player = player
        self.toasts = toasts
        signedIn = isSignedIn
        self.client = client
        playback.onNotice = { [weak self] in self?.show($0) }
        playback.onLoad = { [weak self] in
            guard let self, isStarting, !isStartHeld else { return }
            startLimit()
        }
        playback.onStartHeldChanged = { [weak self] in self?.startHeldChanged($0) }
        library.onNotice = { [weak self] in self?.show($0) }
    }

    var isSignedIn: Bool { signedIn() }

    func run() async {
        playback.start()
        for await event in player.events() {
            playback.handle(event)
            handle(event)
            if isStarting, !playback.isStartWaiting { clearPending() }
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
            startingRating = nil
        case .adChanged(false) where isStarting && !isStartHeld:
            startLimit()
        case .error(.unavailable):
            toasts.show("This track is unavailable")
        default:
            break
        }
    }

    func resumeLastSession() { playback.resumeLastSession() }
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
    func playAudioVersion() { perform(.playAudioVersion) }

    func toggleLike() { rate(.like, prompt: .like) }
    func toggleDislike() { rate(.dislike, prompt: .dislike) }

    private func rate(_ target: Rating, prompt: LikePrompt) {
        guard isSignedIn else {
            likePrompt = prompt
            return
        }
        guard let videoId = player.song?.videoId else { return }
        library.rate(videoId: videoId, likeRating == target ? .indifferent : target)
    }

    func noteStartingRating(_ rating: Rating?, for videoId: VideoID) {
        startingRating = rating.map { (videoId, $0) }
    }

    /// The player's own status for the playing track: the `next` overlay, else the page's once details are in or failed.
    /// `nil` while `next` is pending.
    var playerRating: Rating? {
        if let rating = currentDetails?.rating { return rating }
        guard currentDetails != nil || detailsFailed else { return nil }
        return Rating(player.like)
    }

    /// What the bar shows for the playing track: a rating made this session, then the player's status, then the clicked row's.
    var likeRating: Rating {
        guard let videoId = player.song?.videoId else { return Rating(player.like) }
        let starting = startingRating.flatMap { $0.videoId == videoId ? $0.rating : nil }
        return rowRatings[videoId] ?? playerRating ?? starting ?? Rating(player.like)
    }

    func perform(_ command: PlayerCommand) {
        switch command {
        // Explicit: a toggle would cancel the held start, or pause a page that briefly started by itself.
        case .play where isStartHeld, .togglePlay where isStartHeld:
            playback.perform(.play)
        case .play where isStarting:
            break
        case .pause where isStarting, .togglePlay where isStarting:
            clearPending()
            playback.perform(.pause)
        case .play where playback.canStartWaitingTrack, .togglePlay where playback.canStartWaitingTrack:
            markPending(nil)
            // Explicit: a toggle would turn into Pause if the page had briefly started by itself.
            playback.perform(.play)
        default:
            playback.perform(command)
        }
    }

    func play(_ item: MusicItem) {
        switch item {
        case .track(let song):
            guard song.isAvailable else { return }
            let key = song.videoId.rawValue + (song.playlistId?.rawValue ?? "")
            guard !isRepeatedClick(key) else { return }
            markPending(item)
            playback.play(song)
        case .episode(let episode):
            guard episode.isAvailable else { return }
            let key = episode.videoId.rawValue
            guard !isRepeatedClick(key) else { return }
            markPending(item)
            playback.play(item)
        case .album, .playlist, .podcast:
            markPending(item)
            playback.play(item)
        case .artist, .link:
            playback.play(item)
        }
    }

    /// A row is a plain button, so a double-click would send the same request twice.
    private func isRepeatedClick(_ key: String) -> Bool {
        let instant = now()
        if let lastLoad, lastLoad.key == key, instant - lastLoad.at < .seconds(NSEvent.doubleClickInterval) { return true }
        lastLoad = (key, instant)
        return false
    }

    func startRadio(_ song: Track) {
        guard song.isAvailable, !isRepeatedClick("radio:" + song.videoId.rawValue) else { return }
        markPending(.track(song))
        playback.startRadio(song)
    }

    func startRadio(_ item: MusicItem) {
        switch item {
        case .track(let song): return startRadio(song)
        case .album, .playlist, .artist: markPending(item)
        case .link, .podcast, .episode: break
        }
        playback.startRadio(item)
    }

    func shuffle(_ item: MusicItem) {
        switch item {
        case .album, .playlist, .artist: markPending(item)
        case .track, .link, .podcast, .episode: break
        }
        playback.shuffle(item)
    }

    func isPending(_ item: MusicItem) -> Bool { !isStartHeld && pendingItem == item }

    var showsSpinner: Bool { !isStartHeld && (player.isBuffering || isStarting) }
    /// `isPaused` can still be the earlier track's just after a held load.
    var showsPlay: Bool { isStartHeld || player.isPaused }

    private func startHeldChanged(_ held: Bool) {
        guard held != isStartHeld else { return }
        isStartHeld = held
        if held {
            pendingExpiry?.cancel()
        } else if !playback.isStartWaiting {
            clearPending()
        } else if isStarting {
            startLimit()
        }
    }

    private func markPending(_ item: MusicItem?) {
        pendingItem = item
        isStarting = true
        startLimit()
    }

    private func startLimit() {
        pendingExpiry?.cancel()
        pendingExpiry = Task { [weak self, pendingTimeout] in
            // An ad reports no song, so time spent on one is not a failed start.
            repeat {
                try? await Task.sleep(for: pendingTimeout)
                guard !Task.isCancelled, self != nil else { return }
            } while self?.player.isAd == true
            guard let self else { return }
            clearPending()
            guard playback.startTimedOut() else { return }
            toasts.show("Playback didn't start. Try again")
        }
    }

    private func clearPending() {
        pendingExpiry?.cancel()
        pendingExpiry = nil
        pendingItem = nil
        isStarting = false
    }

    func play(_ target: WatchTarget?) {
        markPending(nil)
        playback.play(target)
    }

    /// The one row of `songs` that is playing: the queue position when it lines up with the list, else the first match.
    func currentRow(in songs: [Track]) -> Int? {
        guard let current = player.song else { return nil }
        if let position = player.queue.firstIndex(where: \.isCurrent), songs.indices.contains(position),
           songs[position].videoId == current.videoId {
            return position
        }
        return songs.firstIndex { $0.videoId == current.videoId }
    }

    /// Where ⌘J goes: the clicked item the bar already shows, else the playing one. Rows keep highlighting the playing one.
    var trackToReveal: VideoID? { clickedVideoId ?? player.song?.videoId }

    private var clickedVideoId: VideoID? {
        switch pendingItem {
        case .track(let song): song.videoId
        case .episode(let episode): episode.videoId
        default: nil
        }
    }

    /// As `trackToReveal`, but picks the clicked row among duplicates.
    func rowToReveal(in songs: [Track]) -> Int? {
        guard let clickedVideoId else { return currentRow(in: songs) }
        if case .track(let clicked) = pendingItem, let row = songs.firstIndex(where: { $0.rowKey == clicked.rowKey }) { return row }
        return songs.firstIndex { $0.videoId == clickedVideoId }
    }

    func rowToReveal(in episodes: [Episode]) -> Int? { episodes.firstIndex { $0.videoId == trackToReveal } }

    /// The page the queue plays from, when it has one: a playlist or an album's playlist. Radio and mixes have none.
    var sourceRoute: Route? { Self.sourceRoute(playlistId: queueInfo?.playlistId) }

    /// `sourceRoute` for ⌘J: until a clicked item starts, the queue is still the earlier track's.
    var sourceToReveal: Route? { clickedVideoId == nil ? sourceRoute : nil }

    static func sourceRoute(playlistId: String?) -> Route? {
        guard let id = playlistId, id.hasPrefix("PL") || id.hasPrefix("OLAK") else { return nil }
        return .playlist(browseId: "VL" + id)
    }

    func isPlaying(_ item: MusicItem) -> Bool {
        guard let current = player.song else { return false }
        switch item {
        case .track(let song): return current.videoId == song.videoId
        case .album(let album): return Self.matches(current.playlistId, album.playTarget)
        case .playlist(let playlist):
            return Self.matches(current.playlistId, playlist.playTarget ?? PlaybackService.target(ofPlaylist: playlist.browseId))
        case .episode(let episode): return current.videoId == episode.videoId
        case .artist, .link, .podcast: return false
        }
    }

    var rowRatings: [VideoID: Rating] { library.rowRatings }

    func rate(videoId: VideoID, _ rating: Rating) {
        guard client != nil else { return }
        library.rate(videoId: videoId, rating)
    }

    func networkChanged(isOnline: Bool) { playback.networkChanged(isOnline: isOnline) }

    /// Called when the content identity changes: ratings, a pending collection play and the track to resume belong to
    /// the old account.
    func resetAccountState() {
        clearPending()
        playback.resetSession()
        library.reset()
        queueInfo = nil
        queueRefs = [:]
        startingRating = nil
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

    func removeQueueItems(at indexes: [Int]) { playback.removeQueueItems(at: indexes) }
    var canEditQueue: Bool { playback.session.canEdit }
    func jump(to index: Int) {
        guard !isRepeatedClick("jump:\(index)") else { return }
        playback.jump(to: index)
    }
    func enqueue(_ videoIds: [VideoID], playNext: Bool) { playback.enqueue(videoIds, playNext: playNext) }
    func enqueue(_ item: MusicItem, playNext: Bool) { playback.enqueue(item, playNext: playNext) }

    /// One batch for the whole drop. False when the queue is locked or the drop holds nothing to queue.
    func enqueue(_ drags: [TrackDrag], playNext: Bool) -> Bool {
        guard canEditQueue else { return false }
        let ids = drags.flatMap(\.videoIds).compactMap(VideoID.init)
        let targets = drags.filter(\.videoIds.isEmpty).compactMap(\.playlistId).map { WatchTarget(playlistId: PlaylistID($0)) }
        if !targets.isEmpty {
            playback.enqueueCollection(targets, after: ids, playNext: playNext)
        } else if !ids.isEmpty {
            playback.enqueue(ids, playNext: playNext)
        } else {
            return false
        }
        return true
    }

    func removeQueueItem(at index: Int) { playback.removeQueueItem(at: index) }
    func moveQueueItem(from: Int, to: Int) { playback.moveQueueItem(from: from, to: to) }
    func playNext(queueIndex index: Int) { playback.playNext(queueIndex: index) }
    func selectChip(_ chip: QueueChip) {
        guard canEditQueue, player.song != nil else { return }
        playback.selectUpNext(chip.target)
        // The reload needs the waiting state, or a toggle meant as Pause would read as Play.
        markPending(nil)
    }

    private func show(_ notice: PlaybackNotice) {
        switch notice {
        case .cannotPlay:
            clearPending()
            toasts.show("Couldn't play this")
        case .cannotEnqueue: toasts.show("Couldn't add to the queue")
        case .enqueued(let playNext, let added, let total, let undo):
            let message: LocalizedStringResource = switch (playNext, added == total) {
            case (true, true): "Playing next"
            case (false, true): "Added to queue"
            case (true, false): "Playing the first \(added) of \(total) songs next"
            case (false, false): "Added the first \(added) of \(total) songs to the queue"
            }
            toasts.show(message, undoName: playNext ? "Play Next" : "Add to Queue", owner: self, undo: undo)
        case .removed(let count): toasts.show("Removed \(count) songs")
        case .removedOne(let undo): toasts.show("Removed from queue", undoName: "Remove from Queue", owner: self, undo: undo)
        case .moved(let undo): toasts.show("Moved in queue", undoName: "Move in Queue", owner: self, undo: undo)
        }
    }

    func rateAll(_ rating: Rating, list: @escaping @MainActor () async throws -> RateAllList) {
        library.rateAll(rating, list: list)
    }

    private func show(_ notice: LibraryNotice) {
        switch notice {
        case .ratingFailed: toasts.show("Couldn't update the rating")
        case .ratedAll(let rating, let done, let total, let shortfall):
            toasts.show(Self.ratedAllMessage(rating, done: done, total: total, shortfall: shortfall))
        }
    }

    // With an incomplete list `total` is only what was loaded, so those messages never say "of".
    private static func ratedAllMessage(
        _ rating: Rating, done: Int, total: Int, shortfall: RateAllShortfall?
    ) -> LocalizedStringResource {
        let liked = rating == .like
        return switch shortfall {
        case .rateLimited:
            liked ? "Liked \(done) of \(total) songs. YouTube Music is limiting requests, try again later"
                : "Disliked \(done) of \(total) songs. YouTube Music is limiting requests, try again later"
        case .rateLimitedIncompleteList:
            liked ? "Liked \(done) songs. YouTube Music is limiting requests, try again later"
                : "Disliked \(done) songs. YouTube Music is limiting requests, try again later"
        case .incompleteList:
            liked ? "Liked \(done) songs. The rest couldn't be loaded" : "Disliked \(done) songs. The rest couldn't be loaded"
        case nil where done == total:
            liked ? "Liked \(done) songs" : "Disliked \(done) songs"
        case nil:
            liked ? "Liked \(done) of \(total) songs" : "Disliked \(done) of \(total) songs"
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
        // An episode is dropped from Up next, so a video missing from the queue has no details rather than failed.
        // After a switch to the audio version the row still leads with the video.
        let item = next.queue.items.first { $0.song.videoId == song.videoId || $0.counterpart?.videoId == song.videoId }
        let versions = [item?.song, item?.counterpart].compactMap(\.self)
        let track = versions.first { $0.videoId == song.videoId }
        details = TrackDetails(
            videoId: song.videoId, artists: track?.artists ?? [], album: track?.album, isVideo: track?.isVideo ?? false,
            hasAudioVersion: track?.isVideo == true && versions.contains { !$0.isVideo },
            lyricsBrowseId: next.lyricsBrowseId, relatedBrowseId: next.relatedBrowseId,
            rating: next.ratedVideoId == song.videoId ? next.rating : nil)
        albumChanged?(song.videoId, track?.album?.name)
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

private extension Rating {
    init(_ status: LikeStatus) {
        switch status {
        case .like: self = .like
        case .dislike: self = .dislike
        case .indifferent: self = .indifferent
        }
    }
}
