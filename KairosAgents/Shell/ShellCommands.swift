import SwiftUI

/// What the menu bar and keyboard shortcuts can reach: the window's own router and chrome.
/// Declared once here, so iPadOS's menu bar (and the Mac's menus later) come from the same list.
struct ShellActions {
    let router: AppRouter
    let chrome: ChromeState
}

extension FocusedValues {
    @Entry var shell: ShellActions?
}

struct ShellCommands: Commands {
    @FocusedValue(\.shell) private var shell

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") { shell?.newChat() }
                .keyboardShortcut("n")
                .disabled(shell == nil)
        }
        CommandGroup(after: .sidebar) {
            Button("Home") { shell?.router.select(.home) }.keyboardShortcut("1")
            Button("Make") { shell?.router.select(.make) }.keyboardShortcut("2")
            Button("Library") { shell?.router.select(.library) }.keyboardShortcut("3")
            Button("Desktop") { shell?.router.select(.desktop) }.keyboardShortcut("4")
        }
        CommandMenu("Go") {
            Button("Search") { shell?.router.sheet = .search }.keyboardShortcut("k")
            Button("You and Settings") { shell?.router.sheet = .you }.keyboardShortcut(",")
            Divider()
            Button("Back") { shell?.router.goBack() }.keyboardShortcut("[")
            Button("Refresh") { shell?.refresh() }.keyboardShortcut("r")
            Divider()
            Button("Stop or Close") { shell?.escape() }.keyboardShortcut(.escape, modifiers: [])
        }
    }
}

extension ShellActions {
    func newChat() {
        router.sheet = nil
        router.push(.newChat, on: .home)
    }

    func refresh() {
        Task {
            await ChatStore.shared.refreshHome()
            await BotsStore.shared.refreshNeeds()
        }
    }

    /// Esc: stop the reply that is running, else close what is on top (a sheet, the Jump panel, All bots, a page).
    func escape() {
        if router.sheet != nil { router.sheet = nil; return }
        if chrome.jumpOpen { chrome.closeJump(); return }
        if router.allBotsShown { router.allBotsShown = false; return }
        if let popup = router.escapePopup, popup.tab == router.tab { popup.run(); return }
        if let stop = router.escapeStop, stop.tab == router.tab { stop.run(); return }
        router.goBack()
    }
}
