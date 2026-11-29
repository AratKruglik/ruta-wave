import InnerTube

struct EntityLoader: Sendable {
    var album: @Sendable (BrowseTarget) async throws -> AlbumPage
    var artist: @Sendable (String) async throws -> ArtistPage
    var playlist: @Sendable (String) async throws -> PlaylistPage
    var moreTracks: @Sendable (String) async throws -> Page<Song>
    var sections: @Sendable (String) async throws -> Page<Shelf>
    /// Playlist id (an album passes its `audioPlaylistId`), then save or remove.
    var save: @Sendable (String, Bool) async throws -> Void
    /// The channel id, never the page's browse id, then subscribe or unsubscribe.
    var subscribe: @Sendable (String, Bool) async throws -> Void
    /// Playlist id, then all edits in one request. The result lists the rows an `.add` created.
    var edit: @Sendable (String, [PlaylistEdit]) async throws -> [AddedPlaylistRow]

    static func live(_ client: InnerTubeClient) -> EntityLoader {
        EntityLoader(
            album: { target in try await client.album(target) },
            artist: { id in try await client.artist(BrowseTarget(browseId: id)) },
            playlist: { id in try await client.playlist(BrowseTarget(browseId: id)) },
            moreTracks: { token in try await client.playlistContinuation(token) },
            sections: { token in try await client.browseContinuation(token) },
            save: { id, saved in
                try await client.rate(playlistId: id, saved ? .like : .indifferent)
            },
            subscribe: { id, subscribed in
                try await client.setSubscribed(subscribed, channelId: id)
            },
            edit: { id, edits in try await client.editPlaylist(id, edits) })
    }
}
