import XCTest

/// Real taps in a long chat (run with AREA=chat-taps; each test is recorded). The chat and its replies are made up.
final class ChatTapChecks: XCTestCase {
    private let app = XCUIApplication()

    @MainActor
    fileprivate func open(_ arguments: String...) {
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

    /// Opens a popup from its button, closes it by a tap on the dim, then opens it again and closes it by a swipe that
    /// starts on a row: the row's own action must not run.
    @MainActor
    fileprivate func openAndClose(_ button: XCUIElement, row: XCUIElement, dim: CGVector) {
        XCTAssertTrue(button.waitForExistence(timeout: 25), "No button")
        sleep(2)
        button.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4) && row.isHittable, "The popup did not open")
        sleep(1)
        app.coordinate(withNormalizedOffset: dim).tap()
        XCTAssertTrue(gone(row, within: 3), "A tap on the dim did not close it")
        sleep(1)
        // The button is back when a real tap opens the popup again (isHittable says no for ••• even before it opens).
        button.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4), "It did not open again")
        sleep(1)
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 110)))
        XCTAssertTrue(gone(row, within: 3), "A swipe did not close it")
        sleep(1)
        button.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4), "The swipe also chose the row, or the button did not come back")
        app.coordinate(withNormalizedOffset: dim).tap()
        XCTAssertTrue(gone(row, within: 3), "It did not close the third time")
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

    /// + pressed twelve times over: every single tap must open it. Prints which ones did not.
    @MainActor
    private func plusTwelveTimes(_ screen: String, finger: Bool = false) {
        open("-kScreen", screen)
        let plus = app.buttons["Add a photo, file or connector"], row = app.buttons["Photos"]
        XCTAssertTrue(plus.waitForExistence(timeout: 25), "No button")
        sleep(3)
        var missed: [Int] = []
        for round in 1...12 {
            if finger {
                // A finger on the glass at the button's place, not iOS's own idea of where the button is pressed.
                let place = plus.frame
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.midX, dy: place.midY)).tap()
            } else {
                plus.tap()
            }
            if row.waitForExistence(timeout: 4) {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.3)).tap()
                XCTAssertTrue(gone(row, within: 4), "Round \(round) did not close")
            } else {
                missed.append(round)
            }
        }
        XCTAssertEqual(missed, [], "Tapped, but these rounds did not open")
    }

    @MainActor
    func testPopupPlusManyBot() { plusTwelveTimes("bot") }

    @MainActor
    func testPopupPlusManyFinger() { plusTwelveTimes("bot", finger: true) }

    @MainActor
    func testPopupPlusManyChat() { plusTwelveTimes("chatlive") }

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

// The bots' own moves: the face that travels, and the switches on a bot's page. The recordings are looked at frame by
// frame; the steps here only prove that each tap and swipe lands where it should.
extension ChatTapChecks {
    @MainActor
    private func openPage(_ name: String) -> XCUIElement {
        let face = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Open inbox and settings'")).firstMatch
        XCTAssertTrue(face.waitForExistence(timeout: 25), "No face in the header")
        sleep(2)
        face.tap()
        XCTAssertTrue(app.buttons["Back to the chat"].waitForExistence(timeout: 6), "The page did not open")
        sleep(2)
        return face
    }

    /// The face to the page and back by ✕, then half a pull that goes back, then a pull that closes it.
    @MainActor
    func testFacePage() {
        open("-kScreen", "bot")
        let face = openPage("Kip")
        let close = app.buttons["Back to the chat"]
        close.tap()
        sleep(2)
        XCTAssertFalse(close.exists, "✕ did not close the page")
        XCTAssertTrue(face.isHittable, "The header's face did not come back")
        _ = openPage("Kip")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 60)), withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(2)
        XCTAssertTrue(close.exists, "A small pull closed the page")
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 330)), withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(2)
        XCTAssertFalse(close.exists, "A long pull did not close the page")
        XCTAssertTrue(face.isHittable, "The header's face did not come back after the pull")
    }

    /// With Reduce Motion on (Tools/screenshots.sh turns it on for this one): the same steps, a cross-fade each way.
    @MainActor
    func testFacePageReduceMotion() {
        open("-kScreen", "bot")
        XCTAssertTrue(UIAccessibility.isReduceMotionEnabled, "Reduce Motion is not on")
        let face = openPage("Kip")
        app.buttons["Back to the chat"].tap()
        sleep(2)
        XCTAssertFalse(app.buttons["Back to the chat"].exists, "✕ did not close the page")
        XCTAssertTrue(face.isHittable, "The header's face did not come back")
    }

    /// Kip's four sections, and the page's own menu.
    @MainActor
    func testFaceSwitch() {
        open("-kScreen", "bot")
        _ = openPage("Kip")
        for section in ["Details", "Look", "Settings", "Today"] {
            app.buttons[section].tap()
            sleep(1)
            XCTAssertTrue(app.buttons[section].isSelected, "\(section) is not chosen")
        }
        app.buttons["Bot menu"].tap()
        XCTAssertTrue(app.buttons["All bots"].waitForExistence(timeout: 4), "The page's menu did not open")
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)).tap()
        sleep(1)
        XCTAssertTrue(app.buttons["Back to the chat"].isHittable, "The menu did not close")
    }

    /// Home's face into the chat and back.
    @MainActor
    func testFaceHome() {
        open("-kScreen", "home")
        let face = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Kip' AND NOT label CONTAINS 'drafting'")).firstMatch
        XCTAssertTrue(face.waitForExistence(timeout: 25), "No Kip on Home")
        sleep(3)
        face.tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 6), "The chat did not open")
        sleep(2)
        app.buttons["Back to Home"].tap()
        sleep(2)
        XCTAssertFalse(composer.exists, "Back did not close the chat")
        XCTAssertTrue(face.isHittable, "Home's face is not there again")
        // And once more, to see that nothing of the first trip is left over.
        face.tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 6), "The chat did not open the second time")
        sleep(1)
    }

    /// A face on All bots into the chat; Back goes to Home.
    @MainActor
    func testFaceAllBots() {
        open("-kScreen", "home")
        let tile = app.buttons["All bots. Every bot and team"]
        XCTAssertTrue(tile.waitForExistence(timeout: 25), "No All bots on Home")
        sleep(2)
        tile.tap()
        let face = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Scout,'")).firstMatch
        XCTAssertTrue(face.waitForExistence(timeout: 6), "No Scout on All bots")
        sleep(2)
        face.tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 6), "The chat did not open")
        sleep(2)
        app.buttons["Back to Home"].tap()
        sleep(2)
        XCTAssertFalse(composer.exists, "Back did not close the chat")
    }

    /// The bot's •••: the panel, Find, and Files.
    @MainActor
    func testPopupBotMore() {
        open("-kScreen", "bot")
        openAndClose(app.buttons["More: conversation, files, inbox, routines, access and look"], row: app.buttons["Find in chat"],
                     dim: CGVector(dx: 0.3, dy: 0.75))
        app.buttons["More: conversation, files, inbox, routines, access and look"].tap()
        XCTAssertTrue(app.buttons["Find in chat"].waitForExistence(timeout: 4), "The menu did not open")
        app.buttons["Find in chat"].tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 4), "Find did not open")
    }
}
