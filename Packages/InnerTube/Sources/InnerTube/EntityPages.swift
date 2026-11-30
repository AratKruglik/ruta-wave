import Foundation
import Catalog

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

public struct QueueItem: Sendable, Equatable {
    public let song: Track
    public let isCurrent: Bool
    /// The other version of the track (video for a song or the reverse). Only present for signed-in callers in practice.
    public let counterpart: Track?

    public init(song: Track, isCurrent: Bool, counterpart: Track?) {
        self.song = song
        self.isCurrent = isCurrent
        self.counterpart = counterpart
    }
}

/// The Up next queue is for the initial display and chip switching. The bridge stays the source of truth for the live queue.
public struct WatchNext: Sendable, Equatable {
    public let queue: Page<QueueItem>
    public let automix: WatchTarget?
    public let chips: [Chip]
    public let playingFrom: String?
    public let playlistId: String?
    /// `nil` when the Lyrics tab is `unselectable`.
    public let lyricsBrowseId: String?
    public let relatedBrowseId: String?

    public init(
        queue: Page<QueueItem>, automix: WatchTarget?, chips: [Chip], playingFrom: String?, playlistId: String?,
        lyricsBrowseId: String?, relatedBrowseId: String?
    ) {
        self.queue = queue
        self.automix = automix
        self.chips = chips
        self.playingFrom = playingFrom
        self.playlistId = playlistId
        self.lyricsBrowseId = lyricsBrowseId
        self.relatedBrowseId = relatedBrowseId
    }
}

/// `text` uses `\n` line breaks and keeps blank lines.
public struct Lyrics: Sendable, Equatable {
    public let text: String
    public let source: String?

    public init(text: String, source: String?) {
        self.text = text
        self.source = source
    }
}

/// Lines sorted by `start`.
public struct TimedLyrics: Sendable, Equatable {
    public enum Timing: Sendable, Equatable { case measured, estimated }

    public struct Word: Sendable, Equatable {
        public let text: String
        public let start: TimeInterval
        public let end: TimeInterval

        public init(text: String, start: TimeInterval, end: TimeInterval) {
            self.text = text
            self.start = start
            self.end = end
        }

        /// 0...1 share of the word sung at `time`; 1 once a zero-length word is reached.
        public func progress(at time: TimeInterval) -> Double {
            guard time >= start else { return 0 }
            guard end > start else { return 1 }
            return min((time - start) / (end - start), 1)
        }
    }

    public struct Line: Sendable, Equatable {
        public let text: String
        public let start: TimeInterval
        /// `nil` is an unknown end (line-only highlight).
        public let end: TimeInterval?
        /// Empty is a line-only highlight.
        public let words: [Word]

        public init(text: String, start: TimeInterval, end: TimeInterval? = nil, words: [Word] = []) {
            self.text = text
            self.start = start
            self.end = end
            self.words = words
        }
    }

    public struct Position: Sendable, Equatable {
        public let line: Int
        /// `nil` when the line has no words, or `time` is past the line's end (all sung).
        public let word: Int?
    }

    public let lines: [Line]
    public let source: String?
    public let timing: Timing

    public init(lines: [Line], source: String?, timing: Timing = .estimated) {
        self.lines = lines
        self.source = source
        self.timing = timing
    }

    /// The last line that started at or before `time`. `nil` before the first line.
    public func lineIndex(at time: TimeInterval) -> Int? {
        var low = 0
        var high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].start <= time { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }

    /// `nil` before the first line.
    public func position(at time: TimeInterval) -> Position? {
        guard let line = lineIndex(at: time) else { return nil }
        let current = lines[line]
        if current.words.isEmpty { return Position(line: line, word: nil) }
        if let end = current.end, time >= end { return Position(line: line, word: nil) }
        let word = current.words.lastIndex { $0.start <= time } ?? 0
        return Position(line: line, word: word)
    }
}
