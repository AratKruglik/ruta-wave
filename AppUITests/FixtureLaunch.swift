import XCTest

extension XCUIApplication {
    /// Every Mac gets the same layout: English labels, a window that fits the CI runner's 1024×768 screen
    /// (not the size saved in this Mac's defaults), no tooltips under a resting pointer, and the sidebar open.
    func launchWithFixtures(route: String? = nil, extraArguments: [String] = []) {
        launchArguments = [
            "-UITestFixtures", "-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)",
            "-NSWindow Frame main-AppWindow-1", "0 60 1024 674 0 0 1024 768",
            "-NSInitialToolTipDelay", "1000000",
        ]
            + (route.map { ["-UITestRoute", $0] } ?? [])
            + extraArguments
        launch()
        // The window is narrower than the auto-collapse width, so the sidebar starts hidden.
        let toggle = toolbars.buttons["Toggle sidebar"]
        if toggle.waitForExistence(timeout: 10), !outlines["Sidebar"].exists {
            toggle.click()
        }
    }
}
