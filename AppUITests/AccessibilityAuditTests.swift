import XCTest

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testHome() throws {
        launch()
        try expectAndAudit(app.staticTexts["Mixed for you"])
    }

    func testExplore() throws {
        launch(route: "rutawave://explore")
        try expectAndAudit(app.buttons["Relax"])
    }

    func testLibrary() throws {
        launch(route: "rutawave://library")
        try expectAndAudit(app.staticTexts["Enjoy your favourite music"])
        XCTAssertTrue(app.buttons["New playlist"].exists, "New playlist should be a button VoiceOver can reach")
    }

    func testPodcasts() throws {
        launch(route: "rutawave://browse/VLSE")
        try expectAndAudit(app.staticTexts["Enjoy your favourite music"])
    }

    func testSearchResults() throws {
        launch(route: "rutawave://search?q=radiohead")
        try expectAndAudit(app.descendants(matching: .any)["Community playlists"].firstMatch)
    }

    func testPlaylist() throws {
        launch(route: "rutawave://playlist?list=PL1")
        try expectAndAudit(app.descendants(matching: .any)["Test Playlist With A Fairly Long Title"].firstMatch)
    }

    func testPodcast() throws {
        launch(route: "rutawave://browse/MPSPPLpreview")
        try expectAndAudit(app.descendants(matching: .any)["Test Podcast With A Fairly Long Title"].firstMatch)
    }

    func testPlayerPage() throws {
        launch()
        let open = app.buttons["Open player page"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Close player page"].exists, "The closed page stays built and must be hidden from VoiceOver")
        open.click()
        XCTAssertTrue(app.buttons["Close player page"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.sliders["Playback position"].exists)
        try audit(playerPageOverlay: true)
    }

    /// Windows under 1100 pt collapse the sidebar and show the toolbar's Go menu instead (#251).
    func testCollapsedSidebar() throws {
        launch()
        XCTAssertTrue(app.staticTexts["Mixed for you"].waitForExistence(timeout: 10))
        if app.outlines["Sidebar"].exists { app.toolbars.buttons["Toggle sidebar"].click() }
        let go = app.toolbars.descendants(matching: .any)["Go"].firstMatch
        XCTAssertTrue(go.waitForExistence(timeout: 10))
        try audit()
        go.click()
        let library = app.toolbars.menuItems["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.click()
        XCTAssertTrue(app.staticTexts["Enjoy your favourite music"].waitForExistence(timeout: 10))
    }

    private func launch(route: String? = nil) {
        app.launchWithFixtures(route: route)
    }

    private func expectAndAudit(_ element: XCUIElement) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        try audit()
    }

    /// `playerPageOverlay`: `ShellView` lays the player page over the split view, which does not list it as a child (#244).
    private func audit(playerPageOverlay: Bool = false) throws {
        try app.performAccessibilityAudit(for: .all) { issue in
            if playerPageOverlay, issue.auditType == .parentChild, issue.element == nil { return true } // #244
            return self.isKnownIssue(issue)
        }
    }

    /// Entries are added only with a tracked issue number, one `if` per issue, e.g.
    /// `if issue.auditType == .contrast, issue.element?.label == "..." { return true } // #NNN`.
    private func isKnownIssue(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        // The audit misreads this paragraph on CI's 1x screen: its pixels measure 6.3:1, and near-white text (9.1:1) failed too.
        // AppKit exposes a static text's string as its value and may leave the label empty.
        if issue.auditType == .contrast, let text = issue.element,
           [text.label, text.value as? String ?? ""].contains(where: { $0.hasPrefix("A long description sentence.") }) { return true } // #296
        guard let element = issue.element, element.label.isEmpty else { return false }
        // SwiftUI's unlabelled layout containers: the hosting root, the sidebar column and the player page overlay.
        let window = app.windows.firstMatch.frame
        if [.sufficientElementDescription, .parentChild].contains(issue.auditType), element.elementType == .group,
           element.frame.origin == window.origin, element.frame.height == window.height { return true } // #244
        // AppKit's wrapper around a sidebar section header, which holds only the header's text.
        if issue.auditType == .sufficientElementDescription, element.elementType == .group,
           app.outlines["Sidebar"].frame.contains(element.frame),
           element.children(matching: .any).count == 1, element.staticTexts.count == 1 { return true } // #244
        // SwiftUI's lazy stacks and grids: unlabelled containers of labelled rows and cards.
        if issue.auditType == .sufficientElementDescription, element.elementType == .other,
           element.children(matching: .any).count > 0 { return true } // #244
        // The knob AppKit adds inside SwiftUI's Slider; the slider itself is labelled "Volume".
        if issue.auditType == .sufficientElementDescription, element.elementType == .valueIndicator,
           app.sliders["Volume"].frame.contains(element.frame) { return true } // #244
        return false
    }
}
