import Catalog
import Library
import SharedKernel

struct SidebarLoader: Sendable {
    var playlists: @Sendable () async throws -> [Playlist]
    /// Returns the bare playlist id.
    var create: @Sendable (NewPlaylistDraft) async throws -> PlaylistID
    /// One request for all edits; the result lists the rows an `.add` created.
    var edit: @Sendable (String, [PlaylistEdit]) async throws -> [AddedPlaylistRow]
    var delete: @Sendable (String) async throws -> Void
    var removeFromLibrary: @Sendable (String) async throws -> Void
    var isOwned: @Sendable (String) async throws -> Bool

    static func live(library: any LibraryRepository, editing: any LibraryEditing, catalog: any CatalogRepository) -> SidebarLoader {
        SidebarLoader(
            playlists: { try await library.sidebarPlaylists() },
            create: { draft in
                try await editing.createPlaylist(
                    title: draft.title, description: draft.description, privacy: draft.privacy, videoIds: draft.videoIds)
            },
            edit: { id, edits in try await editing.editPlaylist(id, edits) },
            delete: { id in try await editing.deletePlaylist(id) },
            removeFromLibrary: { id in try await editing.rate(playlistId: id, .indifferent) },
            isOwned: { id in try await catalog.playlist(BrowseTarget(browseId: id)).isOwned })
    }
}
