import SharedKernel

/// The queue as the player last reported it, and the rules for changing it. The queue itself belongs to the player's
/// page, so this never holds changes of its own: it decides which commands are allowed against the latest mirror.
public struct PlaybackSession: Equatable, Sendable {
    public let queue: [QueueEntry]
    /// False before the player is ready and while an ad plays.
    public let canEdit: Bool

    public init(queue: [QueueEntry], canEdit: Bool) {
        self.queue = queue
        self.canEdit = canEdit
    }

    @MainActor
    public init(_ player: any PlayerPort) {
        self.init(queue: player.queue, canEdit: player.isReady && !player.isAd)
    }

    public var currentIndex: Int? { queue.firstIndex(where: \.isCurrent) }

    /// The playing row cannot be removed: the page would skip to the next one.
    public func canRemove(_ index: Int) -> Bool {
        canEdit && queue.indices.contains(index) && !queue[index].isCurrent
    }

    /// The rows to remove, highest index first so earlier indices stay valid while the removals land.
    public func removals(_ indexes: [Int]) -> [Int] {
        Set(indexes).filter(canRemove).sorted(by: >)
    }

    /// The songs one request may carry: the first ones of a longer batch. Nil when nothing may be added.
    public func enqueueable(_ videoIds: [VideoID]) -> [VideoID]? {
        guard canEdit, !videoIds.isEmpty else { return nil }
        return Array(videoIds.prefix(PlaybackRules.maxEnqueueBatch))
    }

    public func canMove(from: Int, to: Int) -> Bool {
        canEdit && from != to && queue.indices.contains(from) && queue.indices.contains(to)
    }

    /// Where "Play next" puts the row at `index`, or nil when it is already there or is the playing row.
    public func playNextDestination(of index: Int) -> Int? {
        guard let current = currentIndex, index != current else { return nil }
        let destination = index > current ? current + 1 : current
        return destination == index ? nil : destination
    }

    /// The rows an earlier enqueue of `videoIds` added, found by video id because the page has no insert-at-index.
    /// Highest index first.
    public func rowsAdded(_ videoIds: [VideoID], playNext: Bool) -> [Int] {
        let start: Int
        if playNext {
            guard let current = currentIndex else { return [] }
            start = current + 1
        } else {
            start = queue.count - videoIds.count
        }
        let range = start..<(start + videoIds.count)
        guard start >= 0, range.upperBound <= queue.count else { return [] }
        return range.reversed().filter { queue[$0].videoId == videoIds[$0 - start] }
    }
}
