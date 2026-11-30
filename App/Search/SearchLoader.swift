import Catalog
import InnerTube

struct SearchLoader: Sendable {
    var suggestions: @Sendable (String) async throws -> SearchSuggestions
    var search: @Sendable (String, String?) async throws -> SearchResults
    var more: @Sendable (String) async throws -> Page<MusicItem>
    /// One token per call, so a partial failure cannot leave an ambiguous batch.
    var feedback: @Sendable (String) async throws -> Void
    /// The channel id, never the card's browse id, then subscribe or unsubscribe.
    var subscribe: @Sendable (String, Bool) async throws -> Void

    static func live(catalog: any CatalogRepository, client: InnerTubeClient) -> SearchLoader {
        SearchLoader(
            suggestions: { input in try await catalog.searchSuggestions(input) },
            search: { query, params in try await catalog.search(query, params: params) },
            more: { token in try await catalog.searchContinuation(token) },
            feedback: { token in try await client.sendFeedback([token]) },
            subscribe: { id, subscribed in try await client.setSubscribed(subscribed, channelId: id) })
    }
}
