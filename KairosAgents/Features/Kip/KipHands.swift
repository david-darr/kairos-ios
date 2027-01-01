import Foundation

// "Open X beside you" on the phone (the desktop's services/kip_panel.py). The computer keeps one Kip page per person, the newest to say
// "here" (POST /api/front-desk/round-table/here). The phone says it only when the person types or speaks here, never because the page
// is only in sight, and says it is gone when the page is left. A step arrives on the live stream as `kip_panel`; the phone does it in
// Kip's sheet and answers with what stands there. A step only opens and moves; nothing is pressed for the person.

nonisolated struct KipStep: Decodable, Sendable, Equatable {
    var verb: String
    var what: String?
    var id: String?
    var find: String?
    private enum CodingKeys: String, CodingKey { case verb = "do", what, id, find }
}

nonisolated struct KipPanelPacket: Decodable, Sendable {
    var type: String
    var page: String?
    var id: String?
    var step: KipStep?
    /// What the talk came to, with the call it is from; no `id`, no `step`.
    var shows: KipShows?
    var callId: String?
}

/// What a step asks of the phone.
nonisolated enum KipMove: Equatable {
    case show(KipThing, day: String?)
    /// One thing on this list, named by these words.
    case pick(KipThing, words: String)
    case section(KipSection)
    case settings(KipSettingsPage)
    case close, back, bigger, smaller
    case no(String)
}

nonisolated enum KipMoves {
    static let elsewhere = "The iPhone cannot show that beside you. It can be opened on the computer."
    static let cannot = "The iPhone cannot do that beside you yet."

    static func of(_ step: KipStep) -> KipMove {
        let id = step.id ?? "", find = step.find ?? ""
        switch step.verb {
        case "open":
            let list: KipThing
            let one: ((String) -> KipThing)?
            switch step.what {
            case "day": return .show(.calendar, day: id.isEmpty ? nil : id)
            case "mail": (list, one) = (.mail, { .mailItem($0) })
            case "automations", "automation", "tasks": (list, one) = (.tasks, { .task($0) })
            case "notes", "note": (list, one) = (.vault, { .note($0) })
            case "files", "document": (list, one) = (.files, { .document($0) })
            case "bot", "bots": return !id.isEmpty ? .show(.bot(id), day: nil) : find.isEmpty ? .no(cannot) : .pick(.bot(""), words: find)
            default: return .no(elsewhere)
            }
            if !id.isEmpty, let one { return .show(one(id), day: nil) }
            return find.isEmpty ? .show(list, day: nil) : .pick(list, words: find)
        case "section":
            if step.what == "settings" { return .settings(.details) }
            guard let section = step.what.flatMap({ name in KipSection.allCases.first { $0.rawValue.lowercased() == name } }) else { return .no(cannot) }
            return .section(section)
        case "close": return .close
        case "back": return .back
        case "bigger": return .bigger
        case "smaller": return .smaller
        default: return .no(cannot)
        }
    }

    /// The list a single thing was opened from.
    static func back(of thing: KipThing) -> KipThing? {
        switch thing {
        case .mailItem: .mail
        case .task: .tasks
        case .note: .vault
        case .document: .files
        case .chat: .chats("")
        default: nil
        }
    }

    static func name(_ thing: KipThing) -> (kind: String, id: String, title: String) {
        switch thing {
        case .calendar: ("day", "", "Calendar")
        case .mail: ("mail", "", "Mail")
        case .tasks: ("automations", "", "Automations")
        case .vault: ("notes", "", "Notes")
        case .files: ("files", "", "Files")
        case .mailItem(let id): ("mail", id, "Mail")
        case .task(let id): ("automation", id, "Automation")
        case .note(let id): ("note", id, "Note")
        case .document(let id): ("document", id, "Document")
        case .bot(let id): ("bot", id, "Bot")
        case .week(let start): ("week", start, "This week")
        case .chats: ("chats", "", "Chats")
        case .chat(let id): ("chat", id, "Chat")
        case .todo: ("todo", "", "To do")
        case .bots: ("bots", "", "Bots")
        case .found(let kind, _): (kind, "", kind.capitalized)
        case .letter: ("mail", "", "Mail")
        }
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// The desktop's rule (kipSlimModel.js matchLines): the same name, else a name with the words, else a line with every word.
    static func match(_ lines: [KipContent.Line], _ find: String) -> [Int] {
        let wanted = plain(find), words = wanted.split(separator: " ")
        guard !words.isEmpty else { return [] }
        let ranks = lines.map { line in
            let title = plain(line.title), all = plain([line.title, line.note, line.tail].joined(separator: " "))
            return title == wanted ? 0 : " \(title) ".contains(" \(wanted) ") ? 1 : title.contains(wanted) ? 2 : words.allSatisfy { all.contains($0) } ? 3 : 9
        }
        let best = ranks.min() ?? 9
        return best == 9 ? [] : ranks.indices.filter { ranks[$0] == best }
    }

    /// What stands in the panel, as the desktop reads it. What Kip says is taken from this, so only what is on the screen goes in.
    static func open(_ thing: KipThing?, content: KipContent?, big: Bool, section: String) -> [String: Any] {
        guard let thing else { return ["section": section, "lines": [[String: Any]]()] }
        let named = name(thing)
        let title = content.map(\.title).flatMap { $0.isEmpty ? nil : $0 } ?? named.title
        var open: [String: Any] = ["kind": named.kind, "id": named.id, "title": title, "big": big, "back": back(of: thing) != nil]
        open["lines"] = (content?.lines ?? []).prefix(40).enumerated().map { index, line -> [String: Any] in
            ["n": index + 1, "title": String(line.title.prefix(300)), "note": String(line.note.prefix(300)), "tail": String(line.tail.prefix(100)), "id": line.id]
        }
        if let content, !content.text.isEmpty { open["text"] = String(content.text.prefix(20_000)) }
        else if let content, content.lines.isEmpty { open["text"] = content.none }
        return open
    }
}

/// Kip's page as it is on the screen, for the steps.
struct KipScreen {
    var shows: () -> (thing: KipThing?, big: Bool, section: String)
    var show: (KipThing, Date?) -> Void
    var close: () -> Void
    var size: (Bool) -> Void
    var section: (KipSection) -> Void
    var settings: (KipSettingsPage) -> Void
    var talk: (KipShows, String) -> Void
}

@MainActor
final class KipHands {
    static let shared = KipHands()

    private let page = UUID().uuidString
    private var screen: KipScreen?
    private var saidHere = Date.distantPast

    /// Only a computer whose Kip page is the round table has the panel.
    private var client: APIClient? {
        guard KipPageModel.shared.oneSettings, !Connection.shared.usesSampleData else { return nil }
        return Connection.shared.client
    }

    func attach(_ screen: KipScreen) { self.screen = screen }

    /// The page was left: the computer must not put steps to it any more.
    func leave() {
        guard screen != nil else { return }
        screen = nil
        guard saidHere != .distantPast, let client else { return }
        saidHere = .distantPast
        say(client, open: false)
    }

    /// The person typed or spoke here. `again` sends it though it was just sent: words were sent, and a computer may have taken the
    /// panel since.
    func claim(again: Bool = false) {
        guard screen != nil, let client, again || Date().timeIntervalSince(saidHere) > 5 else { return }
        saidHere = Date()
        say(client, open: true)
    }

    private func say(_ client: APIClient, open: Bool) {
        let body: [String: Any] = ["page": page, "open": open]
        // A computer without the panel answers 404; nothing shows.
        Task { try? await client.call("POST", "/api/front-desk/round-table/here", json: body) }
    }

    /// One packet of the live stream.
    func heard(_ data: Data) {
        guard screen != nil, data.range(of: Data("kip_panel".utf8)) != nil,
              let packet = try? KJSON.decode(KipPanelPacket.self, from: data), packet.type == "kip_panel",
              packet.page == page else { return }
        if let shows = packet.shows, let call = packet.callId {
            if KipPageModel.shared.panels { screen?.talk(shows, call) }
            return
        }
        guard let ident = packet.id, let step = packet.step, let client else { return }
        Task {
            let result = await perform(step)
            try? await client.call("POST", "/api/front-desk/round-table/answer", json: ["page": page, "id": ident, "result": result])
        }
    }

    private func perform(_ step: KipStep) async -> [String: Any] {
        guard let screen else { return ["ok": false, "said": "Kip’s page is closed on the iPhone."] }
        var said: String?
        var fits: [[String: String]] = []
        var content: KipContent?
        var day: Date?
        func stands() -> [String: Any] {
            let now = screen.shows()
            return KipMoves.open(now.thing, content: content, big: now.big, section: now.section)
        }
        func result(_ ok: Bool) -> [String: Any] {
            var out: [String: Any] = ["ok": ok, "open": stands()]
            if let said { out["said"] = said }
            if !fits.isEmpty { out["fits"] = fits }
            return out
        }
        do {
            switch KipMoves.of(step) {
            case .show(let thing, let id):
                day = id.flatMap { CalendarWire.localDay($0) }
                content = try await read(thing, day: day)
                screen.show(thing, day)
            case .pick(let list, let words):
                let lines: [KipContent.Line]
                if case .bot = list {
                    lines = ChatStore.shared.bots.filter { !$0.isKip && $0.members.isEmpty }.map { .init(id: $0.id, title: $0.name, opens: .bot($0.id)) }
                } else {
                    lines = try await KipReads.read(list, day: Date()).lines
                }
                let found = KipMoves.match(lines, words)
                if found.count == 1, let thing = lines[found[0]].opens {
                    content = try await read(thing, day: nil)
                    screen.show(thing, nil)
                } else {
                    said = found.isEmpty ? "Nothing there has those words." : "More than one fits. Ask which."
                    fits = found.prefix(8).map { ["id": lines[$0].id, "title": lines[$0].title] }
                    return result(false)
                }
            case .section(let section): screen.section(section)
            case .settings(let page): screen.settings(page)
            case .close: screen.close()
            case .back:
                if let thing = screen.shows().thing, let list = KipMoves.back(of: thing) {
                    content = try await read(list, day: nil)
                    screen.show(list, nil)
                } else {
                    screen.close()
                }
            case .bigger, .smaller:
                guard let thing = screen.shows().thing else { said = "Nothing is open."; return result(false) }
                screen.size(step.verb == "bigger")
                content = try await read(thing, day: nil)
            case .no(let why):
                said = why
                if let thing = screen.shows().thing { content = try await read(thing, day: nil) }
                return result(false)
            }
        } catch {
            said = "The iPhone could not read it."
            return result(false)
        }
        return result(true)
    }

    private func read(_ thing: KipThing, day: Date?) async throws -> KipContent {
        if case .bot(let id) = thing {
            let bot = ChatStore.shared.botChat(id)
            return KipContent(title: bot.bot.name, lines: bot.transcript.suffix(12).compactMap { entry in
                entry.text.isEmpty ? nil : .init(id: "\(entry.id)", title: String(entry.text.prefix(300)))
            })
        }
        return try await KipReads.read(thing, day: day ?? Date())
    }
}
