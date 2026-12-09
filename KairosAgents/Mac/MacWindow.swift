#if targetEnvironment(macCatalyst)
import UIKit

/// Kairos's one window on a Mac: at least 900 by 600, with the title bar hidden so the traffic lights sit over
/// the sidebar. Its menus come from `ShellCommands`, as on iPad.
enum MacWindow {
    /// The iPad layout runs scaled to 77 percent on a Mac, so one Mac point is 1 / 0.77 of the app's own points.
    static let scale: CGFloat = 0.77
    /// The smallest window, in Mac points.
    static let minimum = CGSize(width: 900, height: 600)

    /// Set up each window as it comes, and again when it comes to the front (SwiftUI may set its title bar late).
    static func watch() {
        for name in [UIScene.willConnectNotification, UIScene.didActivateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    if let scene = note.object as? UIWindowScene { configure(scene) }
                }
            }
        }
    }

    static func configure(_ scene: UIWindowScene) {
        if let titlebar = scene.titlebar {
            titlebar.titleVisibility = .hidden
            titlebar.toolbar = nil
        }
        guard let limits = scene.sizeRestrictions else { return }
        #if DEBUG
        // The build's Mac pictures: "-kMacWindow 1280x800" holds the window at exactly that size.
        if let fixed = debugSize {
            limits.minimumSize = appPoints(fixed)
            limits.maximumSize = appPoints(fixed)
            return
        }
        #endif
        limits.minimumSize = appPoints(minimum)
    }

    /// No window is left to bring back: ask macOS for a new one.
    static func openNew() {
        UIApplication.shared.requestSceneSessionActivation(nil, userActivity: nil, options: nil) { error in
            NSLog("MacKit could not open a window: %@", error.localizedDescription)
        }
    }

    private static func appPoints(_ mac: CGSize) -> CGSize {
        // Rounded up, so the window is never a point smaller than asked.
        CGSize(width: (mac.width / scale).rounded(.up), height: (mac.height / scale).rounded(.up))
    }

    #if DEBUG
    private static var debugSize: CGSize? {
        guard let text = UserDefaults.standard.string(forKey: "kMacWindow") else { return nil }
        let parts = text.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
    #endif
}
#endif
