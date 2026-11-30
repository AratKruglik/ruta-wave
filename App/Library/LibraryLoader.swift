import Catalog
import Library

struct LibraryLoader: Sendable {
    var page: @Sendable (BrowseTarget) async throws -> LibraryPage
    /// The section in another server order, by the `LibrarySort.continuation` token.
    var reload: @Sendable (String) async throws -> LibraryPage
    var more: @Sendable (String) async throws -> Page<MusicItem>
    var history: @Sendable () async throws -> [HistoryDay]
    var episodesForLater: @Sendable () async throws -> Page<Episode>
    var moreEpisodesForLater: @Sendable (String) async throws -> Page<Episode>
    var podcastChannels: @Sendable () async throws -> Page<Artist>
    var morePodcastChannels: @Sendable (String) async throws -> Page<Artist>
    /// Removes one history entry by its feedback token.
    var feedback: @Sendable (String) async throws -> Void

    static func live(library: any LibraryRepository, editing: any LibraryEditing) -> LibraryLoader {
        LibraryLoader(
            page: { target in try await library.library(target) },
            reload: { token in try await library.libraryReload(token) },
            more: { token in try await library.libraryContinuation(token) },
            history: { try await library.history() },
            episodesForLater: { try await library.episodesForLater() },
            moreEpisodesForLater: { token in try await library.episodesForLaterContinuation(token) },
            podcastChannels: { try await library.podcastChannels() },
            morePodcastChannels: { token in try await library.podcastChannelsContinuation(token) },
            feedback: { token in try await editing.sendFeedback([token]) })
    }
}
