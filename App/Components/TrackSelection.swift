import AppKit
import Catalog

extension Track {
    /// Keyed by the row's id in the playlist: the same video can legitimately appear twice.
    var rowKey: String { playlistSetVideoId ?? videoId.rawValue }
}

/// What a press on a track row does.
enum RowClick: Equatable {
    case selectOnly, toggle, extend, play, ignore

    /// Keyboard and VoiceOver activations play; a mouse press selects until it is the second of a double click.
    init(flags: NSEvent.ModifierFlags, isMouse: Bool, clickCount: Int) {
        self = if flags.contains(.shift) {
            .extend
        } else if flags.contains(.command) {
            .toggle
        } else if !isMouse || clickCount == 2 {
            .play
        } else if clickCount < 2 {
            .selectOnly
        } else {
            .ignore
        }
    }
}

/// A multi-selection keyed by row, not index, so paging and removals never shift it onto other rows.
struct TrackSelection: Equatable {
    private(set) var keys: Set<String> = []
    private(set) var anchor: String?
    /// The moving end of the keyboard range; the anchor is the fixed end.
    private(set) var cursor: String?
    /// Bumped by a click, so the list takes keyboard focus.
    private(set) var focusRequests = 0

    /// The cursor while its row is still selected: what Return acts on.
    var activeCursor: String? { cursor.flatMap { keys.contains($0) ? $0 : nil } }

    var isEmpty: Bool { keys.isEmpty }
    var count: Int { keys.count }

    func contains(_ key: String) -> Bool { keys.contains(key) }

    mutating func selectOnly(_ key: String) {
        keys = [key]
        anchor = key
        cursor = key
    }

    mutating func requestFocus() {
        focusRequests += 1
    }

    mutating func toggle(_ key: String) {
        if keys.remove(key) == nil { keys.insert(key) }
        anchor = key
        cursor = key
    }

    /// Selects the rows between the anchor and `key`, both ends included. Without an anchor it selects `key` alone.
    mutating func extend(to key: String, in order: [String]) {
        guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: key) else {
            keys = [key]
            anchor = key
            cursor = key
            return
        }
        keys = Set(order[min(from, to)...max(from, to)])
        cursor = key
    }

    /// Steps the cursor one row (no wrap): a plain step selects only the new row, ⇧ extends from the anchor.
    /// Without a cursor in `order` it lands on the first row (down) or the last (up). Returns the new cursor, or nil for an empty `order`.
    @discardableResult
    mutating func move(up: Bool, extending: Bool, in order: [String]) -> String? {
        guard let first = order.first, let last = order.last else { return nil }
        let next: String
        if let cursor, let index = order.firstIndex(of: cursor) {
            next = order[up ? max(index - 1, 0) : min(index + 1, order.count - 1)]
        } else {
            next = up ? last : first
        }
        if extending, cursor.map(order.contains) == true {
            extend(to: next, in: order)
        } else {
            keys = [next]
            anchor = next
            cursor = next
        }
        return next
    }

    /// Per-entry keys for a list that can repeat a key (History): later copies get `#2`, `#3`.
    static func distinctKeys(_ keys: [String]) -> [String] {
        var seen: [String: Int] = [:]
        return keys.map { key in
            seen[key, default: 0] += 1
            return seen[key] == 1 ? key : "\(key)#\(seen[key]!)"
        }
    }

    mutating func selectAll(_ order: [String]) {
        keys = Set(order)
        anchor = order.first
        cursor = order.last
    }

    mutating func clear() {
        keys = []
        anchor = nil
        cursor = nil
    }

    /// Drops keys that are no longer in the list (a removal, a reload).
    mutating func retain(keys valid: [String]) {
        let valid = Set(valid)
        keys.formIntersection(valid)
        if let anchor, !valid.contains(anchor) { self.anchor = nil }
        if let cursor, !valid.contains(cursor) { self.cursor = nil }
    }

    /// The one neighbour move that shifts the selected block a step up or down: `from` is the row jumping over the block
    /// and `to` is where it lands. Nil at an edge, or when the selection is not one contiguous block.
    func blockMove(in order: [String], up: Bool) -> (from: Int, to: Int)? {
        let indices = order.indices.filter { keys.contains(order[$0]) }
        guard let first = indices.first, let last = indices.last, indices.count == keys.count, last - first + 1 == indices.count
        else { return nil }
        if up { return first > 0 ? (first - 1, last) : nil }
        return last < order.count - 1 ? (last + 1, first) : nil
    }

    /// Moves queue keys (`q<index>`) with their rows after a queue move.
    mutating func shiftQueueKeys(by delta: Int) {
        func shifted(_ key: String) -> String {
            guard key.hasPrefix("q"), let index = Int(key.dropFirst()) else { return key }
            return "q\(index + delta)"
        }
        keys = Set(keys.map(shifted))
        anchor = anchor.map(shifted)
        cursor = cursor.map(shifted)
    }

    /// The selected keys in list order.
    func ordered(in order: [String]) -> [String] { order.filter(keys.contains) }
}

/// One highlighted selection per page: the list that selects last clears the one before it, never on focus loss.
@MainActor @Observable
final class SelectionScope {
    @ObservationIgnored private var owner: (list: UUID, clear: () -> Void)?

    // A closure, not an observed owner: a list scrolled out of a lazy stack may not run `onChange`.
    func claim(_ list: UUID, clear: @escaping () -> Void) {
        if let owner, owner.list != list { owner.clear() }
        owner = (list, clear)
    }
}

/// The scroll id of a row in lists that had none.
struct TrackRowID: Hashable {
    let key: String
}
