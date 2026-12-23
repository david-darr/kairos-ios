import Foundation

// The desktop's shapes and sentences for archived chats (core/chat_archive.py, static/js/chatArchiveModel.js).

nonisolated struct ArchiveCountsDTO: Decodable, Hashable, Sendable {
    var total: Int?
    var projects: [String: Int]?
    /// Chats that archive once their reply ends, with why they wait: "working" or "needs_you".
    var waiting: [String: String]?
}

/// One archived chat in the list.
nonisolated struct ArchivedChatDTO: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String?
    var archivedAt: Double?
    var group: String?
    /// The project's name.
    var project: String?
    var attachedAgentId: String?
    var modelEndpointId: String?
    /// How many chats went with it (its branches).
    var with: Int?
    /// "weekdays at 8:00" when a schedule still runs in it.
    var schedule: String?
    var bot: ChatBotFace?
    var starred: Bool?

    var name: String { title?.isEmpty == false ? title! : "Chat" }
}

nonisolated struct ArchiveListDTO: Decodable, Sendable {
    nonisolated struct Project: Decodable, Identifiable, Hashable, Sendable {
        var id: String
        var name: String?
        var count: Int?
    }
    var total: Int?
    var projects: [Project]?
    var items: [ArchivedChatDTO]?
}

nonisolated struct ArchiveAnswerDTO: Decodable, Hashable, Sendable {
    nonisolated struct Gone: Decodable, Hashable, Sendable { var id: String; var title: String?; var with: Int?; var schedule: String? }
    nonisolated struct Waits: Decodable, Hashable, Sendable { var id: String; var title: String?; var why: String? }
    nonisolated struct Skipped: Decodable, Hashable, Sendable { var why: String? }
    var group: String?
    var archived: [Gone]?
    var waiting: [Waits]?
    var skipped: [Skipped]?
}

nonisolated struct ArchiveRestoredDTO: Decodable, Hashable, Sendable {
    nonisolated struct Back: Decodable, Hashable, Sendable { var id: String; var title: String?; var with: Int?; var project: String? }
    var restored: [Back]?
}

/// The list a conversation proposes ("Clean up my chats"), and what became of it.
nonisolated struct ArchiveBatchDTO: Decodable, Hashable, Sendable {
    nonisolated struct Item: Decodable, Identifiable, Hashable, Sendable {
        var id: String
        var title: String?
        var projectId: String?
        var project: String?
        var working: Bool?
        var schedule: String?
        var with: Int?
        var updatedAt: Double?
    }
    nonisolated struct Problem: Decodable, Hashable, Sendable { var title: String?; var why: String? }
    nonisolated struct Missing: Decodable, Hashable, Sendable { var title: String? }
    var id: String?
    /// preview, applied, cancelled, undone.
    var state: String?
    var reason: String?
    var left: Int?
    var by: String?
    var items: [Item]?
    var asked: Int?
    var done: Int?
    var waiting: Int?
    var problems: [Problem]?
    var missing: [Missing]?
    var back: Int?
    var atFull: Bool?
}

nonisolated enum ArchiveWords {
    static func chats(_ n: Int) -> String { "\(n) chat\(n == 1 ? "" : "s")" }

    private static func date(_ seconds: Double, _ format: String, now: Date) -> String {
        let day = Date(timeIntervalSince1970: seconds)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        let calendar = Calendar.current
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        formatter.dateFormat = sameYear ? format : format + " yyyy"
        return formatter.string(from: day)
    }

    /// "2 Dec"
    static func shortDate(_ seconds: Double, now: Date = Date()) -> String { date(seconds, "d MMM", now: now) }
    /// "2 December"
    static func longDate(_ seconds: Double, now: Date = Date()) -> String { date(seconds, "d MMMM", now: now) }
    /// "December"
    static func month(_ seconds: Double, now: Date = Date()) -> String { date(seconds, "MMMM", now: now) }

    /// "weekdays at 8:00" as a row says it: "weekdays 8:00".
    static func scheduleShort(_ words: String) -> String {
        guard let range = words.range(of: " at ") else { return words }
        return words.replacingCharacters(in: range, with: " ")
    }

    /// What an archive answered, in one line.
    static func archived(_ result: ArchiveAnswerDTO) -> String {
        let gone = result.archived ?? [], waiting = result.waiting ?? []
        let left = (result.skipped ?? []).filter { $0.why != "already" }.count
        let total = gone.reduce(0) { $0 + 1 + ($1.with ?? 0) }
        if gone.isEmpty, waiting.count == 1, left == 0 {
            let title = waiting[0].title ?? "Chat"
            return waiting[0].why == "needs_you" ? "“\(title)” needs you first, then it archives." : "“\(title)” archives when its reply ends."
        }
        var parts: [String] = []
        if gone.count == 1 {
            let one = gone[0]
            parts.append("Archived “\(one.title ?? "Chat")”" + ((one.with ?? 0) > 0 ? " and \(chats(one.with!))" : ""))
            if let schedule = one.schedule, !schedule.isEmpty { parts.append("It still runs \(schedule)") }
        } else if !gone.isEmpty {
            parts.append("Archived \(chats(total))")
            let plans = gone.filter { $0.schedule?.isEmpty == false }.count
            if plans > 0 { parts.append(plans == 1 ? "1 still runs on its schedule" : "\(plans) still run on their schedules") }
        }
        if !waiting.isEmpty {
            parts.append(gone.isEmpty ? "\(chats(waiting.count)) archive when their replies end" : goes(waiting.count))
        }
        if left > 0 {
            parts.append(gone.isEmpty && waiting.isEmpty ? "Nothing was archived" : "\(left) \(left == 1 ? "was" : "were") left alone")
        }
        if parts.count > 1 { return parts.map { $0 + "." }.joined(separator: " ") }
        return parts.first ?? "Nothing was archived"
    }

    static func goes(_ n: Int) -> String { n == 1 ? "1 goes when its reply ends" : "\(n) go when their replies end" }

    static func restored(_ result: ArchiveRestoredDTO) -> String {
        let back = result.restored ?? []
        guard back.count == 1 else { return "\(chats(back.reduce(0) { $0 + 1 + ($1.with ?? 0) })) are back." }
        let one = back[0], with = one.with ?? 0
        return "“\(one.title ?? "Chat")” \(with > 0 ? "and \(chats(with)) are" : "is") back in \(one.project?.isEmpty == false ? one.project! : "Chats")."
    }

    /// The line under an archived chat's title: when it went, and what is particular about it.
    static func rowLine(_ item: ArchivedChatDTO, now: Date = Date()) -> String {
        if let schedule = item.schedule, !schedule.isEmpty { return "Runs \(scheduleShort(schedule))" }
        if let with = item.with, with > 0 { return "With \(chats(with))" }
        if let bot = item.bot { return bot.shownName }
        guard let at = item.archivedAt else { return "Archived" }
        return "Archived \(shortDate(at, now: now))"
    }

    nonisolated struct Month: Identifiable, Sendable {
        var label: String
        var items: [ArchivedChatDTO]
        var id: String { label }
    }

    /// The list's months, in the list's own order (newest first).
    static func months(_ items: [ArchivedChatDTO], now: Date = Date()) -> [Month] {
        var out: [Month] = []
        for item in items {
            let label = month(item.archivedAt ?? now.timeIntervalSince1970, now: now)
            if out.last?.label != label { out.append(Month(label: label, items: [])) }
            out[out.count - 1].items.append(item)
        }
        return out
    }

    // MARK: The card in a conversation

    /// One chat in the card's full list.
    static func itemLine(_ item: ArchiveBatchDTO.Item, now: Date = Date()) -> String {
        if item.working == true { return "Still working" }
        if let schedule = item.schedule, !schedule.isEmpty { return "Runs \(scheduleShort(schedule))" }
        if let with = item.with, with > 0 { return "With \(chats(with))" }
        return item.updatedAt.map { shortDate($0, now: now) } ?? ""
    }

    nonisolated struct Group: Identifiable, Hashable, Sendable {
        var id: String
        var name: String
        var items: [ArchiveBatchDTO.Item]
    }

    /// The rows by project, in the list's own order, No project last.
    static func groups(_ items: [ArchiveBatchDTO.Item]) -> [Group] {
        var out: [Group] = []
        for item in items {
            let key = item.projectId ?? ""
            if let at = out.firstIndex(where: { $0.id == key }) { out[at].items.append(item) }
            else { out.append(Group(id: key, name: item.project ?? "No project", items: [item])) }
        }
        return out.filter { !$0.id.isEmpty } + out.filter { $0.id.isEmpty }
    }

    nonisolated struct Note: Hashable, Sendable { var symbol: String; var text: String }
    nonisolated struct Card: Hashable, Sendable {
        /// gone, preview, cancelled, undone, applied.
        var state: String
        var symbol: String
        var title: String
        var sub: String
        var notes: [Note] = []
        var chosen = 0
        var canUndo = false
    }

    /// The card's title, second line, notes and buttons. `left`: the ids unticked on this phone.
    static func card(_ view: ArchiveBatchDTO?, left: Set<String> = []) -> Card {
        guard let view, let state = view.state, state != "gone" else {
            return Card(state: "gone", symbol: "clock", title: "This list is no longer open", sub: "Ask again for a fresh one")
        }
        let items = view.items ?? []
        switch state {
        case "preview":
            let chosen = items.filter { !left.contains($0.id) }
            let working = chosen.filter { $0.working == true }.count, plans = chosen.filter { $0.schedule?.isEmpty == false }.count
            var notes: [Note] = []
            if working > 0 {
                notes.append(Note(symbol: "clock", text: goes(working) + "."))
            }
            if plans > 0 {
                notes.append(Note(symbol: "calendar", text: plans == 1 ? "1 schedule keeps running." : "\(plans) schedules keep running."))
            }
            if let more = view.left, more > 0 {
                notes.append(Note(symbol: "archivebox", text: "\(more) more \(more == 1 ? "fits" : "fit"). Ask again after this one."))
            }
            return Card(state: state, symbol: "archivebox", title: "Archive \(chats(chosen.count))?",
                        sub: chosen.count < items.count ? "\(items.count - chosen.count) of \(items.count) left out" : view.reason ?? "",
                        notes: notes, chosen: chosen.count)
        case "cancelled":
            return Card(state: state, symbol: "xmark", title: "Not archived", sub: "Nothing changed")
        case "undone":
            let missing = view.missing ?? [], total = (view.back ?? 0) + missing.count
            if missing.isEmpty {
                return Card(state: state, symbol: "arrow.uturn.backward", title: total == 1 ? "It is back" : "All \(total) are back",
                            sub: total == 1 ? "Where it was before" : "Where they were before")
            }
            return Card(state: state, symbol: "arrow.uturn.backward", title: "\(view.back ?? 0) of \(total) are back",
                        sub: missing.count == 1 ? "\(missing[0].title ?? "Chat") was deleted since" : "\(missing.count) were deleted since")
        default:
            let problems = view.problems ?? [], done = view.done ?? 0, full = view.atFull == true
            let title = problems.isEmpty
                ? "\(full && view.by?.isEmpty == false ? "\(view.by!) archived" : "Archived") \(chats(done))"
                : "Archived \(done) of \(view.asked ?? done)"
            let goes = (view.waiting ?? 0) > 0 ? goes(view.waiting!) : ""
            let sub = !problems.isEmpty ? "\(problems.count) \(problems.count == 1 ? "was" : "were") left alone"
                : !goes.isEmpty ? goes : full ? view.reason ?? "" : ""
            return Card(state: "applied", symbol: "checkmark", title: title, sub: sub, notes: problems.map {
                let why = $0.why ?? ""
                return Note(symbol: why.contains("deleted") ? "trash" : why.contains("archived") ? "archivebox" : "bubble.left", text: "\($0.title ?? "Chat"): \(why)")
            }, canUndo: done > 0)
        }
    }
}
