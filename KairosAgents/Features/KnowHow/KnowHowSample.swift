import Foundation

/// The sample cards an unpaired phone shows, and the states the debug pictures need. Invented names and content.
@MainActor
final class SampleKnowHow: KnowHowBackend {
    nonisolated enum Mode: String, Sendable { case normal, off, empty, failed, noHelper, conflict, missing }

    private var mode: Mode
    private var on: Bool
    private var learn = true
    private var list: [KnowHowCardDTO]

    init(_ mode: Mode = .normal) {
        self.mode = mode
        on = mode != .off
        list = mode == .empty ? [] : SampleKnowHow.cards
    }

    private static func card(_ id: String, _ title: String, _ kind: String, _ status: String = "active", bot: String? = nil,
                             name: String? = nil, used: Int = 0, result: String? = nil, when: String = "",
                             steps: [String] = ["Open the file", "Check it", "Send it on"], gotchas: [String] = [],
                             approval: Bool = false) -> KnowHowCardDTO {
        KnowHowCardDTO(id: id, title: title, whenToUse: when, steps: steps, tools: [], gotchas: gotchas,
                       source: KnowHowSourceDTO(kind: kind, ref: "c-bike", name: name, date: "2026-12-21"),
                       status: status, botId: bot, timesUsed: used, lastResult: result, lastUsed: nil,
                       needsApproval: approval, revision: 1, sourceOpen: kind == "chat")
    }

    static let cards: [KnowHowCardDTO] = [
        card("k-room", "Book a meeting room", "kip", "waiting", approval: true),
        card("k-expense", "Fill in the expense form", "bot", "waiting", bot: "scout", approval: true),
        card("k-news", "Publish the newsletter", "chat", used: 12, result: "worked",
             when: "Sending the monthly newsletter to subscribers.",
             steps: ["Open the draft in the newsletter folder", "Run the spelling check", "Open every link once",
                     "Schedule it for Tuesday at 9:00"],
             gotchas: ["Update the month in the footer", "Send yourself a test first"]),
        card("k-notes", "Turn a recording into notes", "bot", bot: "scout", used: 9, result: "worked"),
        card("k-prices", "Compare prices across shops", "bot", bot: "scout", used: 3, result: "failed"),
        card("k-receipts", "Rename and sort receipts", "bot", bot: "posy", used: 4, result: "corrected",
             gotchas: ["The person corrected an earlier run: keep the shop name first"]),
        card("k-report", "Make the weekly report", "routine", name: "Monday report", used: 5, result: "worked"),
        card("k-stock", "Check the stock sheet", "bot", "private", bot: "posy", used: 2),
        card("k-old", "Order printer paper", "person", "retired", used: 1),
    ]

    private func check() throws {
        if mode == .failed { throw APIError.offline(APIError.noAnswer) }
    }

    func status() async throws -> KnowHowStatusDTO? {
        try check()
        if mode == .missing { return nil }
        return KnowHowStatusDTO(on: on, learn: learn, helper: mode != .noHelper, waiting: list.filter { $0.status == "waiting" }.count)
    }

    func setStatus(on: Bool?, learn: Bool?) async throws -> KnowHowStatusDTO {
        if let on { self.on = on }
        if let learn { self.learn = learn }
        return try await status()!
    }

    func cards(query: String) async throws -> [KnowHowCardDTO] {
        try check()
        let words = query.lowercased()
        return words.isEmpty ? list : list.filter { ($0.title + " " + ($0.whenToUse ?? "")).lowercased().contains(words) }
    }

    private func index(_ id: String) throws -> Int {
        guard let index = list.firstIndex(where: { $0.id == id }) else { throw APIError.server(status: 404, detail: "No such card.") }
        return index
    }

    func card(_ id: String) async throws -> KnowHowCardDTO { list[try index(id)] }

    private func apply(_ draft: KnowHowDraft, to card: inout KnowHowCardDTO) {
        let body = draft.body
        card.title = body["title"] as? String ?? card.title
        card.whenToUse = body["when_to_use"] as? String
        card.steps = body["steps"] as? [String] ?? card.steps
        card.gotchas = body["gotchas"] as? [String]
    }

    func add(_ draft: KnowHowDraft) async throws -> KnowHowCardDTO {
        var card = SampleKnowHow.card("k-new-\(list.count)", draft.title, "person")
        apply(draft, to: &card)
        list.insert(card, at: 0)
        return card
    }

    func edit(_ id: String, _ draft: KnowHowDraft, revision: Int) async throws -> KnowHowCardDTO {
        let at = try index(id)
        if mode == .conflict {
            // Someone else got there first, once.
            mode = .normal
            list[at].revision += 1
            if list[at].steps.count > 3 { list[at].steps[3] = "Schedule it for Monday at 9:00" }
        }
        guard list[at].revision == revision else { throw APIError.server(status: 409, detail: "This card changed since you opened it.") }
        apply(draft, to: &list[at])
        list[at].revision += 1
        return list[at]
    }

    func act(_ id: String, _ action: String) async throws -> KnowHowCardDTO {
        let at = try index(id)
        switch action {
        case "approve": list[at].status = "active"; list[at].needsApproval = false
        case "retire": list[at].status = "retired"
        default: list[at].status = "active"
        }
        list[at].revision += 1
        return list[at]
    }

    func forget(_ id: String) async throws { list.remove(at: try index(id)) }
    func forgetAll() async throws { list = [] }
    func export() async throws -> Data { Data("{\"format\":\"kairos-know-how\",\"version\":1,\"cards\":[]}".utf8) }
}
