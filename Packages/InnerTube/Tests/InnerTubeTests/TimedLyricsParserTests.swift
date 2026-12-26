import Foundation
import Testing
@testable import InnerTube
import Lyrics

@Suite struct TimedLyricsParserTests {
    private static func answer(_ lines: [(text: String, start: String?)], ends: [String?] = []) -> Data {
        let rows = lines.enumerated().map { index, line in
            let end = index < ends.count ? ends[index].map { #","endTimeMilliseconds":"\#($0)""# } ?? "" : ""
            let cue = line.start.map { #","cueRange":{"startTimeMilliseconds":"\#($0)"\#(end)}"# } ?? ""
            return #"{"lyricLine":"\#(line.text)"\#(cue)}"#
        }
        let model = #"{"timedLyricsModel":{"lyricsData":{"timedLyricsData":[\#(rows.joined(separator: ","))],"sourceMessage":"Source: Test"}}}"#
        return Data(#"{"contents":{"elementRenderer":{"newElement":{"type":{"componentType":{"model":\#(model)}}}}}}"#.utf8)
    }

    @Test func timedFixtureGivesAscendingLines() throws {
        let lyrics = try #require(try TimedLyricsParser.parse(Fixture.data("timed-lyrics")))
        #expect(lyrics.lines.count == 8)
        #expect(lyrics.lines.first?.text == "Placeholder line 1")
        #expect(lyrics.lines.first?.start == 0.17)
        #expect(lyrics.lines.first?.end == 7.12)
        #expect(lyrics.lines.first?.words.isEmpty == false)
        #expect(lyrics.timing == .estimated)
        #expect(lyrics.lines.map(\.start) == lyrics.lines.map(\.start).sorted())
        #expect(lyrics.source == "Source: Musixmatch")
    }

    @Test func linesWithoutTimesAreNil() throws {
        #expect(try TimedLyricsParser.parse(Fixture.data("timed-lyrics-untimed")) == nil)
    }

    @Test func messageIsNil() throws {
        #expect(try TimedLyricsParser.parse(Fixture.data("timed-lyrics-none")) == nil)
    }

    @Test func unknownShapeIsUnexpected() {
        #expect(throws: InnerTubeError.unexpectedResponse) { try TimedLyricsParser.parse(Data(#"{"contents":{}}"#.utf8)) }
        #expect(throws: InnerTubeError.unexpectedResponse) { try TimedLyricsParser.parse(Data("nope".utf8)) }
    }

    @Test func nonNumericStartIsUnexpected() {
        #expect(throws: InnerTubeError.unexpectedResponse) { try TimedLyricsParser.parse(Self.answer([("a", "soon")])) }
        for start in ["nan", "1e3", "-1"] {
            #expect(throws: InnerTubeError.unexpectedResponse) { try TimedLyricsParser.parse(Self.answer([("a", start)])) }
        }
    }

    @Test func zeroLinesIsNil() throws {
        #expect(try TimedLyricsParser.parse(Self.answer([])) == nil)
    }

    @Test func blankLinesAreDroppedAndOrderIsSorted() throws {
        let lyrics = try #require(try TimedLyricsParser.parse(Self.answer([("b", "2000"), ("  ", "1500"), ("a", "1000")])))
        #expect(lyrics.lines.map(\.text) == ["a", "b"])
        #expect(lyrics.lines.map(\.start) == [1, 2])
    }

    @Test func endsFallBackToTheNextStart() throws {
        let data = Self.answer([("a b", "1000"), ("c d", "3000"), ("e f", "5000"), ("g h", "7000")], ends: ["1000", "2500", "9000", "soon"])
        let lines = try #require(try TimedLyricsParser.parse(data)).lines
        #expect(lines[0].end == 3)
        #expect(lines[1].end == 5)
        #expect(lines[2].end == 7)
        #expect(lines[3].end == nil)
        #expect(lines[3].words.isEmpty)
    }

    @Test func nonStringEndFallsBackToTheNextStart() throws {
        let json = try #require(String(data: Self.answer([("a b", "1000"), ("c", "3000")], ends: ["2000"]), encoding: .utf8))
        let data = Data(json.replacingOccurrences(of: "\"endTimeMilliseconds\":\"2000\"", with: "\"endTimeMilliseconds\":2000").utf8)
        let lines = try #require(try TimedLyricsParser.parse(data)).lines
        #expect(lines.count == 2)
        #expect(lines[0].end == 3)
    }

    @Test func lastLineWithoutEndIsLineOnly() throws {
        let lines = try #require(try TimedLyricsParser.parse(Self.answer([("a", "1000")]))).lines
        #expect(lines[0].end == nil)
        #expect(lines[0].words.isEmpty)
    }

    @Test func sameStartLinesLoseTheZeroLengthOneToLineOnly() throws {
        let data = Self.answer([("a b", "1000"), ("c d", "1000")], ends: ["2000", "3000"])
        let lines = try #require(try TimedLyricsParser.parse(data)).lines
        #expect(lines.count == 2)
        #expect(lines.filter { $0.words.isEmpty }.count == 1)
    }

}
