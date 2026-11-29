import Catalog
import InnerTube

struct TrackTabsLoader: Sendable {
    /// `nil` is "Lyrics not available".
    var lyrics: @Sendable (String) async throws -> Lyrics?
    /// `nil` is "no timed lines". Guest only: the mobile request carries no credentials.
    var timedLyrics: @Sendable (String) async throws -> TimedLyrics?
    var related: @Sendable (String) async throws -> BrowsePage

    static func live(_ client: InnerTubeClient) -> TrackTabsLoader {
        TrackTabsLoader(
            lyrics: { id in try await client.lyrics(id) },
            timedLyrics: { id in try await client.timedLyrics(id) },
            related: { id in try await client.browse(BrowseTarget(browseId: id)) })
    }
}
