#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

/// Settings for the Mac itself, on the You page. Only in the Mac app.
struct MacSettingsGroup: View {
    @State private var opensAtLogin = MacKit.powers?.opensAtLogin ?? false
    @State private var betaUpdates = MacKit.powers?.betaUpdates ?? false
    @State private var note: String?

    var body: some View {
        SettingsGroup("This Mac", footer: footer) {
            YouToggleRow(title: "Open at login", detail: "Kairos starts in the menu bar when you log in.",
                         symbol: "power", isOn: Binding(get: { opensAtLogin }, set: { change($0) }),
                         disabled: MacKit.powers == nil)
            if let problem = MacKit.powers?.updatesProblem ?? (MacKit.powers == nil ? "" : nil) {
                // Sparkle could not start (or the bundle did not load): the download page instead.
                ActionRow(title: "Download the newest Kairos", detail: problem.isEmpty ? nil : problem,
                          symbol: "arrow.down.circle") {
                    UIApplication.shared.open(MacKit.downloadPage)
                }
            } else {
                ActionRow(title: "Check for updates", detail: "You have version \(Self.version). Kairos also checks once a day.",
                          symbol: "arrow.down.circle") {
                    MacKit.powers?.checkForUpdates()
                }
                YouToggleRow(title: "Beta updates", detail: "Get new versions of Kairos before everyone else. They may have rough edges.",
                             symbol: "testtube.2", isOn: Binding(get: { betaUpdates }, set: { changeBeta($0) }))
            }
        }
        .onAppear {
            opensAtLogin = MacKit.powers?.opensAtLogin ?? false
            betaUpdates = MacKit.powers?.betaUpdates ?? false
        }
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private var footer: String {
        guard MacKit.powers != nil else {
            return "This part of Kairos did not load, so it cannot change this. Install Kairos again to fix it."
        }
        return note ?? "Closing the window keeps Kairos in the menu bar. Quit it from there."
    }

    private func changeBeta(_ on: Bool) {
        guard let powers = MacKit.powers else { return }
        powers.setBetaUpdates(on)
        betaUpdates = powers.betaUpdates
    }

    private func change(_ on: Bool) {
        guard let powers = MacKit.powers else { return }
        note = powers.setOpensAtLogin(on)
        opensAtLogin = powers.opensAtLogin
    }
}
#endif
