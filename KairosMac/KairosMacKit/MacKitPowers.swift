import AppKit
import ServiceManagement

/// Kairos's AppKit side on a Mac, loaded once at launch from `Contents/PlugIns/KairosMacKit.bundle`.
/// It does what Mac Catalyst cannot: the menu-bar item, opening at login, keeping Kairos running in the
/// menu bar when its window is closed, and updates (Sparkle, `MacUpdates`). The app reaches it only through `MacPowers`.
@objc(KairosMacKitPowers)
final class MacKitPowers: NSObject, MacPowers {
    private var started = false
    private var statusItem: NSStatusItem?
    private var openWindowHandler: (() -> Void)?
    private var sourceNames: [String] = []
    private var sourceStates: [String] = []
    private let updates = MacUpdates()

    func start(icon: Data?, openWindow: @escaping () -> Void) {
        guard !started else { return }
        started = true
        openWindowHandler = openWindow
        makeStatusItem(icon: icon)
        KeepInMenuBar.install()
        // Clicking Kairos in the Dock (or opening it again from Finder) brings back a window kept in the menu bar.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(reopen(_:withReply:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEReopenApplication))
        NSLog("MacKit loaded")
        updates.start()
        // Once the window is up: make sure closing it hides it (a window that never became key is caught here),
        // and say its size, so the build can check the window is the size the app asked for.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            MainActor.assumeIsolated { KeepInMenuBar.settle() }
        }
        #if DEBUG
        // The build's check that closing the window keeps Kairos running: "-kMacCloseTest YES".
        if UserDefaults.standard.bool(forKey: "kMacCloseTest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                MainActor.assumeIsolated { KeepInMenuBar.closeTest(self) }
            }
        }
        #endif
    }

    func setSources(_ names: [String], states: [String]) {
        sourceNames = names
        sourceStates = names.indices.map { $0 < states.count ? states[$0] : "Off" }
        statusItem?.menu = makeMenu()
    }

    var opensAtLogin: Bool {
        let status = SMAppService.mainApp.status
        return status == .enabled || status == .requiresApproval
    }

    func setOpensAtLogin(_ on: Bool) -> String? {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("MacKit open at login failed: %@", error.localizedDescription)
            return on
                ? "macOS did not let Kairos open at login. Add it in System Settings, General, Login Items."
                : "macOS did not let Kairos stop opening at login. Remove it in System Settings, General, Login Items."
        }
        if on, SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return "Allow Kairos in System Settings, General, Login Items to finish."
        }
        return nil
    }

    func showWindow() {
        NSApp.activate()
        if let window = KeepInMenuBar.mainWindows().first {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindowHandler?()
        }
    }

    func checkForUpdates() {
        updates.checkNow()
    }

    var betaUpdates: Bool { updates.beta }

    func setBetaUpdates(_ on: Bool) {
        updates.setBeta(on)
    }

    var updatesProblem: String? { updates.problem }

    // MARK: The menu-bar item

    private func makeStatusItem(icon: Data?) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            if let icon, let image = NSImage(data: icon) {
                image.size = NSSize(width: 18, height: 18)
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "K"
            }
            button.toolTip = "Kairos"
            button.setAccessibilityLabel("Kairos")
        }
        statusItem = item
        item.menu = makeMenu()
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let open = NSMenuItem(title: "Open Kairos", action: #selector(openKairos), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        if !sourceNames.isEmpty {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem.sectionHeader(title: "On this Mac"))
            for (name, state) in zip(sourceNames, sourceStates) {
                // A state, not a control: turning a source on happens in Kairos, on its own consent screen.
                let row = NSMenuItem(title: "\(name): \(state)", action: nil, keyEquivalent: "")
                row.isEnabled = false
                menu.addItem(row)
            }
        }

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Kairos", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @objc private func openKairos() {
        showWindow()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func reopen(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        showWindow()
    }
}

/// Closing Kairos's window (its close button, or Command-W) hides it instead of closing it, so the app and its
/// menu-bar item keep running. Quit is the way to stop Kairos, from the menu bar or Command-Q.
///
/// The close button and Command-W both send `performClose:` to the window. The window is UIKit's own, so this
/// replaces that one method on the window's class only, and only for Kairos's main window: any other window
/// (a panel, a menu) closes as before.
enum KeepInMenuBar {
    private static var patched: Set<ObjectIdentifier> = []

    static func install() {
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                if let window = note.object as? NSWindow { patch(window) }
            }
        }
        for window in NSApp.windows { patch(window) }
    }

    /// Kairos's own window: titled and closable. Not a panel, a menu or the menu-bar item.
    static func isMain(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled) && window.styleMask.contains(.closable)
    }

    static func mainWindows() -> [NSWindow] {
        NSApp.windows.filter { isMain($0) }
    }

    static func settle() {
        let windows = mainWindows()
        windows.forEach(patch)
        if windows.isEmpty { NSLog("MacKit window: none yet") }
        for window in windows {
            let size = window.frame.size
            let least = window.minSize
            NSLog("%@", "MacKit window \(Int(size.width))x\(Int(size.height)), frame at least \(Int(least.width))x\(Int(least.height))")
        }
    }

    #if DEBUG
    /// Closes the window as the close button does, then checks it was only hidden and comes back with Open Kairos.
    static func closeTest(_ powers: MacKitPowers) {
        guard let window = mainWindows().first else {
            NSLog("MacKit close test: no window")
            return
        }
        patch(window)
        window.performClose(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                let hidden = !window.isVisible && NSApp.windows.contains(window)
                NSLog("%@", "MacKit close test: window \(hidden ? "hidden" : "not hidden"), app still running")
                powers.showWindow()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated {
                        NSLog("%@", "MacKit close test: window \(window.isVisible ? "back" : "still hidden") after Open Kairos")
                    }
                }
            }
        }
    }
    #endif

    private static func patch(_ window: NSWindow) {
        guard isMain(window), let cls = object_getClass(window) else { return }
        guard !patched.contains(ObjectIdentifier(cls)) else { return }
        let selector = #selector(NSWindow.performClose(_:))
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        patched.insert(ObjectIdentifier(cls))
        let original = method_getImplementation(method)
        typealias Close = @convention(c) (NSWindow, Selector, AnyObject?) -> Void
        let hide: @convention(block) (NSWindow, AnyObject?) -> Void = { window, sender in
            if isMain(window) {
                window.orderOut(nil)
            } else {
                unsafeBitCast(original, to: Close.self)(window, selector, sender)
            }
        }
        let replacement = imp_implementationWithBlock(hide)
        // Added to the window's own class when it only inherits the method, so NSWindow itself is left alone.
        if !class_addMethod(cls, selector, replacement, method_getTypeEncoding(method)) {
            method_setImplementation(method, replacement)
        }
        NSLog("MacKit keeps the window in the menu bar")
    }
}
