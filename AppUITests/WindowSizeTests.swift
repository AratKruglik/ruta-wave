import XCTest

@MainActor
final class WindowSizeTests: XCTestCase {
    private let app = XCUIApplication()

    func testShowingTheSidebarAtTheMinimumWidthKeepsTheWindowWidth() {
        assertSidebarShows(inWindowOfWidth: 720)
    }

    /// Below the auto-collapse width, where a grown window would cross it and clear the choice.
    func testShowingTheSidebarBelowTheCollapseWidthKeepsItOpen() {
        assertSidebarShows(inWindowOfWidth: 960)
    }

    /// The sidebar's 240 pt takes a 900 pt window past the collapse threshold for a moment.
    func testShowingTheSidebarJustBelowTheCollapseWidthKeepsItOpen() {
        assertSidebarShows(inWindowOfWidth: 900)
    }

    private func assertSidebarShows(inWindowOfWidth requested: Int) {
        app.launchArguments = [
            "-UITestFixtures", "-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)",
            "-NSWindow Frame main-AppWindow-1", "0 60 \(requested) 674 0 0 1800 1100",
        ]
        app.launch()
        let window = app.windows.firstMatch
        let toggle = app.toolbars.buttons["Toggle sidebar"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        let width = window.frame.width
        XCTAssertEqual(width, CGFloat(requested))
        toggle.click()
        XCTAssertTrue(app.outlines["Sidebar"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(window.frame.width, width)
        XCTAssertTrue(app.outlines["Sidebar"].exists, "The sidebar should stay open")
    }
}
