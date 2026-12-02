import XCTest

extension XCUIApplication {
    func launchWithFixtures(route: String? = nil, extraArguments: [String] = []) {
        // The tests match English labels, whatever language the app is set to on this Mac.
        launchArguments = ["-UITestFixtures", "-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)"]
            + (route.map { ["-UITestRoute", $0] } ?? [])
            + extraArguments
        launch()
    }
}
