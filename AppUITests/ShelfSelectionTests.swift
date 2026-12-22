import XCTest

/// Home has two track shelves with the same songs, so each row is taken from its own shelf.
@MainActor
final class ShelfSelectionTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testSelectingInASecondShelfClearsTheFirst() {
        app.launchWithFixtures()
        let first = row(0, in: "Quick picks")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.click()
        XCTAssertTrue(first.isSelected)

        // Over the "Mixed for you" header: a wheel event over a carousel may not reach the page.
        let page = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.74))
        let top = first.frame.minY
        var down: CGFloat = -400
        page.scroll(byDeltaX: 0, deltaY: down)
        if first.frame.minY >= top { down = -down }

        let second = row(1, in: "Top songs")
        scroll(page, by: down, until: second)
        // A Command-click keeps `first` selected within one shelf, so only the other shelf can clear it.
        XCUIElement.perform(withKeyModifiers: .command) { second.click() }
        XCTAssertTrue(second.isSelected)

        scroll(page, by: -down, until: first)
        XCTAssertFalse(first.isSelected)
    }

    private func row(_ index: Int, in shelf: String) -> XCUIElement {
        app.groups[shelf].buttons
            .matching(NSPredicate(format: "label MATCHES '^([0-9]+, )?Track [0-9]+ With A Fairly Long Name, .*'"))
            .element(boundBy: index)
    }

    private func scroll(_ page: XCUICoordinate, by delta: CGFloat, until row: XCUIElement) {
        for _ in 0..<15 where !(row.exists && row.isHittable) {
            page.scroll(byDeltaX: 0, deltaY: delta)
        }
        XCTAssertTrue(row.exists && row.isHittable)
    }
}
