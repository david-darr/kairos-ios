import Foundation

// Kip the companion, as the phone reads it from the desktop's front-desk routes. Every shape here was read
// from the desktop source (the Python file and function are named on each type). Only the account that owns
// Kip gets an answer; the desktop refuses anyone else.
//
// - GET /api/front-desk/companion (services/front_desk.py: companion): Kip's name, state and counts.
// - GET, PATCH /api/front-desk/daily (services/front_desk_proactive.py: settings): the daily note switches.
// - POST /api/front-desk/daily/notes/{note_key}/items/{item_id}/{action} (front_desk_proactive.py: act):
//   answer one suggestion of a note with "do-it", "not-now" or "dont-suggest".
// - GET /api/front-desk/access, PATCH /api/front-desk/access/{provider}/{account_id}
//   (services/front_desk_access.py: status, set_switches): what Kip may read in each connected account.
//
// A daily note itself is a card in Kip's own conversation (services/front_desk_cards.py, kind "proactive"):
// the phone finds it in GET /api/bot-chat/{main_thread_id}/messages. There is no route that lists notes.

// MARK: - Companion

/// GET /api/front-desk/companion. The look fields (`look`, `avatar`, `picture`) and the setup state are left
/// unread on purpose: the phone draws Kip itself.
nonisolated struct KipCompanionDTO: Decodable, Sendable {
    var botId: String?
    var mainThreadId: String?
    var name: String?
    /// The person gave Kip a name of their own.
    var named: Bool?
    var displayName: String?
    var subtitle: String?
    /// "paused", "needs", "working" or "idle" (front_desk.py: _status).
    var status: String?
    var needsCount: Int?
    var unread: Int?
    var lastCheckAt: FlexibleDate?
    var fullAccess: Bool?
    /// Which parts of its Kip page this desktop has (front_desk.py: _page_features). `table`: the desktop's own round table. `kip_phone_page`: false keeps the phone's page as it was.
    var page: JSONValue?
    /// "knight" or "classic". Missing where the desktop has only the round one.
    var figure: JSONValue?
    var figureChosen: JSONValue?
}

// MARK: - Daily notes

/// GET and PATCH /api/front-desk/daily. `morningTime` is "HH:MM" in `zone`.
nonisolated struct KipDailyDTO: Decodable, Sendable {
    var enabled: Bool?
    var morningOn: Bool?
    var morningTime: String?
    var zone: String?
    var costLine: String?
    /// When Kip last looked and why he could not go on; a computer without it says nothing.
    struct Status: Decodable, Sendable { var checkedAt: Double?; var paused: String? }
    var status: Status?
}

/// One button of an open suggestion: "do-it", "not-now" or "dont-suggest", with the desktop's own label.
nonisolated struct KipNoteAction: Hashable, Sendable, Identifiable {
    var id: String
    var label: String
}

/// One suggestion of a daily note (front_desk_proactive.py: card_data).
nonisolated struct KipNoteItem: Hashable, Sendable, Identifiable {
    var id: String
    /// What Kip offers to do ("Prepare a reply").
    var what: String
    /// Why it matters, in a sentence.
    var why: String
    /// The mail, event or file it is about.
    var sourceTitle: String
    /// "open", "started", "snoozed" or "dismissed".
    var status: String
    /// Empty once the suggestion is handled.
    var actions: [KipNoteAction]
}

/// A daily note: the morning note, a nudge, or what was held back while it was quiet.
nonisolated struct KipNote: Hashable, Sendable, Identifiable {
    /// The card's key ("kip-note:2026-12-07:1"), which the answer route takes.
    var id: String
    var title: String
    /// "morning", "nudge" or "held".
    var kind: String
    /// The day the note is for, as "2026-12-07".
    var day: String
    var posted: Date?
    var items: [KipNoteItem]

    var hasOpen: Bool { items.contains { !$0.actions.isEmpty } }
}

/// The answer of a suggestion's button: the whole card again.
nonisolated struct KipNoteAnswerDTO: Decodable, Sendable {
    var card: JSONValue?
    var taskId: String?
}

nonisolated enum KipWire {
    /// A key of a free JSON object, as written ("note_kind") or as the shared decoder turns it ("noteKind").
    static func field(_ object: JSONValue?, _ key: String) -> JSONValue? {
        guard let object else { return nil }
        if let value = object[key], !value.isNull { return value }
        let parts = key.split(separator: "_")
        guard parts.count > 1 else { return nil }
        let camel = String(parts[0]) + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        if let value = object[camel], !value.isNull { return value }
        return nil
    }

    /// A note from a card's data. nil when the card has no suggestion this app can read.
    static func note(key: String, data: JSONValue?, posted: Date?) -> KipNote? {
        guard let data, let rows = field(data, "items")?.array else { return nil }
        let items: [KipNoteItem] = rows.compactMap { row in
            guard let id = field(row, "id")?.string, let what = field(row, "what")?.string, !what.isEmpty else { return nil }
            let actions: [KipNoteAction] = (field(row, "actions")?.array ?? []).compactMap { action in
                guard let id = field(action, "id")?.string, let label = field(action, "label")?.string else { return nil }
                return KipNoteAction(id: id, label: label)
            }
            return KipNoteItem(
                id: id,
                what: what,
                why: field(row, "why")?.string ?? "",
                sourceTitle: field(field(row, "source"), "title")?.string ?? "",
                status: field(row, "status")?.string ?? "",
                actions: actions)
        }
        guard !items.isEmpty else { return nil }
        return KipNote(
            id: key,
            title: field(data, "title")?.string ?? "A note from Kip",
            kind: field(data, "note_kind")?.string ?? "",
            day: field(data, "date")?.string ?? "",
            posted: posted,
            items: items)
    }

    /// The daily notes among a page of Kip's conversation, newest first.
    static func notes(in messages: [BotMessageDTO]) -> [KipNote] {
        let found: [KipNote] = messages.compactMap { message in
            guard message.fdKind == "proactive", let key = message.fdKey else { return nil }
            return note(key: key, data: message.fdData, posted: message.ts.map { Date(timeIntervalSince1970: $0) })
        }
        return found.reversed()
    }

    /// An id as one path segment, as it is: the client encodes the path itself. One that could leave its
    /// segment is refused.
    static func segment(_ text: String) throws -> String {
        guard !text.isEmpty, text.count <= 240, text != ".", text != "..",
              !text.unicodeScalars.contains(where: { "/\\?#%".unicodeScalars.contains($0) || $0.value < 33 }) else {
            throw APIError.unreadable("id")
        }
        return text
    }
}

// MARK: - Access

/// One connected account as Kip may see it (front_desk_access.py: sources). `read` is what the provider
/// granted; `switches` is what the person lets Kip use. Kip reads a kind only when both are on.
nonisolated struct KipAccessAccountDTO: Decodable, Sendable, Identifiable {
    var id: String
    var address: String?
    /// "google", "microsoft", "imap" or "local".
    var provider: String?
    var error: String?
    var switches: [String: Bool]?
    var read: [String: Bool]?
    /// A kind this account can never give, with the reason.
    var unavailable: [String: String]?
}

nonisolated struct KipAccessProviderDTO: Decodable, Sendable {
    var accounts: [KipAccessAccountDTO]?
    var message: String?
}

/// GET /api/front-desk/access.
nonisolated struct KipAccessDTO: Decodable, Sendable {
    var providers: [String: KipAccessProviderDTO]?
    var localAccounts: [KipAccessAccountDTO]?

    /// Every account, Google first, then Microsoft, then mailboxes and the Kairos calendar.
    var accounts: [KipAccessAccountDTO] {
        let order = ["google", "microsoft"]
        let known = order.flatMap { providers?[$0]?.accounts ?? [] }
        let other = (providers ?? [:]).keys.filter { !order.contains($0) }.sorted().flatMap { providers?[$0]?.accounts ?? [] }
        return known + other + (localAccounts ?? [])
    }
}

// MARK: - Routes

extension APIClient {
    /// GET /api/front-desk/companion. 404 when this desktop has no Kip yet.
    func kipCompanion() async throws -> KipCompanionDTO {
        try await get("/api/front-desk/companion")
    }

    /// GET /api/front-desk/daily.
    func kipDaily() async throws -> KipDailyDTO {
        try await get("/api/front-desk/daily")
    }

    /// PATCH /api/front-desk/daily: `enabled`, `morning_on`, only what changed.
    func kipDailySet(_ fields: [String: Any]) async throws -> KipDailyDTO {
        try await request("PATCH", "/api/front-desk/daily", json: fields)
    }

    /// POST /api/front-desk/daily/notes/{note_key}/items/{item_id}/{action}. "do-it" starts a task on the
    /// desktop. 409 when the suggestion was already handled or its source is gone.
    func kipNoteAnswer(noteKey: String, itemId: String, action: String) async throws -> KipNoteAnswerDTO {
        try await post("/api/front-desk/daily/notes/" + KipWire.segment(noteKey) + "/items/" + KipWire.segment(itemId) + "/" + KipWire.segment(action))
    }

    /// GET /api/front-desk/access.
    func kipAccess() async throws -> KipAccessDTO {
        try await get("/api/front-desk/access")
    }

    /// PATCH /api/front-desk/access/{provider}/{account_id}: one switch ("mail", "calendar", "files", "contacts").
    /// The phone only ever sends `false`.
    func kipAccessSet(provider: String, accountId: String, kind: String, on: Bool) async throws -> KipAccessAccountDTO {
        try await request("PATCH", "/api/front-desk/access/" + KipWire.segment(provider) + "/" + KipWire.segment(accountId), json: [kind: on])
    }
}
