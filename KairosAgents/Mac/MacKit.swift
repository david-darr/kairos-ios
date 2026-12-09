#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// The Mac's own powers, from `KairosMacKit`: a small AppKit bundle inside the app (`Contents/PlugIns`).
/// A Catalyst app cannot use AppKit itself; the bundle can, and it runs in this same process, so macOS shows
/// one name, Kairos, for everything. The app reaches it only through `MacPowers`, loaded once at launch.
enum MacKit {
    /// The bundle, once it has loaded. nil when it could not (`problem` says why).
    private(set) static var powers: MacPowers?
    /// Why the bundle did not load, in plain words.
    private(set) static var problem: String?
    private static var tried = false

    /// Where people download Kairos for Mac (GitHub Releases on kairos-ios), for when it cannot update itself.
    static let downloadPage = URL(string: "https://github.com/david-darr/kairos-ios/releases/latest")!

    /// The four sources the Mac app will offer, in menu order. Each is off until its own unit is built.
    static let sources = ["Messages", "Photos", "iCloud Drive", "iPhone"]

    /// Call once at launch, before any window is up.
    static func load() {
        guard !tried else { return }
        tried = true
        MacWindow.watch()
        guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("KairosMacKit.bundle"),
              let bundle = Bundle(url: url) else {
            fail("The bundle is not inside the app.")
            return
        }
        do {
            try bundle.loadAndReturnError()
        } catch {
            fail("The bundle did not load: \(error.localizedDescription)")
            return
        }
        guard let type = bundle.principalClass as? NSObject.Type else {
            fail("The bundle has no principal class.")
            return
        }
        guard let made = type.init() as? MacPowers else {
            fail("The bundle's class does not answer MacPowers.")
            return
        }
        powers = made
        made.start(icon: menuIcon(), openWindow: { MacWindow.openNew() })
        made.setSources(sources, states: sources.map { _ in "Off" })
    }

    private static func fail(_ reason: String) {
        problem = reason
        NSLog("MacKit failed: %@", reason)
    }

    /// Kip's silhouette for the menu bar. macOS draws it as a template, tinted to match the bar.
    private static func menuIcon() -> Data? {
        let renderer = ImageRenderer(content: Mascot(size: 18, stage: .clear).environment(\.colorScheme, .dark))
        renderer.scale = 2
        return renderer.uiImage?.pngData()
    }
}
#endif
