import XCTest

/// A click on a name inside a track row opens that page instead of playing the row (#227).
@MainActor
final class NameLinkTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testArtistNameInATrackRowOpensTheArtist() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1")
        let link = app.buttons.matching(NSPredicate(format: "label == 'Test Artist'")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10), "The artist in a track row should be a link")
        link.click()
        XCTAssertTrue(app.staticTexts["1.2M subscribers"].waitForExistence(timeout: 10), "The artist page should open")
    }
}
