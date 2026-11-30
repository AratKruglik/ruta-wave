import Catalog
import InnerTube

struct SidebarLoader: Sendable {
    var playlists: @Sendable () async throws -> [Playlist]
    /// Returns the bare playlist id.
    var create: @Sendable (NewPlaylistDraft) async throws -> String
    /// One request for all edits; the result lists the rows an `.add` created.
    var edit: @Sendable (String, [PlaylistEdit]) async throws -> [AddedPlaylistRow]
    var delete: @Sendable (String) async throws -> Void
    var removeFromLibrary: @Sendable (String) async throws -> Void
    var isOwned: @Sendable (String) async throws -> Bool

    static func live(_ client: InnerTubeClient) -> SidebarLoader {
        SidebarLoader(
            playlists: { try await client.sidebarPlaylists() },
            create: { draft in
                try await client.createPlaylist(
                    title: draft.title, description: draft.description, privacy: draft.privacy, videoIds: draft.videoIds)
            },
            edit: { id, edits in try await client.editPlaylist(id, edits) },
            delete: { id in try await client.deletePlaylist(id) },
            removeFromLibrary: { id in try await client.rate(playlistId: id, .indifferent) },
            isOwned: { id in try await client.playlist(BrowseTarget(browseId: id)).isOwned })
    }
}
