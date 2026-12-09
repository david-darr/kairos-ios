#if targetEnvironment(macCatalyst)
import SwiftUI

/// Settings for the Mac itself, on the You page. Only in the Mac app.
struct MacSettingsGroup: View {
    @State private var opensAtLogin = MacKit.powers?.opensAtLogin ?? false
    @State private var note: String?

    var body: some View {
        SettingsGroup("This Mac", footer: footer) {
            YouToggleRow(title: "Open at login", detail: "Kairos starts in the menu bar when you log in.",
                         symbol: "power", isOn: Binding(get: { opensAtLogin }, set: { change($0) }),
                         disabled: MacKit.powers == nil)
        }
        .onAppear { opensAtLogin = MacKit.powers?.opensAtLogin ?? false }
    }

    private var footer: String {
        guard MacKit.powers != nil else {
            return "This part of Kairos did not load, so it cannot change this. Install Kairos again to fix it."
        }
        return note ?? "Closing the window keeps Kairos in the menu bar. Quit it from there."
    }

    private func change(_ on: Bool) {
        guard let powers = MacKit.powers else { return }
        note = powers.setOpensAtLogin(on)
        opensAtLogin = powers.opensAtLogin
    }
}
#endif
