import UIKit
import XCTest

/// The real Live Activity on the Home Screen, in the Dynamic Island and on the Lock Screen's list (run with
/// AREA=live-activity; each test is recorded). The work is made up (Native/LiveFigureDemo.swift): the updates come at
/// 3, 6, 9 and 12 seconds after the island showed the figure, the end at 15.
final class LiveActivityChecks: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    @MainActor
    private func start(_ arguments: String...) { start(arguments) }

    @MainActor
    private func start(_ arguments: [String]) {
        continueAfterFailure = false
        // The app waits a few seconds for the word that the island is there. When the simulator is slower: once more.
        for _ in 0..<4 {
            open(arguments)
            let left = Date()
            while Date().timeIntervalSince(left) < 8 {
                guard islandShows else { usleep(200_000); continue }
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("kairos.figure.seen" as CFString), nil, nil, true)
                return
            }
            print("MEASURED island: not there after 8 s, once more")
            app.terminate()
        }
        XCTFail("The island never showed the figure")
    }

    /// The compact island is open: black beside the camera, where the wallpaper is otherwise, and the wallpaper below it.
    @MainActor
    private var islandShows: Bool {
        let middle = springboard.frame.width / 2, screen = XCUIScreen.main.screenshot().image
        let island = Self.greys(screen, CGRect(x: middle - 75, y: 24, width: 6, height: 16))
        let wallpaper = Self.greys(screen, CGRect(x: 10, y: 70, width: 40, height: 10))
        guard !island.isEmpty, !wallpaper.isEmpty else { return false }
        return island.allSatisfy { $0 < 16 } && wallpaper.reduce(0) { $0 + Int($1) } / wallpaper.count > 60
    }

    @MainActor
    private func open(_ arguments: [String]) {
        app.launchArguments = ["-onboarded", "YES", "-kAppearance", "night", "-kDebugView", "native.live-figure"] + arguments
        app.launch()
        // After an earlier check iOS may bring the app back by itself, without its arguments: once more then.
        if !app.staticTexts["Ready"].waitForExistence(timeout: 15) {
            app.terminate()
            app.launch()
        }
        XCTAssertTrue(app.staticTexts["Ready"].waitForExistence(timeout: 30), "No activity: \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
        sleep(1)
        XCUIDevice.shared.press(.home)
    }

    /// Looks at one part of the screen for a while: when each look was, and how much it differs from the one before.
    @MainActor
    private func watch(_ part: CGRect, for seconds: TimeInterval, _ name: String) -> [(at: TimeInterval, moved: Double)] {
        let began = Date()
        var last: [UInt8]?, found: [(at: TimeInterval, moved: Double)] = []
        while Date().timeIntervalSince(began) < seconds {
            let at = Date().timeIntervalSince(began)
            let now = Self.greys(XCUIScreen.main.screenshot().image, part)
            if let last, last.count == now.count, !now.isEmpty {
                let difference = zip(last, now).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
                found.append((at, Double(difference) / Double(now.count)))
            }
            last = now
        }
        print("MEASURED \(name): " + found.map { String(format: "%.1f:%.1f", $0.at, $0.moved) }.joined(separator: " "))
        return found
    }

    private static func greys(_ image: UIImage, _ part: CGRect) -> [UInt8] {
        let scale = image.scale
        guard let cut = image.cgImage?.cropping(to: part.applying(CGAffineTransform(scaleX: scale, y: scale))) else { return [] }
        var bytes = [UInt8](repeating: 0, count: cut.width * cut.height)
        let drawn = bytes.withUnsafeMutableBytes { memory in
            CGContext(data: memory.baseAddress, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: cut.width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                .map { $0.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height)) } != nil
        }
        return drawn ? bytes : []
    }

    /// The face's side of the compact island, without the timer on the other side.
    @MainActor
    private var compactFace: CGRect {
        let middle = springboard.frame.width / 2
        return CGRect(x: middle - 116, y: 10, width: 52, height: 44)
    }

    /// When it moves and for how long, and the font its eyes are drawn with.
    @MainActor
    func testFigureChecks() {
        app.launchArguments = ["-onboarded", "YES", "-kDebugView", "native.live-figure-checks"]
        app.launch()
        let result = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ of [0-9]+ pass'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "The checks did not end")
        let counts = result.label.split(separator: " ")
        XCTAssertEqual(counts[0], counts[2], "\(app.staticTexts.allElementsBoundByIndex.map(\.label))")
    }

    @MainActor
    func testIslandKipDone() {
        // Its moves with each update alone, or the film would count the head that goes down and up as hops.
        start("-kFigure", "kip", "-kFigureEnd", "done", "-kFigureBeat", "none")
        _ = watch(compactFace, for: 19, "compact, Kip")
    }

    /// As the app has it: the moves with each update, and once a second in between.
    @MainActor
    func testIslandKipWorks() {
        start("-kFigure", "kip", "-kFigureEnd", "done")
        _ = watch(compactFace, for: 19, "compact, Kip, as it is")
    }

    @MainActor
    private func fade(_ way: String) {
        start("-kFigure", "kip", "-kFigureEnd", "done", "-kFigureBeat", "body-\(way)")
        _ = watch(compactFace, for: 19, "compact, Kip, way \(way)")
    }
    @MainActor func testFadeA() { fade("a") }
    @MainActor func testFadeB() { fade("b") }
    @MainActor func testFadeC() { fade("c") }
    @MainActor func testFadeD() { fade("d") }
    @MainActor func testFadeE() { fade("e") }
    @MainActor func testFadeF() { fade("f") }

    @MainActor
    func testIslandBotFailed() {
        start("-kFigure", "bot", "-kFigureEnd", "failed")
        _ = watch(compactFace, for: 19, "compact, a bot")
    }

    /// With Reduce Motion (the name's ending switches it on) nothing hops and the eyes stay still.
    @MainActor
    func testIslandReduceMotion() {
        start("-kFigure", "kip", "-kFigureEnd", "done")
        _ = watch(compactFace, for: 19, "compact, Reduce Motion")
    }

    /// The figure as it was: its film shows no hop, so the count of hops (Tools/figure_moves.py) can fail.
    @MainActor
    func testIslandStill() {
        start("-kFigure", "kip", "-kFigureEnd", "done", "-kFigureStill", "YES")
        _ = watch(compactFace, for: 19, "compact, as it was")
    }

    @MainActor
    func testIslandQuiet() {
        start("-kFigure", "kip", "-kFigureQuiet", "YES")
        sleep(3)
        let moved = watch(compactFace, for: 14, "compact, no update").filter { $0.moved > 1 }
        XCTAssertGreaterThan(moved.count, 5, "It stands still while work runs")
    }

    /// Trial: Kip in one text.
    @MainActor
    func testIslandQuietInk() {
        start("-kFigure", "kip", "-kFigureQuiet", "YES", "-kFigureBeat", "ink")
        sleep(3)
        let moved = watch(compactFace, for: 14, "compact, no update, one text").filter { $0.moved > 1 }
        XCTAssertGreaterThan(moved.count, 5, "It stands still while work runs")
    }

    /// Every shape at work at every size, drawn by the app: iOS shows the smallest circle only beside another app's activity.
    @MainActor
    func testFigureShapes() {
        app.launchArguments = ["-onboarded", "YES", "-kAppearance", "night", "-kDebugView", "native.live-figure-shapes"]
        app.launch()
        // After an earlier check iOS may bring the app back by itself, without its arguments: once more then.
        if !app.staticTexts["Every shape"].waitForExistence(timeout: 15) {
            app.terminate()
            app.launch()
        }
        XCTAssertTrue(app.staticTexts["Every shape"].waitForExistence(timeout: 30), "Another page: \(app.staticTexts.allElementsBoundByIndex.map(\.label))")
        sleep(4)
        let moved = watch(app.frame, for: 14, "every shape").filter { $0.moved > 0.05 }
        XCTAssertGreaterThan(moved.count, 5, "They stand still")
    }

    /// The switch off: nothing moves without an update.
    @MainActor
    func testIslandQuietOff() {
        start("-kFigure", "kip", "-kFigureQuiet", "YES", "-kFigureBeat", "none")
        sleep(3)
        let moved = watch(compactFace, for: 14, "compact, no update, switched off").filter { $0.moved > 1 }
        XCTAssertEqual(moved.count, 0, "It moves although it is switched off")
    }

    /// With Reduce Motion (the name's ending switches it on) nothing moves without an update either.
    @MainActor
    func testIslandQuietReduceMotion() {
        start("-kFigure", "kip", "-kFigureQuiet", "YES")
        sleep(3)
        let moved = watch(compactFace, for: 14, "compact, no update, Reduce Motion").filter { $0.moved > 1 }
        XCTAssertEqual(moved.count, 0, "It moves with Reduce Motion")
    }

    @MainActor
    func testExpandedBotDone() {
        start("-kFigure", "bot", "-kFigureEnd", "done")
        springboard.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: springboard.frame.width / 2, dy: 32)).press(forDuration: 1.2)
        _ = watch(CGRect(x: 14, y: 14, width: 90, height: 90), for: 17, "expanded, a bot")
    }

    @MainActor
    func testLockCardKipFailed() { lockCard("kip", "failed") }

    /// An end is only seen here: iOS takes the activity out of the island at once.
    @MainActor
    func testLockCardKipStopped() { lockCard("kip", "stopped") }

    @MainActor
    func testLockCardBotDone() { lockCard("bot", "done") }

    @MainActor
    func testCall() {
        start("-kFigure", "call", "-kFigureBeat", "none")
        _ = watch(compactFace, for: 19, "compact, a call")
    }

    /// What the figure costs in the island: four updates in 15 seconds, then a minute in which nothing arrives. The
    /// numbers are taken from outside (Tools/cost.py). Still is the figure as it was, in the same build.
    @MainActor
    func testCostStill() { cost("-kFigureStill", "YES") }

    /// It moves with every update and stands still in between (builds 55 and 56).
    @MainActor
    func testCostMoving() { cost("-kFigureBeat", "none") }

    /// Trial: as testCostBody, drawn in one text.
    @MainActor
    func testCostInk() { cost("-kFigureBeat", "ink") }

    /// And once a second the point goes on around the head, and the head down or up, as the app has it now (LiveFigure.everySecond).
    @MainActor
    func testCostBody() { cost("-kFigureBeat", "body") }

    @MainActor
    private func cost(_ arguments: String...) {
        start(["-kFigure", "kip", "-kFigureEnd", "none"] + arguments)
        mark("updates")
        sleep(15)
        mark("rest")
        sleep(60)
        mark("end")
    }

    private func mark(_ name: String) { print("MARK \(name) \(Date().timeIntervalSince1970)") }

    @MainActor
    private func pullDown() {
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.005))
        top.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.9)))
    }

    /// The list the Lock Screen shows, pulled down over the Home Screen.
    @MainActor
    private func lockCard(_ who: String, _ end: String) {
        start("-kFigure", who, "-kFigureEnd", end)
        pullDown()
        let title = springboard.staticTexts["Bike shop launch"].firstMatch
        let shown = title.waitForExistence(timeout: 3)
        print("MEASURED title: \(shown ? "\(title.frame)" : "not found")")
        let face = shown ? CGRect(x: max(0, title.frame.minX - 72), y: title.frame.midY - 44, width: 66, height: 72)
            : CGRect(x: 16, y: springboard.frame.height - 260, width: 90, height: 160)
        _ = watch(face, for: 15, "lock card, \(who)")
    }
}
