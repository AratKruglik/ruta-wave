import Catalog
import SharedKernel

/// Read access to the signed-in user's library. A guest gets nothing from it.
public protocol LibraryRepository: Sendable {
    func library(_ target: BrowseTarget) async throws -> LibraryPage
    /// The section in another server order, by `LibrarySort.continuation`.
    func libraryReload(_ token: String) async throws -> LibraryPage
    func libraryContinuation(_ token: String) async throws -> Page<MusicItem>
    func history() async throws -> [HistoryDay]
    /// Never contains `BrowseTarget.episodesForLater`.
    func sidebarPlaylists() async throws -> [Playlist]
    /// "Episodes for Later" (`BrowseTarget.episodesForLater`), in server order. Episode rows only: any other row is dropped.
    /// Signed-in only: the caller gates on the session (a guest result is undefined).
    func episodesForLater() async throws -> Page<Episode>
    func episodesForLaterContinuation(_ token: String) async throws -> Page<Episode>
    /// The channels the account subscribes to (Podcasts › Channels), in server order. Each opens with `CatalogRepository.artist(_:)`.
    /// Signed-in only: the caller gates on the session.
    func podcastChannels() async throws -> Page<Artist>
    /// A stale token returns page 1 again: de-duplicate by `browseId`.
    func podcastChannelsContinuation(_ token: String) async throws -> Page<Artist>
}

/// Changes to the user's library. Every call needs a signed-in session and is never retried.
/// A playlist is named by its browse id (`VL…`) or its bare id.
public protocol LibraryEditing: Sendable {
    /// `pageId` is the channel the rating was made on, `nil` the personal profile.
    /// Nothing is sent when the session acts as another one.
    func rate(videoId: VideoID, _ rating: Rating, pageId: String?) async throws
    /// Save to library is `.like`, remove from library is `.indifferent`.
    func rate(playlistId: String, _ rating: Rating) async throws
    func createPlaylist(title: String, description: String, privacy: PlaylistPrivacy, videoIds: [VideoID]) async throws -> PlaylistID
    func deletePlaylist(_ playlistId: String) async throws
    /// All edits go in one request, in order. The result lists the rows an `.add` created.
    func editPlaylist(_ playlistId: String, _ edits: [PlaylistEdit]) async throws -> [AddedPlaylistRow]
    func setSubscribed(_ subscribed: Bool, channelId: ChannelID) async throws
    /// Removes history or search-history entries. Tokens are bound to the identity that fetched them:
    /// `pageId` is that channel, `nil` the personal profile; nothing is sent when the session acts as another one.
    func sendFeedback(_ tokens: [String], pageId: String?) async throws
}
