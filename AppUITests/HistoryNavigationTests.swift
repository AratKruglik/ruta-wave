import XCTest

@MainActor
final class HistoryNavigationTests: XCTestCase {
    private let app = XCUIApplication()

    func testBackAndForwardCrossSidebarSections() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1")
        let filter = app.textFields["Filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))

        app.outlines["Sidebar"].staticTexts["Explore"].click()
        XCTAssertTrue(filter.waitForNonExistence(timeout: 5))

        app.toolbars.buttons["Back"].click()
        XCTAssertTrue(filter.waitForExistence(timeout: 5), "Back should return to the playlist")

        app.toolbars.buttons["Forward"].click()
        XCTAssertTrue(filter.waitForNonExistence(timeout: 5), "Forward should return to Explore")
        XCTAssertTrue(app.outlines["Sidebar"].exists)
    }
}
