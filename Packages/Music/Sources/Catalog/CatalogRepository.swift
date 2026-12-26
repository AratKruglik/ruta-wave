/// Read access to the music catalog. The session (guest or signed in) is the implementation's concern.
public protocol CatalogRepository: Sendable {
    func home(params: String?) async throws -> BrowsePage
    func browse(_ target: BrowseTarget) async throws -> BrowsePage
    func browseContinuation(_ token: String) async throws -> Page<Shelf>
    func album(_ target: BrowseTarget) async throws -> AlbumPage
    /// Also a podcast channel (`UC…` user channel): no shuffle or radio, shelves of `.episode` and `.podcast`.
    func artist(_ target: BrowseTarget) async throws -> ArtistPage
    func playlist(_ target: BrowseTarget) async throws -> PlaylistPage
    func playlistContinuation(_ token: String) async throws -> Page<Track>
    /// `target.browseId` is `MPSP…`. A missing show throws an error whose `remoteFailure` is `.notAvailable`.
    func podcast(_ target: BrowseTarget) async throws -> PodcastPage
    /// A stale token returns page 1 again: de-duplicate by `videoId`.
    func podcastContinuation(_ token: String) async throws -> Page<Episode>
    func charts(country: String?) async throws -> ChartsPage
    func search(_ query: String, params: String?) async throws -> SearchResults
    func searchContinuation(_ token: String) async throws -> Page<MusicItem>
    func searchSuggestions(_ input: String) async throws -> SearchSuggestions
}
