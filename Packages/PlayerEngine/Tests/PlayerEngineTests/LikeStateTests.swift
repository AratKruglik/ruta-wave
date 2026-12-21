import Foundation
import Playback
import SharedKernel
import Testing
@testable import PlayerEngine

@MainActor
struct LikeStateTests {
    private func makeSong(_ id: VideoID) -> SongInfo {
        SongInfo(videoId: id, title: "T", artist: "A", album: nil, artworkURL: nil, duration: 100,
                 elapsed: 0, isPaused: false, playlistId: nil, url: URL(string: "https://music.youtube.com/watch?v=\(id)")!)
    }

    private func makeEngine() -> PlayerEngine { PlayerEngine { _ in true } }

    @Test func reportForAnotherVideoDoesNotChangeTheCurrentTrack() {
        let engine = makeEngine()
        engine.commit(makeSong("a"))
        #expect(engine.handle(.like(.like, videoId: "b")) == nil)
        #expect(engine.like == .indifferent)
    }

    @Test func reportForNextVideoIsAppliedWhenItCommits() {
        let engine = makeEngine()
        engine.commit(makeSong("a"))
        _ = engine.handle(.like(.like, videoId: "b"))
        #expect(engine.like == .indifferent)
        engine.commit(makeSong("b"))
        #expect(engine.like == .like)
    }

    @Test func likedTrackDoesNotLeakOntoTheNextOne() async {
        let engine = makeEngine()
        engine.commit(makeSong("a"))
        _ = engine.handle(.like(.like, videoId: "a"))
        let events = engine.events()
        engine.commit(makeSong("b"))
        #expect(engine.like == .indifferent)
        engine.stop()
        var seen: [PlaybackEvent] = []
        for await event in events {
            if event == .stopped { break }
            seen.append(event)
        }
        #expect(seen == [.songChanged(makeSong("b")), .likeChanged(.indifferent)])
    }

    @Test func stopDropsAReportForASongThatNeverCommitted() {
        let engine = makeEngine()
        engine.commit(makeSong("a"))
        _ = engine.handle(.like(.like, videoId: "b"))
        engine.stop()
        engine.commit(makeSong("b"))
        #expect(engine.like == .indifferent)
    }
}
