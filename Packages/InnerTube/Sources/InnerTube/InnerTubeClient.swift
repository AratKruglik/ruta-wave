import Foundation
import Lyrics
import SharedKernel
import Catalog
import Library
import Playback
import Auth

public enum InnerTubeError: Error, Sendable, Equatable {
    case missingSAPISID
    case unauthorized
    /// A 401 that ended the session it was sent with.
    case sessionEnded
    case network(URLError.Code)
    case httpStatus(Int)
    case unexpectedResponse
    /// A private, deleted or non-existent playlist, album or artist: the server answers 200 without `contents`.
    case notAvailable
    /// A mutation was called as a guest. No request was sent.
    case signInRequired
    /// A mutation argument failed client-side validation. No request was sent.
    case invalidArgument
    /// The session now acts as another channel or profile than the caller's data belongs to. No request was sent.
    case identityChanged
}

extension InnerTubeError {
    var isTransient: Bool {
        switch self {
        case .network: true
        case .httpStatus(let status): (500...599).contains(status)
        default: false
        }
    }
}

extension InnerTubeError: ClassifiedFailure {
    public var remoteFailure: RemoteFailure {
        switch self {
        case .notAvailable: .notAvailable
        case .unauthorized: .unauthorized
        case .sessionEnded: .sessionEnded
        case .httpStatus(429): .rateLimited
        case .unexpectedResponse: .unreadableResponse
        case .network: .transient
        case .httpStatus(let status) where status >= 500: .transient
        default: .failed
        }
    }
}

private struct NoSession: SessionProvider {
    func currentCredentials() async -> Credentials? { nil }
    func expireSession(cookies: [HTTPCookie]) async -> Bool { false }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

public actor InnerTubeClient {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let maxAttempts = 3

    private let session: any SessionProvider
    private let transport: Transport
    private let retryDelay: Duration

    public init(session: any SessionProvider) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let urlSession = URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
        self.init(session: session, transport: { try await urlSession.data(for: $0) }, retryDelay: .milliseconds(500))
    }

    /// For calls that never read the session: `refreshClientVersion`, `connectAsGuest`, `accountMenu(cookies:pageId:)`, `accountSwitcher(cookies:)` and `timedLyrics`.
    public static func sessionless() -> InnerTubeClient {
        InnerTubeClient(session: NoSession())
    }

    init(session: any SessionProvider, transport: @escaping Transport, retryDelay: Duration) {
        self.session = session
        self.transport = transport
        self.retryDelay = retryDelay
    }

    public func refreshClientVersion() async {
        guard let data = try? await data(for: InnerTubeRequest.makePage()) else { return }
        ClientVersion.shared.accept(ClientVersion.extract(fromPage: String(decoding: data, as: UTF8.self)))
    }

    public func accountMenu(cookies: [HTTPCookie], pageId: String?) async throws -> AccountInfo {
        try AccountInfo(accountMenu: await post("account/account_menu", cookies: cookies, pageId: pageId))
    }

    /// The personal profile and the brand accounts (channels) of the signed-in Google account.
    public func accountSwitcher(cookies: [HTTPCookie]) async throws -> AccountSwitcher {
        let request = try InnerTubeRequest.makeGet(path: "/getAccountSwitcherEndpoint", cookies: cookies, now: Date())
        return AccountSwitcher(accountSwitcher: try await send(request))
    }

    public func connectAsGuest() async throws {
        let json = try await postGuest("browse", body: ["browseId": "FEmusic_home"])
        guard GuestVisitor.validated(json["responseContext"]?["visitorData"]?.string) != nil else {
            throw InnerTubeError.unexpectedResponse
        }
    }

    public func home(params: String? = nil) async throws -> BrowsePage {
        try await browse(BrowseTarget(browseId: BrowseTarget.home.browseId, params: params))
    }

    /// Not for entity pages: `MPREb_…` goes to `album(_:)`, `UC…` without params to `artist(_:)` and every `VL…` target to `playlist(_:)`.
    /// Artist "Show all" (`MPAD…`, `UC…` with params), the Related page and other section lists parse here.
    public func browse(_ target: BrowseTarget) async throws -> BrowsePage {
        let credentials = await session.currentCredentials()
        var body: [String: any Sendable] = ["browseId": target.browseId]
        body["params"] = target.params
        return try BrowsePage(browse: await fetch("browse", body: body, credentials: credentials))
    }

    /// A guest continuation works only while the guest visitor is unchanged; after `resetGuestVisitor()` restart from page 1.
    public func browseContinuation(_ token: String) async throws -> Page<Shelf> {
        let credentials = await session.currentCredentials()
        return try BrowsePage(browse: await fetch("browse", body: ["continuation": token], credentials: credentials)).shelves
    }

    /// `MPREb_…`, with the optional `params` of an "Other versions" card.
    public func album(_ target: BrowseTarget) async throws -> AlbumPage {
        let credentials = await session.currentCredentials()
        return try AlbumPage(album: await fetchBrowse(target, credentials: credentials))
    }

    /// `UC…` without params. Also a podcast channel (user channel): no shuffle or radio, shelves of `.episode` and `.podcast`.
    public func artist(_ target: BrowseTarget) async throws -> ArtistPage {
        let credentials = await session.currentCredentials()
        return try ArtistPage(artist: await fetchBrowse(target, credentials: credentials))
    }

    /// Every `VL…` target, including `VLLM` and the `VLOLAK…` target of an artist's Top songs. Private, deleted and non-existent
    /// playlists throw `.notAvailable`.
    public func playlist(_ target: BrowseTarget) async throws -> PlaylistPage {
        let credentials = await session.currentCredentials()
        return try PlaylistPage(playlist: await fetchBrowse(target, credentials: credentials))
    }

    /// A guest continuation works only while the guest visitor is unchanged. Without the issuing visitor the server does not fail:
    /// it silently returns page 1 again. After `resetGuestVisitor()` reload page 1.
    public func playlistContinuation(_ token: String) async throws -> Page<Track> {
        let credentials = await session.currentCredentials()
        return try Page<Track>(playlistContinuation: await fetch("browse", body: ["continuation": token], credentials: credentials))
    }

    /// `MPSP…`. A private, deleted or non-existent show throws `.notAvailable`.
    public func podcast(_ target: BrowseTarget) async throws -> PodcastPage {
        let credentials = await session.currentCredentials()
        return try PodcastPage(podcast: await fetchBrowse(target, credentials: credentials))
    }

    /// The same guest visitor caveat as `playlistContinuation(_:)`: a stale token silently returns page 1 again.
    public func podcastContinuation(_ token: String) async throws -> Page<Episode> {
        let credentials = await session.currentCredentials()
        return try Page<Episode>(podcastContinuation: await fetch("browse", body: ["continuation": token], credentials: credentials))
    }

    /// A guest gets an empty page.
    public func library(_ target: BrowseTarget) async throws -> LibraryPage {
        let credentials = await session.currentCredentials()
        return try LibraryPage(library: await fetchBrowse(target, credentials: credentials))
    }

    /// The section in the order of a `LibrarySort`.
    public func libraryReload(_ token: String) async throws -> LibraryPage {
        let credentials = await session.currentCredentials()
        return try LibraryPage(library: await fetch("browse", body: ["continuation": token], credentials: credentials))
    }

    public func libraryContinuation(_ token: String) async throws -> Page<MusicItem> {
        let credentials = await session.currentCredentials()
        return try Page<MusicItem>(libraryContinuation: await fetch("browse", body: ["continuation": token], credentials: credentials))
    }

    /// The `guide` playlists, or the library playlists when the guide has none. Liked music is the entry with
    /// `browseId == BrowseTarget.likedMusic.browseId`. A guest gets an empty list.
    public func sidebarPlaylists() async throws -> [Playlist] {
        let credentials = await session.currentCredentials()
        var playlists = [Playlist](guide: try await fetch("guide", body: [:], credentials: credentials))
        if playlists.isEmpty {
            playlists = try LibraryPage(library: await fetchBrowse(.likedPlaylists, credentials: credentials)).items.items.compactMap {
                if case .playlist(let playlist) = $0 { playlist } else { nil }
            }
        }
        return playlists.filter { $0.browseId != BrowseTarget.episodesForLater.browseId }
    }

    public func episodesForLater() async throws -> Page<Episode> {
        let credentials = await session.currentCredentials()
        return try Page<Episode>(episodesPlaylist: await fetchBrowse(.episodesForLater, credentials: credentials))
    }

    /// The same stale-token caveat as `playlistContinuation(_:)`: de-duplicate by `videoId`.
    public func episodesForLaterContinuation(_ token: String) async throws -> Page<Episode> {
        let credentials = await session.currentCredentials()
        return try Page<Episode>(episodesContinuation: await fetch("browse", body: ["continuation": token], credentials: credentials))
    }

    public func podcastChannels() async throws -> Page<Artist> {
        let credentials = await session.currentCredentials()
        return try Page<Artist>(podcastChannels: await fetchBrowse(.podcastChannels, credentials: credentials))
    }

    public func podcastChannelsContinuation(_ token: String) async throws -> Page<Artist> {
        let credentials = await session.currentCredentials()
        return try Page<Artist>(podcastChannelsContinuation: await fetch("browse", body: ["continuation": token], credentials: credentials))
    }

    /// A guest gets no days.
    public func history() async throws -> [HistoryDay] {
        let credentials = await session.currentCredentials()
        return try [HistoryDay](history: await fetchBrowse(.history, credentials: credentials))
    }

    /// The bridge stays the source of truth for the live queue; this is for the initial display and chip switching.
    public func watchNext(_ target: WatchTarget) async throws -> WatchNext {
        let credentials = await session.currentCredentials()
        var body: [String: any Sendable] = [:]
        body["videoId"] = target.videoId?.rawValue
        body["playlistId"] = target.playlistId?.rawValue
        body["params"] = target.params
        return try WatchNext(next: await fetch("next", body: body, credentials: credentials))
    }

    public func watchNextContinuation(_ token: String) async throws -> Page<QueueItem> {
        let credentials = await session.currentCredentials()
        return try Page<QueueItem>(nextContinuation: await fetch("next", body: ["continuation": token], credentials: credentials))
    }

    /// `nil` is "Lyrics not available".
    public func lyrics(_ browseId: String) async throws -> Lyrics? {
        let credentials = await session.currentCredentials()
        return try LyricsParser.parse(await fetch("browse", body: ["browseId": browseId], credentials: credentials))
    }

    /// `nil` is "no timed lyrics": none exist, or the lines carry no times. Always a guest request, so it never touches the visitor id or the session.
    public func timedLyrics(_ browseId: String) async throws -> TimedLyrics? {
        let request = try InnerTubeRequest.makeMobileGuest(endpoint: "browse", body: ["browseId": browseId], locale: .current)
        return try TimedLyricsParser.parse(await data(for: request))
    }

    /// `country` is a `ChartCountry.code`. Without it the server picks the country from the caller's IP address.
    public func charts(country: String? = nil) async throws -> ChartsPage {
        let credentials = await session.currentCredentials()
        var body: [String: any Sendable] = ["browseId": BrowseTarget.charts.browseId]
        if let country { body["formData"] = ["selectedValues": [country]] }
        return try ChartsPage(charts: await fetch("browse", body: body, credentials: credentials))
    }

    public func search(_ query: String, params: String? = nil) async throws -> SearchResults {
        let credentials = await session.currentCredentials()
        var body: [String: any Sendable] = ["query": query]
        body["params"] = params
        return try SearchResults(search: await fetch("search", body: body, credentials: credentials))
    }

    /// Filtered results only.
    public func searchContinuation(_ token: String) async throws -> Page<MusicItem> {
        let credentials = await session.currentCredentials()
        return try SearchResults(search: await fetch("search", body: ["continuation": token], credentials: credentials)).items
    }

    public func searchSuggestions(_ input: String) async throws -> SearchSuggestions {
        let credentials = await session.currentCredentials()
        return SearchSuggestions(suggestions: try await fetch("music/get_search_suggestions", body: ["input": input], credentials: credentials))
    }

    public func rate(videoId: VideoID, _ rating: Rating) async throws {
        _ = try await mutate(rating.endpoint, body: ["target": ["videoId": videoId.rawValue]])
    }

    /// Throws `identityChanged` without sending when the session acts as another channel than `pageId`.
    public func rate(videoId: VideoID, _ rating: Rating, pageId: String?) async throws {
        _ = try await mutate(
            rating.endpoint, body: ["target": ["videoId": videoId.rawValue]], accepting: { $0.pageId == pageId })
    }

    /// Save to library is `.like`, remove from library is `.indifferent`. An album passes `AlbumPage.audioPlaylistId`.
    public func rate(playlistId: String, _ rating: Rating) async throws {
        let id = try Self.editableId(playlistId)
        _ = try await mutate(rating.endpoint, body: ["target": ["playlistId": id]])
    }

    /// Returns the bare playlist id. Not retried: after `.network` reload the playlists instead of calling again.
    public func createPlaylist(
        title: String, description: String = "", privacy: PlaylistPrivacy = .private, videoIds: [VideoID] = []
    ) async throws -> PlaylistID {
        guard let title = PlaylistEdit.validTitle(title) else { throw InnerTubeError.invalidArgument }
        var body: [String: any Sendable] = ["title": title, "description": description, "privacyStatus": privacy.rawValue]
        if !videoIds.isEmpty { body["videoIds"] = videoIds.map(\.rawValue) }
        let json = try JSONValue(response: await mutate("playlist/create", body: body))
        guard let id = json["playlistId"]?.string.flatMap(PlaylistID.init) else { throw InnerTubeError.unexpectedResponse }
        return id
    }

    public func deletePlaylist(_ playlistId: String) async throws {
        let id = try Self.editableId(playlistId)
        _ = try await mutate("playlist/delete", body: ["playlistId": id])
    }

    /// All edits go in one request, in order. The result lists the rows an `.add` created; it is empty when the response has none.
    /// `playlistSetVideoId` values are only valid for the account that fetched the playlist.
    @discardableResult
    public func editPlaylist(_ playlistId: String, _ edits: [PlaylistEdit]) async throws -> [AddedPlaylistRow] {
        let id = try Self.editableId(playlistId)
        guard !edits.isEmpty, edits.allSatisfy(\.isValid) else { throw InnerTubeError.invalidArgument }
        let body: [String: any Sendable] = ["playlistId": id, "actions": edits.map(\.action)]
        let json = try JSONValue(response: await mutate("browse/edit_playlist", body: body))
        guard json["status"]?.string == "STATUS_SUCCEEDED" else { throw InnerTubeError.unexpectedResponse }
        return [AddedPlaylistRow](editResponse: json)
    }

    /// `channelId` is `ArtistPage.channelId`, never the page `browseId`.
    public func setSubscribed(_ subscribed: Bool, channelId: ChannelID) async throws {
        _ = try await mutate(
            subscribed ? "subscription/subscribe" : "subscription/unsubscribe", body: ["channelIds": [channelId.rawValue]])
    }

    /// Tokens are bound to the identity that fetched them: `pageId` is that channel, `nil` the personal profile.
    /// Throws `identityChanged` without sending when the session acts as another one.
    public func sendFeedback(_ tokens: [String], pageId: String?) async throws {
        guard !tokens.isEmpty, !tokens.contains(where: \.isEmpty) else { throw InnerTubeError.invalidArgument }
        let json = try JSONValue(response: await mutate(
            "feedback", body: ["feedbackTokens": tokens], accepting: { $0.pageId == pageId }))
        guard let responses = json["feedbackResponses"]?.array, !responses.isEmpty,
            responses.allSatisfy({ $0["isProcessed"]?.bool == true })
        else { throw InnerTubeError.unexpectedResponse }
    }

    public static func resetGuestVisitor() {
        GuestVisitor.shared.reset()
    }

    func post(
        _ endpoint: String,
        body: [String: any Sendable] = [:],
        cookies: [HTTPCookie],
        pageId: String?
    ) async throws -> JSONValue {
        let request = try InnerTubeRequest.make(
            endpoint: endpoint,
            body: body,
            cookies: cookies,
            pageId: pageId,
            now: Date(),
            locale: .current
        )
        return try await send(request)
    }

    func postGuest(_ endpoint: String, body: [String: any Sendable] = [:]) async throws -> JSONValue {
        let snapshot = GuestVisitor.shared.snapshot()
        let request = try InnerTubeRequest.makeGuest(
            endpoint: endpoint, body: body, visitorData: snapshot.value, locale: .current)
        let json = try await send(request)
        GuestVisitor.shared.accept(json["responseContext"]?["visitorData"]?.string, generation: snapshot.generation)
        return json
    }

    // Never retried: a resend after a timeout can duplicate a playlist or flip a toggle back.
    private func mutate(
        _ endpoint: String, body: [String: any Sendable], accepting accepts: (Credentials) -> Bool = { _ in true }
    ) async throws -> Data {
        guard let credentials = await session.currentCredentials() else { throw InnerTubeError.signInRequired }
        // Checked against the credentials this request is signed with, so no identity switch can slip in between.
        guard accepts(credentials) else { throw InnerTubeError.identityChanged }
        let request = try InnerTubeRequest.make(
            endpoint: endpoint, body: body, cookies: credentials.cookies, pageId: credentials.pageId,
            now: Date(), locale: .current)
        do {
            return try await attemptOnce(request)
        } catch InnerTubeError.unauthorized {
            throw await rejection(of: credentials)
        }
    }

    private func rejection(of credentials: Credentials) async -> InnerTubeError {
        await session.expireSession(cookies: credentials.cookies) ? .sessionEnded : .unauthorized
    }

    /// Drops `VL`. Liked music (`LM`) cannot be saved, deleted or edited.
    private static func editableId(_ playlistId: String) throws -> String {
        let id = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        guard !id.isEmpty, id != "LM" else { throw InnerTubeError.invalidArgument }
        return id
    }

    private func fetchBrowse(_ target: BrowseTarget, credentials: Credentials?) async throws -> JSONValue {
        var body: [String: any Sendable] = ["browseId": target.browseId]
        body["params"] = target.params
        return try await fetch("browse", body: body, credentials: credentials)
    }

    private func fetch(_ endpoint: String, body: [String: any Sendable], credentials: Credentials?) async throws -> JSONValue {
        guard let credentials else { return try await postGuest(endpoint, body: body) }
        do {
            return try await post(endpoint, body: body, cookies: credentials.cookies, pageId: credentials.pageId)
        } catch InnerTubeError.unauthorized {
            throw await rejection(of: credentials)
        }
    }

    private func send(_ request: URLRequest) async throws -> JSONValue {
        try JSONValue(response: try await data(for: request))
    }

    // Every attempt reuses the same request, so the visitor and signed headers stay fixed across retries.
    private func data(for request: URLRequest) async throws -> Data {
        var attempt = 1
        while true {
            do {
                return try await attemptOnce(request)
            } catch let error as InnerTubeError where error.isTransient && attempt < Self.maxAttempts {
                try await Task.sleep(for: retryDelay * attempt)
                attempt += 1
            }
        }
    }

    private func attemptOnce(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as URLError where error.code != .cancelled {
            throw InnerTubeError.network(error.code)
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw InnerTubeError.unexpectedResponse }
        if status == 401 { throw InnerTubeError.unauthorized }
        guard (200..<300).contains(status) else { throw InnerTubeError.httpStatus(status) }
        return data
    }
}

extension InnerTubeClient: CatalogRepository, LibraryRepository, LibraryEditing, LyricsRepository, UpNextRepository {}
