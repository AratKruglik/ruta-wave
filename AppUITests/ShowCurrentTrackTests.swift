import XCTest

/// ⌘J scrolls Library Songs or History to the playing track; with no listing page and no source page it opens the player page.
@MainActor
final class ShowCurrentTrackTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testShowCurrentTrackOpensThePlayerPageWithoutASource() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1")
        XCTAssertTrue(app.buttons["Open player page"].firstMatch.waitForExistence(timeout: 10))
        let item = app.menuBars.menuItems["Show Current Track"]
        XCTAssertTrue(item.exists)
        item.click()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 10))
    }

    func testShowCurrentTrackStaysOnLibrarySongs() {
        launchLibrarySongs()
        play(2)
        showCurrentTrack()
        assertRowShownWithoutThePlayerPage(2)
        XCTAssertTrue(app.radioButtons["Songs"].firstMatch.exists)
    }

    func testShowCurrentTrackStaysOnHistory() {
        launchHistory()
        play(2)
        showCurrentTrack()
        assertRowShownWithoutThePlayerPage(2)
        XCTAssertTrue(app.staticTexts["Yesterday"].exists)
    }

    /// Tells the copies apart only with the longer History fixture from the plan: Track 2 again in an older day.
    func testShowCurrentTrackPicksTheNewestHistoryEntry() {
        launchHistory()
        play(2)
        row(1).scroll(byDeltaX: 0, deltaY: -1000)
        showCurrentTrack()
        assertRowShownWithoutThePlayerPage(2)
    }

    /// Needs the longer History fixture from the plan: Track 8 in a day far below the window.
    func testShowCurrentTrackScrollsHistoryToAFarDay() {
        launchHistory()
        app.outlines["Sidebar"].staticTexts["Library"].click()
        app.radioButtons["Songs"].firstMatch.click()
        XCTAssertTrue(row(1).waitForExistence(timeout: 10))
        row(1).scroll(byDeltaX: 0, deltaY: -1000)
        play(8)
        app.toolbars.buttons["Back"].click()
        XCTAssertTrue(app.staticTexts["Yesterday"].waitForExistence(timeout: 10))
        XCTAssertFalse(row(8).exists && row(8).isHittable, "Track 8 must start off screen")
        showCurrentTrack()
        assertRowShownWithoutThePlayerPage(8)
    }

    func testShowCurrentTrackClosesThePlayerPageOverLibrarySongs() {
        launchLibrarySongs()
        play(2)
        app.buttons["Open player page"].firstMatch.click()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 10))
        showCurrentTrack()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForNonExistence(timeout: 5))
        assertRowShownWithoutThePlayerPage(2)
        XCTAssertTrue(app.radioButtons["Songs"].firstMatch.exists)
    }

    func testShowCurrentTrackStaysOnLibrarySongsAfterBackFromAnAlbum() {
        launchLibrarySongs()
        play(2)
        app.scrollViews.buttons["Test Album"].firstMatch.click()
        XCTAssertTrue(app.radioButtons["Songs"].firstMatch.waitForNonExistence(timeout: 10))
        app.toolbars.buttons["Back"].click()
        XCTAssertTrue(app.radioButtons["Songs"].firstMatch.waitForExistence(timeout: 10))
        showCurrentTrack()
        assertRowShownWithoutThePlayerPage(2)
        XCTAssertTrue(app.radioButtons["Songs"].firstMatch.exists)
    }

    /// Guard: passes before the feature too.
    func testShowCurrentTrackFallsBackWhenTheFilterHidesTheTrack() {
        launchLibrarySongs()
        play(1)
        let filter = app.textFields["Filter"]
        filter.click()
        filter.typeText("Track 2")
        XCTAssertTrue(row(1).waitForNonExistence(timeout: 5))
        showCurrentTrack()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 10))
    }

    /// Guard: passes before the feature too.
    func testShowCurrentTrackFallsBackOnLibraryAlbumsAfterSongs() {
        launchLibrarySongs()
        play(2)
        app.radioButtons["Albums"].firstMatch.click()
        XCTAssertTrue(rows.firstMatch.waitForNonExistence(timeout: 10))
        showCurrentTrack()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 10))
    }

    /// The stack is rebuilt with Library covered by the album, which must not take over its registration.
    func testShowCurrentTrackStaysOnLibrarySongsAfterSwitchingSectionsOverAnAlbum() {
        launchLibrarySongs()
        play(2)
        openAlbum()
        app.outlines["Sidebar"].staticTexts["Home"].click()
        app.outlines["Sidebar"].staticTexts["Library"].click()
        // Back walks the visits: Home, the album again, then the root under it.
        for _ in 0..<3 { app.toolbars.buttons["Back"].click() }
        XCTAssertTrue(app.radioButtons["Songs"].firstMatch.waitForExistence(timeout: 10))
        showCurrentTrack()
        assertRowShownWithoutThePlayerPage(2)
        XCTAssertTrue(app.radioButtons["Songs"].firstMatch.exists)
    }

    func testShowCurrentTrackStaysOnHistoryAfterBackFromAnAlbum() {
        launchHistory()
        play(2)
        openAlbum()
        app.toolbars.buttons["Back"].click()
        XCTAssertTrue(app.staticTexts["Yesterday"].waitForExistence(timeout: 10))
        showCurrentTrack()
        assertRowShownWithoutThePlayerPage(2)
        XCTAssertTrue(app.staticTexts["Yesterday"].exists)
    }

    func testShowCurrentTrackStaysOnFilteredLibrarySongs() {
        launchLibrarySongs()
        play(2)
        let filter = app.textFields["Filter"]
        filter.click()
        filter.typeText("Track 2")
        XCTAssertTrue(row(1).waitForNonExistence(timeout: 5))
        showCurrentTrack()
        assertRowShownWithoutThePlayerPage(2)
    }

    /// The fixture queue names no source playlist, so the fallback is the player page.
    func testShowCurrentTrackFallsBackOnLibraryPlaylistsAfterSongs() {
        launchLibrarySongs()
        play(2)
        app.radioButtons["Playlists"].firstMatch.click()
        XCTAssertTrue(rows.firstMatch.waitForNonExistence(timeout: 10))
        showCurrentTrack()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 10))
    }

    private func openAlbum() {
        app.scrollViews.buttons["Test Album"].firstMatch.click()
        XCTAssertTrue(app.radioButtons["Songs"].firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Yesterday"].waitForNonExistence(timeout: 10))
    }

    private var rows: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label MATCHES '^([0-9]+, )?Track [0-9]+ With A Fairly Long Name, .*'"))
    }

    private func row(_ number: Int) -> XCUIElement {
        rows.matching(NSPredicate(format: "label MATCHES %@", "^([0-9]+, )?Track \(number) .*")).firstMatch
    }

    private func launchLibrarySongs() {
        app.launchWithFixtures(route: "rutawave://library", extraArguments: ["-UITestTrackLists"])
        app.radioButtons["Songs"].firstMatch.click()
        XCTAssertTrue(row(1).waitForExistence(timeout: 10))
    }

    /// The fixtures are a guest, who has no Account menu, so History is reachable only as the launch route.
    private func launchHistory() {
        app.launchWithFixtures(route: "rutawave://history", extraArguments: ["-UITestTrackLists"])
        XCTAssertTrue(app.staticTexts["Yesterday"].waitForExistence(timeout: 10))
    }

    /// Double-clicks the title: the row's middle holds a link and its edges hold buttons.
    private func play(_ number: Int) {
        row(number).coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)).doubleClick()
        XCTAssertTrue(app.buttons["Track \(number) With A Fairly Long Name"].waitForExistence(timeout: 5))
    }

    private func showCurrentTrack() {
        app.menuBars.menuItems["Show Current Track"].click()
    }

    private func assertRowShownWithoutThePlayerPage(_ number: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 2), "The player page opened", file: file, line: line)
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: row(number))
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: 5), .completed, "Track \(number) is not on screen", file: file, line: line)
    }
}
