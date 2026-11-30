import Catalog
import SharedKernel

/// Read access to the signed-in user's library. A guest gets nothing from it.
public protocol LibraryRepository: Sendable {
    func library(_ target: BrowseTarget) async throws -> LibraryPage
    /// The section in another server order, by `LibrarySort.continuation`.
    func libraryReload(_ token: String) async throws -> LibraryPage
    func libraryContinuation(_ token: String) async throws -> Page<MusicItem>
    func history() async throws -> [HistoryDay]
    func sidebarPlaylists() async throws -> [Playlist]
}

/// Changes to the user's library. Every call needs a signed-in session and is never retried.
/// A playlist is named by its browse id (`VL…`) or its bare id.
public protocol LibraryEditing: Sendable {
    func rate(videoId: VideoID, _ rating: Rating) async throws
    /// Save to library is `.like`, remove from library is `.indifferent`.
    func rate(playlistId: String, _ rating: Rating) async throws
    func createPlaylist(title: String, description: String, privacy: PlaylistPrivacy, videoIds: [VideoID]) async throws -> PlaylistID
    func deletePlaylist(_ playlistId: String) async throws
    /// All edits go in one request, in order. The result lists the rows an `.add` created.
    func editPlaylist(_ playlistId: String, _ edits: [PlaylistEdit]) async throws -> [AddedPlaylistRow]
    func setSubscribed(_ subscribed: Bool, channelId: ChannelID) async throws
    /// Removes history or search-history entries. Tokens are bound to the account that fetched them.
    func sendFeedback(_ tokens: [String]) async throws
}
