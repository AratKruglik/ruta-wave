import Foundation
import Playback
import SharedKernel
import Testing
@testable import PlayerEngine

@MainActor
struct StartPlaybackTests {
    private func makeSong(_ id: VideoID = "abc") -> SongInfo {
        SongInfo(videoId: id, title: "T", artist: "A", album: nil, artworkURL: nil, duration: 100,
                 elapsed: 0, isPaused: true, playlistId: "PL1", url: URL(string: "https://music.youtube.com/watch?v=\(id)")!)
    }

    private func makeEngine() -> PlayerEngine { PlayerEngine { _ in true } }

    @Test func loadWithoutAPlayerSetsNoIntent() {
        let engine = makeEngine()
        engine.load(videoId: "abc", playlistId: nil)
        #expect(!engine.startsPlayback)
    }

    @Test func pagePlayingEndsTheIntent() {
        let engine = makeEngine()
        engine.startsPlayback = true
        _ = engine.handle(.playback(isPaused: true, elapsed: 0))
        #expect(engine.startsPlayback)
        _ = engine.handle(.playback(isPaused: false, elapsed: 1))
        #expect(!engine.startsPlayback)
    }

    @Test func pauseEndsTheIntent() {
        let engine = makeEngine()
        engine.startsPlayback = true
        engine.send(.pause)
        #expect(!engine.startsPlayback)
    }

    @Test func toggleThatResolvesToPauseEndsTheIntent() {
        let engine = makeEngine()
        _ = engine.handle(.playback(isPaused: false, elapsed: 1))
        engine.startsPlayback = true
        engine.send(.togglePlay)
        #expect(!engine.startsPlayback)
    }

    @Test(arguments: [PlayerCommand.seek(to: 10), .setVolume(0.5), .toggleMute, .play])
    func otherCommandsKeepTheIntent(_ command: PlayerCommand) {
        let engine = makeEngine()
        engine.startsPlayback = true
        engine.send(command)
        #expect(engine.startsPlayback)
    }

    @Test func stopEndsTheIntent() {
        let engine = makeEngine()
        engine.startsPlayback = true
        engine.stop()
        #expect(!engine.startsPlayback)
    }

    @Test func unavailableEndsTheIntent() {
        let engine = makeEngine()
        engine.startsPlayback = true
        _ = engine.handle(.unavailable(videoId: "abc"))
        #expect(!engine.startsPlayback)
    }

    @Test func snapshotKeepsTheIntentOfAPlayingPlayer() {
        let engine = makeEngine()
        _ = engine.handle(.playback(isPaused: false, elapsed: 5))
        engine.snapshotForRestore()
        #expect(engine.startsPlayback)
    }

    @Test func snapshotOfAPausedPlayerSetsNoIntent() {
        let engine = makeEngine()
        engine.startsPlayback = true
        _ = engine.handle(.playback(isPaused: true, elapsed: 5))
        engine.resumeAt = nil
        engine.snapshotForRestore()
        #expect(!engine.startsPlayback)
    }

    @Test func secondSnapshotKeepsTheFirstIntent() {
        let engine = makeEngine()
        _ = engine.handle(.playback(isPaused: false, elapsed: 5))
        engine.snapshotForRestore()
        _ = engine.handle(.playback(isPaused: true, elapsed: 5))
        engine.snapshotForRestore()
        #expect(engine.startsPlayback)
    }

    @Test func songReportsKeepTheIntentUntilThePagePlays() {
        let engine = makeEngine()
        engine.target = ("abc", nil)
        engine.startsPlayback = true
        _ = engine.handle(.song(makeSong("abc"), artworkWithQuery: nil))
        _ = engine.handle(.song(makeSong("other"), artworkWithQuery: nil))
        #expect(engine.startsPlayback)
    }
}
