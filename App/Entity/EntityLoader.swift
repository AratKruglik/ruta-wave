import Catalog
import Library
import SharedKernel

struct EntityLoader: Sendable {
    var album: @Sendable (BrowseTarget) async throws -> AlbumPage
    var artist: @Sendable (String) async throws -> ArtistPage
    var playlist: @Sendable (String) async throws -> PlaylistPage
    var podcast: @Sendable (String) async throws -> PodcastPage
    var moreEpisodes: @Sendable (String) async throws -> Page<Episode>
    var moreTracks: @Sendable (String) async throws -> Page<Track>
    var sections: @Sendable (String) async throws -> Page<Shelf>
    /// Playlist id (an album passes its `audioPlaylistId`), then save or remove.
    var save: @Sendable (String, Bool) async throws -> Void
    /// The channel id, never the page's browse id, then subscribe or unsubscribe.
    var subscribe: @Sendable (ChannelID, Bool) async throws -> Void
    /// Playlist id, then all edits in one request. The result lists the rows an `.add` created.
    var edit: @Sendable (String, [PlaylistEdit]) async throws -> [AddedPlaylistRow]

    static func live(catalog: any CatalogRepository, editing: any LibraryEditing) -> EntityLoader {
        EntityLoader(
            album: { target in try await catalog.album(target) },
            artist: { id in try await catalog.artist(BrowseTarget(browseId: id)) },
            playlist: { id in try await catalog.playlist(BrowseTarget(browseId: id)) },
            podcast: { id in try await catalog.podcast(BrowseTarget(browseId: id)) },
            moreEpisodes: { token in try await catalog.podcastContinuation(token) },
            moreTracks: { token in try await catalog.playlistContinuation(token) },
            sections: { token in try await catalog.browseContinuation(token) },
            save: { id, saved in
                try await editing.rate(playlistId: id, saved ? .like : .indifferent)
            },
            subscribe: { id, subscribed in
                try await editing.setSubscribed(subscribed, channelId: id)
            },
            edit: { id, edits in try await editing.editPlaylist(id, edits) })
    }
}
