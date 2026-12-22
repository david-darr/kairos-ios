import XCTest

/// Real taps in a long chat (run with AREA=chat-taps; each test is recorded). The chat and its replies are made up.
final class ChatTapChecks: XCTestCase {
    private let app = XCUIApplication()

    @MainActor
    private func open(_ arguments: String...) {
        continueAfterFailure = false
        app.launchArguments = ["-onboarded", "YES", "-kAppearance", "night"] + arguments
        app.launch()
    }

    /// The scroll-down button, whatever it says ("Jump to latest", "Jump to 1 new replies").
    @MainActor
    private var jump: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to'")).firstMatch }

    @MainActor
    private func openLongChat(stream: String? = nil) {
        if let stream { open("-kScreen", "openlong", "-kStream", stream) } else { open("-kScreen", "openlong") }
        XCTAssertTrue(app.buttons["Add a photo, file or connector"].waitForExistence(timeout: 25), "The chat did not open")
        sleep(1)
        XCTAssertFalse(jump.exists, "The button shows at the end of the chat")
    }

    @MainActor
    private func scrollUp(_ times: Int) {
        for _ in 0..<times { app.scrollViews.firstMatch.swipeDown(velocity: .fast) }
        XCTAssertTrue(jump.waitForExistence(timeout: 5), "No scroll-down button after scrolling up")
        sleep(1)
    }

    @MainActor
    private func gone(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [gone], timeout: seconds) == .completed
    }

    @MainActor
    func testScrollButtonIdleNear() {
        openLongChat()
        scrollUp(1)
        jump.tap()
        XCTAssertTrue(gone(jump, within: 4), "Tapped, and still not at the end")
        sleep(2)
        XCTAssertFalse(jump.exists, "It did not stay at the end")
    }

    @MainActor
    func testScrollButtonIdleFar() {
        openLongChat()
        scrollUp(12)
        jump.tap()
        XCTAssertTrue(gone(jump, within: 4), "Tapped, and still not at the end")
        sleep(2)
        XCTAssertFalse(jump.exists, "It did not stay at the end")
    }

    /// Scrolled up while a reply is already arriving.
    @MainActor
    func testScrollButtonStreaming() {
        openLongChat(stream: "2")
        sleep(3)
        scrollUp(5)
        jump.tap()
        XCTAssertTrue(gone(jump, within: 4), "Tapped, and still not at the end")
        sleep(3)
        XCTAssertFalse(jump.exists, "It did not keep up with the reply")
    }
}
