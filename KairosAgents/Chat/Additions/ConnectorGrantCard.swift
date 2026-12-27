import LocalAuthentication
import SwiftUI

// Connectors that a chat proposed for tasks and bots (desktop: services/connector_grants.py, host feature
// connector_grants_on_phone, off there until its owner turns it on). The message carries only the card's id; the card is
// read from the desktop. Nothing is given before the owner presses Allow, and here also not before the phone has made sure
// that it is its owner who presses: whoever holds an unlocked phone could otherwise give a bot more than it has.

/// GET /api/phone/connector-grants/{id}, and the answer of each press.
nonisolated struct ConnectorGrantDTO: Decodable, Hashable, Sendable {
    struct Item: Decodable, Hashable, Sendable {
        /// "bot", or "task".
        var kind: String?
        var name: String?
        var added: [String]?
        /// For a bot: "read", or "write" for read and make changes.
        var level: String?
        /// What it would lose or what else changes, in the desktop's words.
        var notes: [String]?
        /// "done", "undone", or why it was left alone.
        var result: String?
    }

    /// "preview", "applied", "undone" or "cancelled".
    var state: String?
    var items: [Item]?
    /// "on the computer", "on Ana's phone".
    var answeredOn: String?
    var undoneOn: String?
}

nonisolated enum ConnectorGrantWords {
    struct Row: Equatable, Sendable { var name = "", line = "", notes: [String] = [], result = "" }
    struct Card: Equatable, Sendable {
        var title = "Connectors", status = "", note = "", rows: [Row] = []
        var allow = false, cancel = false, undo = false
    }

    /// The card a message carries, or nil when it carries none.
    static func id(_ grant: JSONValue?) -> String? {
        guard let id = BotRoutineWire.field(grant, "batch_id")?.string, !id.isEmpty else { return nil }
        return id
    }

    static func card(_ view: ConnectorGrantDTO) -> Card {
        let items = view.items ?? [], bots = items.contains { $0.kind == "bot" }, tasks = items.contains { $0.kind != "bot" }
        var card = Card(title: "Connectors for your \(bots && tasks ? "bots and tasks" : bots ? "bots" : "tasks")", rows: items.map(row))
        let words = switch view.state ?? "" {
        case "preview": "Waiting for you"
        case "applied": "Applied"
        case "undone": "Undone"
        case "cancelled": "Cancelled"
        default: ""
        }
        let place = (view.state == "undone" ? view.undoneOn : view.answeredOn) ?? ""
        card.status = [words, view.state == "preview" ? "" : place].filter { !$0.isEmpty }.joined(separator: " ")
        card.cancel = view.state == "preview"
        // Never Allow for something this card cannot say in full.
        card.allow = card.cancel && !items.isEmpty && items.allSatisfy(isWhole)
        if card.cancel, !card.allow { card.note = "This \(Device.noun) cannot show all of this card. Open Kairos on your computer to answer it." }
        card.undo = view.state == "applied"
        return card
    }

    private static func isWhole(_ item: ConnectorGrantDTO.Item) -> Bool {
        guard let name = item.name, !name.isEmpty, let added = item.added, !added.isEmpty, added.allSatisfy({ !$0.isEmpty }) else { return false }
        return item.kind == "bot" ? ["read", "write"].contains(item.level) : item.kind == "task" && item.level == nil
    }

    private static func row(_ item: ConnectorGrantDTO.Item) -> Row {
        let level = switch item.level { case "read": ": read only"; case "write": ": read and make changes"; default: "" }
        let result = item.result ?? ""
        return Row(name: item.name ?? "", line: (item.added ?? []).joined(separator: ", ") + level, notes: (item.notes ?? []).filter { !$0.isEmpty },
                   result: ["done", "undone"].contains(result) ? "" : result)
    }
}

/// Whether the person who presses is the phone's owner: Face ID, Touch ID or the passcode, asked for each time.
enum DeviceOwner {
    enum Answer { case yes, no, noPasscode }

    static func confirm(_ reason: String) async -> Answer {
        #if DEBUG
        // The simulator has no owner: the checks say what the phone would have answered.
        switch UserDefaults.standard.string(forKey: "kOwner") {
        case "yes": return .yes
        case "no": return .no
        case "none": return .noPasscode
        default: break
        }
        #endif
        let context = LAContext()
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
            return problem?.code == LAError.passcodeNotSet.rawValue ? .noPasscode : .no
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true ? .yes : .no
    }
}

struct ConnectorGrantCard: View {
    let batchID: String
    /// The message's own sentence: what shows when the desktop cannot be asked, or no longer has the card.
    let text: String

    @State private var view: ConnectorGrantDTO?
    /// "apply", "cancel" or "undo" while it runs.
    @State private var going: String?
    @State private var problem = ""
    @Environment(\.scenePhase) private var scenePhase

    private var card: ConnectorGrantWords.Card { view.map(ConnectorGrantWords.card) ?? .init(title: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Connectors").font(KFont.ui(13, .medium, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                Text(card.title).font(KFont.ui(16.5, .semibold, relativeTo: .body)).foregroundStyle(Palette.ink)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            ForEach(Array(card.rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(KFont.ui(15.5, .medium, relativeTo: .body)).foregroundStyle(Palette.ink)
                    Text(row.line).font(KFont.ui(15.5, relativeTo: .body)).foregroundStyle(Palette.ink)
                    quiet(row.notes + [row.result])
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
                .accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 5) { quiet([card.status, card.note, problem]) }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, card.rows.isEmpty ? 0 : 5)
                .accessibilityElement(children: .combine)
            if card.allow || card.cancel || card.undo {
                HStack(spacing: 10) {
                    if card.cancel { CardButton(title: "Not now", busy: going == "cancel") { act("cancel") } }
                    if card.allow { CardButton(title: "Allow", gold: true, busy: going == "apply") { act("apply") } }
                    if card.undo { CardButton(title: "Undo", symbol: "arrow.uturn.backward", busy: going == "undo") { act("undo") } }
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
        .task(id: scenePhase) { if scenePhase == .active, going == nil { await load() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connector-card")
    }

    private func quiet(_ lines: [String]) -> some View {
        ForEach(Array(lines.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, line in
            Text(line).font(KFont.ui(14, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }
    private var path: String { "/api/phone/connector-grants/\(ChatsWire.part(batchID))" }

    @discardableResult
    private func load() async -> Bool {
        do {
            view = try await ChatsWire.ask("GET", path)
            return true
        } catch {
            // Gone, or no longer offered to this phone: nothing may be pressed on what it said before.
            if ChatsWire.refusal(error) != nil || ChatsWire.isMissing(error) { view = nil }
            return false
        }
    }

    private func act(_ what: String) {
        Haptics.tap()
        going = what
        problem = ""
        Task {
            defer { going = nil }
            if what == "apply" {
                let shown = card
                switch await DeviceOwner.confirm("Allow the connectors on this card") {
                case .yes: break
                case .no: return
                case .noPasscode:
                    problem = "Allow needs Face ID, Touch ID or a passcode. Set one on this \(Device.noun), or answer this on your computer."
                    return
                }
                // What is allowed is what was read, not what the card has become meanwhile.
                guard await load(), card == shown else {
                    problem = view == nil ? "Your desktop did not answer. Nothing was allowed." : "This card has changed. Nothing was allowed."
                    return
                }
            }
            do {
                view = what == "apply" ? try await ChatsWire.confirmed("\(path)/apply") : try await ChatsWire.ask("POST", "\(path)/\(what)", json: [:])
            } catch {
                let words = ChatsWire.refusal(error), read = await load()
                // The press may have arrived although its answer did not.
                let arrived = read && view?.state == ["apply": "applied", "cancel": "cancelled", "undo": "undone"][what]
                problem = words ?? (arrived ? "" : read ? "That did not go through." : "Your desktop did not answer, so check it there.")
            }
        }
    }
}
