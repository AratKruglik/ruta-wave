import Catalog
import Lyrics

struct TrackTabsLoader: Sendable {
    /// `nil` is "Lyrics not available".
    var lyrics: @Sendable (String) async throws -> Lyrics?
    /// `nil` is "no timed lines". Guest only: the mobile request carries no credentials.
    var timedLyrics: @Sendable (String) async throws -> TimedLyrics?
    var related: @Sendable (String) async throws -> BrowsePage

    static func live(lyrics repository: any LyricsRepository, catalog: any CatalogRepository) -> TrackTabsLoader {
        TrackTabsLoader(
            lyrics: { id in try await repository.lyrics(id) },
            timedLyrics: { id in try await repository.timedLyrics(id) },
            related: { id in try await catalog.browse(BrowseTarget(browseId: id)) })
    }
}
