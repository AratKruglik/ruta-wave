import XCTest

/// ⌘F focuses the page's filter, typing stays in it, and Esc clears and then leaves it.
@MainActor
final class ListFilterTests: XCTestCase {
    private let app = XCUIApplication()
    private let focused = NSPredicate(format: "hasKeyboardFocus == true")
    private let notFocused = NSPredicate(format: "hasKeyboardFocus == false")

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testFindFocusesTheFilterAndEscClearsThenLeaves() {
        app.launchWithFixtures(route: "rutawave://playlist?list=PL1")
        let filter = app.textFields["Filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))

        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(filter.wait(for: focused))

        app.typeText("a b")
        XCTAssertEqual(filter.value as? String, "a b")

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(filter.value as? String ?? "", "")
        XCTAssertTrue(filter.wait(for: focused))

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(filter.wait(for: notFocused))
    }
}

private extension XCUIElement {
    func wait(for predicate: NSPredicate, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
