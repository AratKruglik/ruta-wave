import Foundation
import Testing

@Suite struct FixturePrivacyTests {
    private static let directory = Bundle.module.resourceURL!.appendingPathComponent("Fixtures")

    private static let fixtures: [URL] = {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }()

    private static let forbidden: [(name: String, pattern: String)] = [
        ("cookie assignment", #"\b(SAPISID|__Secure-[0-9A-Za-z-]+|SID|HSID|SSID|APISID|LOGIN_INFO)="#),
        ("cookie or auth key", #""(SAPISID|Authorization|Cookie)""#),
        ("email address", #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#),
        ("visitor or account key", #""(visitorData|VISITOR_DATA|responseContext|activeAccountHeaderRenderer|accountName)""#),
        ("unscrubbed token", #""(continuation|token|feedbackToken|videoPlaybackPositionFeedbackToken)"\s*:\s*"(?!PLACEHOLDER_)"#),
        ("masked name with a live channel link", #""browseId":\s*"(?!UCplaceholder)[^"]*"\s*\}\s*\},\s*"text":\s*"Placeholder Name""#),
        ("player payload key or cpn", #""(responseContext|streamingData|playbackTracking|attestation)"|[?&]cpn="#),
    ]

    @Test func fixtureDirectoryIsNotEmpty() {
        #expect(!Self.fixtures.isEmpty)
    }

    @Test(arguments: fixtures)
    func fixtureHoldsNoPersonalData(_ file: URL) throws {
        let found = try Self.violations(in: String(contentsOf: file, encoding: .utf8))
        #expect(found.isEmpty, "\(file.lastPathComponent) contains \(found)")
    }

    private static func violations(in text: String) throws -> [String] {
        try forbidden.filter { try text.firstMatch(of: Regex($0.pattern)) != nil }.map(\.name)
    }

    @Test func guardRejectsLeakedValuesAndAcceptsPlaceholders() throws {
        let leaked = #"{"visitorData":"abc","continuation":"RealToken","mail":"a@b.com","c":"SAPISID=x","Cookie":"y","playbackTracking":{},"u":"https://x/?cpn=abc","r":{"navigationEndpoint":{"browseEndpoint":{"browseId":"UCreal"}},"text":"Placeholder Name"}}"#
        #expect(try Self.violations(in: leaked).count == Self.forbidden.count)
        #expect(try Self.violations(in: #"{"continuation":"PLACEHOLDER_CONTINUATION_1","videoDetails":{}}"#).isEmpty)
    }
}
