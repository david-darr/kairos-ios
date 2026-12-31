import SwiftUI

// What Kip's page knows (GET /api/front-desk/companion `page`, GET /api/front-desk/work), and the words under the table. The rules for
// the words are the desktop's own (static/js/kipTableModel.js), so both say the same at the same moment.

nonisolated enum KipSection: String, CaseIterable, Identifiable {
    case overview = "Overview", chat = "Chat", memory = "Memory", connections = "Connections", activity = "Activity"
    var id: String { rawValue }
}

/// One piece of work or one question in GET /api/front-desk/work (services/front_desk_work.py: work).
nonisolated struct KipWorkRowDTO: Decodable, Sendable, Identifiable {
    var id: String
    var title: String?
    var body: String?
    var state: String?
    var nextStep: String?
    var threadId: String?
    var updatedAt: Double?
    var createdAt: Double?
}

nonisolated struct KipWorkDTO: Decodable, Sendable {
    struct Groups: Decodable, Sendable {
        var working: [KipWorkRowDTO]?
        var needsInput: [KipWorkRowDTO]?
        var failed: [KipWorkRowDTO]?
        var readyForReview: [KipWorkRowDTO]?
        /// What was finished in the last seven days.
        var resolved: [KipWorkRowDTO]?
    }
    struct Loose: Decodable, Sendable { var questions: [KipWorkRowDTO]? }

    var groups: Groups?
    var loose: Loose?
    var needsInputCount: Int?
}

extension APIClient {
    func kipWork() async throws -> KipWorkDTO { try await get("/api/front-desk/work", query: ["resolved": "1"]) }
}

/// What stands beside the table on Kip's page, and whether this desktop has the page.
@Observable
final class KipPageModel {
    static let shared = KipPageModel()
    nonisolated static let kept = "kipPhonePageByDesktop"
    nonisolated static let keptOne = "kipOneSettingsByDesktop"
    nonisolated static let keptPanels = "kipPanelsByDesktop"

    /// Every desktop that answers for Kip has what the page shows (2.3.5 and 2.4.0-beta.2 were tried), and what one lacks stays
    /// away: notices, reminders, rules, safety, export. Only one that says so by name keeps the page as it was (`shows`).
    private(set) var offered = false
    /// This computer's Kip page is the round table (`page.table`): one Settings button, Details first.
    private(set) var oneSettings = false
    /// What a call is about opens by itself (`page.panels`).
    private(set) var panels = false
    private(set) var work: KipWorkDTO?
    @ObservationIgnored private var owner: String?

    private var sample: Bool { Connection.shared.usesSampleData }

    /// The last answer of this desktop, before it has answered now: the page does not change under the person's eyes.
    func recall() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "kKipOne") { oneSettings = true }
        if UserDefaults.standard.string(forKey: "kKipTalk") != nil { panels = true }
        if let said = UserDefaults.standard.string(forKey: "kKipTable") {
            if offered != (said == "YES") { offered = said == "YES" }
            return
        }
        #endif
        let account = sample ? "sample" : BotsStore.accountKey
        if account != owner {
            owner = account
            work = nil
        }
        offered = !sample && (UserDefaults.standard.dictionary(forKey: Self.kept) as? [String: Bool])?[account] != false
        oneSettings = !sample && (UserDefaults.standard.dictionary(forKey: Self.keptOne) as? [String: Bool])?[account] == true
        panels = !sample && (UserDefaults.standard.dictionary(forKey: Self.keptPanels) as? [String: Bool])?[account] == true
    }

    /// The desktop's own round table (`page.table`) says nothing about the phone: the page works with what every desktop answers. A desktop
    /// can switch the phone's page back with a name of its own; unknown or missing means the page shows.
    nonisolated static func shows(_ companion: KipCompanionDTO) -> Bool { companion.page?["kip_phone_page"]?.bool != false }

    /// The companion was read. The next opening of the page follows it; the one on the screen stays as it is.
    func heard(_ companion: KipCompanionDTO?) {
        guard !sample, let companion else { return }
        let account = BotsStore.accountKey
        var all = UserDefaults.standard.dictionary(forKey: Self.kept) as? [String: Bool] ?? [:]
        all[account] = Self.shows(companion)
        UserDefaults.standard.set(all, forKey: Self.kept)
        var one = UserDefaults.standard.dictionary(forKey: Self.keptOne) as? [String: Bool] ?? [:]
        one[account] = KipDetailsWords.oneButton(companion)
        UserDefaults.standard.set(one, forKey: Self.keptOne)
        oneSettings = one[account] == true
        var side = UserDefaults.standard.dictionary(forKey: Self.keptPanels) as? [String: Bool] ?? [:]
        side[account] = companion.page?["panels"]?.bool == true
        UserDefaults.standard.set(side, forKey: Self.keptPanels)
        panels = side[account] == true
    }

    func load() async {
        if sample {
            work = Self.madeUp
            return
        }
        let account = BotsStore.accountKey
        guard let client = Connection.shared.client, let fresh = try? await client.kipWork(), account == BotsStore.accountKey else { return }
        work = fresh
    }

    struct Line: Identifiable, Equatable {
        var id: String
        var title: String
        var note = ""
        var tail = ""
        /// The conversation it belongs to.
        var thread: String?
    }

    static let most = 4

    static func lines(_ rows: [KipWorkRowDTO]) -> [Line] {
        rows.map { row in
            Line(id: row.id, title: [row.title, row.body, "Something for you"].compactMap(\.self).first { !$0.isEmpty } ?? "",
                 note: row.nextStep ?? "", thread: row.threadId)
        }
    }

    var now: [Line] { Self.lines(work?.groups?.working ?? []) }
    var needs: [Line] { Self.lines((work?.groups?.needsInput ?? []) + (work?.loose?.questions ?? [])) }
    /// What was finished or came back today.
    var today: [Line] {
        let from = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        let rows = ((work?.groups?.readyForReview ?? []) + (work?.groups?.failed ?? []) + (work?.groups?.resolved ?? [])).filter { ($0.updatedAt ?? 0) >= from }
        return rows.sorted { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }.map { row in
            var line = Self.lines([row])[0]
            line.tail = row.updatedAt.map { Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened) } ?? ""
            return line
        }
    }
    var needsCount: Int { max(needs.count, work?.needsInputCount ?? 0) }

    private static var madeUp: KipWorkDTO {
        #if DEBUG
        guard UserDefaults.standard.string(forKey: "kKipWork") == "needs" else { return KipWorkDTO() }
        #endif
        return KipWorkDTO(groups: .init(needsInput: [
            KipWorkRowDTO(id: "w1", title: "Alex about the ride", nextStep: "Can I see the route today?"),
            KipWorkRowDTO(id: "w2", title: "Sam about Saturday", nextStep: "Still on?")],
            resolved: [KipWorkRowDTO(id: "w3", title: "Your morning note", nextStep: "Two replies are waiting", updatedAt: Date().timeIntervalSince1970)]), needsInputCount: 2)
    }
}

/// The line under the table, the words, and what the scene shows, for one moment.
nonisolated struct KipSaying: Equatable {
    var line: String
    var words: String
    var mood: KipMood = .rest
    var amber = false

    /// What is going on, as the page knows it.
    struct Now {
        var name = "Kip"
        var away = false
        var enabled = true
        var working = false
        var waiting = false
        var ask = ""
        var said = ""
        var step = ""
        var seconds = 0
        var failed = false
        var needs = 0
        var hour = 12
        var section: KipSection = .overview
    }

    static func of(_ now: Now) -> KipSaying {
        if now.waiting { return KipSaying(line: "Waiting for your yes", words: short(now.ask, "May I do this?"), mood: .listening, amber: true) }
        if now.working {
            if !now.said.isEmpty { return KipSaying(line: "\(now.name) is answering", words: short(now.said, ""), mood: .speaking) }
            return KipSaying(line: "Working · \(max(0, now.seconds)) s", words: now.step.isEmpty ? "One moment." : now.step, mood: .working)
        }
        if now.away { return KipSaying(line: "Offline", words: "I go on when you are back online.", mood: .muted) }
        if !now.enabled { return KipSaying(line: "Off", words: "I only answer when you write.", mood: .muted) }
        if now.failed { return KipSaying(line: "Could not finish", words: "That did not work. Ask me again.") }
        switch now.section {
        case .memory: return KipSaying(line: "Ready", words: "Tell me what to remember or forget.")
        case .connections: return KipSaying(line: "Ready", words: "What I can reach.")
        case .activity: return KipSaying(line: "Ready", words: "What I did.")
        case .overview, .chat:
            return KipSaying(line: "Ready", words: now.needs > 0 ? needs(now.needs) : "\(greeting(now.hour)).\n\(needs(0))")
        }
    }

    static func greeting(_ hour: Int) -> String {
        switch hour {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    private static let numbers = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve"]

    static func needs(_ count: Int) -> String {
        guard count > 0 else { return "Nothing needs you." }
        return "\(count < numbers.count ? numbers[count] : "\(count)") \(count == 1 ? "thing needs" : "things need") you."
    }

    /// What Kip said, short enough to stand under the table: its last whole sentence. The whole answer is in Chat.
    static func short(_ text: String, _ otherwise: String, limit: Int = 120) -> String {
        let plain = String(text.suffix(2000)).filter { !"*_`#>".contains($0) }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var parts: [String] = [], part = ""
        for character in plain {
            part.append(character)
            if ".!?".contains(character) { parts.append(part); part = "" }
        }
        if !part.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(part) }
        // A single mark ("...") is not a sentence.
        let last = parts.last { $0.contains { $0.isLetter || $0.isNumber } }?.trimmingCharacters(in: .whitespaces) ?? ""
        return last.isEmpty || last.count > limit ? otherwise : last
    }

    /// The seat a step belongs to: its tool's own name says which.
    static func seat(ofTool tool: String) -> String? {
        let name = tool.lowercased()
        let rules: [([String], String)] = [(["calendar", "event"], "calendar"), (["mail", "inbox"], "mail"), (["browser", "web_", "websearch", "webfetch", "navigate"], "browser"),
                                           (["vault", "note"], "vault"), (["task", "automation", "reminder"], "tasks"), (["file", "folder", "write", "read", "edit"], "files")]
        return rules.first { $0.0.contains { name.contains($0) } }?.1
    }
}
