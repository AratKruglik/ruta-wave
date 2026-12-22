import XCTest

/// ↑/↓, ⇧↑/↓ and Return in every track list. Needs Keyboard Navigation like KeyboardFocusTests.
/// In the fixtures "Track 3" is unavailable in Album and Playlist, and Return on it must do nothing.
@MainActor
final class TrackListKeyboardTests: XCTestCase {
    private let app = XCUIApplication()
    private let focused = NSPredicate(format: "hasKeyboardFocus == true")
    private let rowPredicate = NSPredicate(format: "label MATCHES '^([0-9]+, )?Track [0-9]+ With A Fairly Long Name, .*'")

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testPlaylist() {
        launch("rutawave://playlist?list=PL1")
        walk(unavailableRow: 3)
    }

    func testAlbum() {
        launch("rutawave://browse/MPREb1")
        walk(unavailableRow: 3)
    }

    func testLibrarySongs() {
        launch("rutawave://library", expectsRows: false)
        app.radioButtons["Songs"].firstMatch.click()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        walk()
    }

    func testSearchTopSongs() {
        launch("rutawave://search?q=radiohead")
        walk()
    }

    func testSearchFilteredSongs() {
        launch("rutawave://search?q=radiohead")
        app.buttons["Songs"].firstMatch.click()
        walk()
    }

    func testUpNext() {
        launch(nil)
        app.buttons["Open player page"].firstMatch.click()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        tabOntoRow(in: app.outlines)
        press(.downArrow, times: 3)
        assertSelected([3])
        press(.downArrow)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["Track 4 With A Fairly Long Name"].waitForExistence(timeout: 5))
    }

    func testHistoryKeepsARepeatedSongAsTwoRows() {
        launch("rutawave://history")
        tabOntoRow()
        press(.downArrow, times: 4)
        let repeated = rows.matching(NSPredicate(format: "label MATCHES '^Track 1 .*'"))
        XCTAssertEqual(repeated.count, 2)
        XCTAssertFalse(repeated.element(boundBy: 0).isSelected)
        XCTAssertTrue(repeated.element(boundBy: 1).isSelected)
    }

    /// PreviewPlayer ignores togglePlay, so this proves only that Space activates no row; the toggle itself is a manual check.
    func testSpaceAfterArrowsActivatesNoRow() {
        launch("rutawave://library", expectsRows: false)
        app.radioButtons["Songs"].firstMatch.click()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        tabOntoRow()
        press(.downArrow)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["Track 1 With A Fairly Long Name"].waitForExistence(timeout: 5))
        press(.downArrow)
        app.typeKey(.space, modifierFlags: [])
        XCTAssertFalse(app.buttons["Track 2 With A Fairly Long Name"].exists, "Space must not play the cursor row")
        assertSelected([2])
    }

    func testUpArrowWithNothingSelectedPicksTheLastRow() {
        launch("rutawave://playlist?list=PL1")
        tabOntoRow()
        press(.upArrow)
        XCTAssertEqual(selectedRows.count, 1)
        XCTAssertFalse(row(1).isSelected)
    }

    func testFilterFieldKeepsItsArrows() {
        launch("rutawave://playlist?list=PL1")
        XCTAssertTrue(app.textFields["Filter"].waitForExistence(timeout: 10))
        let filter = app.textFields.matching(NSPredicate(format: "label == %@", "Filter"))
        for _ in 0..<40 where !filter.matching(focused).firstMatch.exists { app.typeKey(.tab, modifierFlags: []) }
        XCTAssertTrue(filter.matching(focused).firstMatch.exists, "Tab never reached the filter")
        press(.downArrow, times: 2)
        XCTAssertEqual(selectedRows.count, 0)
    }

    func testClickSelectsAndDoubleClickPlays() {
        launch("rutawave://playlist?list=PL1")
        let playing = app.buttons["Track 2 With A Fairly Long Name"]
        // On the title: the row's middle holds a link and its edges hold buttons.
        let title = row(2).coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25))
        title.click()
        assertSelected([2])
        XCTAssertFalse(playing.waitForExistence(timeout: 2), "A single click must not play")
        title.doubleClick()
        XCTAssertTrue(playing.waitForExistence(timeout: 5))
        press(.downArrow)
        assertSelected([3])
    }

    private var rows: XCUIElementQuery { app.buttons.matching(rowPredicate) }
    private var selectedRows: XCUIElementQuery { rows.matching(NSPredicate(format: "isSelected == true")) }

    private func row(_ number: Int) -> XCUIElement {
        rows.matching(NSPredicate(format: "label MATCHES %@", "^([0-9]+, )?Track \(number) .*")).firstMatch
    }

    private func launch(_ route: String?, expectsRows: Bool = true) {
        app.launchWithFixtures(route: route, extraArguments: ["-AppleKeyboardUIMode", "2", "-UITestTrackLists"])
        if route != nil, expectsRows { XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10)) }
    }

    /// Up next's rows are not tab stops: its list is.
    private func tabOntoRow(in container: XCUIElementQuery? = nil) {
        for _ in 0..<40 {
            app.typeKey(.tab, modifierFlags: [])
            if (container ?? rows).matching(focused).firstMatch.exists { return }
        }
        XCTFail("Tab never reached a track row")
    }

    private func press(_ key: XCUIKeyboardKey, times: Int = 1, modifierFlags: XCUIElement.KeyModifierFlags = []) {
        for _ in 0..<times { app.typeKey(key, modifierFlags: modifierFlags) }
    }

    private func assertSelected(_ numbers: [Int], file: StaticString = #filePath, line: UInt = #line) {
        for number in 1...8 {
            let row = row(number)
            if numbers.contains(number) {
                XCTAssertTrue(row.waitForExistence(timeout: 5) && becomes(row, selected: true), "Track \(number) should be selected", file: file, line: line)
            } else if row.exists {
                XCTAssertTrue(becomes(row, selected: false), "Track \(number) should not be selected", file: file, line: line)
            }
        }
    }

    /// A slow machine can still be handling the last key press.
    private func becomes(_ row: XCUIElement, selected: Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(5)
        while row.isSelected != selected {
            guard Date.now < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return true
    }

    /// Tab onto row 1, then ↓×3 ends on row 3 (the first ↓ selects row 1 when nothing is selected).
    private func walk(unavailableRow: Int? = nil) {
        tabOntoRow()
        press(.downArrow, times: 3)
        assertSelected([3])
        if unavailableRow == 3 {
            let title = app.buttons["A Very Long Track Title That Must Truncate In The Player Bar"]
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(title.exists, "Return on an unavailable row must not play it")
            assertSelected([3])
        }
        press(.downArrow, modifierFlags: .shift)
        assertSelected([3, 4])
        press(.upArrow, times: 2, modifierFlags: .shift)
        assertSelected([2, 3])
        press(.downArrow, times: 2)
        assertSelected([4])
        press(.upArrow)
        assertSelected([3])
        press(.downArrow)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["Track 4 With A Fairly Long Name"].waitForExistence(timeout: 5), "Return should play the cursor row")
        assertSelected([4])
    }
}
