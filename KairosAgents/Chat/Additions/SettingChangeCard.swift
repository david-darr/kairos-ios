import SwiftUI

// A setting changed by asking in a chat (desktop: services/chat_settings.py, host feature settings_from_chat, off there
// until its owner turns it on). The message carries only the change's id and a sentence; the card reads the change itself.
// A setting that only the desktop's own computer changes is applied and undone there: the desktop takes neither from a phone.

/// GET /api/chat-settings/{id}, and the answer of each press.
nonisolated struct SettingChangeDTO: Decodable, Hashable, Sendable {
    var label: String?
    /// The setting by its own name ("Models Pia may use"), and what became of a list ("Added Sonnet 5.6"). Missing from an
    /// older desktop.
    var title: String?
    var did: String?
    var bot: String?
    /// "device": kept on each device, so changed by the window that shows it first.
    var kind: String?
    /// Only the computer Kairos runs on changes it.
    var here: Bool?
    /// "waiting", "changing", "applied", "undone", "cancelled", "failed", "expired" or "page".
    var state: String?
    var before: String?
    var after: String?
    var note: String?
    var problem: String?
}

nonisolated enum SettingChangeWords {
    struct Card: Equatable, Sendable {
        var title = "", line = "", status = "", note = ""
        var undo = false, cancel = false, open = false
    }

    /// The change a message carries, or nil when it carries none.
    static func id(_ change: JSONValue?) -> String? {
        guard let id = BotRoutineWire.field(change, "change_id")?.string, !id.isEmpty else { return nil }
        return id
    }

    static func card(_ view: SettingChangeDTO) -> Card {
        let state = view.state ?? "", device = view.kind == "device", here = view.here == true, waits = state == "waiting"
        let before = view.before ?? "", after = view.after ?? "", name = view.label ?? "A setting", bot = view.bot ?? ""
        var card = Card(title: view.title.flatMap { $0.isEmpty ? nil : $0 } ?? (bot.isEmpty ? name : "\(name), \(bot)"))
        if let did = view.did, !did.isEmpty, state != "page" { card.line = did } else if state != "page" { card.line = before.isEmpty || (device && waits) ? after : "\(before) to \(after)" }
        card.status = switch state {
        case "waiting": device ? "Waiting for Kairos on your computer" : "Waiting for you"
        case "changing": "Changing"
        case "applied": "Changed"
        case "undone": "Undone"
        case "cancelled": "Cancelled"
        case "failed": "Not changed"
        case "expired": "Not changed: this is too old now"
        case "page": "Changed on its own page"
        default: ""
        }
        let problem = view.problem ?? ""
        card.note = !problem.isEmpty ? problem : here && waits ? "Press Apply in Kairos on your computer." : view.note ?? ""
        card.undo = state == "applied" && !device && !here
        card.cancel = waits && here
        card.open = state == "page"
        return card
    }
}

struct SettingChangeCard: View {
    let changeID: String
    /// The message's own sentence: what shows when the desktop cannot be asked, or has let the change go.
    let text: String
    let openSettings: () -> Void

    @State private var view: SettingChangeDTO?
    /// "undo" or "cancel" while it runs.
    @State private var going: String?
    @State private var problem = ""
    @Environment(\.scenePhase) private var scenePhase

    private var card: SettingChangeWords.Card { view.map(SettingChangeWords.card) ?? .init(title: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Setting").font(KFont.ui(13, .medium, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                Text(card.title).font(KFont.ui(16.5, .semibold, relativeTo: .body)).foregroundStyle(Palette.ink)
                if !card.line.isEmpty { Text(card.line).font(KFont.ui(15.5, relativeTo: .body)).foregroundStyle(Palette.ink) }
                ForEach([card.status, card.note, problem].filter { !$0.isEmpty }, id: \.self) {
                    Text($0).font(KFont.ui(14, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if card.undo || card.cancel || card.open {
                HStack(spacing: 10) {
                    if card.undo { CardButton(title: "Undo", symbol: "arrow.uturn.backward", busy: going == "undo") { act("undo") } }
                    if card.cancel { CardButton(title: "Cancel", busy: going == "cancel") { act("cancel") } }
                    if card.open { CardButton(title: "Open settings", action: openSettings) }
                }
                .disabled(going != nil)
                .padding(.top, 8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceRaised.opacity(0.6), in: shape)
        .overlay(shape.strokeBorder(Palette.line, lineWidth: 1))
        .animation(Motion.snappy, value: card)
        .task(id: scenePhase) { if scenePhase == .active { await load() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setting-card")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }
    private var path: String { "/api/chat-settings/\(ChatsWire.part(changeID))" }

    private func load() async {
        guard let next: SettingChangeDTO = try? await ChatsWire.ask("GET", path) else { return }
        view = next
    }

    private func act(_ what: String) {
        Haptics.tap()
        going = what
        problem = ""
        Task {
            do {
                view = try await ChatsWire.ask("POST", "\(path)/\(what)", json: [:])
            } catch {
                await load()
                problem = ChatsWire.refusal(error) ?? "Your desktop did not answer, so check it there."
            }
            going = nil
        }
    }
}
