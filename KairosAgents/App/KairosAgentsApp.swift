import SwiftUI
import UIKit

@main
struct KairosAgentsApp: App {
    @State private var app = AppModel()
    /// Calls and notifications have to be listening from launch, before any screen is up.
    @UIApplicationDelegateAdaptor(NativeAppDelegate.self) private var native

    init() {
        // A finished render is watched from one temporary file. Any left behind by an app that was closed
        // mid-play is removed at launch, before a screen is up.
        MakeVideoWatchFiles.clearAll()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .preferredColorScheme(app.colorScheme)
                .environment(\.neutralNight, app.appearance.neutralNight)
                .onAppear { app.applyLook() }
                // The desktop switched its look on or off.
                .onChange(of: app.isInk) { app.followLook() }
                .tint(Palette.gold)
        }
        .commands { ShellCommands() }
    }
}

/// The three looks and the device's own. The saved values keep their old names: "night" is Kairos brown (the
/// first dark look) and "light" is Parchment. "black" is Night, neutral black and grey (`NeutralNightTrait`).
/// Match iPhone follows the device between Kairos brown and Parchment.
enum AppLook: String, CaseIterable, Identifiable {
    case night, light, black, system, ink, inkLight

    /// Ink is offered once the desktop has it switched on (`ink_look`), and to somebody who already uses it.
    static func offered(now: AppLook, ink: Bool = DeskFeatures.shared.has(.ink)) -> [AppLook] { allCases.filter { !$0.isInk || ink || now.isInk } }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .night: "Kairos"
        case .light: "Parchment"
        case .black: "Night"
        case .system: Device.isPad ? "Match iPad" : "Match iPhone"
        case .ink: "Ink"
        case .inkLight: "Ink light"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .night, .black, .ink: .dark
        case .light, .inkLight: .light
        case .system: nil
        }
    }

    /// Ink stands in for the first dark look where the desktop has it and nobody has picked a look here. What is saved stays.
    static func standsInk(saved: AppLook, picked: Bool, desk: Bool) -> Bool { desk && !picked && saved == .night }

    var neutralNight: Bool { self == .black }
    var isInk: Bool { self == .ink || self == .inkLight }
}

/// `NeutralNightTrait` as a SwiftUI environment value, both ways: set on the window, it reaches every view and
/// every UIKit colour resolved inside SwiftUI.
nonisolated struct NeutralNightKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = false

    static func read(from traitCollection: UITraitCollection) -> Bool {
        traitCollection[NeutralNightTrait.self]
    }

    static func write(to mutableTraits: inout any UIMutableTraits, value: Bool) {
        mutableTraits[NeutralNightTrait.self] = value
    }
}

extension EnvironmentValues {
    var neutralNight: Bool {
        get { self[NeutralNightKey.self] }
        set { self[NeutralNightKey.self] = newValue }
    }
}

/// `InkTrait` the same way.
nonisolated struct InkKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = false
    static func read(from traitCollection: UITraitCollection) -> Bool { traitCollection[InkTrait.self] }
    static func write(to mutableTraits: inout any UIMutableTraits, value: Bool) { mutableTraits[InkTrait.self] = value }
}

extension EnvironmentValues {
    var inkLook: Bool {
        get { self[InkKey.self] }
        set { self[InkKey.self] = newValue }
    }
}

/// What the whole app knows: whether the welcome is done and which look is on.
@Observable
final class AppModel {
    private(set) var onboarded: Bool
    private(set) var appearance: AppLook
    /// Set only when somebody picks a look. A saved "night" without it counts as not picked.
    private(set) var picked: Bool
    private static let pickedKey = "appearancePicked"

    /// Ink that nobody picked follows the iPhone's light or dark.
    var unpickedInk: Bool { AppLook.standsInk(saved: appearance, picked: picked, desk: DeskFeatures.shared.has(.ink)) }
    var isInk: Bool { unpickedInk || appearance.isInk }
    var colorScheme: ColorScheme? { unpickedInk ? nil : appearance.colorScheme }
    func shownLook(dark: Bool) -> AppLook { unpickedInk ? (dark ? .ink : .inkLight) : appearance }
    /// Debug builds can open straight onto one screen ("-kScreen home"), for the build's screenshots.
    let debugScreen: String?
    /// Debug builds can also open one named view on its own ("-kDebugView library.vault").
    let debugView: String?

    init() {
        NativeGlue.join()
        let defaults = UserDefaults.standard
        onboarded = defaults.bool(forKey: "onboarded")
        var look = AppLook(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .night
        var chosen = defaults.bool(forKey: Self.pickedKey)
        #if DEBUG
        debugScreen = defaults.string(forKey: "kScreen")
        debugView = defaults.string(forKey: "kDebugView")
        if let forced = defaults.string(forKey: "kAppearance"), let value = AppLook(rawValue: forced) { look = value; chosen = true }
        #else
        debugScreen = nil
        debugView = nil
        #endif
        appearance = look
        picked = chosen
        if NativeSettings.inkLook != isInk { NativeSettings.inkLook = isInk }
        #if DEBUG
        // A page opened for a picture or a check starts with the Kip it names, not with what the one before left behind.
        if debugScreen != nil || debugView != nil || defaults.string(forKey: "kKipFigure") != nil { KipFigureStore.apply() }
        #endif
    }

    func finishOnboarding() {
        onboarded = true
        UserDefaults.standard.set(true, forKey: "onboarded")
    }

    func replayOnboarding() {
        onboarded = false
        UserDefaults.standard.set(false, forKey: "onboarded")
    }

    func setAppearance(_ value: AppLook) {
        appearance = value
        picked = true
        UserDefaults.standard.set(value.rawValue, forKey: "appearance")
        UserDefaults.standard.set(true, forKey: Self.pickedKey)
        followLook()
    }

    /// Reset: nobody has picked. Only where the desktop has Ink; elsewhere the look stays as it is.
    func unpickAppearance() {
        guard DeskFeatures.shared.has(.ink) else { return }
        appearance = .night
        picked = false
        UserDefaults.standard.set(AppLook.night.rawValue, forKey: "appearance")
        UserDefaults.standard.removeObject(forKey: Self.pickedKey)
        followLook()
    }

    /// The windows, the Live Activities and the widgets after the look changed.
    func followLook() {
        applyLook()
        if NativeSettings.inkLook != isInk {
            NativeSettings.inkLook = isInk
            LiveActivities.shared.redraw()
        }
    }

    /// Night's trait on every window, so sheets, covers and UIKit views resolve the same colours as the screens.
    func applyLook() {
        let neutral = appearance.neutralNight, ink = isInk
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            // Only set, never read: reading an override that was never set is an assertion in UIKit.
            for window in scene.windows where window.traitCollection[NeutralNightTrait.self] != neutral {
                window.traitOverrides[NeutralNightTrait.self] = neutral
            }
            for window in scene.windows where window.traitCollection[InkTrait.self] != ink {
                window.traitOverrides[InkTrait.self] = ink
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    /// The window's full size, set once here for every screen (see `EnvironmentValues.windowSize`).
    @State private var windowSize = CGSize(width: 393, height: 852)

    var body: some View {
        ZStack {
            Ground()
            if let name = app.debugView {
                DebugHost(name: name)
            } else if app.onboarded {
                ShellView()
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
            } else {
                OnboardingFlow()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.45), value: app.onboarded)
        .background {
            Color.clear
                .ignoresSafeArea()
                .onGeometryChange(for: CGSize.self, of: { $0.size }, action: { windowSize = $0 })
        }
        .environment(\.windowSize, windowSize)
        #if DEBUG
        .task { await DebugScroll.run() }
        #endif
    }
}

/// Screens hide the system bar and draw their own header, so keep the swipe from the left edge working.
/// A screen that hides its back button (a page with unsaved edits) keeps the swipe off: it handles going back
/// itself, so the edits are never thrown away by a swipe.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1 && topViewController?.navigationItem.hidesBackButton != true
    }
}
