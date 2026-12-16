import Catalog
import Library
import SharedKernel

struct SearchLoader: Sendable {
    var suggestions: @Sendable (String) async throws -> SearchSuggestions
    var search: @Sendable (String, String?) async throws -> SearchResults
    var more: @Sendable (String) async throws -> Page<MusicItem>
    /// One token per call, so a partial failure cannot leave an ambiguous batch. Sent only while the session is still the channel `pageId`.
    var feedback: @Sendable (String, String?) async throws -> Void
    /// The channel id, never the card's browse id, then subscribe or unsubscribe.
    var subscribe: @Sendable (ChannelID, Bool) async throws -> Void

    static func live(catalog: any CatalogRepository, editing: any LibraryEditing) -> SearchLoader {
        SearchLoader(
            suggestions: { input in try await catalog.searchSuggestions(input) },
            search: { query, params in try await catalog.search(query, params: params) },
            more: { token in try await catalog.searchContinuation(token) },
            feedback: { token, pageId in try await editing.sendFeedback([token], pageId: pageId) },
            subscribe: { id, subscribed in try await editing.setSubscribed(subscribed, channelId: id) })
    }
}
