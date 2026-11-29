import Catalog
import InnerTube

struct LibraryLoader: Sendable {
    var page: @Sendable (BrowseTarget) async throws -> LibraryPage
    /// The section in another server order, by the `LibrarySort.continuation` token.
    var reload: @Sendable (String) async throws -> LibraryPage
    var more: @Sendable (String) async throws -> Page<MusicItem>
    var history: @Sendable () async throws -> [HistoryDay]
    /// Removes one history entry by its feedback token.
    var feedback: @Sendable (String) async throws -> Void

    static func live(_ client: InnerTubeClient) -> LibraryLoader {
        LibraryLoader(
            page: { target in try await client.library(target) },
            reload: { token in try await client.libraryReload(token) },
            more: { token in try await client.libraryContinuation(token) },
            history: { try await client.history() },
            feedback: { token in try await client.sendFeedback([token]) })
    }
}
