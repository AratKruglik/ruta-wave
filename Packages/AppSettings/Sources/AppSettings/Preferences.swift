import Foundation
import Playback
import SharedKernel

/// UserDefaults is thread-safe but not `Sendable`; this struct only reads and writes it.
public struct Preferences: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var sidebarCollapsed: Bool {
        get { defaults.bool(forKey: Key.sidebarCollapsed) }
        nonmutating set { defaults.set(newValue, forKey: Key.sidebarCollapsed) }
    }

    /// 0…1.
    public var volume: Double {
        get { defaults.object(forKey: Key.volume) == nil ? 1 : min(max(defaults.double(forKey: Key.volume), 0), 1) }
        nonmutating set { defaults.set(min(max(newValue, 0), 1), forKey: Key.volume) }
    }

    public var isMuted: Bool {
        get { defaults.bool(forKey: Key.isMuted) }
        nonmutating set { defaults.set(newValue, forKey: Key.isMuted) }
    }

    /// `off`, `all` or `one`. AppSettings is a leaf package, so it cannot use the player's `RepeatMode`.
    public var repeatMode: String {
        get { defaults.string(forKey: Key.repeatMode).flatMap { Self.repeatModes.contains($0) ? $0 : nil } ?? "off" }
        nonmutating set { if Self.repeatModes.contains(newValue) { defaults.set(newValue, forKey: Key.repeatMode) } }
    }

    public var shuffle: Bool {
        get { defaults.bool(forKey: Key.shuffle) }
        nonmutating set { defaults.set(newValue, forKey: Key.shuffle) }
    }

    /// `nil` follows the system language. `AppleLanguages` is mirrored because macOS reads it at launch, and the merged
    /// global value cannot tell "system" from an explicit choice, so `appLanguage` stays the source of truth.
    public var appLanguage: String? {
        get { defaults.string(forKey: Key.appLanguage) }
        nonmutating set {
            if let newValue {
                defaults.set(newValue, forKey: Key.appLanguage)
                defaults.set([newValue], forKey: Key.appleLanguages)
            } else {
                defaults.removeObject(forKey: Key.appLanguage)
                defaults.removeObject(forKey: Key.appleLanguages)
            }
        }
    }

    /// An explicit chart country pick (ISO alpha-2 or `ZZ`); `nil` follows the system region. Anything but 1…8 uppercase ASCII letters is refused.
    public var chartCountry: String? {
        get { defaults.string(forKey: Key.chartCountry).flatMap(Self.isCountryCode) }
        nonmutating set {
            if let newValue {
                if Self.isCountryCode(newValue) != nil { defaults.set(newValue, forKey: Key.chartCountry) }
            } else {
                defaults.removeObject(forKey: Key.chartCountry)
            }
        }
    }

    /// The last Library section's browse id; anything but an `FEmusic_` id is refused.
    public var librarySection: String? {
        get { defaults.string(forKey: Key.librarySection).flatMap(Self.isLibrarySection) }
        nonmutating set {
            if let newValue {
                if Self.isLibrarySection(newValue) != nil { defaults.set(newValue, forKey: Key.librarySection) }
            } else {
                defaults.removeObject(forKey: Key.librarySection)
            }
        }
    }

    /// An opaque navigation snapshot, owned and validated by the app. Anything over `maxNavigationStateBytes` is removed.
    public var navigationState: Data? {
        get { defaults.data(forKey: Key.navigationState).flatMap { $0.count <= Self.maxNavigationStateBytes ? $0 : nil } }
        nonmutating set {
            if let newValue, newValue.count <= Self.maxNavigationStateBytes {
                defaults.set(newValue, forKey: Key.navigationState)
            } else {
                defaults.removeObject(forKey: Key.navigationState)
            }
        }
    }

    /// Tints the window with the playing track's artwork. On unless switched off.
    public var useArtworkColors: Bool {
        get { defaults.object(forKey: Key.useArtworkColors) == nil ? true : defaults.bool(forKey: Key.useArtworkColors) }
        nonmutating set { defaults.set(newValue, forKey: Key.useArtworkColors) }
    }

    /// Brings back the last track, paused where it was, at launch. On unless switched off.
    public var resumeOnStart: Bool {
        get { defaults.object(forKey: Key.resumeOnStart) == nil ? true : defaults.bool(forKey: Key.resumeOnStart) }
        nonmutating set { defaults.set(newValue, forKey: Key.resumeOnStart) }
    }

    /// The track that was playing when the app last ran. The playlist id can be the account's own (`LM`, a private `PL…`),
    /// so this is cleared whenever the signed-in account changes.
    public var lastPlayback: LastPlayback? {
        get {
            guard let videoId = defaults.string(forKey: Key.lastVideoId).flatMap(VideoID.init) else { return nil }
            let elapsed = defaults.double(forKey: Key.lastElapsed)
            return LastPlayback(
                videoId: videoId, playlistId: defaults.string(forKey: Key.lastPlaylistId).flatMap(PlaylistID.init),
                elapsed: elapsed.isFinite && elapsed > 0 ? elapsed : 0)
        }
        nonmutating set {
            guard let newValue else {
                for key in [Key.lastVideoId, Key.lastPlaylistId, Key.lastElapsed] { defaults.removeObject(forKey: key) }
                return
            }
            defaults.set(newValue.videoId.rawValue, forKey: Key.lastVideoId)
            if let playlistId = newValue.playlistId {
                defaults.set(playlistId.rawValue, forKey: Key.lastPlaylistId)
            } else {
                defaults.removeObject(forKey: Key.lastPlaylistId)
            }
            defaults.set(newValue.elapsed.isFinite ? max(newValue.elapsed, 0) : 0, forKey: Key.lastElapsed)
        }
    }

    /// The sidebar section the window opens on: `home`, `explore`, `library` or `podcasts`. `nil` (the default) reopens the last one.
    public var startingPage: String? {
        get { defaults.string(forKey: Key.startingPage).flatMap { Self.startingPages.contains($0) ? $0 : nil } }
        nonmutating set {
            if let newValue {
                if Self.startingPages.contains(newValue) { defaults.set(newValue, forKey: Key.startingPage) }
            } else {
                defaults.removeObject(forKey: Key.startingPage)
            }
        }
    }

    /// Keeps the main window above other apps' windows.
    public var alwaysOnTop: Bool {
        get { defaults.bool(forKey: Key.alwaysOnTop) }
        nonmutating set { defaults.set(newValue, forKey: Key.alwaysOnTop) }
    }

    /// Shows the dislike button in the player bar. On unless switched off.
    public var showDislikeButton: Bool {
        get { defaults.object(forKey: Key.showDislikeButton) == nil ? true : defaults.bool(forKey: Key.showDislikeButton) }
        nonmutating set { defaults.set(newValue, forKey: Key.showDislikeButton) }
    }

    /// Highlights the sung word in timed lyrics. Experimental, so off until switched on in Settings.
    public var karaokeEnabled: Bool {
        get { defaults.bool(forKey: Key.karaokeEnabled) }
        nonmutating set { defaults.set(newValue, forKey: Key.karaokeEnabled) }
    }

    /// Names the show instead of the channel owner as the artist of a podcast episode.
    public var usePodcastParticipantAsArtist: Bool {
        get { defaults.bool(forKey: Key.usePodcastParticipantAsArtist) }
        nonmutating set { defaults.set(newValue, forKey: Key.usePodcastParticipantAsArtist) }
    }

    /// Adds a status item to the menu bar. Off unless switched on.
    public var showMenuBarExtra: Bool {
        get { defaults.bool(forKey: Key.showMenuBarExtra) }
        nonmutating set {
            defaults.set(newValue, forKey: Key.showMenuBarExtra)
            if !newValue { defaults.removeObject(forKey: Key.hideDockIcon) }
        }
    }

    /// A left click on the menu bar item plays or pauses instead of opening the menu.
    public var menuBarClickTogglesPlay: Bool {
        get { defaults.bool(forKey: Key.menuBarClickTogglesPlay) }
        nonmutating set { defaults.set(newValue, forKey: Key.menuBarClickTogglesPlay) }
    }

    /// Needs the menu bar item, so the app can never end up with neither: the getter ignores a stored `true` without it.
    public var hideDockIcon: Bool {
        get { defaults.bool(forKey: Key.hideDockIcon) && showMenuBarExtra }
        nonmutating set { defaults.set(newValue, forKey: Key.hideDockIcon) }
    }

    /// `stable` or `beta`; anything else is refused. `nil` until the user picks one, so the app can default from its own version.
    public var updateChannel: String? {
        get { defaults.string(forKey: Key.updateChannel).flatMap { Self.updateChannels.contains($0) ? $0 : nil } }
        nonmutating set {
            if let newValue {
                if Self.updateChannels.contains(newValue) { defaults.set(newValue, forKey: Key.updateChannel) }
            } else {
                defaults.removeObject(forKey: Key.updateChannel)
            }
        }
    }

    /// Posts a notification for an update found while the app is in the background. On unless switched off.
    public var updateNotifications: Bool {
        get { defaults.object(forKey: Key.updateNotifications) == nil ? true : defaults.bool(forKey: Key.updateNotifications) }
        nonmutating set { defaults.set(newValue, forKey: Key.updateNotifications) }
    }

    /// Pauses playback while another app records from the microphone. On unless switched off.
    public var pauseDuringCalls: Bool {
        get { defaults.object(forKey: Key.pauseDuringCalls) == nil ? true : defaults.bool(forKey: Key.pauseDuringCalls) }
        nonmutating set { defaults.set(newValue, forKey: Key.pauseDuringCalls) }
    }

    /// Plays again once the call ends, if the pause was ours. On unless switched off.
    public var resumeAfterCall: Bool {
        get { defaults.object(forKey: Key.resumeAfterCall) == nil ? true : defaults.bool(forKey: Key.resumeAfterCall) }
        nonmutating set { defaults.set(newValue, forKey: Key.resumeAfterCall) }
    }

    /// Apps that never count as a call, by bundle id. Invalid ids and duplicates are dropped; order is kept.
    public var callExceptionBundleIds: [String] {
        get { Self.bundleIds(defaults.stringArray(forKey: Key.callExceptionBundleIds) ?? []) }
        nonmutating set { defaults.set(Self.bundleIds(newValue), forKey: Key.callExceptionBundleIds) }
    }

    /// 1…255 ASCII letters, digits, `.` and `-`, in at least two non-empty dot-separated parts.
    public static func isBundleId(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return (1...255).contains(value.utf8.count) && parts.count >= 2 && !parts.contains(where: \.isEmpty)
            && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
    }

    private static func bundleIds(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { isBundleId($0) && seen.insert($0).inserted }
    }

    public static let maxNavigationStateBytes = 64 * 1024
    public static let startingPages: [String] = ["home", "explore", "library", "podcasts"]

    /// A sort option's label (or a local id), never the opaque request params.
    public func librarySort(for section: String) -> String? {
        (defaults.dictionary(forKey: Key.librarySorts) as? [String: String])?[section]
    }

    public func setLibrarySort(_ sort: String?, for section: String) {
        guard Self.isLibrarySection(section) != nil else { return }
        var sorts = defaults.dictionary(forKey: Key.librarySorts) as? [String: String] ?? [:]
        sorts[section] = sort
        defaults.set(sorts, forKey: Key.librarySorts)
    }

    private static func isLibrarySection(_ value: String) -> String? {
        value.hasPrefix("FEmusic_") ? value : nil
    }

    private static func isCountryCode(_ value: String) -> String? {
        (1...8).contains(value.count) && value.allSatisfy { $0.isASCII && $0.isUppercase && $0.isLetter } ? value : nil
    }

    private static let repeatModes: Set<String> = ["off", "all", "one"]
    private static let updateChannels: Set<String> = ["stable", "beta"]

    private enum Key {
        static let sidebarCollapsed = "sidebarCollapsed"
        static let volume = "volume"
        static let isMuted = "isMuted"
        static let repeatMode = "repeatMode"
        static let shuffle = "shuffle"
        static let chartCountry = "chartCountry"
        static let librarySection = "librarySection"
        static let librarySorts = "librarySorts"
        static let appLanguage = "appLanguage"
        static let appleLanguages = "AppleLanguages"
        static let navigationState = "navigationState"
        static let useArtworkColors = "useArtworkColors"
        static let resumeOnStart = "resumeOnStart"
        static let lastVideoId = "lastVideoId"
        static let lastPlaylistId = "lastPlaylistId"
        static let lastElapsed = "lastElapsed"
        static let startingPage = "startingPage"
        static let alwaysOnTop = "alwaysOnTop"
        static let showDislikeButton = "showDislikeButton"
        static let karaokeEnabled = "karaokeEnabled"
        static let usePodcastParticipantAsArtist = "usePodcastParticipantAsArtist"
        static let showMenuBarExtra = "showMenuBarExtra"
        static let menuBarClickTogglesPlay = "menuBarClickTogglesPlay"
        static let hideDockIcon = "hideDockIcon"
        static let updateChannel = "updateChannel"
        static let updateNotifications = "updateNotifications"
        static let pauseDuringCalls = "pauseDuringCalls"
        static let resumeAfterCall = "resumeAfterCall"
        static let callExceptionBundleIds = "callExceptionBundleIds"
    }
}

extension Preferences: PlaybackSettings {
    public var playbackRepeat: RepeatMode {
        get {
            switch repeatMode {
            case "all": .all
            case "one": .one
            default: .off
            }
        }
        nonmutating set {
            switch newValue {
            case .off: repeatMode = "off"
            case .all: repeatMode = "all"
            case .one: repeatMode = "one"
            }
        }
    }
}
