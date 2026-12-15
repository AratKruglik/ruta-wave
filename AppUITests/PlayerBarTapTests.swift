import XCTest

/// A click on the player bar's empty area toggles the player page, like the chevron (#242).
@MainActor
final class PlayerBarTapTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testClickingTheBarBackgroundTogglesThePlayerPage() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1")
        let shuffle = app.buttons["Shuffle"].firstMatch
        let artwork = app.buttons["Open player page"].firstMatch
        XCTAssertTrue(artwork.waitForExistence(timeout: 10))
        XCTAssertTrue(shuffle.exists)
        XCTAssertGreaterThan(artwork.frame.minX - shuffle.frame.maxX, 8, "The bar should have empty space between shuffle and the artwork")

        let gapMidX = (shuffle.frame.maxX + artwork.frame.minX) / 2
        let background = shuffle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: gapMidX - shuffle.frame.midX, dy: 0))

        background.click()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 10), "Clicking the bar should open the player page")
        background.click()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["Close player page"].firstMatch)
        wait(for: [closed], timeout: 10)
    }

    func testUpNextButtonOpensThePlayerPageAndStaysOpen() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1")
        let upNext = app.buttons["Up next"].firstMatch
        XCTAssertTrue(upNext.waitForExistence(timeout: 10))
        upNext.click()
        let close = app.buttons["Close player page"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10), "Clicking Up next should open the player page")
        XCTAssertTrue(app.radioButtons["Up next"].firstMatch.exists, "The page tabs should show Up next")
        close.click()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["Close player page"].firstMatch)
        wait(for: [closed], timeout: 10)
    }

    func testUpNextMenuItemOpensThePlayerPage() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1")
        XCTAssertTrue(app.buttons["Up next"].firstMatch.waitForExistence(timeout: 10))
        app.menuBars.menuBarItems["Controls"].click()
        app.menuItems["Up Next"].click()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 10))
    }

    func testReopeningThePlayerPageShowsTheLastTab() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1")
        let lyricsTab = app.radioButtons["Lyrics"].firstMatch
        let lyricsSelected = NSPredicate(format: "value == 1")
        let lyrics = app.buttons["Lyrics"].firstMatch
        XCTAssertTrue(lyrics.waitForExistence(timeout: 10))
        lyrics.click()
        wait(for: [expectation(for: lyricsSelected, evaluatedWith: lyricsTab)], timeout: 10)
        app.buttons["Close player page"].firstMatch.click()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["Close player page"].firstMatch)
        wait(for: [closed], timeout: 10)
        app.buttons["Open player page"].firstMatch.click()
        wait(for: [expectation(for: lyricsSelected, evaluatedWith: lyricsTab)], timeout: 10)
    }
}
