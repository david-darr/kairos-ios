import AppKit
import Sparkle

/// Updates for the Mac app, with Sparkle. Kairos for Mac ships outside the App Store, so it updates itself from the
/// feed on the `kairos-ios` GitHub Releases (`SUFeedURL` in the app's Info.plist).
///
/// Sparkle trusts only what is signed with the update key: the feed itself (`SURequireSignedFeed`) and each DMG
/// before it is opened (`SUVerifyUpdateBeforeExtraction`), both checked against `SUPublicEDKey`. Its standard
/// windows (update found, progress, up to date) are AppKit windows shown from this bundle, in the app's own process.
///
/// One feed holds the stable build and, when newer, a beta build on Sparkle's `beta` channel. "Beta updates" in
/// You, This Mac turns that channel on.
final class MacUpdates: NSObject, SPUUpdaterDelegate {
    static let betaKey = "kairos.mac.betaUpdates"

    private var controller: SPUStandardUpdaterController?
    /// Why updates cannot run, in plain words. nil when they can.
    private(set) var problem: String?

    func start() {
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        do {
            try controller.updater.start()
        } catch {
            problem = "Kairos cannot update itself on this Mac. Get the newest version from its download page."
            NSLog("MacKit updates did not start: %@", error.localizedDescription)
            return
        }
        NSLog("MacKit updates ready")
        #if DEBUG
        if Self.testFeed != nil {
            // The build's check that Sparkle's own window opens inside Kairos: "-kMacUpdateFeed <feed url>".
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                MainActor.assumeIsolated { self.updateTest() }
            }
        }
        #endif
    }

    /// Looks for a newer Kairos now, in Sparkle's own window (it says when Kairos is up to date, too).
    func checkNow() {
        guard let controller else { return }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    var beta: Bool {
        UserDefaults.standard.bool(forKey: Self.betaKey)
    }

    func setBeta(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.betaKey)
        // Sparkle reads the channels at each check; look now, quietly, so a waiting beta shows up.
        if on, let updater = controller?.updater, updater.canCheckForUpdates {
            updater.checkForUpdatesInBackground()
        }
    }

    // MARK: SPUUpdaterDelegate

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        beta ? ["beta"] : []
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        #if DEBUG
        return Self.testFeed
        #else
        return nil
        #endif
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        #if DEBUG
        // A build from Xcode or CI never looks for the real feed on its own: it would offer the released app.
        if updateCheck == .updatesInBackground, Self.testFeed == nil {
            throw NSError(domain: "KairosMacKit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Debug builds do not check on their own."])
        }
        #endif
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        NSLog("%@", "MacKit update found: \(item.displayVersionString) (\(item.versionString))\(item.channel.map { " on \($0)" } ?? "")")
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        NSLog("MacKit updates: Kairos is up to date")
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        guard let error, (error as NSError).code != Int(SUError.noUpdateError.rawValue) else { return }
        NSLog("%@", "MacKit update check ended (\((error as NSError).code)): \(error.localizedDescription)")
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let code = (error as NSError).code
        // "No update" arrives here too; it is not a problem.
        guard code != Int(SUError.noUpdateError.rawValue) else { return }
        NSLog("%@", "MacKit updates stopped (\(code)): \(error.localizedDescription)")
    }

    #if DEBUG
    private static var testFeed: String? {
        UserDefaults.standard.string(forKey: "kMacUpdateFeed")
    }

    /// Asks for updates as the "Check for updates" row does, then says which windows Sparkle put up.
    /// With "-kMacUpdateQuiet YES" it only reads the feed, with no window: Sparkle's error alert is modal, and a
    /// refused feed should be logged, not left waiting for a click.
    private func updateTest() {
        if UserDefaults.standard.bool(forKey: "kMacUpdateQuiet") {
            controller?.updater.checkForUpdateInformation()
            return
        }
        checkNow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            MainActor.assumeIsolated {
                let shown = NSApp.windows.filter(\.isVisible).compactMap { window -> String? in
                    guard let owner = window.windowController else { return nil }
                    return String(describing: type(of: owner))
                }
                NSLog("%@", "MacKit update test: windows \(shown.isEmpty ? "none" : shown.joined(separator: ", "))")
                if shown.contains(where: { $0.contains("SUUpdateAlert") }) {
                    NSLog("MacKit update test: update window shown")
                }
            }
        }
    }
    #endif
}
