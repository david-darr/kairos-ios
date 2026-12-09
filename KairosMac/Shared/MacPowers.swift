import Foundation

#if targetEnvironment(macCatalyst) || os(macOS)
/// The one door between the Mac app (Mac Catalyst) and `KairosMacKit`, the small AppKit bundle inside it.
///
/// This file is compiled into both: the app reaches the bundle only through this protocol, and the bundle's
/// principal class answers it. Both copies carry the same Objective-C name, so the runtime treats them as one.
/// The bundle runs in the app's own process, so macOS shows one name, Kairos, for every permission.
@objc(KairosMacPowers)
protocol MacPowers: NSObjectProtocol {
    /// Starts the bundle's work, once: the menu-bar item, and closing the window keeping Kairos in the menu bar.
    /// `icon` is a PNG for the menu bar (drawn as a template). `openWindow` asks the app for a new window when
    /// there is no window left to bring back.
    func start(icon: Data?, openWindow: @escaping () -> Void)
    /// The menu's source rows, in order: each name with its state in a word or two ("Off").
    func setSources(_ names: [String], states: [String])
    /// Whether macOS opens Kairos when the person logs in.
    var opensAtLogin: Bool { get }
    /// Turns opening at login on or off. Answers nil when it is done, else one plain sentence for the person.
    func setOpensAtLogin(_ on: Bool) -> String?
    /// Brings the window to the front, or asks for a new one.
    func showWindow()
    /// Looks for a newer Kairos now, in Sparkle's own window.
    func checkForUpdates()
    /// Whether Kairos also offers beta versions.
    var betaUpdates: Bool { get }
    func setBetaUpdates(_ on: Bool)
    /// Why Kairos cannot update itself, in one plain sentence. nil when it can.
    var updatesProblem: String? { get }
}
#endif
