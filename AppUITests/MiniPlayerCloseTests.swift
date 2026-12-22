import Carbon.HIToolbox
import XCTest

@MainActor
final class MiniPlayerCloseTests: XCTestCase {
    private let app = XCUIApplication()

    func testTheCloseButtonStaysUnderThePointer() {
        let window = openMiniPlayer()
        let content = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        content.hover()
        let close = window.buttons[XCUIIdentifierCloseWindow]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let start = content.screenPoint
        let end = CGVector(dx: close.frame.midX - start.x, dy: close.frame.midY - start.y)
        // The bug was the button vanishing on the way to it, which a single jump never sees.
        for step in 1...8 {
            let part = CGFloat(step) / 8
            content.withOffset(CGVector(dx: end.dx * part, dy: end.dy * part)).hover()
            XCTAssertTrue(close.exists, "Gone at step \(step)")
        }
        XCTAssertTrue(close.isHittable)
        content.withOffset(end).click()
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
    }

    func testCommandWClosesTheMiniPlayer() {
        let window = openMiniPlayer()
        app.typeKey(character(of: kVK_ANSI_W), modifierFlags: .command)
        XCTAssertTrue(window.waitForNonExistence(timeout: 5))
    }

    private func openMiniPlayer() -> XCUIElement {
        app.launchWithFixtures()
        app.typeKey(character(of: kVK_ANSI_M), modifierFlags: [.command, .shift])
        let window = app.windows["Mini Player"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        return window
    }

    /// XCUITest cannot press a Latin letter on a Cyrillic layout, so type what the physical key produces there.
    private func character(of keyCode: Int) -> String {
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        let layout = Unmanaged<CFData>.fromOpaque(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData))
            .takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        _ = layout.withUnsafeBytes {
            UCKeyTranslate(
                $0.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDown), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
        }
        return String(utf16CodeUnits: characters, count: length)
    }
}
