import Catalog
import Foundation
import Observation
import SharedKernel

/// What a `rutawave://` or `https://music.youtube.com/…` link asks for. Links are untrusted input, so anything
/// that is not a known path, or fails an ID check, is `nil`.
enum MusicLink: Equatable {
    case section(SidebarSection)
    case route(Route)
    case play(WatchTarget)
    case openInBrowser(URL)

    private static let webHost = "music.youtube.com"
    private static let maxQueryLength = 200
    private static let youTubeVideoIdLength = 11

    init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let segments = Self.segments(of: parts) else { return nil }
        // Form encoding: a literal `+` is a space, while `%2B` stays a plus, so decode from the encoded items.
        let query = Dictionary(
            (parts.percentEncodedQueryItems ?? []).compactMap { item -> (String, String)? in
                guard let name = item.name.removingPercentEncoding,
                      let value = (item.value ?? "").replacingOccurrences(of: "+", with: " ").removingPercentEncoding
                else { return nil }
                return (name, value)
            }, uniquingKeysWith: { first, _ in first })
        guard let link = Self.link(segments: segments, query: query) else { return nil }
        self = link
    }

    static func webloc(_ data: Data) -> URL? {
        let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return ((plist as? [String: Any])?["URL"] as? String).flatMap(URL.init(string:))
    }

    private static func segments(of parts: URLComponents) -> [String]? {
        let scheme = parts.scheme?.lowercased()
        var raw = parts.percentEncodedPath.split(separator: "/").map(String.init)
        switch scheme {
        case "https":
            guard parts.host?.lowercased() == webHost else { return nil }
        case "rutawave":
            if let host = parts.percentEncodedHost, !host.isEmpty { raw.insert(host, at: 0) }
        default:
            return nil
        }
        let decoded = raw.compactMap(\.removingPercentEncoding)
        return decoded.count == raw.count ? decoded : nil
    }

    private static func link(segments: [String], query: [String: String]) -> MusicLink? {
        guard let head = segments.first else { return .section(.home) }
        switch (head, segments.count) {
        case ("explore", 1): return .section(.explore)
        case ("library", 1): return .section(.library)
        case ("history", 1): return .route(.history)
        case ("new_releases", 1): return .route(.explore(.newReleases))
        case ("charts", 1): return .route(.explore(.charts))
        case ("moods_and_genres", 1): return .route(.explore(.moods))
        case ("watch", 1): return watch(query)
        case ("playlist", 1): return playlist(query["list"])
        case ("browse", 2): return BrowseID(segments[1]).flatMap { browse($0.rawValue) }
        case ("channel", 2): return ChannelID(segments[1]).flatMap { $0.rawValue.hasPrefix("UC") ? .route(.artist(channelId: $0.rawValue)) : nil }
        case ("podcast", 2): return BrowseID(segments[1]).flatMap { podcast($0.rawValue) }
        case ("search", 1): return search(query["q"])
        default: return nil
        }
    }

    private static func watch(_ query: [String: String]) -> MusicLink? {
        guard let videoId = query["v"].flatMap(VideoID.init) else { return nil }
        let playlistId = query["list"].flatMap(PlaylistID.init)
        if query["list"] != nil, playlistId == nil { return nil }
        return .play(WatchTarget(videoId: videoId, playlistId: playlistId))
    }

    private static func playlist(_ list: String?) -> MusicLink? {
        guard let id = list.flatMap(PlaylistID.init) else { return nil }
        if "VL" + id.rawValue == BrowseTarget.episodesForLater.browseId { return .section(.podcasts) }
        return id.rawValue.hasPrefix("RD") ? .play(WatchTarget(playlistId: id)) : .route(.playlist(browseId: "VL" + id.rawValue))
    }

    private static func browse(_ id: String) -> MusicLink? {
        if let videoId = Episode.videoId(fromBrowseId: id), videoId.rawValue.count == Self.youTubeVideoIdLength { return .play(WatchTarget(videoId: videoId)) }
        if id.hasPrefix("MPED") { return nil }
        if id == BrowseTarget.episodesForLater.browseId || id == BrowseTarget.libraryPodcasts.browseId
            || id == BrowseTarget.podcastChannels.browseId { return .section(.podcasts) }
        let route = Route(target: BrowseTarget(browseId: id))
        if case .more = route { return nil }
        return .route(route)
    }

    /// The `podcast/<id>` shape is unverified: a show, its `PL…` playlist id or an episode's video id; anything else opens in the browser.
    private static func podcast(_ id: String) -> MusicLink? {
        if id.hasPrefix("MPSP") { return .route(.podcast(browseId: id)) }
        if id.hasPrefix("PL") { return BrowseID("MPSP" + id).map { .route(.podcast(browseId: $0.rawValue)) } ?? webURL("podcast/" + id).map(MusicLink.openInBrowser) }
        if id.count == Self.youTubeVideoIdLength, let videoId = VideoID(id) { return .play(WatchTarget(videoId: videoId)) }
        return webURL("podcast/" + id).map(MusicLink.openInBrowser)
    }

    private static func search(_ text: String?) -> MusicLink? {
        // Format scalars (bidi overrides, zero-width) can disguise a query; scalar count bounds combining-mark runs.
        let stripped = (text ?? "").unicodeScalars.filter { ![.control, .format].contains($0.properties.generalCategory) }
        let cleaned = String(String.UnicodeScalarView(stripped)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...maxQueryLength).contains(cleaned.unicodeScalars.count) else { return nil }
        return .route(.search(query: cleaned, filter: nil))
    }

    private static func webURL(_ path: String) -> URL? {
        URL(string: "https://\(webHost)/\(path)")
    }
}

/// Carries a navigation link from the app delegate to the main window, which may not exist yet.
@MainActor @Observable
final class LinkInbox {
    var pending: MusicLink?
}
