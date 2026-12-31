import Foundation

// What a call with Kip is about shows itself in Kip's sheet (the desktop's services/kip_talk.py, host feature `kip_side_panels`,
// page key `page.panels`). The computer sends `kip_panel` with `shows` in place of a step, to the page that said "here" last, and
// waits for no answer. Nothing here takes the keyboard or the microphone, and nothing replaces what the person is using.

nonisolated struct KipShows: Decodable, Sendable, Equatable {
    var kind: String
    var id: String?
    var title: String?
    var find: String?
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

    /// `busy`: the person types, uses the sheet or has it whole. `current`: what stands in the sheet.
    mutating func heard(_ shows: KipShows, call id: String, busy: Bool, current: KipThing?, day: String? = nil) -> Verdict {
        if id != call { call = id; closed = []; latest = [:] }
        guard let offer = Self.offer(shows) else { return .nothing }
        latest[offer.thing] = offer.key
        if offer.thing == current, offer.day == nil || offer.day == day { return .nothing }
        if closed.contains(offer.key) { return .nothing }
        return busy ? .offer(offer) : .open(offer)
    }

    mutating func pulledDown(_ thing: KipThing) { closed.insert(latest[thing] ?? "\(thing)|") }

    /// The desktop's rule (kipSlimModel.js fromTalk), for the kinds the phone's sheet can show. A design, a film or a tab is not one.
    static func offer(_ shows: KipShows) -> KipOffer? {
        let id = shows.id ?? "", find = shows.find ?? "", title = shows.title ?? ""
        func made(_ thing: KipThing, _ name: String, day: String? = nil) -> KipOffer { KipOffer(thing: thing, day: day, title: title.isEmpty ? name : title) }
        switch shows.kind {
        case "day": return made(.calendar, "Calendar", day: id.isEmpty ? nil : id)
        case "week": return made(.week(id), "This week")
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
