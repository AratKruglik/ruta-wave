import XCTest

/// A track with several artists offers "Go to artist" as a submenu, one entry per artist (#260).
/// In the fixtures "Track 2" and the "Test Video" card list Test Artist and Second Artist.
@MainActor
final class GoToArtistMenuTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testRowSubmenuOpensTheSecondArtist() {
        // Home's Quick picks shows Track 2 without scrolling even in CI's 1024×674 window; a playlist shows only Track 1.
        app.launchWithFixtures()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '^([0-9]+, )?Track 2 With A Fairly Long Name, .*'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.rightClick()
        app.menuItems["Go to artist"].click()
        XCTAssertTrue(app.menuItems["Test Artist"].waitForExistence(timeout: 5))
        app.menuItems["Second Artist"].click()
        XCTAssertTrue(app.staticTexts["34K subscribers"].waitForExistence(timeout: 10), "The second artist's page should open")
    }

    func testCardMenuShowsTheSubmenu() {
        app.launchWithFixtures()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Test Video'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.hover()
        // The player bar's menu has the same label, so take the one on the card.
        let menus = app.menuButtons.matching(identifier: "More actions")
        XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 5))
        let more = menus.allElementsBoundByIndex.first { card.frame.intersects($0.frame) }
        XCTAssertNotNil(more, "The hovered card should offer its menu")
        more?.click()
        app.menuItems["Go to artist"].click()
        app.menuItems["Second Artist"].click()
        XCTAssertTrue(app.staticTexts["34K subscribers"].waitForExistence(timeout: 10), "The second artist's page should open")
    }
}
