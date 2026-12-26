import Foundation

public enum PlaybackRules {
    public static let volumeStep = 0.05
    public static let maxEnqueueBatch = 200
    public static let unavailableSkipDelay: Duration = .seconds(3)
    /// Seconds of playback between two saves of the position for `resumeOnStart`; pausing and quitting save at once.
    public static let positionSaveInterval: TimeInterval = 5
    /// How close to the saved position a resumed track must report before positions are saved again.
    public static let resumeTolerance: TimeInterval = 3

    public static func nextRepeat(_ mode: RepeatMode) -> RepeatMode {
        switch mode {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }

    /// How many `cycleRepeat` commands turn `current` into `target`.
    public static func repeatSteps(from current: RepeatMode, to target: RepeatMode) -> Int {
        var steps = 0
        var mode = current
        while mode != target {
            mode = nextRepeat(mode)
            steps += 1
        }
        return steps
    }

    /// A fully blocked queue stops at its end instead of looping through error toasts.
    public static func shouldSkipUnavailable(queue: [QueueEntry], repeatMode: RepeatMode) -> Bool {
        guard let index = queue.firstIndex(where: \.isCurrent) else { return false }
        return index < queue.count - 1 || repeatMode == .all
    }

    public static func volume(_ level: Double, steppedBy steps: Int) -> Double {
        let stepped = ((level + Double(steps) * volumeStep) * 100).rounded() / 100
        return min(max(stepped, 0), 1)
    }
}
