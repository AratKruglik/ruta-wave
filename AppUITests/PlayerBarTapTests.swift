import XCTest

/// A click on the player bar's empty area toggles the player page, like the chevron (#242).
@MainActor
final class PlayerBarTapTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testClickingTheBarBackgroundTogglesThePlayerPage() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1", extraArguments: ["-AppleLanguages", "(en)"])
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
}
