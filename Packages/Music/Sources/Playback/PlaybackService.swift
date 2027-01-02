import Catalog
import Foundation
import OSLog
import SharedKernel

/// What the user should hear about. `undo` reverses the change it comes with.
public enum PlaybackNotice {
    case cannotPlay
    case cannotEnqueue
    /// `added` is smaller than `total` when the batch was over the request limit.
    case enqueued(playNext: Bool, added: Int, total: Int, undo: UndoStep)
    case removed(count: Int)
    case removedOne(undo: UndoStep)
    case moved(undo: UndoStep)
}

/// Runs playback on top of the player: brings the last session back, keeps the user's volume, repeat and shuffle
/// across player reloads, skips unavailable tracks, turns catalog items into something the player can load, and edits
/// the queue within the rules of `PlaybackSession`.
@MainActor
public final class PlaybackService {
    private static let log = Logger(subsystem: "dev.kruhlyk.rutawave", category: "playback")

    private struct PendingQueueChange {
        let id: Int
        let isApplied: ([QueueEntry]) -> Bool
        let onApplied: @MainActor ([QueueEntry]) -> Void
    }

    public let player: any PlayerPort
    public var onNotice: (@MainActor (PlaybackNotice) -> Void)?
    /// Tells whether something needs the call monitor's fallback poll: playback is running or starting, or a call's hold is on.
    public var onCallWatchChanged: (@MainActor (Bool) -> Void)?
    /// A track load was asked for, by the user or by the fetch that found it.
    public var onLoad: (@MainActor () -> Void)?
    /// Reports `isStartHeld` after each operation that can change it; repeats are possible.
    public var onStartHeldChanged: (@MainActor (Bool) -> Void)?

    private let settings: any PlaybackSettings
    private let catalog: (any CatalogRepository)?
    private let upNext: (@MainActor (WatchTarget) async throws -> [VideoID])?
    private let now: @MainActor () -> ContinuousClock.Instant
    /// How long a queue edit waits for the player to confirm it before its notice is dropped.
    private let confirmationWindow: Duration
    private let silentStartLimit: Duration
    private var silentStart: Task<Void, Never>?
    private var pendingQueueChange: PendingQueueChange?
    private var pendingQueueTask: Task<Void, Never>?
    private var pendingQueueCounter = 0
    /// Bumps on every account switch, so a collection resolved for the old account is not queued.
    private var generation = 0
    private var resumesOnReconnect = false
    private var lastRecoverAt: ContinuousClock.Instant?
    private var playTask: Task<Void, Never>?
    private var skip: (videoId: VideoID, task: Task<Void, Never>)?
    private var unavailableStreak = 0
    private var syncsRepeat = false
    private var syncsShuffle = false
    private var restoresVolume = false
    private var hasResumed = false
    /// The command given before the first player start: a `.load`, or `.play` for the restored track.
    private var earlyStart: PlayerCommand?
    /// The track the player was told to load and has not confirmed yet.
    private var loadingId: VideoID?
    /// Told to start, and no sound reported yet.
    private var awaitsSound = false
    /// A load cancelled or restored paused: finding it unavailable must not skip on into sound.
    private var silencedId: VideoID?
    private enum CallPause: Equatable {
        /// The call paused this playing track.
        case playing(VideoID)
        /// The call holds a start that was on its way.
        case start
    }

    /// Non-nil means the pause is ours and nothing since has been the user's doing.
    private var callPause: CallPause?
    /// A call started with the feature on; the page may start playing mid-call (a track loading) even if nothing played when it began.
    private var holdsForCall = false
    private var lastCallWatch = false
    /// The position a resumed track is being brought back to; positions are not saved until the player reaches it.
    private var resumeTarget: LastPlayback?

    public init(
        player: any PlayerPort, settings: any PlaybackSettings, catalog: (any CatalogRepository)?,
        upNext: (@MainActor (WatchTarget) async throws -> [VideoID])?,
        confirmationWindow: Duration = .seconds(4),
        silentStartLimit: Duration = .seconds(20),
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) {
        self.confirmationWindow = confirmationWindow
        self.silentStartLimit = silentStartLimit
        self.player = player
        self.settings = settings
        self.catalog = catalog
        self.upNext = upNext
        self.now = now
    }

    /// Call once before forwarding the player's events.
    public func start() {
        player.send(.setVolume(settings.volume))
    }

    /// A start was asked for and nothing has confirmed or dropped it.
    public var isStartWaiting: Bool { earlyStart != nil || playTask != nil || loadingId != nil }

    /// Whether Play now would start a track that is not up yet.
    public var canStartWaitingTrack: Bool {
        if waitsForFirstStart { return settings.resumeOnStart && settings.lastPlayback != nil }
        return (loadingId ?? silencedId) != nil && (player.song == nil || !player.isReady)
    }

    /// A call is holding back a start the user asked for.
    public var isStartHeld: Bool { callPause == .start }

    // A restored or cancelled load is silenced, so a call must not take it for a start.
    private var isStartOnItsWay: Bool {
        earlyStart != nil || playTask != nil || awaitsSound || (loadingId != nil && loadingId != silencedId)
    }

    // Not `hasResumed` alone: a player that is already up (UI-test fixtures) never has a session resumed.
    private var waitsForFirstStart: Bool { !hasResumed && !player.isReady }

    public func handle(_ event: PlaybackEvent) {
        switch event {
        case .ready:
            syncsRepeat = true
            syncsShuffle = true
            restoresVolume = false
            holdCallPause()
        case .repeatChanged(let reported) where syncsRepeat:
            syncsRepeat = false
            for _ in 0..<PlaybackRules.repeatSteps(from: reported, to: settings.playbackRepeat) { player.send(.cycleRepeat) }
        case .shuffleChanged(let reported) where syncsShuffle:
            syncsShuffle = false
            if reported != settings.shuffle { player.send(.toggleShuffle) }
        case .volumeChanged(_, let isMuted) where isMuted != settings.isMuted:
            player.send(settings.isMuted ? .mute : .unmute)
        case .volumeChanged(let level, isMuted: false) where restoresVolume:
            restoresVolume = false
            if level != settings.volume { player.send(.setVolume(settings.volume)) }
        case .songChanged(let song):
            loadingId = nil
            if awaitsSound { limitSilentStart() }
            if song.videoId != silencedId { silencedId = nil }
            rememberTrack(song)
            if settings.isMuted { player.send(.mute) }
            unavailableStreak = 0
            if skip?.videoId != song.videoId { cancelSkip() }
        case .timeChanged(let elapsed):
            // A track that follows a pre-roll ad may report no playing state of its own.
            if loadingId == nil, !player.isPaused, !player.isAd { awaitsSound = false }
            rememberPosition(elapsed, force: false)
        case .playbackChanged(let isPaused, let elapsed):
            if !isPaused, !player.isAd { awaitsSound = false }
            // Reloading the current track reports no new song.
            if !isPaused, player.song?.videoId == loadingId { loadingId = nil }
            if isPaused { rememberPosition(elapsed, force: true) } else { holdCallPause() }
        case .error(.unavailable(let videoId)):
            let wasHeld = isStartHeld
            loadingId = nil
            awaitsSound = false
            // The report may be about an older load while the held pick is still being fetched.
            if wasHeld, playTask == nil, earlyStart == nil { callPause = nil }
            unavailableStreak += 1
            // With the resume off the call may be over, and a skip would start music.
            if videoId != silencedId, !wasHeld { scheduleSkip(after: videoId) }
        case .queueChanged(let items):
            if let pending = pendingQueueChange, pending.isApplied(items) {
                clearPendingQueueChange()
                pending.onApplied(items)
            }
        default:
            break
        }
        // With the resume off, a held start that has landed is just a paused track.
        if isStartHeld, !holdsForCall, !isStartWaiting { callPause = nil }
        updateCallWatch()
    }

    public func perform(_ command: PlayerCommand) {
        switch command {
        case .next, .previous, .playQueueItem, .playAudioVersion:
            if !player.isReady { return }
        default: break
        }
        let wasHeld = isStartHeld
        cancelSkip()
        switch command {
        case .play, .pause, .togglePlay: break
        default: resumeTarget = nil
        }
        switch command {
        case .load: dropStart()
        case .pause:
            abandonStart()
            resumesOnReconnect = false
        default: break
        }
        switch command {
        case .play, .pause, .togglePlay, .next, .previous, .load, .resume, .playQueueItem, .playAudioVersion:
            if command == .pause || (command == .togglePlay && !wasHeld && !player.isPaused) { Self.log.notice("pause reason=command \(String(describing: command), privacy: .public)") }
            endCallHold()
        default: break
        }
        if wasHeld {
            switch command {
            case .play, .togglePlay:
                startHeld()
                updateCallWatch()
                return
            case .next, .previous, .playQueueItem, .playAudioVersion: startHeld()
            default: break
            }
        }
        if case .load = command {
            load(command)
            return
        }
        if waitsForFirstStart {
            switch command {
            case .play: rememberEarlyPlay()
            case .togglePlay:
                if earlyStart != nil || playTask != nil { dropStart() } else { rememberEarlyPlay() }
            case .pause: break
            default: player.send(command)
            }
        } else {
            send(command)
        }
        updateCallWatch()
    }

    /// The part of a load that is not the user acting, so a call's hold stays.
    private func load(_ command: PlayerCommand) {
        cancelSkip()
        resumeTarget = nil
        if waitsForFirstStart { earlyStart = command } else { send(command) }
        onLoad?()
        updateCallWatch()
    }

    private func endCallHold() {
        callPause = nil
        holdsForCall = false
    }

    private func startHeld() {
        callPause = nil
        // A start still being fetched or remembered plays when it lands; Play now would start the earlier track.
        if playTask == nil, earlyStart == nil {
            send(.play)
            // The song may be confirmed already; until it sounds, another call must hold it again.
            awaitsSound = true
            limitSilentStart()
        }
    }

    /// A start that stays silent this long is given up, so a later call cannot start it.
    private func limitSilentStart() {
        silentStart?.cancel()
        silentStart = Task { [weak self, silentStartLimit] in
            try? await Task.sleep(for: silentStartLimit)
            // A track still loading has the model's start limit.
            guard !Task.isCancelled, let self, loadingId == nil else { return }
            awaitsSound = false
            updateCallWatch()
        }
    }

    private func rememberEarlyPlay() {
        if earlyStart == nil, playTask == nil, canStartWaitingTrack { earlyStart = .play }
    }

    private func send(_ command: PlayerCommand) {
        switch command {
        case .load(let videoId, _):
            loadingId = videoId
            awaitsSound = !isStartHeld
            silencedId = nil
        case .resume(let videoId, _, _):
            loadingId = videoId
            awaitsSound = false
            silencedId = videoId
        case .play:
            // Asking again after a timeout waits, and can time out, like the first time.
            if canStartWaitingTrack { loadingId = loadingId ?? silencedId }
            silencedId = nil
            if loadingId != nil { awaitsSound = true }
        case .togglePlay where player.isPaused, .next, .previous, .playQueueItem, .playAudioVersion: silencedId = nil
        case .togglePlay: awaitsSound = false
        default: break
        }
        player.send(command)
        if case .load = command, isStartHeld { player.send(.pause) }
    }

    private func dropStart() {
        playTask?.cancel()
        playTask = nil
        earlyStart = nil
    }

    private func abandonStart() {
        dropStart()
        silencedId = loadingId ?? silencedId
        awaitsSound = false
    }

    /// The start took too long: whatever is still on its way must not sound later.
    /// Returns false when the page is already playing for the load, so nothing failed.
    @discardableResult
    public func startTimedOut() -> Bool {
        let fetching = playTask != nil
        if !fetching, loadingId != nil, !awaitsSound, !player.isPaused {
            loadingId = nil
            return false
        }
        Self.log.notice("start timed out fetching=\(fetching, privacy: .public)")
        abandonStart()
        loadingId = nil
        callPause = nil
        // A fetch paused any older load when it began, so the track still playing is left alone.
        if !fetching {
            // Not `perform`: this is not the user acting, so a call's hold stays.
            cancelSkip()
            resumesOnReconnect = false
            if !waitsForFirstStart { player.send(.pause) }
        }
        updateCallWatch()
        return true
    }

    /// Newest wins: the older fetch is dropped and the older load must not sound while the new one is fetched.
    private func beginFetch() {
        abandonStart()
        if loadingId != nil { player.send(.pause) }
    }

    // MARK: Calls

    public func callChanged(isInCall: Bool) {
        if isInCall {
            holdsForCall = settings.pauseDuringCalls
            if settings.pauseDuringCalls { pauseForCall() }
        } else {
            holdsForCall = false
            switch callPause {
            case .playing(let id):
                callPause = nil
                if settings.pauseDuringCalls, settings.resumeAfterCall, player.song?.videoId == id, player.isPaused {
                    Self.log.notice("resume reason=call-ended")
                    player.send(.play)
                }
            case .start:
                if settings.pauseDuringCalls, settings.resumeAfterCall {
                    Self.log.notice("resume reason=call-ended")
                    startHeld()
                } else if !isStartWaiting {
                    callPause = nil
                }
            case nil: break
            }
        }
        updateCallWatch()
    }

    private func pauseForCall() {
        if isStartOnItsWay {
            callPause = .start
            awaitsSound = false
        } else if let song = player.song, !player.isPaused {
            // A cancelled reload leaves the old playing state behind: pause, but do not resume it.
            if loadingId == nil { callPause = .playing(song.videoId) }
        } else {
            return
        }
        Self.log.notice("pause reason=call")
        if !waitsForFirstStart { player.send(.pause) }
    }

    /// The page can start playing by itself mid-call (a reload, a track loading); the pause is ours to keep.
    private func holdCallPause() {
        guard holdsForCall, settings.pauseDuringCalls else { return }
        Self.log.notice("pause reason=call-hold")
        player.send(.pause)
    }

    /// The pause stays; only the resume is dropped.
    public func cancelCallResume() {
        // No call-end signal follows once the feature is off, so a held start is dropped.
        if isStartHeld {
            abandonStart()
            loadingId = nil
        }
        callPause = nil
        // The monitor reports no call end once the feature is off; with only the exceptions changed the call may go on.
        if !settings.pauseDuringCalls { holdsForCall = false }
        updateCallWatch()
    }

    private func updateCallWatch() {
        onStartHeldChanged?(isStartHeld)
        let needed = (player.song != nil && !player.isPaused) || callPause != nil || holdsForCall || isStartOnItsWay
        guard needed != lastCallWatch else { return }
        lastCallWatch = needed
        onCallWatchChanged?(needed)
    }

    // MARK: Session

    /// Brings back the last session's track, paused where it was. Only the first player start of a launch does this.
    public func resumeLastSession() {
        guard !hasResumed else { return }
        hasResumed = true
        let early = earlyStart
        earlyStart = nil
        // Not `perform`: a call that began after the click keeps its hold.
        if let early, case .load = early {
            send(early)
            updateCallWatch()
            return
        }
        guard playTask == nil, settings.resumeOnStart, player.song == nil, let last = settings.lastPlayback else { return }
        resumeTarget = last
        send(.resume(videoId: last.videoId, playlistId: last.playlistId, at: last.elapsed))
        if early == .play, !isStartHeld { send(.play) }
        updateCallWatch()
    }

    /// Saves the position as it is now, for quitting.
    public func savePosition() {
        rememberPosition(player.elapsed, force: true)
    }

    /// The track to resume and a pending collection play belong to the account that started them.
    public func resetSession() {
        settings.lastPlayback = nil
        dropStart()
        loadingId = nil
        silencedId = nil
        awaitsSound = false
        // The held start belongs to the old account and has no song id to check it by.
        callPause = nil
        resumesOnReconnect = false
        clearPendingQueueChange()
        generation += 1
        updateCallWatch()
    }

    /// Playback that was running when the network dropped is reloaded where it was once the network is back.
    public func networkChanged(isOnline: Bool) {
        if !isOnline {
            resumesOnReconnect = player.song != nil && !player.isPaused
        } else if resumesOnReconnect {
            resumesOnReconnect = false
            let instant = now()
            guard !player.isPaused, lastRecoverAt.map({ instant - $0 >= .seconds(30) }) ?? true else { return }
            lastRecoverAt = instant
            player.send(.recover)
        }
    }

    private func rememberTrack(_ song: SongInfo) {
        if let resumeTarget, resumeTarget.videoId != song.videoId { self.resumeTarget = nil }
        let previous = settings.lastPlayback
        let elapsed = previous?.videoId == song.videoId ? previous?.elapsed ?? 0 : 0
        settings.lastPlayback = LastPlayback(videoId: song.videoId, playlistId: song.playlistId, elapsed: elapsed)
    }

    private func rememberPosition(_ elapsed: TimeInterval, force: Bool) {
        guard !player.isAd, elapsed.isFinite, let song = player.song, var last = settings.lastPlayback,
              last.videoId == song.videoId else { return }
        if let target = resumeTarget {
            // The page starts every load at 0 before the seek lands; saving that would lose the position.
            guard abs(elapsed - target.elapsed) < PlaybackRules.resumeTolerance else { return }
            resumeTarget = nil
        }
        guard force || abs(elapsed - last.elapsed) >= PlaybackRules.positionSaveInterval else { return }
        last.elapsed = elapsed
        settings.lastPlayback = last
    }

    // MARK: Unavailable tracks

    private func scheduleSkip(after videoId: VideoID) {
        cancelSkip()
        guard unavailableStreak < player.queue.count,
              PlaybackRules.shouldSkipUnavailable(queue: player.queue, repeatMode: player.repeatMode) else { return }
        let task = Task { [weak self] in
            try? await Task.sleep(for: PlaybackRules.unavailableSkipDelay)
            guard !Task.isCancelled, let self else { return }
            skip = nil
            // A skip scheduled before the call must not start music in it.
            guard !(holdsForCall && settings.pauseDuringCalls) else { return }
            player.send(.next)
        }
        skip = (videoId, task)
    }

    private func cancelSkip() {
        skip?.task.cancel()
        skip = nil
    }

    // MARK: Settings the user changes

    public func setVolume(_ level: Double) {
        if level > 0, player.isMuted {
            if player.isReady { settings.isMuted = false }
            player.send(.unmute)
        }
        player.send(.setVolume(level))
        if player.isReady { settings.volume = level }
    }

    public func adjustVolume(steps: Int) {
        setVolume(PlaybackRules.volume(player.volume, steppedBy: steps))
    }

    public func toggleMute() {
        if player.isMuted { restoresVolume = true }
        if player.isReady { settings.isMuted = !player.isMuted }
        player.send(.toggleMute)
    }

    public func cycleRepeat() {
        if player.isReady { settings.playbackRepeat = PlaybackRules.nextRepeat(player.repeatMode) }
        player.send(.cycleRepeat)
    }

    public func toggleShuffle() {
        if player.isReady { settings.shuffle = !player.isShuffled }
        player.send(.toggleShuffle)
    }

    // MARK: Starting playback

    public func play(_ track: Track) {
        guard track.isAvailable else { return }
        // A load without a playlist leaves Up next with one row: the rest stays in the page's hidden autoplay tail.
        perform(.load(videoId: track.videoId, playlistId: track.playlistId ?? Self.mix(of: track.videoId)))
    }

    /// Plays without a playlist, as the site's own episode row does.
    public func play(_ episode: Episode) {
        guard episode.isAvailable else { return }
        perform(.load(videoId: episode.videoId, playlistId: nil))
    }

    /// Albums and playlists; a track goes through `play(_: Track)`.
    public func play(_ item: MusicItem) {
        switch item {
        case .track(let track): play(track)
        case .episode(let episode): play(episode)
        case .podcast(let podcast): playLatest(of: podcast)
        case .album(let album): play(album.playTarget)
        case .playlist(let playlist): play(playlist.playTarget ?? Self.target(ofPlaylist: playlist.browseId))
        case .artist, .link: break
        }
    }

    // The show's playlist target cannot start it: the up-next request drops every episode row. One page request finds the first episode.
    private func playLatest(of podcast: Podcast) {
        endCallHold()
        defer { updateCallWatch() }
        beginFetch()
        guard let catalog else { return }
        playTask = Task { [weak self] in
            let page = try? await catalog.podcast(BrowseTarget(browseId: podcast.browseId))
            guard let self, !Task.isCancelled else { return }
            playTask = nil
            guard let episode = page?.episodes.items.first(where: \.isAvailable) else {
                fetchFailed()
                return
            }
            load(.load(videoId: episode.videoId, playlistId: nil))
        }
    }

    // A playlist-only target has no first track yet; one `next` request finds it. The latest request wins.
    public func play(_ target: WatchTarget?) {
        endCallHold()
        start(target)
    }

    // Also a fetch's second stage, which must not end a call's hold.
    private func start(_ target: WatchTarget?) {
        dropStart()
        // Runs after `playTask` is assigned, so the fetch counts as waiting.
        defer { updateCallWatch() }
        guard let target else {
            fetchFailed()
            return
        }
        if let videoId = target.videoId {
            load(.load(videoId: videoId, playlistId: target.playlistId))
            return
        }
        beginFetch()
        playTask = Task { [weak self] in
            guard let self else { return }
            let first = try? await upNextIds(of: target).first
            guard !Task.isCancelled else { return }
            playTask = nil
            guard let first else {
                fetchFailed()
                return
            }
            load(.load(videoId: first, playlistId: target.playlistId))
        }
    }

    private func fetchFailed() {
        callPause = nil
        onNotice?(.cannotPlay)
        updateCallWatch()
    }

    public func startRadio(_ track: Track) {
        guard track.isAvailable else { return }
        perform(.load(videoId: track.videoId, playlistId: Self.mix(of: track.videoId)))
    }

    // shortcut: RDAMVM{videoId} is the community-known mix id, seen working live but in no fixture; parse watchEndpoint params if it fails.
    private static func mix(of videoId: VideoID) -> PlaylistID? {
        PlaylistID("RDAMVM" + videoId.rawValue)
    }

    public func startRadio(_ item: MusicItem) {
        switch item {
        case .track(let track): startRadio(track)
        // shortcut: RDAMPL{playlistId} is the community-known playlist radio id, unverified against a fixture; fetch the page header's radio target if starts fail.
        case .album(let album): play(album.playTarget?.playlistId.map { WatchTarget(playlistId: PlaylistID("RDAMPL" + $0.rawValue)) })
        case .playlist(let playlist): play(WatchTarget(playlistId: PlaylistID("RDAMPL" + playlist.browseId.removingPrefix("VL"))))
        case .artist(let artist): playFetched(of: artist.browseId, item: item, radio: true)
        case .link, .podcast, .episode: break
        }
    }

    /// A card has no shuffle target, so one page request finds the header's.
    public func shuffle(_ item: MusicItem) {
        switch item {
        case .track, .link, .podcast, .episode: break
        case .album(let album): playFetched(of: album.browseId, item: item, radio: false)
        case .playlist(let playlist): playFetched(of: playlist.browseId, item: item, radio: false)
        case .artist(let artist): playFetched(of: artist.browseId, item: item, radio: false)
        }
    }

    /// The video ids the player would queue for `target`, first page only.
    public func upNextIds(of target: WatchTarget) async throws -> [VideoID] {
        try await upNext?(target) ?? []
    }

    /// A playlist card without its own play target plays the playlist itself.
    public static func target(ofPlaylist browseId: String) -> WatchTarget {
        WatchTarget(playlistId: PlaylistID(browseId.removingPrefix("VL")))
    }

    private func playFetched(of browseId: String, item: MusicItem, radio: Bool) {
        endCallHold()
        defer { updateCallWatch() }
        beginFetch()
        guard let catalog else { return }
        playTask = Task { [weak self] in
            let target = BrowseTarget(browseId: browseId)
            let resolved: WatchTarget?
            switch item {
            case .artist:
                let page = try? await catalog.artist(target)
                resolved = radio ? page?.radio : page?.shuffle
            case .album:
                let header = try? await catalog.album(target).header
                resolved = radio ? header?.radio : header?.shuffle ?? header?.play
            default:
                let header = try? await catalog.playlist(target).header
                resolved = radio ? header?.radio : header?.shuffle ?? header?.play
            }
            guard let self, !Task.isCancelled else { return }
            playTask = nil
            start(resolved)
        }
    }

    // MARK: Queue

    public var session: PlaybackSession { PlaybackSession(player) }

    public func jump(to index: Int) {
        guard session.canEdit else { return }
        perform(.playQueueItem(index: index))
    }

    public func enqueue(_ videoIds: [VideoID], playNext: Bool) {
        guard !videoIds.isEmpty else { return }
        let total = videoIds.count
        guard let videoIds = session.enqueueable(videoIds) else {
            onNotice?(.cannotEnqueue)
            return
        }
        let before = player.queue.count
        expectQueueChange(isApplied: { $0.count == before + videoIds.count }) { [weak self] _ in
            guard let self else { return }
            onNotice?(.enqueued(
                playNext: playNext, added: videoIds.count, total: total, undo: enqueueStep(videoIds, playNext: playNext)))
        }
        perform(.enqueue(videoIds: videoIds, playNext: playNext))
    }

    public func enqueue(_ item: MusicItem, playNext: Bool) {
        switch item {
        case .track(let track):
            guard track.isAvailable else { return }
            enqueue([track.videoId], playNext: playNext)
        case .album(let album):
            enqueueCollection(album.playTarget, playNext: playNext)
        case .playlist(let playlist):
            enqueueCollection(playlist.playTarget ?? Self.target(ofPlaylist: playlist.browseId), playNext: playNext)
        case .artist, .link, .podcast, .episode:
            break
        }
    }

    // shortcut: only the first `next` page (about 25-50 ids) is queued; fetch every page to queue a whole playlist.
    /// Queues `ids` and then each collection's songs as one batch, so there is one notice and one Undo.
    public func enqueueCollection(_ targets: [WatchTarget], after ids: [VideoID] = [], playNext: Bool) {
        Task { [weak self] in
            guard let self else { return }
            let captured = generation
            var batch = ids
            do {
                for target in targets {
                    let resolved = try await upNextIds(of: target)
                    guard generation == captured else { return }
                    batch += resolved
                }
            } catch {
                guard generation == captured, error.remoteFailure != .sessionEnded else { return }
                onNotice?(.cannotEnqueue)
                return
            }
            guard !batch.isEmpty else {
                onNotice?(.cannotEnqueue)
                return
            }
            enqueue(batch, playNext: playNext)
        }
    }

    private func enqueueCollection(_ target: WatchTarget?, playNext: Bool) {
        guard let target else {
            onNotice?(.cannotEnqueue)
            return
        }
        enqueueCollection([target], playNext: playNext)
    }

    public func removeQueueItems(at indexes: [Int]) {
        if indexes.count == 1, let index = indexes.first { return removeQueueItem(at: index) }
        let removals = session.removals(indexes)
        guard !removals.isEmpty else { return }
        let before = player.queue.count
        expectQueueChange(isApplied: { $0.count == before - removals.count }) { [weak self] _ in
            self?.onNotice?(.removed(count: removals.count))
        }
        for index in removals { player.send(.removeQueueItem(index: index)) }
    }

    public func removeQueueItem(at index: Int) {
        guard session.canRemove(index) else { return }
        let removed = player.queue[index]
        let before = player.queue.count
        expectQueueChange(isApplied: { $0.count == before - 1 }) { [weak self] _ in
            guard let self else { return }
            onNotice?(.removedOne(undo: removeStep(removed.videoId, at: index)))
        }
        player.send(.removeQueueItem(index: index))
    }

    public func moveQueueItem(from: Int, to: Int) {
        let queue = player.queue
        guard session.canMove(from: from, to: to) else { return }
        let moved = queue[from]
        expectQueueChange(isApplied: { $0.indices.contains(to) && $0[to].videoId == moved.videoId && $0 != queue }) { [weak self] _ in
            guard let self else { return }
            onNotice?(.moved(undo: moveStep(from: to, to: from, videoId: moved.videoId)))
        }
        player.send(.moveQueueItem(from: from, to: to))
    }

    public func playNext(queueIndex index: Int) {
        guard let destination = session.playNextDestination(of: index) else { return }
        moveQueueItem(from: index, to: destination)
    }

    /// Restarts the playing track with another radio filter.
    public func selectUpNext(_ target: WatchTarget) {
        guard session.canEdit, let videoId = player.song?.videoId else { return }
        perform(.load(videoId: videoId, playlistId: target.playlistId))
    }

    private func enqueueStep(_ videoIds: [VideoID], playNext: Bool) -> UndoStep {
        UndoStep { [weak self] in
            guard let self else { return nil }
            let rows = session.rowsAdded(videoIds, playNext: playNext)
            guard !rows.isEmpty else { return nil }
            for index in rows { player.send(.removeQueueItem(index: index)) }
            return UndoStep { [weak self] in
                guard let self, let videoIds = session.enqueueable(videoIds) else { return nil }
                perform(.enqueue(videoIds: videoIds, playNext: playNext))
                return enqueueStep(videoIds, playNext: playNext)
            }
        }
    }

    // The page has no insert-at-index, so Undo appends the track and moves it back once the append is confirmed.
    private func removeStep(_ videoId: VideoID, at index: Int) -> UndoStep {
        UndoStep { [weak self] in
            guard let self else { return nil }
            let before = player.queue.count
            expectQueueChange(isApplied: { $0.count == before + 1 && $0.last?.videoId == videoId }) { [weak self] items in
                guard index < items.count - 1 else { return }
                self?.player.send(.moveQueueItem(from: items.count - 1, to: index))
            }
            player.send(.enqueue(videoIds: [videoId], playNext: false))
            return UndoStep { [weak self] in
                guard let self, session.canRemove(index), player.queue[index].videoId == videoId else { return nil }
                player.send(.removeQueueItem(index: index))
                return removeStep(videoId, at: index)
            }
        }
    }

    private func moveStep(from: Int, to: Int, videoId: VideoID) -> UndoStep {
        UndoStep { [weak self] in
            guard let self, session.canMove(from: from, to: to), player.queue[from].videoId == videoId else { return nil }
            player.send(.moveQueueItem(from: from, to: to))
            return moveStep(from: to, to: from, videoId: videoId)
        }
    }

    // shortcut: one pending confirmation at a time, so a second queue Undo within the window can leave a restored row at the end; keep a list keyed by id if that matters.
    private func expectQueueChange(
        isApplied: @escaping ([QueueEntry]) -> Bool, onApplied: @escaping @MainActor ([QueueEntry]) -> Void
    ) {
        clearPendingQueueChange()
        pendingQueueCounter += 1
        let id = pendingQueueCounter
        pendingQueueChange = PendingQueueChange(id: id, isApplied: isApplied, onApplied: onApplied)
        pendingQueueTask = Task { [weak self, confirmationWindow] in
            try? await Task.sleep(for: confirmationWindow)
            guard !Task.isCancelled, self?.pendingQueueChange?.id == id else { return }
            self?.pendingQueueChange = nil
        }
    }

    private func clearPendingQueueChange() {
        pendingQueueTask?.cancel()
        pendingQueueTask = nil
        pendingQueueChange = nil
    }
}

extension String {
    fileprivate func removingPrefix(_ prefix: String) -> String {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : self
    }
}
