import Foundation

final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var all: [String] { lock.withLock { recorded } }
    func record(_ call: String) { lock.withLock { recorded.append(call) } }
}

struct LibraryStubFailure: Error {}

extension LibraryLoader {
    static let stub = LibraryLoader(
        page: { _ in throw LibraryStubFailure() }, reload: { _ in throw LibraryStubFailure() }, more: { _ in throw LibraryStubFailure() }, history: { [] },
        episodesForLater: { throw LibraryStubFailure() }, moreEpisodesForLater: { _ in throw LibraryStubFailure() },
        podcastChannels: { throw LibraryStubFailure() }, morePodcastChannels: { _ in throw LibraryStubFailure() }, feedback: { _, _ in })
}
