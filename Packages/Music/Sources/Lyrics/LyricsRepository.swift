public protocol LyricsRepository: Sendable {
    /// `nil` is "Lyrics not available".
    func lyrics(_ browseId: String) async throws -> Lyrics?
    /// `nil` is "no timed lyrics": none exist, or the lines carry no times.
    func timedLyrics(_ browseId: String) async throws -> TimedLyrics?
}
