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

    // MARK: Popups. The recordings are looked at frame by frame, beside Home's.

    /// Opens a popup from its button, closes it by a tap on the dim, then opens it again and closes it by a swipe that
    /// starts on a row: the row's own action must not run.
    @MainActor
    private func openAndClose(_ button: XCUIElement, row: XCUIElement, dim: CGVector) {
        XCTAssertTrue(button.waitForExistence(timeout: 25), "No button")
        sleep(2)
        button.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4) && row.isHittable, "The popup did not open")
        sleep(1)
        app.coordinate(withNormalizedOffset: dim).tap()
        XCTAssertTrue(gone(row, within: 3), "A tap on the dim did not close it")
        sleep(1)
        XCTAssertTrue(button.isHittable, "The button did not come back")
        button.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4), "It did not open again")
        sleep(1)
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 110)))
        XCTAssertTrue(gone(row, within: 3), "A swipe did not close it")
        sleep(1)
        XCTAssertTrue(button.isHittable, "The swipe also chose the row, or the button did not come back")
    }

    @MainActor
    func testPopupMore() {
        open("-kScreen", "chatlive")
        openAndClose(app.buttons["More: files, workspace, project, summary and more"], row: app.buttons["Find in chat"],
                     dim: CGVector(dx: 0.3, dy: 0.75))
    }

    @MainActor
    func testPopupUsage() {
        open("-kScreen", "chatlive")
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Model usage'")).firstMatch
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'resets' AND NOT label BEGINSWITH 'Model usage'")).firstMatch
        openAndClose(button, row: row, dim: CGVector(dx: 0.3, dy: 0.75))
    }

    @MainActor
    func testPopupPlus() {
        open("-kScreen", "chatlive")
        openAndClose(app.buttons["Add a photo, file or connector"], row: app.buttons["Photos"], dim: CGVector(dx: 0.7, dy: 0.3))
    }

    /// + and the model card while typing, with the keyboard up.
    @MainActor
    func testPopupTyping() {
        open("-kScreen", "chatlive")
        let box = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 25), "No box to type in")
        sleep(2)
        box.tap()
        box.typeText("Hi")
        openAndClose(app.buttons["Add a photo, file or connector"], row: app.buttons["Photos"], dim: CGVector(dx: 0.8, dy: 0.2))
        let model = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Model: '")).firstMatch
        XCTAssertTrue(model.isHittable, "No model pill")
        model.tap()
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.12)).tap()
        sleep(1)
        XCTAssertTrue(model.isHittable, "The model pill did not come back")
    }

    /// The bot chat's +.
    @MainActor
    func testPopupBotPlus() {
        open("-kScreen", "bot")
        openAndClose(app.buttons["Add a photo, file or connector"], row: app.buttons["Photos"], dim: CGVector(dx: 0.7, dy: 0.3))
    }

    /// Home's own two, recorded only to compare with.
    @MainActor
    func testPopupHomeForComparison() {
        open("-kScreen", "home")
        let usage = app.buttons["Model usage"]
        XCTAssertTrue(usage.waitForExistence(timeout: 25), "No usage pill on Home")
        sleep(2)
        usage.tap()
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
        sleep(2)
        app.images["Home"].firstMatch.press(forDuration: 0.8)
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        sleep(1)
    }
}
