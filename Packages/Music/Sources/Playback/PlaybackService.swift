import Catalog
import Foundation
import SharedKernel

/// Runs playback on top of the player: brings the last session back, keeps the user's volume, repeat and shuffle
/// across player reloads, skips unavailable tracks, and turns catalog items into something the player can load.
@MainActor
public final class PlaybackService {
    public let player: any PlayerPort
    /// Called when an item could not be turned into a track to play.
    public var onCannotPlay: (@MainActor () -> Void)?

    private let settings: any PlaybackSettings
    private let catalog: (any CatalogRepository)?
    private let upNext: (@MainActor (WatchTarget) async throws -> [VideoID])?
    private let now: @MainActor () -> ContinuousClock.Instant
    private var resumesOnReconnect = false
    private var lastRecoverAt: ContinuousClock.Instant?
    private var playTask: Task<Void, Never>?
    private var skip: (videoId: VideoID, task: Task<Void, Never>)?
    private var unavailableStreak = 0
    private var syncsRepeat = false
    private var syncsShuffle = false
    private var restoresVolume = false
    private var hasResumed = false
    private var pendingLink: WatchTarget?
    /// The position a resumed track is being brought back to; positions are not saved until the player reaches it.
    private var resumeTarget: LastPlayback?

    public init(
        player: any PlayerPort, settings: any PlaybackSettings, catalog: (any CatalogRepository)?,
        upNext: (@MainActor (WatchTarget) async throws -> [VideoID])?,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) {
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

    public func handle(_ event: PlaybackEvent) {
        switch event {
        case .ready:
            syncsRepeat = true
            syncsShuffle = true
            restoresVolume = false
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
            rememberTrack(song)
            if settings.isMuted { player.send(.mute) }
            unavailableStreak = 0
            if skip?.videoId != song.videoId { cancelSkip() }
        case .timeChanged(let elapsed):
            rememberPosition(elapsed, force: false)
        case .playbackChanged(let isPaused, let elapsed):
            if isPaused { rememberPosition(elapsed, force: true) }
        case .error(.unavailable(let videoId)):
            unavailableStreak += 1
            scheduleSkip(after: videoId)
        default:
            break
        }
    }

    public func perform(_ command: PlayerCommand) {
        cancelSkip()
        resumeTarget = nil
        player.send(command)
    }

    // MARK: Session

    /// Brings back the last session's track, paused where it was. Only the first player start of a launch does this.
    public func resumeLastSession() {
        guard !hasResumed else { return }
        hasResumed = true
        if let link = pendingLink {
            pendingLink = nil
            play(link)
            return
        }
        guard settings.resumeOnStart, player.song == nil, let last = settings.lastPlayback else { return }
        resumeTarget = last
        player.send(.resume(videoId: last.videoId, playlistId: last.playlistId, at: last.elapsed))
    }

    /// A link opened before the player has started would be dropped, so it waits and replaces the resume.
    public func openLink(_ target: WatchTarget) {
        if hasResumed { play(target) } else { pendingLink = target }
    }

    /// Saves the position as it is now, for quitting.
    public func savePosition() {
        rememberPosition(player.elapsed, force: true)
    }

    /// The track to resume and a pending collection play belong to the account that started them.
    public func resetSession() {
        settings.lastPlayback = nil
        playTask?.cancel()
        playTask = nil
        resumesOnReconnect = false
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
        perform(.load(videoId: track.videoId, playlistId: track.playlistId))
    }

    /// Albums and playlists; a track goes through `play(_: Track)`.
    public func play(_ item: MusicItem) {
        switch item {
        case .track(let track): play(track)
        case .album(let album): play(album.playTarget)
        case .playlist(let playlist): play(playlist.playTarget ?? Self.target(ofPlaylist: playlist.browseId))
        case .artist, .link: break
        }
    }

    // A playlist-only target has no first track yet; one `next` request finds it. The latest request wins.
    public func play(_ target: WatchTarget?) {
        playTask?.cancel()
        guard let target else {
            onCannotPlay?()
            return
        }
        if let videoId = target.videoId {
            perform(.load(videoId: videoId, playlistId: target.playlistId))
            return
        }
        playTask = Task { [weak self] in
            guard let self else { return }
            let first = try? await upNextIds(of: target).first
            guard !Task.isCancelled else { return }
            guard let first else {
                onCannotPlay?()
                return
            }
            perform(.load(videoId: first, playlistId: target.playlistId))
        }
    }

    // shortcut: RDAMVM{videoId} is the community-known radio id, unverified against a fixture; parse watchEndpoint params if radio starts fail.
    public func startRadio(_ track: Track) {
        guard track.isAvailable else { return }
        perform(.load(videoId: track.videoId, playlistId: track.playlistId ?? PlaylistID("RDAMVM" + track.videoId.rawValue)))
    }

    public func startRadio(_ item: MusicItem) {
        switch item {
        case .track(let track): startRadio(track)
        // shortcut: RDAMPL{playlistId} is the community-known playlist radio id, unverified against a fixture; fetch the page header's radio target if starts fail.
        case .album(let album): play(album.playTarget?.playlistId.map { WatchTarget(playlistId: PlaylistID("RDAMPL" + $0.rawValue)) })
        case .playlist(let playlist): play(WatchTarget(playlistId: PlaylistID("RDAMPL" + playlist.browseId.removingPrefix("VL"))))
        case .artist(let artist): playFetched(of: artist.browseId, item: item, radio: true)
        case .link: break
        }
    }

    /// A card has no shuffle target, so one page request finds the header's.
    public func shuffle(_ item: MusicItem) {
        switch item {
        case .track, .link: break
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
        playTask?.cancel()
        playTask = Task { [weak self] in
            guard let self, let catalog else { return }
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
            guard !Task.isCancelled else { return }
            play(resolved)
        }
    }
}

extension String {
    fileprivate func removingPrefix(_ prefix: String) -> String {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : self
    }
}
