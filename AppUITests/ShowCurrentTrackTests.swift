import XCTest

/// ⌘J with no page listing the playing track and no source page falls back to the player page.
@MainActor
final class ShowCurrentTrackTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testShowCurrentTrackOpensThePlayerPageWithoutASource() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1", extraArguments: ["-AppleLanguages", "(en)"])
        XCTAssertTrue(app.buttons["Open player page"].firstMatch.waitForExistence(timeout: 10))
        let item = app.menuBars.menuItems["Show Current Track"]
        XCTAssertTrue(item.exists)
        item.click()
        XCTAssertTrue(app.buttons["Close player page"].firstMatch.waitForExistence(timeout: 10))
    }
}
