import XCTest

/// Real taps in the simulator for a picker that reading the code cannot prove (run with AREA=pickers).
final class PickerChecks: XCTestCase {
    /// Forge's "What should your agents work on?": the project chip changes to the project picked, and back.
    @MainActor
    func testForgeProjectPicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-onboarded", "YES", "-kDebugView", "desktop.forge"]
        app.launch()
        for (from, to) in [("shop-site", "recipe-notes"), ("recipe-notes", "shop-site")] {
            let chip = app.buttons["Project, \(from)"]
            XCTAssertTrue(chip.waitForExistence(timeout: 20), "No project chip saying \(from)")
            chip.tap()
            let choice = app.buttons[to]
            XCTAssertTrue(choice.waitForExistence(timeout: 5), "The menu did not offer \(to)")
            choice.tap()
            XCTAssertTrue(app.buttons["Project, \(to)"].waitForExistence(timeout: 5), "The chip did not change to \(to)")
        }
    }
}
