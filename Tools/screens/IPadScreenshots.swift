import Foundation
import UIKit
import XCTest

final class IPadScreenshots: XCTestCase {
    @MainActor
    func testScreenshots() throws {
        continueAfterFailure = false

        let manifest = try XCTUnwrap(Bundle(for: IPadScreenshots.self).url(forResource: "ipad", withExtension: "txt"))
        let rows = try String(contentsOf: manifest, encoding: .utf8).split(whereSeparator: \.isNewline)
        let app = XCUIApplication()
        var windowedApps = false
        defer {
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
            if windowedApps { try? selectMultitaskingMode("Full Screen Apps") }
        }

        for row in rows {
            let fields = row.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let orientation = fields.first, !orientation.hasPrefix("#") else { continue }
            XCTAssertGreaterThanOrEqual(fields.count, 3, "Expected orientation, name and launch arguments")
            XCTAssertTrue(["portrait", "landscape", "narrow", "windowed"].contains(orientation), "Unknown orientation: \(orientation)")

            // windowed: a landscape window in Windowed Apps mode that is wide (regular) but not full screen.
            let windowed = orientation == "windowed"
            let landscape = orientation == "landscape" || windowed
            let narrow = orientation == "narrow"
            XCUIDevice.shared.orientation = landscape ? .landscapeRight : .portrait
            if narrow || windowed, !windowedApps {
                try selectMultitaskingMode("Windowed Apps")
                windowedApps = true
            }
            for look in ["night", "light"] {
                app.launchArguments = ["-onboarded", "YES", "-kAppearance", look] + Array(fields.dropFirst(2))
                app.launch()

                let window = app.windows.firstMatch
                let name = "\(orientation)-\(fields[1])-\(look)"
                XCTAssertTrue(window.waitForExistence(timeout: 10), "Missing window for \(name)")
                let sidebar = app.buttons["kairos-sidebar-toggle"]
                if narrow {
                    let draft = "Unsent iPad draft"
                    let composer = app.descendants(matching: .any)["kairos-bot-composer"].firstMatch
                    if fields[1] == "draft" {
                        if window.frame.width < 600 { resize(window, to: 680) }
                        XCTAssertTrue(sidebar.waitForExistence(timeout: 10))
                        XCTAssertTrue(composer.waitForExistence(timeout: 10))
                        composer.tap()
                        let hasFocus = NSPredicate(format: "hasKeyboardFocus == true")
                        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hasFocus, object: composer)], timeout: 5) != .completed {
                            composer.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
                            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hasFocus, object: composer)], timeout: 5)
                        }
                        composer.typeText(draft)
                        let hideKeyboard = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] %@", "Hide Keyboard")).firstMatch
                        if hideKeyboard.exists { hideKeyboard.tap() }
                    }
                    if window.frame.width >= 600 { resize(window, to: 500) }
                    waitForWindow(window, named: name) { $0.width < 600 }
                    let compact = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sidebar)
                    XCTAssertEqual(XCTWaiter.wait(for: [compact], timeout: 10), .completed, "Sidebar should disappear at compact width")
                    if fields[1] == "draft" {
                        XCTAssertEqual(composer.value as? String, draft, "Resizing must keep the bot chat and its draft")
                    }
                } else if windowed {
                    let home = XCUIApplication(bundleIdentifier: "com.apple.springboard").frame
                    let screen = max(home.width, home.height)
                    // Windowed Apps mode, so the window controls sit in the window's corner. A relaunch opens at full
                    // size (no controls), and a corner drag that stays near full width snaps back to it. So: down to
                    // narrow first, as the narrow rows do, then out to a wide window short of the screen.
                    if window.frame.width > screen - 200 {
                        resize(window, to: 500)
                        waitForWindow(window, named: name) { $0.width < 600 }
                    }
                    if window.frame.width < 760 { resize(window, to: min(960, screen - 300), lift: 0) }
                    waitForWindow(window, named: name) { frame in frame.width >= 600 && frame.width < screen - 100 }
                    XCTAssertTrue(sidebar.waitForExistence(timeout: 10), "Missing regular-width sidebar for \(name)")
                } else {
                    waitForWindow(window, named: name) { frame in
                        frame.width >= 600 && (landscape ? frame.width > frame.height : frame.height > frame.width)
                    }
                    if ["home", "chat", "bot-chat", "make", "library", "desktop", "sidebar-collapsed"].contains(fields[1]) {
                        XCTAssertTrue(sidebar.waitForExistence(timeout: 10), "Missing regular-width sidebar for \(name)")
                    }
                }

                let png = XCUIScreen.main.screenshot().pngRepresentation
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = "kairos-\(name)--"
                attachment.lifetime = .keepAlways
                add(attachment)
                app.terminate()
            }
        }
    }

    @MainActor
    private func selectMultitaskingMode(_ mode: String) throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        defer { settings.terminate() }
        let page = settings.staticTexts["Multitasking & Gestures"].firstMatch
        guard page.waitForExistence(timeout: 10) else {
            throw ScreenshotError("Could not find Multitasking & Gestures in iPad Settings")
        }
        page.tap()
        let option = settings.staticTexts[mode].firstMatch
        guard option.waitForExistence(timeout: 10) else {
            throw ScreenshotError("Could not find \(mode) in iPad Settings")
        }
        option.tap()
    }

    @MainActor
    private func resize(_ window: XCUIElement, to width: CGFloat, lift: CGFloat = 55) {
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 0.995, dy: 0.995))
        let target = corner.withOffset(CGVector(dx: width - window.frame.width, dy: -lift))
        corner.press(forDuration: 0.05, thenDragTo: target)
    }

    @MainActor
    private func waitForWindow(_ window: XCUIElement, named name: String, matching: @escaping (CGRect) -> Bool) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            window.exists && window.frame.height > 0 && matching(window.frame)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, "Unexpected window frame for \(name): \(window.frame)")
    }

    private struct ScreenshotError: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }
}
