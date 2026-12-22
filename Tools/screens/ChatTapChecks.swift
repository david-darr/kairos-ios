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

    /// The scroll-down button, whatever it says ("Jump to latest", "Jump to 1 new reply").
    @MainActor
    private var jump: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to'")).firstMatch }

    @MainActor
    private var composer: XCUIElement { app.buttons["Add a photo, file or connector"] }

    @MainActor
    private func openLongChat(stream: String? = nil) {
        if let stream { open("-kScreen", "openlong", "-kStream", stream) } else { open("-kScreen", "openlong") }
        XCTAssertTrue(composer.waitForExistence(timeout: 25), "The chat did not open")
        sleep(1)
        XCTAssertFalse(jump.exists, "The button shows at the end of the chat")
    }

    /// The words at the end of the conversation are on screen, just above the bar.
    @MainActor
    private func atEnd(_ words: String, above bar: XCUIElement, within seconds: Int = 5) -> Bool {
        for _ in 0..<seconds {
            let found = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).allElementsBoundByIndex
            let bottom = found.map(\.frame.maxY).max() ?? 0
            if bottom > bar.frame.minY - 200, bottom < bar.frame.minY + 10 { return true }
            sleep(1)
        }
        return false
    }

    private let lastWords = "Step 23 is short."
    private let streamed = "The shop could open late"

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
        XCTAssertTrue(atEnd(lastWords, above: composer), "Tapped, and still not at the end")
        XCTAssertFalse(jump.exists, "The button stayed")
    }

    @MainActor
    func testScrollButtonIdleFar() {
        openLongChat()
        scrollUp(12)
        jump.tap()
        XCTAssertTrue(atEnd(lastWords, above: composer), "Tapped, and still not at the end")
        XCTAssertFalse(jump.exists, "The button stayed")
    }

    /// A reply that starts at the end of the chat is followed; scrolled up it is left alone; the button goes back to it.
    @MainActor
    func testScrollButtonStreaming() {
        openLongChat(stream: "15")
        let words = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", streamed)).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 40), "No reply came")
        sleep(4)
        XCTAssertTrue(atEnd(streamed, above: composer), "The reply was not followed")
        XCTAssertFalse(jump.exists, "The button shows though nobody scrolled")
        scrollUp(4)
        sleep(3)
        XCTAssertTrue(jump.exists, "Reading higher up was pulled back to the end")
        jump.tap()
        XCTAssertTrue(atEnd(streamed, above: composer), "Tapped, and still not at the end")
        sleep(3)
        XCTAssertTrue(atEnd(streamed, above: composer), "It did not keep up with the reply")
        XCTAssertFalse(jump.exists, "The button stayed")
    }

    /// "1 new" lands on the first words of the new reply, not on the end.
    @MainActor
    func testScrollButtonNew() {
        openLongChat(stream: "20")
        scrollUp(3)
        let new = app.buttons["Jump to 1 new reply"]
        XCTAssertTrue(new.waitForExistence(timeout: 40), "It does not say a reply came")
        sleep(18)
        new.tap()
        sleep(3)
        let first = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", streamed)).allElementsBoundByIndex.map(\.frame.minY).min() ?? -1
        XCTAssertTrue(first > 60 && first < app.frame.height * 0.45, "The new reply does not start at the top: \(first)")
        XCTAssertTrue(jump.exists, "A long new reply: there is still more below")
        jump.tap()
        XCTAssertTrue(atEnd(streamed, above: composer), "The second tap did not reach the end")
    }

    /// Holding opens the peek and moves nothing.
    @MainActor
    func testScrollButtonHold() {
        openLongChat(stream: "15")
        scrollUp(3)
        XCTAssertTrue(app.buttons["Jump to 1 new reply"].waitForExistence(timeout: 40), "No reply came")
        sleep(1)
        jump.press(forDuration: 1.2)
        let peek = app.staticTexts["While you read"]
        XCTAssertTrue(peek.waitForExistence(timeout: 3), "Holding did not open the peek")
        sleep(1)
        XCTAssertTrue(app.buttons["Jump to 1 new reply"].exists, "Holding moved the chat")
        app.buttons["Jump to latest"].firstMatch.tap()
        sleep(2)
        XCTAssertFalse(peek.exists, "The peek stayed")
    }

    /// Kip's chat has the same button, and a reply never pulls back someone reading higher up.
    @MainActor
    func testScrollButtonBot() {
        open("-kScreen", "bot", "-kStream", "3")
        XCTAssertTrue(composer.waitForExistence(timeout: 25), "The chat did not open")
        sleep(25)
        XCTAssertTrue(atEnd(streamed, above: composer), "The reply was not followed")
        XCTAssertFalse(jump.exists, "The button shows though nobody scrolled")
        scrollUp(2)
        sleep(3)
        XCTAssertTrue(jump.exists, "Reading higher up was pulled back to the end")
        jump.tap()
        XCTAssertTrue(atEnd(streamed, above: composer), "Tapped, and still not at the end")
    }

    @MainActor
    func testScrollButtonRoom() {
        open("-kDebugView", "bots.room-long")
        let bar = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Message the room'")).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 25), "The room did not open")
        sleep(1)
        XCTAssertFalse(jump.exists, "The button shows at the end of the room")
        scrollUp(3)
        jump.tap()
        XCTAssertTrue(atEnd("Room message 2", above: bar), "Tapped, and still not at the end")
        scrollUp(3)
        let new = app.buttons["Jump to 1 new reply"]
        XCTAssertTrue(new.waitForExistence(timeout: 40), "It does not say a message came")
        new.tap()
        XCTAssertTrue(atEnd("Room message 25", above: bar), "It did not go to the new message")
    }

    // MARK: Popups. The recordings are looked at frame by frame, beside Home's.

    /// The button can be tapped again. A busy simulator takes a moment to fold the glass back.
    @MainActor
    private func back(_ button: XCUIElement) -> Bool {
        for _ in 0..<5 {
            if button.isHittable { return true }
            sleep(1)
        }
        return false
    }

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
        XCTAssertTrue(back(button), "The button did not come back")
        button.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4), "It did not open again")
        sleep(1)
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 110)))
        XCTAssertTrue(gone(row, within: 3), "A swipe did not close it")
        sleep(1)
        XCTAssertTrue(back(button), "The swipe also chose the row, or the button did not come back")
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
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.925)).press(forDuration: 0.8)
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        sleep(1)
    }
}
