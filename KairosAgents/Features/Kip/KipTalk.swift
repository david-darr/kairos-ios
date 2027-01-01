import Foundation

// What a call with Kip is about shows itself in Kip's sheet (the desktop's services/kip_talk.py, host feature `kip_side_panels`,
// page key `page.panels`). The computer sends `kip_panel` with `shows` in place of a step, to the page that said "here" last, and
// waits for no answer. Nothing here takes the keyboard or the microphone, and nothing replaces what the person is using.

nonisolated struct KipShows: Decodable, Sendable, Equatable {
    var kind: String
    var id: String?
    var title: String?
    var find: String?
    /// Only what a look-up found, of mail, notes or chats.
    var rows: [KipRow]?
    /// The mail Kip names (kind "letter").
    var mail: KipLetter?
    /// This is what Kip's answer names, of a list shown this many seconds ago.
    var within: Double?

    private enum CodingKeys: String, CodingKey { case kind, id, title, find, rows, mail, within }

    init(kind: String, id: String? = nil, title: String? = nil, find: String? = nil, rows: [KipRow]? = nil, mail: KipLetter? = nil, within: Double? = nil) {
        (self.kind, self.id, self.title, self.find, self.rows, self.mail, self.within) = (kind, id, title, find, rows, mail, within)
    }

    /// What is newer than the rest is left out when it does not read.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        kind = try box.decode(String.self, forKey: .kind)
        id = try box.decodeIfPresent(String.self, forKey: .id)
        title = try box.decodeIfPresent(String.self, forKey: .title)
        find = try box.decodeIfPresent(String.self, forKey: .find)
        rows = (try? box.decodeIfPresent([KipRow].self, forKey: .rows)) ?? nil
        mail = (try? box.decodeIfPresent(KipLetter.self, forKey: .mail)) ?? nil
        within = (try? box.decodeIfPresent(Double.self, forKey: .within)) ?? nil
    }
}

nonisolated struct KipRow: Decodable, Hashable, Sendable {
    var id: String
    var title: String?
    var note: String?
    var mail: KipLetter?
}

/// Outside text: it is shown as text.
nonisolated struct KipLetter: Decodable, Hashable, Sendable {
    var subject: String?
    var from: String?
    var date: String?
}

/// One thing the talk came to: what to open, on which day, and the words for it.
nonisolated struct KipOffer: Equatable, Sendable {
    var thing: KipThing
    var day: String?
    var title: String
    var key: String { "\(thing)|\(day ?? "")" }
}

nonisolated struct KipTalk: Sendable {
    enum Verdict: Equatable { case open(KipOffer), offer(KipOffer), nothing }

    private(set) var call = ""
    /// What the person pulled down in this call: the talk does not open it again.
    private(set) var closed: Set<String> = []
    private var latest: [KipThing: String] = [:]
    /// When the person last opened or closed something themselves.
    private var acted = Date.distantPast

    /// `busy`: the person types, uses the sheet or has it whole. `current`: what stands in the sheet.
    mutating func heard(_ shows: KipShows, call id: String, busy: Bool, current: KipThing?, day: String? = nil, now: Date = Date()) -> Verdict {
        if id != call { call = id; closed = []; latest = [:] }
        guard let offer = Self.offer(shows) else { return .nothing }
        latest[offer.thing] = offer.key
        if offer.thing == current, offer.day == nil || offer.day == day { return .nothing }
        if closed.contains(offer.key) { return .nothing }
        // The answer's own pick comes late: what the person did meanwhile stands.
        let overtaken = shows.within.map { now.timeIntervalSince(acted) <= $0 } ?? false
        return busy || overtaken ? .offer(offer) : .open(offer)
    }

    mutating func pulledDown(_ thing: KipThing, now: Date = Date()) {
        closed.insert(latest[thing] ?? "\(thing)|")
        acted = now
    }

    mutating func pressed(now: Date = Date()) { acted = now }

    /// The desktop's rule (kipSlimModel.js fromTalk), for the kinds the phone's sheet can show. A design, a film or a tab is not one.
    static func offer(_ shows: KipShows) -> KipOffer? {
        let id = shows.id ?? "", find = shows.find ?? "", title = shows.title ?? ""
        func made(_ thing: KipThing, _ name: String, day: String? = nil) -> KipOffer { KipOffer(thing: thing, day: day, title: title.isEmpty ? name : title) }
        switch shows.kind {
        case "day": return made(.calendar, "Calendar", day: id.isEmpty ? nil : id)
        case "week": return made(.week(id), "This week")
        if let rows = shows.rows?.prefix(20).filter({ !$0.id.isEmpty }), !rows.isEmpty, ["mail", "notes", "chats"].contains(shows.kind) {
            return made(.found(shows.kind, Array(rows)), shows.kind.capitalized)
        }
        if shows.kind == "letter" {
            guard let mail = shows.mail, let subject = mail.subject, !subject.isEmpty, let from = mail.from, !from.isEmpty else { return nil }
            return made(.letter(mail), subject)
        }
        // A mail's own id is the computer's: the phone's list of mail has no such ids, so the list shows.
        case "mail": return made(.mail, "Mail")
        case "chats": return made(.chats(find), "Chats")
        case "chat": return id.isEmpty ? nil : made(.chat(id), "Chat")
        case "notes": return made(.vault, "Notes")
        case "note": return id.isEmpty ? nil : made(.note(id), "Note")
        case "todo": return made(.todo, "To do")
        case "automations": return made(.tasks, "Automations")
        case "automation": return id.isEmpty ? nil : made(.task(id), "Automation")
        case "files": return made(.files, "Files")
        case "document": return id.isEmpty ? nil : made(.document(id), "Document")
        case "bots": return made(.bots, "Bots")
        case "bot": return id.isEmpty ? nil : made(.bot(id), "Bot")
        default: return nil
        }
    }
}
