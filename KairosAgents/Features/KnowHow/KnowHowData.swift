import Foundation

// Know-how: the desktop's short cards on how to do things (routes/know_how_routes.py, services/know_how.py).
// Every route answers 404 while the desktop's `know_how` is off, or on an older desktop: nothing is then shown.

nonisolated struct KnowHowStatusDTO: Decodable, Hashable, Sendable {
    var on: Bool
    var learn: Bool
    /// A helper model is set; without one nothing new is learned.
    var helper: Bool
    var waiting: Int
}

nonisolated struct KnowHowSourceDTO: Decodable, Hashable, Sendable {
    /// "chat", "bot", "kip", "routine" or "person".
    var kind: String
    var ref: String?
    var name: String?
    var date: String?
}

nonisolated struct KnowHowCardDTO: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var whenToUse: String?
    var steps: [String]
    var tools: [String]?
    var gotchas: [String]?
    var source: KnowHowSourceDTO
    /// "active", "waiting", "private" or "retired".
    var status: String
    var botId: String?
    var timesUsed: Int?
    /// "worked", "failed", "corrected" or nil.
    var lastResult: String?
    var lastUsed: Double?
    var needsApproval: Bool?
    var revision: Int
    var sourceOpen: Bool?
}

nonisolated struct KnowHowListDTO: Decodable, Sendable {
    var cards: [KnowHowCardDTO]
}

/// What the person typed for a card.
nonisolated struct KnowHowDraft: Hashable, Sendable {
    var title = ""
    var when = ""
    var steps: [String] = [""]
    var gotchas: [String] = []
    var tools: [String] = []

    static let titleLimit = 80, whenLimit = 240, lineLimit = 220, maxSteps = 10, maxGotchas = 6

    init() {}

    init(_ card: KnowHowCardDTO) {
        title = card.title
        when = card.whenToUse ?? ""
        steps = card.steps
        gotchas = (card.gotchas ?? []).map(KnowHowWords.shown)
        tools = card.tools ?? []
    }

    private static func lines(_ list: [String]) -> [String] {
        list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var canSave: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty && !Self.lines(steps).isEmpty }

    var body: [String: Any] {
        ["title": title.trimmingCharacters(in: .whitespacesAndNewlines),
         "when_to_use": when.trimmingCharacters(in: .whitespacesAndNewlines),
         "steps": Self.lines(steps), "tools": tools,
         "gotchas": Self.lines(gotchas).map(KnowHowWords.stored)]
    }
}

nonisolated enum KnowHowFilter: String, CaseIterable, Hashable, Sendable {
    case all = "All", waiting = "Waiting", shared = "Shared", personal = "Private", retired = "Retired"

    /// All leaves retired cards out.
    func holds(_ card: KnowHowCardDTO) -> Bool {
        switch self {
        case .all: card.status != "retired"
        case .waiting: card.status == "waiting"
        case .shared: card.status == "active"
        case .personal: card.status == "private"
        case .retired: card.status == "retired"
        }
    }
}

nonisolated enum KnowHowWords {
    private static let kept = "The person corrected an earlier run: "
    private static let said = "You corrected an earlier run: "

    /// A correction is stored about "the person"; the screen says "You".
    static func shown(_ line: String) -> String { line.hasPrefix(kept) ? said + line.dropFirst(kept.count) : line }
    static func stored(_ line: String) -> String { line.hasPrefix(said) ? kept + line.dropFirst(said.count) : line }

    static func who(_ card: KnowHowCardDTO, botName: String?) -> String {
        switch card.source.kind {
        case "person": "You"
        case "kip": "Kip"
        case "bot": botName ?? card.source.name ?? "A bot"
        case "routine": card.source.name ?? "A routine"
        default: "A chat"
        }
    }

    static func used(_ times: Int) -> String {
        switch times {
        case 0: "not used yet"
        case 1: "used once"
        default: "used \(times) times"
        }
    }

    /// "2026-12-21" as "21 December".
    static func day(_ text: String?) -> String? {
        guard let text else { return nil }
        let read = DateFormatter()
        read.locale = Locale(identifier: "en_US_POSIX")
        read.dateFormat = "yyyy-MM-dd"
        guard let date = read.date(from: text) else { return nil }
        let write = DateFormatter()
        write.locale = Locale(identifier: "en_GB")
        write.dateFormat = "d MMMM"
        return write.string(from: date)
    }

    static func learned(_ card: KnowHowCardDTO, botName: String?) -> String {
        let from: String
        switch card.source.kind {
        case "person": from = "Written by you"
        case "bot", "kip": from = "Learned by \(who(card, botName: botName))"
        case "routine": from = "Learned from \(card.source.name ?? "a routine")"
        default: from = "Learned from a chat"
        }
        return day(card.source.date).map { "\(from), \($0)" } ?? from
    }

    static func result(_ card: KnowHowCardDTO) -> String {
        let used = used(card.timesUsed ?? 0)
        let word: String?
        switch card.lastResult {
        case "worked": word = "Worked"
        case "failed": word = "Failed last time"
        case "corrected": word = "Corrected last time"
        default: word = nil
        }
        guard let word else { return used.prefix(1).uppercased() + used.dropFirst() }
        let date = card.lastUsed.map { Date(timeIntervalSince1970: $0) }.map { time -> String in
            let write = DateFormatter()
            write.locale = Locale(identifier: "en_GB")
            write.dateFormat = "d MMMM"
            return ", " + write.string(from: time)
        } ?? ""
        return "\(word)\(date) · \(used)"
    }

    static func audience(_ card: KnowHowCardDTO, botName: String?) -> String {
        switch card.status {
        case "private": "Only \(botName ?? "its bot") can use it"
        case "waiting": "Nothing uses it until you approve it"
        case "retired": "Nothing uses it"
        default: "Every chat and bot can use it"
        }
    }

    /// Which fields the desktop's copy changed since the person began editing, in the words the callout uses.
    static func changed(from base: KnowHowDraft, to now: KnowHowDraft) -> [String] {
        var out: [String] = []
        if base.title != now.title { out.append("The title") }
        if base.when != now.when { out.append("When to use it") }
        for index in 0..<max(base.steps.count, now.steps.count) {
            let old = index < base.steps.count ? base.steps[index] : nil
            let new = index < now.steps.count ? now.steps[index] : nil
            if old != new { out.append("Step \(index + 1)") }
        }
        if base.gotchas != now.gotchas { out.append("Watch out for") }
        return out
    }

    static func changedLine(_ fields: [String]) -> String {
        switch fields.count {
        case 0: "Your text is still here."
        case 1: "Your text is still here. \(fields[0]) is different now."
        default: "Your text is still here. \(fields.dropLast().joined(separator: ", ")) and \(fields[fields.count - 1]) are different now."
        }
    }
}
