/// Read access to the music catalog. The session (guest or signed in) is the implementation's concern.
public protocol CatalogRepository: Sendable {
    func home(params: String?) async throws -> BrowsePage
    func browse(_ target: BrowseTarget) async throws -> BrowsePage
    func browseContinuation(_ token: String) async throws -> Page<Shelf>
    func album(_ target: BrowseTarget) async throws -> AlbumPage
    func artist(_ target: BrowseTarget) async throws -> ArtistPage
    func playlist(_ target: BrowseTarget) async throws -> PlaylistPage
    func playlistContinuation(_ token: String) async throws -> Page<Track>
    func charts(country: String?) async throws -> ChartsPage
    func search(_ query: String, params: String?) async throws -> SearchResults
    func searchContinuation(_ token: String) async throws -> Page<MusicItem>
    func searchSuggestions(_ input: String) async throws -> SearchSuggestions
}
