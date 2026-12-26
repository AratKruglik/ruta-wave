import Catalog
import Foundation

/// A server order of a library section. Choosing it reloads the section with `continuation`.
public struct LibrarySort: Sendable, Equatable {
    public let title: String
    public let continuation: String
    public let isSelected: Bool

    public init(title: String, continuation: String, isSelected: Bool = false) {
        self.title = title
        self.continuation = continuation
        self.isSelected = isSelected
    }
}

public struct LibraryPage: Sendable, Equatable {
    public let sections: [Chip]
    public let sortOptions: [LibrarySort]
    public let items: Page<MusicItem>

    public init(sections: [Chip], sortOptions: [LibrarySort], items: Page<MusicItem>) {
        self.sections = sections
        self.sortOptions = sortOptions
        self.items = items
    }
}

public struct HistoryEntry: Sendable, Equatable {
    public let song: Track
    /// For the remove-from-history mutation. `nil` means the row is not removable.
    public let feedbackToken: String?

    public init(song: Track, feedbackToken: String?) {
        self.song = song
        self.feedbackToken = feedbackToken
    }
}

public struct HistoryDay: Sendable, Equatable {
    public let title: String
    public let entries: [HistoryEntry]

    public init(title: String, entries: [HistoryEntry]) {
        self.title = title
        self.entries = entries
    }
}
