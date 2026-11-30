import Foundation
import Playback

extension PlaybackRules {
    static func formatDuration(_ seconds: TimeInterval, locale: Locale = .autoupdatingCurrent) -> String {
        let total = seconds.isFinite ? Int(min(max(seconds, 0), 999_999_999)) : 0
        let duration = Duration.seconds(total)
        let pattern: Duration.TimeFormatStyle.Pattern =
            total >= 3600 ? .hourMinuteSecond(padHourToLength: 1) : .minuteSecond(padMinuteToLength: 1)
        return duration.formatted(.time(pattern: pattern).locale(locale))
    }

    static func formatTime(_ seconds: TimeInterval, locale: Locale = .autoupdatingCurrent) -> String {
        formatDuration(seconds, locale: locale)
    }

    static func formatRemaining(_ elapsed: TimeInterval, duration: TimeInterval, locale: Locale = .autoupdatingCurrent) -> String {
        "-" + formatTime(max(duration - elapsed, 0), locale: locale)
    }

    /// Longest stretch the clock runs past the last tick, so a stalled player cannot drag the lyrics ahead.
    static let maxExtrapolation: TimeInterval = 0.5

    static func extrapolatedElapsed(_ elapsed: TimeInterval, since anchor: Date, now: Date, isRunning: Bool) -> TimeInterval {
        guard isRunning else { return elapsed }
        return elapsed + min(max(now.timeIntervalSince(anchor), 0), maxExtrapolation)
    }
}
