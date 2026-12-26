import Testing

@testable import SharedKernel

@Suite struct IDsTests {
    static let valid = ["a", "-", "_", "dQw4w9WgXcQ", "PL-_09azAZ", String(repeating: "a", count: 64)]
    static let invalid = ["", String(repeating: "a", count: 65), "é", "\r\n", "a b", "a/b", "a\u{0301}", "a\n"]

    @Test(arguments: valid) func acceptsValid(_ raw: String) {
        #expect(VideoID(raw)?.rawValue == raw)
        #expect(PlaylistID(raw)?.rawValue == raw)
        #expect(BrowseID(raw)?.rawValue == raw)
        #expect(ChannelID(raw)?.rawValue == raw)
    }

    @Test(arguments: invalid) func rejectsInvalid(_ raw: String) {
        #expect(VideoID(raw) == nil)
        #expect(PlaylistID(raw) == nil)
        #expect(BrowseID(raw) == nil)
        #expect(ChannelID(raw) == nil)
    }
}
