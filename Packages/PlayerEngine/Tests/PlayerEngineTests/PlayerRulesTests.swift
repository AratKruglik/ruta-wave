import Foundation
import SharedKernel
import Testing
@testable import PlayerEngine

struct PlayerRulesTests {
    @Test func allowsPlayerHost() {
        #expect(PlayerRules.isAllowedMainFrameNavigation(URL(string: "https://music.youtube.com/watch?v=x")))
        #expect(PlayerRules.isAllowedMainFrameNavigation(URL(string: "https://music.youtube.com:443/")))
    }

    @Test(arguments: [
        "http://music.youtube.com", "https://evil.example", "https://music.youtube.com.evil.example",
        "https://music.youtube.com@evil.example", "https://user@music.youtube.com", "https://music.youtube.com:8443",
        "javascript:alert(1)", "data:text/html,x", "file:///etc/passwd",
        "https://www.youtube.com/watch?v=x", "https://accounts.google.com/",
    ])
    func rejects(_ url: String) {
        #expect(!PlayerRules.isAllowedMainFrameNavigation(URL(string: url)))
    }

    @Test(arguments: [
        (30.0, 200.0, nil, true), (30, 200, Duration.milliseconds(500), false), (30, 200, Duration.seconds(3), true),
        (199.5, 200, nil, false), (30, 0, nil, true), (199, 200, nil, false), (198.9, 200, nil, true),
        (30, 200, Duration.seconds(2), false), (30, 200, Duration.milliseconds(2001), true),
    ] as [(TimeInterval, TimeInterval, Duration?, Bool)])
    func selfPause(time: TimeInterval, duration: TimeInterval, since: Duration?, expected: Bool) {
        #expect(PlayerRules.isSelfPause(time: time, duration: duration, sinceRequest: since) == expected)
    }

    @Test func rejectsNilURL() {
        #expect(!PlayerRules.isAllowedMainFrameNavigation(nil))
    }

    @Test func trustsOnlyMainFramePlayerOrigin() {
        #expect(PlayerRules.isTrustedMessage(isMainFrame: true, scheme: "https", host: "music.youtube.com", port: 0))
        #expect(PlayerRules.isTrustedMessage(isMainFrame: true, scheme: "https", host: "music.youtube.com", port: 443))
        #expect(!PlayerRules.isTrustedMessage(isMainFrame: false, scheme: "https", host: "music.youtube.com", port: 0))
        #expect(!PlayerRules.isTrustedMessage(isMainFrame: true, scheme: "https", host: "evil.example", port: 0))
        #expect(!PlayerRules.isTrustedMessage(isMainFrame: true, scheme: "http", host: "music.youtube.com", port: 0))
        #expect(!PlayerRules.isTrustedMessage(isMainFrame: true, scheme: "https", host: "music.youtube.com", port: 8443))
    }

    @Test func watchURLShape() {
        #expect(PlayerRules.watchURL(videoId: "abc")?.absoluteString == "https://music.youtube.com/watch?v=abc")
        #expect(PlayerRules.watchURL(videoId: "abc", playlistId: "PL1")?.absoluteString == "https://music.youtube.com/watch?v=abc&list=PL1")
    }

    @Test func recoverHasNoBridgeCall() {
        #expect(PlayerRules.bridgeCall(for: .recover, queue: []) == nil)
    }

    @Test func loadURLForGuestIsWatchURL() {
        #expect(PlayerRules.loadURL(videoId: "abc", playlistId: "PL1", signedIn: false)?.absoluteString == "https://music.youtube.com/watch?v=abc&list=PL1")
    }

    @Test func loadURLForAccountGoesThroughSignin() throws {
        let url = try #require(PlayerRules.loadURL(videoId: "abc", playlistId: "PL1", signedIn: true))
        // Without skip_identity_prompt an account with channels lands on /signin_prompt and never plays (live, 2026-12-01).
        #expect(url.absoluteString == "https://music.youtube.com/signin?action_handle_signin=true&authuser=0&skip_identity_prompt=true&next=/watch%3Fv%3Dabc%26list%3DPL1")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["action_handle_signin", "authuser", "skip_identity_prompt", "next"])
        #expect(items.last?.value == "/watch?v=abc&list=PL1")
        #expect(PlayerRules.isAllowedMainFrameNavigation(url))
    }

    @Test func loadURLForAChannelSignsInAsThatChannel() throws {
        let url = try #require(PlayerRules.loadURL(videoId: "abc", playlistId: nil, signedIn: true, pageId: "123"))
        #expect(url.absoluteString == "https://music.youtube.com/signin?action_handle_signin=true&authuser=0&skip_identity_prompt=true&pageid=123&next=/watch%3Fv%3Dabc")
        #expect(PlayerRules.isAllowedMainFrameNavigation(url))
    }

    @Test func aGuestNeverCarriesAPageId() {
        #expect(PlayerRules.loadURL(videoId: "abc", playlistId: nil, signedIn: false, pageId: "123")?.absoluteString == "https://music.youtube.com/watch?v=abc")
    }

    @Test(arguments: ["12a", "1&next=/evil", ""])
    func aPageIdThatIsNotDigitsBuildsNoURL(_ pageId: String) {
        #expect(PlayerRules.loadURL(videoId: "abc", playlistId: nil, signedIn: true, pageId: pageId) == nil)
    }

    // The watch URL only takes typed ids, so a bad one is stopped before it can be built.
    @Test(arguments: ["a&list=evil", "a#b", "a=b", "", "a b", String(repeating: "a", count: 65)])
    func badIDsCannotReachTheWatchURL(_ id: String) {
        #expect(VideoID(id) == nil && PlaylistID(id) == nil)
    }

    @Test func artworkHosts() {
        #expect(PlayerRules.isAllowedArtworkHost(URL(string: "https://i.ytimg.com/a")!))
        #expect(PlayerRules.isAllowedArtworkHost(URL(string: "https://lh3.googleusercontent.com/a")!))
        #expect(PlayerRules.isAllowedArtworkHost(URL(string: "https://yt3.ggpht.com/a")!))
        #expect(!PlayerRules.isAllowedArtworkHost(URL(string: "http://i.ytimg.com/a")!))
        #expect(!PlayerRules.isAllowedArtworkHost(URL(string: "https://googleusercontent.com.evil.example/a")!))
        #expect(!PlayerRules.isAllowedArtworkHost(URL(string: "https://evilggpht.com/a")!))
    }

    @Test func artworkURLAcceptsGstaticAndUpgradesProtocolRelative() {
        #expect(PlayerRules.artworkURL(from: "https://www.gstatic.com/a.png")?.absoluteString == "https://www.gstatic.com/a.png")
        #expect(PlayerRules.artworkURL(from: "//lh3.googleusercontent.com/a")?.absoluteString == "https://lh3.googleusercontent.com/a")
    }

    @Test(arguments: [
        "https://evilgstatic.com/a.png", "//evil.example/a", "//lh3.googleusercontent.com@evil.example/a",
        "http://www.gstatic.com/a.png",
    ])
    func artworkURLRejectsUntrusted(_ raw: String) {
        #expect(PlayerRules.artworkURL(from: raw) == nil)
    }

    @Test func remoteCommandMapsKnownActions() {
        #expect(PlayerRules.remoteCommand(from: ["action": "play"]) == .play)
        #expect(PlayerRules.remoteCommand(from: ["action": "pause"]) == .pause)
        #expect(PlayerRules.remoteCommand(from: ["action": "nexttrack"]) == .next)
        #expect(PlayerRules.remoteCommand(from: ["action": "previoustrack"]) == .previous)
        #expect(PlayerRules.remoteCommand(from: ["action": "seekto", "time": 42.5]) == .seek(to: 42.5))
    }

    @Test(arguments: [
        ["action": "seekto"], ["action": "seekto", "time": -1.0],
        ["action": "seekto", "time": Double.infinity], ["action": "seekto", "time": "5"], ["time": 1.0],
    ] as [[String: any Sendable]])
    func remoteCommandRefusesUnknownOrInvalid(_ body: [String: any Sendable]) {
        #expect(PlayerRules.remoteCommand(from: body) == nil)
    }

    @Test(arguments: ["seekbackward", "seekforward"])
    func remoteCommandDropsSkipActions(_ action: String) {
        #expect(PlayerRules.remoteCommand(from: ["action": action]) == nil)
    }

    @Test func remoteCommandRefusesNonDictionary() {
        #expect(PlayerRules.remoteCommand(from: "play") == nil)
    }

    @Test func nowPlayingArgumentsCarryFieldsAndDropForeignArtwork() {
        var info = NowPlayingInfo(
            title: "T", artist: "A", album: "Al", artworkURL: URL(string: "https://i.ytimg.com/x.jpg"), duration: 100,
            elapsed: 5, isPlaying: true)
        let fields = PlayerRules.nowPlayingArguments(info)["info"] as? [String: Any]
        #expect(fields?["title"] as? String == "T")
        #expect(fields?["album"] as? String == "Al")
        #expect(fields?["artwork"] as? String == "https://i.ytimg.com/x.jpg")
        #expect(fields?["elapsed"] as? Double == 5)
        #expect(fields?["playing"] as? Bool == true)
        info.artworkURL = URL(string: "https://evil.example/x.jpg")
        info.album = nil
        let foreign = PlayerRules.nowPlayingArguments(info)["info"] as? [String: Any]
        #expect(foreign?["artwork"] == nil)
        #expect(foreign?["album"] == nil)
        #expect(PlayerRules.nowPlayingArguments(nil)["info"] is NSNull)
    }
}
