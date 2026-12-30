import Foundation

/// A made-up desktop for the three additions, answering the same paths with the same JSON as the real one. It serves
/// the sample ("Look around first"), the checks and the screenshots. Nothing here is real and nothing leaves the phone.
final class ChatsStandIn {
    static let shared = ChatsStandIn()

    /// The sample chats' own desktop, so a change can write its line into a chat.
    weak var chats: SampleBackend?
    /// Paths that fail, for the checks and the pictures: a path prefix and the status to answer (0: no answer at all).
    var failing: [String: Int] = [:]
    /// Every call made, for the checks.
    private(set) var calls: [String] = []
    /// What the last write carried, for the checks.
    private(set) var lastBody: [String: Any] = [:]
    var on: Set<String> = ["chat_archive", "chat_archive_from_chat", "chat_bot", "bot_model_choice", "connector_grants_on_phone", "team_owner_named"]
    /// Calls in a chat: on, off, or nil for a desktop too old to say. `-kChatCalls off|old` for the pictures.
    var chatCalls: Bool? = UserDefaults.standard.string(forKey: "kChatCalls") == "old" ? nil : UserDefaults.standard.string(forKey: "kChatCalls") != "off"
    var delay = 0.12
    /// A bot's access and its chats answer a phone 403, as Kairos 2.4.0 does.
    var deskOnly = false

    private init() {
        reset()
        #if DEBUG
        if UserDefaults.standard.string(forKey: "kDeskFeatures") == "off" { on = [] }
        arrange(UserDefaults.standard.string(forKey: "kAdditions") ?? "")
        #endif
    }

    // MARK: State

    struct Archived { var id: String; var title: String; var at: Double; var projectID: String?; var project: String?; var group: String; var with = 0; var schedule: String?; var bot: String? }
    private(set) var archived: [Archived] = []
    private(set) var waiting: [String: String] = [:]
    private var batches: [String: [String: Any]] = [:]
    private var schedules: [String: String] = [:]
    private var made = 0

    private struct Answerer { var bot: String?; var pending: String??; var busy: Int?; var deleted: String?; var movedTo: String?; var movedFrom: String?; var line: String? }
    private var answerers: [String: Answerer] = [:]
    private var offBots: Set<String> = ["ledger"]
    private var archivedBots: Set<String> = []
    private var lostBots: Set<String> = []
    private var noBots = false

    private var lists: [String: [[String: Any]]] = [:]
    private var choosing: Set<String> = ["quill"]
    private var nothingConnected = false
    private var hold: [String: Any]?
    private var prices: [String: Any] = ["mini-old": ["input": 1.5, "output": 6.0, "cache_read": 0.15, "cache_write": 1.875]]
    private var settings: [String: [String: Any]] = [:]
    private var grants: [String: [String: Any]] = [:]
    /// The model a person set in a chat, by its id (`pinned` of model_choice).
    private var pins: [String: String] = [:]
    /// The next message in a chat a bot answers in finds no model free, for this reason, and waits.
    private var nextWaits: String?
    /// The sample chat with Quill holds a reply of his, for the pictures and the tap checks.
    private(set) var gardenAnswered = false
    /// This person may look, not change.
    private var guest = false

    static let projectNames = ["p-shop": "Bike shop", "p-home": "Home and garden"]
    static let bots = ["producer", "scout", "quill", "ledger", "atlas", "mason", "posy", "wisp"]

    func reset() {
        failing = [:]
        deskOnly = false
        calls = []
        lastBody = [:]
        waiting = [:]
        answerers = ["c-garden": Answerer(bot: "quill")]
        offBots = ["ledger"]
        archivedBots = []
        lostBots = []
        noBots = false
        choosing = ["quill"]
        nothingConnected = false
        hold = nil
        pins = [:]
        nextWaits = nil
        guest = false
        schedules = ["c-inbox": "weekdays at 8:00", "k-3": "Fridays at 17:00"]
        lists = [:]
        settings = Self.seedSettings()
        grants = Self.seedGrants()
        archived = Self.seedArchive()
        batches = ["b-clean": Self.cleanBatch()]
    }

    private static func seedArchive() -> [Archived] {
        let now = Date().timeIntervalSince1970, day = 86_400.0
        let rows: [(String, String?, Double, Int, String?, String?)] = [
            ("Old homepage copy", "p-shop", 3, 0, nil, "quill"), ("Winter tyre sizes", "p-shop", 5, 1, nil, nil),
            ("Stock check", "p-shop", 8, 0, "weekdays at 8:00", nil), ("Logo questions", nil, 12, 0, nil, nil),
            ("Trains to Porto", nil, 16, 0, nil, nil), ("Tyre order wording", "p-shop", 21, 0, nil, "quill"),
            ("Helmet returns", "p-shop", 34, 0, nil, nil), ("Photo folders", nil, 37, 2, nil, nil), ("Paint for the fence", "p-home", 40, 0, nil, nil),
            ("Spring poster", nil, 44, 0, nil, nil), ("Seed list", "p-home", 49, 0, nil, nil), ("Compost bin plans", "p-home", 66, 0, nil, nil),
            ("Header colours", "p-shop", 69, 0, nil, nil), ("Weekend hours", "p-shop", 71, 0, nil, nil), ("Lisbon in March", nil, 74, 0, nil, nil),
            ("Gutter repair", "p-home", 78, 0, nil, nil), ("Old price list", "p-shop", 80, 0, nil, nil),
        ]
        return rows.enumerated().map { n, row in
            Archived(id: "k-\(n + 1)", title: row.0, at: now - row.2 * day, projectID: row.1, project: row.1.flatMap { projectNames[$0] },
                     group: "g-\(n + 1)", with: row.3, schedule: row.4, bot: row.5)
        }
    }

    private static func cleanBatch() -> [String: Any] {
        let shop = ["Tune-up prices", "Header colours, first try", "Old stock list", "Helmet photos", "Tyre sizes", "Till roll order", "Window sign", "Opening hours draft", "Supplier emails"]
        let home = ["Paint samples", "Fence cost", "Seed swap", "Shed plans", "Gutter quotes", "Compost question"]
        let none = ["Trains to Porto, again", "Photo folder names", "Birthday ideas", "Quick sums", "Packing list", "A name for the cat", "Bread recipe", "Sleep notes", "Lamp not working"]
        var items: [[String: Any]] = []
        func add(_ titles: [String], _ id: String?, _ name: String?) {
            for title in titles {
                var item: [String: Any] = ["id": "x-\(items.count + 1)", "title": title, "working": title == "Supplier emails",
                                           "with": 0, "updated_at": Date().timeIntervalSince1970 - 8e6]
                if let id { item["project_id"] = id }
                if let name { item["project"] = name }
                if title == "Old stock list" || title == "Bread recipe" { item["schedule"] = "Mondays at 9:00" }
                items.append(item)
            }
        }
        add(shop, "p-shop", "Bike shop"); add(home, "p-home", "Home and garden"); add(none, nil, nil)
        return ["id": "b-clean", "state": "preview", "reason": "Not opened in three months", "left": 0, "by": "Kairos", "items": items,
                "max": 100, "created_at": Date().timeIntervalSince1970]
    }

    #if DEBUG
    /// A sheet or a page a picture asks for (`-kAdditionsOpen <name>`), once.
    static var opening: String? = UserDefaults.standard.string(forKey: "kAdditionsOpen")
    static func opens(_ name: String) -> Bool {
        guard opening == name else { return false }
        opening = nil
        return true
    }

    /// Put the made-up desktop in a state a picture or a tap check asks for.
    func arrange(_ names: String) {
        for name in names.split(separator: ",").map(String.init) {
            switch name {
            case "archive-empty": archived = []
            case "archive-error": failing["GET /api/chat-archive"] = 0
            case "archive-slow": delay = 60
            case "archive-refused": failing["POST /api/chat-archive"] = 0
            case "waits": waiting["c-zip"] = "working"
            case "card-half":
                batches["b-clean"]?.merge(["state": "applied", "asked": 24, "done": 22, "waiting": 0,
                                           "problems": [["id": "x-5", "title": "Tyre sizes", "why": "you wrote in it 3 minutes ago."], ["id": "x-22", "title": "Bread recipe", "why": "it was deleted."]]]) { _, new in new }
            case "card-done": _ = batch("b-clean", "apply", ["leave": [String]()])
            case "card-undone": batches["b-clean"]?.merge(["state": "undone", "back": 24, "missing": [[String: Any]]()]) { _, new in new }
            case "card-gone": batches["b-clean"] = nil
            case "card-cancelled": batches["b-clean"]?["state"] = "cancelled"
            case "card-full":
                batches["b-clean"]?.merge(["state": "applied", "asked": 24, "done": 24, "waiting": 0, "at_full": true]) { _, new in new }
            case "card-fails": failing["POST /api/chat-archive/batches"] = 0
            case "bots-none": noBots = true
            case "bots-error": failing["GET /api/chat-bot/bots"] = 0
            case "bot-desk-only": deskOnly = true
            case "bot-refused": failing["POST /api/chat-bot/chats"] = 0
            case "bot-busy": answerers["c-garden"]?.busy = 2
            case "bot-off": answerers["c-garden"] = Answerer(bot: "ledger")
            case "bot-archived": archivedBots.insert("quill")
            case "bot-no-model": lostBots.insert("quill")
            case "bot-deleted": answerers["c-garden"] = Answerer(bot: nil, deleted: "Quill")
            case "bot-moved": answerers["c-garden"]?.movedTo = "p-home"; answerers["c-garden"]?.movedFrom = "p-shop"
            case "bot-later": answerers["c-garden"]?.pending = .some("scout")
            case "models-off": choosing = []
            case "models-lost": lose(all: true)
            case "models-some": lose(all: false)
            case "models-none": nothingConnected = true
            case "models-refused": failing["POST /api/bots"] = 0
            case "hold-lost", "hold-limit", "hold-none", "hold-failed", "hold-price": hold = Self.holdRow(String(name.dropFirst(5)))
            case "chat-hold-lost", "chat-hold-limit", "chat-hold-none", "chat-hold-failed", "chat-hold-price": hold = Self.holdRow(String(name.dropFirst(10)), chat: "c-garden")
            case "chat-waits-next": nextWaits = "limit"
            case "chat-hold-elsewhere": hold?["id"] = "hold-other"
            case "garden-answered": gardenAnswered = true
            case "bot-guest": guest = true
            case "models-gone": on.remove("bot_model_choice")
            default: break
            }
        }
    }
    #endif

    // MARK: What the sample's chats ask

    func isArchived(_ id: String) -> Bool { archived.contains { $0.id == id } }
    func archivedAt(_ id: String) -> Double? { archived.first { $0.id == id }?.at }
    func attached(_ chatID: String) -> ChatBotFace? { on.contains("chat_bot") ? answerers[chatID]?.bot.map(Self.face) : nil }

    /// A chat only the archive or a card's pictures know.
    func seededTitle(_ id: String) -> String? { archived.first { $0.id == id }?.title ?? (id == "c-settings" ? "Longer replies" : nil) ?? (id == "c-connectors" ? "Monday report" : nil) ?? (id == "c-clean" ? "Clean up my chats" : nil) }

    /// The person wrote in it: it is back.
    func wrote(_ id: String) {
        waiting[id] = nil
        bringBack([id])
    }

    private func bringBack(_ ids: Set<String>) {
        for row in archived where ids.contains(row.id) { chats?.adopt(id: row.id, title: row.title, projectID: row.projectID) }
        archived.removeAll { ids.contains($0.id) }
    }

    /// A reply ended: a chat waiting for that leaves now, and a change waiting for it applies.
    func replyEnded(_ id: String) {
        if waiting[id] != nil {
            waiting[id] = nil
            take(id, group: "g-late-\(id)")
        }
        if let pending = answerers[id]?.pending { set(id, bot: pending) }
    }

    private func take(_ id: String, group: String) {
        guard !isArchived(id), let row = chats?.row(id) else { return }
        archived.insert(Archived(id: id, title: row.title, at: Date().timeIntervalSince1970, projectID: row.projectID,
                                 project: row.projectID.flatMap { ChatStore.shared.project($0)?.name ?? Self.projectNames[$0] }, group: group,
                                 schedule: schedules[id], bot: answerers[id]?.bot), at: 0)
    }

    /// Named programs turned off from the phone.
    private var namedOff: Set<String> = []

    // MARK: Answering

    func answer(_ method: String, _ path: String, query: [String: String?] = [:], json: [String: Any]? = nil) async throws -> Data {
        calls.append("\(method) \(path)")
        if method != "GET" { lastBody = json ?? [:] }
        if delay > 0 { try? await Task.sleep(for: .seconds(path.hasSuffix("/features") ? 0 : delay)) }
        if let status = failing.filter({ "\(method) \(path)".hasPrefix($0.key) }).max(by: { $0.key.count < $1.key.count })?.value,
           !(path.hasSuffix("/counts") || path.hasSuffix("/chats") && method == "GET") {
            throw status == 0 ? APIError.offline("Your desktop did not answer.") : APIError.server(status: status, detail: "")
        }
        if deskOnly, method == "GET", path.hasSuffix("/access") || path.hasPrefix("/api/chat-bot/bots/") {
            throw APIError.server(status: 403, detail: "Do this in Kairos on your desktop. A paired phone cannot.")
        }
        let parts = path.split(separator: "/").map(String.init)
        let body = json ?? [:]
        if path == "/api/agent-calls/features" {
            guard let chatCalls else { throw APIError.server(status: 404, detail: "Call not found") }
            return try JSONSerialization.data(withJSONObject: ["chat_calls": chatCalls])
        }
        let made: Any
        switch parts.dropFirst().first ?? "" {
        // The web app's own short list (routes/field_report_routes.py SCREENS): the additions are not on it.
        case "field": made = ["on": [String]()]
        case "phone":
            if parts.dropFirst(2).first == "connector-grants" {
                made = try grant(method, Array(parts.dropFirst(3)))
                break
            }
            guard parts.last == "session" else { throw missing() }
            let features = Dictionary(uniqueKeysWithValues: ["chat_archive", "chat_archive_from_chat", "chat_bot", "bot_model_choice", "connector_grants_on_phone", "team_owner_named"].map { ($0, on.contains($0)) })
            let server: [String: Any] = ["name": "Kairos", "version": "2.4.0", "features": features]
            made = ["account": ["username": "sample"], "device_id": "d-sample", "server": server]
        case "chat-archive":
            guard on.contains("chat_archive") else { throw missing() }
            made = try archive(method, Array(parts.dropFirst(2)), query, body)
        case "chat-settings": made = try setting(method, Array(parts.dropFirst(2)))
        case "chat-bot":
            guard on.contains("chat_bot") else { throw missing() }
            made = try bot(method, Array(parts.dropFirst(2)), query, body)
        case "agents":
            if parts.count >= 4, parts[3] == "owner-named" {
                guard on.contains("team_owner_named") else { throw missing() }
                if method == "PUT", parts.count == 5 { namedOff.insert(parts[4]) }
                made = ["items": [["id": "n1", "kind": "program", "title": "FFmpeg", "detail": "Program", "on": !namedOff.contains("n1"), "state": "ready", "note": ""],
                                  ["id": "n2", "kind": "program", "title": "HyperFrames", "detail": "lint, render", "on": !namedOff.contains("n2"), "state": "missing", "note": "It is not on this computer."],
                                  ["id": "n3", "kind": "tool", "title": "roblox_publish_place", "detail": "Roblox", "on": false, "state": "ready", "note": ""]] as [[String: Any]]]
                break
            }
            let id = parts.last ?? ""
            if body["enabled"] as? Bool == true { offBots.remove(id) }
            if body["hidden"] as? Bool == false { archivedBots.remove(id) }
            made = ["id": id]
        case "sessions":
            if parts.count == 4, parts[3] == "model" {
                // services/chat_controls.py: a model on the desktop itself has no versions.
                let endpoint = body["model_endpoint_id"] as? String
                if body["model_override"] is String, Self.every.contains(where: { $0["endpoint_id"] as? String == endpoint && $0["kind"] as? String == "local" }) {
                    throw APIError.server(status: 400, detail: "Model versions are available only for CLI and API endpoints")
                }
                try setModel(parts[2], endpoint: body["model_endpoint_id"] as? String, model: body["model_override"] as? String)
                made = ["ok": true]
                break
            }
            guard parts.count == 4, parts[3] == "project" else { throw missing() }
            answerers[parts[2]]?.movedTo = nil
            answerers[parts[2]]?.movedFrom = nil
            try await chats?.setChatProject(parts[2], projectID: body["project_id"] as? String)
            made = ["ok": true]
        case "bots":
            guard on.contains("bot_model_choice"), parts.count >= 4 else { throw missing() }
            made = try models(method, parts[2], parts.count > 4 ? parts[4] : "", body)
        case "bot-model-holds":
            guard on.contains("bot_model_choice") else { throw missing() }
            made = try holds(method, Array(parts.dropFirst(2)), body)
        case "bot-usage":
            // The person's own prices: one is saved already, and a save replaces them all.
            if parts.last == "budget" {
                let open = hold?["reason"] as? String == "price"
                made = ["monthly_usd": 40.0, "unpriced": open ? [["endpoint_id": "ep-metered", "model": "gpt-mini", "name": "gpt-mini", "bots": ["Quill"]]] : []] as [String: Any]
                break
            }
            guard parts.last == "prices" else { throw missing() }
            if method == "PUT", let sent = body["prices_override"] as? [String: Any] {
                prices = sent
                if sent["gpt-mini"] != nil, hold?["reason"] as? String == "price" { hold = nil }
            }
            made = ["prices_override": prices]
        case "runs": made = ["run": ["started_at": 1000.0, "ended_at": 1250.0, "cost_usd": 0.12]]
        case "sample":
            for (bot, rows) in lists {
                lists[bot] = rows.map { row in
                    guard row["endpoint_id"] as? String == body["endpoint_id"] as? String else { return row }
                    return Self.works(row)
                }
            }
            made = ["ok": true]
        default: throw missing()
        }
        return try JSONSerialization.data(withJSONObject: made)
    }

    private func missing(_ words: String = "not available") -> APIError { .server(status: 404, detail: words) }

    // MARK: Settings changed from a chat

    static let settingChanges: [(id: String, text: String)] = [
        ("length", "Changed Reply length from Direct to Detailed."), ("computer", "Proposed: Computer use, from Off to On."),
        ("motion", "Background motion: Off."), ("password", "Sign-in, password and two-factor is changed on its page."),
        ("gone", "Changed Quiet hours from Off to On.")]

    private static func seedSettings() -> [String: [String: Any]] {
        ["length": ["label": "Reply length", "kind": "normal", "here": false, "state": "applied", "before": "Direct", "after": "Detailed"],
         "computer": ["label": "Computer use", "kind": "normal", "here": true, "state": "waiting", "before": "Off", "after": "On", "note": "Kairos uses the screen."],
         "motion": ["label": "Background motion", "kind": "device", "here": false, "state": "applied", "before": "On", "after": "Off"],
         "password": ["label": "Sign-in, password and two-factor", "kind": "page", "here": false, "state": "page", "note": "Set on its own page, never from a chat."]]
    }

    private func setting(_ method: String, _ rest: [String]) throws -> Any {
        guard let id = rest.first, var change = settings[id] else { throw missing("change not found") }
        guard method == "POST" else { return change }
        let from = rest.last == "undo" ? "applied" : "waiting"
        guard change["state"] as? String == from else { throw APIError.server(status: 409, detail: "This card was already answered.") }
        change["state"] = rest.last == "undo" ? "undone" : "cancelled"
        settings[id] = change
        return change
    }

    // MARK: Connectors proposed in a chat

    static let connectorGrants: [(id: String, text: String)] = [
        ("both", "Proposed connectors for 2 bots and 1 task."), ("odd", "Proposed connectors for 1 bot."), ("gone", "Proposed connectors for 3 tasks.")]

    private static func seedGrants() -> [String: [String: Any]] {
        ["both": ["id": "both", "state": "preview", "items": [
            ["kind": "bot", "name": "Quill", "before": [String](), "added": ["Paper Files", "Post Room"], "level": "read", "notes": [String](), "result": NSNull()],
            ["kind": "bot", "name": "Scout", "before": [String](), "added": ["Paper Files"], "level": "write",
             "notes": ["Post Room becomes read only, in your chats with this bot too"], "result": NSNull()],
            ["kind": "task", "name": "Monday report", "before": ["Post Room"], "added": ["Paper Files"], "level": NSNull(), "notes": [String](), "result": NSNull()]]],
         "odd": ["id": "odd", "state": "preview", "items": [["kind": "bot", "name": "Atlas", "added": ["Paper Files"], "level": "everything", "notes": [String]()]]]]
    }

    private func grant(_ method: String, _ rest: [String]) throws -> Any {
        guard on.contains("connector_grants_on_phone") else { throw missing() }
        guard let id = rest.first, var batch = grants[id] else { throw missing("grants not found") }
        guard method == "POST" else { return batch }
        let undo = rest.last == "undo"
        guard batch["state"] as? String == (undo ? "applied" : "preview") else { throw APIError.server(status: 409, detail: "This card was already answered.") }
        batch["state"] = undo ? "undone" : rest.last == "apply" ? "applied" : "cancelled"
        batch[undo ? "undone_on" : "answered_on"] = "on Ana’s phone"
        if rest.last != "cancel", let items = batch["items"] as? [[String: Any]] {
            batch["items"] = items.map { item in
                item.merging(["result": item["kind"] as? String == "task" ? "its connectors changed since, so it was left alone" : undo ? "undone" : "done"]) { $1 }
            }
        }
        grants[id] = batch
        return batch
    }

    /// Someone answers it on another device.
    func answerElsewhere(_ id: String) { grants[id]?.merge(["state": "cancelled", "answered_on": "on the computer"]) { $1 } }

    // MARK: Archive

    private func archive(_ method: String, _ rest: [String], _ query: [String: String?], _ body: [String: Any]) throws -> Any {
        let ids = body["ids"] as? [String] ?? []
        switch (method, rest.first ?? "") {
        case ("GET", ""):
            let q = ((query["q"] ?? nil) ?? "").lowercased(), project = query["project"] ?? nil
            let shown = archived.filter { row in
                (q.isEmpty || row.title.lowercased().contains(q)) && (project == nil || row.projectID == project)
            }
            var counted: [(String, String, Int)] = []
            for row in archived {
                guard let id = row.projectID else { continue }
                if let at = counted.firstIndex(where: { $0.0 == id }) { counted[at].2 += 1 } else { counted.append((id, row.project ?? "Project", 1)) }
            }
            return ["total": archived.count, "projects": counted.map { ["id": $0.0, "name": $0.1, "count": $0.2] },
                    "items": shown.map { row -> [String: Any] in
                        var item: [String: Any] = ["id": row.id, "title": row.title, "archived_at": row.at, "group": row.group, "with": row.with]
                        item["project"] = row.project
                        item["schedule"] = row.schedule
                        item["model_endpoint_id"] = ["ep-claude", "ep-codex", "ep-claude", "ep-qwen"][row.title.count % 4]
                        item["bot"] = row.bot.map(Self.faceJSON)
                        return item
                    }]
        case ("GET", "counts"):
            var projects: [String: Int] = [:]
            for row in archived { if let id = row.projectID { projects[id, default: 0] += 1 } }
            return ["total": archived.count, "projects": projects, "waiting": waiting]
        case ("POST", ""):
            made += 1
            let group = "g-new-\(made)"
            var gone: [[String: Any]] = [], waits: [[String: Any]] = [], skipped: [[String: Any]] = []
            for id in ids {
                guard !isArchived(id) else { skipped.append(["id": id, "title": "Chat", "why": "already"]); continue }
                guard let row = chats?.row(id) else { skipped.append(["id": id, "title": "", "why": "gone"]); continue }
                if let why = chats?.busyWhy(id) {
                    waiting[id] = why
                    waits.append(["id": id, "title": row.title, "why": why])
                } else {
                    take(id, group: group)
                    var item: [String: Any] = ["id": id, "title": row.title, "with": 0]
                    item["schedule"] = schedules[id]
                    gone.append(item)
                }
            }
            return ["group": group, "archived": gone, "waiting": waits, "skipped": skipped]
        case ("POST", "restore"):
            let rows = archived.filter { ids.contains($0.id) }
            guard !rows.isEmpty else { throw missing("No such archived chat.") }
            bringBack(Set(ids))
            return ["restored": rows.map { row -> [String: Any] in
                var item: [String: Any] = ["id": row.id, "title": row.title, "with": row.with]
                item["project"] = row.project
                return item
            }]
        case ("POST", "undo"):
            let rows = archived.filter { $0.group == body["id"] as? String }
            bringBack(Set(rows.map(\.id)))
            return ["restored": rows.map(\.id), "kept": [String]()]
        case ("POST", "keep"):
            waiting[body["id"] as? String ?? ""] = nil
            return ["kept": true]
        case (_, "batches"):
            guard rest.count > 1, batches[rest[1]] != nil else { throw missing("This list is no longer open.") }
            return batch(rest[1], rest.count > 2 ? rest[2] : "", body)
        default: throw missing()
        }
    }

    private func batch(_ id: String, _ act: String, _ body: [String: Any]) -> [String: Any] {
        guard var row = batches[id] else { return [:] }
        let items = row["items"] as? [[String: Any]] ?? []
        switch act {
        case "apply":
            let leave = Set(body["leave"] as? [String] ?? [])
            let chosen = items.filter { !leave.contains($0["id"] as? String ?? "") }
            let working = chosen.filter { $0["working"] as? Bool == true }.count
            row.merge(["state": "applied", "asked": chosen.count, "done": chosen.count, "waiting": working, "problems": [[String: Any]](),
                       "applied_at": Date().timeIntervalSince1970]) { _, new in new }
        case "cancel": row["state"] = "cancelled"
        case "undo": row.merge(["state": "undone", "back": row["done"] ?? 0, "missing": [[String: Any]]()]) { _, new in new }
        default: break
        }
        batches[id] = row
        return row
    }

    // MARK: A bot in a chat

    static func faceJSON(_ id: String) -> [String: Any] {
        let bot = SampleData.bot(id)
        return ["id": bot.id, "name": bot.name, "job": bot.role, "revision": 1,
                "avatar": ["shape": bot.shape.rawValue, "color": String(format: "#%06X", bot.colorHex), "acc": bot.accessory.rawValue]]
    }

    static func face(_ id: String) -> ChatBotFace {
        guard let data = try? JSONSerialization.data(withJSONObject: faceJSON(id)), let face = try? KJSON.decode(ChatBotFace.self, from: data) else {
            return ChatBotFace(id: id, name: "Bot")
        }
        return face
    }

    private func status(_ id: String) -> String {
        archivedBots.contains(id) ? "archived" : offBots.contains(id) ? "off" : lostBots.contains(id) ? "no_model" : "ready"
    }

    func answererJSON(_ chatID: String) -> [String: Any] {
        let now = answerers[chatID] ?? Answerer()
        var out: [String: Any] = ["session_id": chatID, "can_change": !guest, "status": now.bot.map(status) ?? "kairos"]
        if let bot = now.bot {
            out["bot"] = Self.faceJSON(bot)
            out["model"] = ["endpoint_id": "ep-claude", "model": "claude-sonnet-5-6", "connected": true, "name": "Sonnet 5.6"]
            out["approvals"] = "Asks first"
            out["approval_mode"] = "ask"
            if let busy = now.busy { out["waiting"] = ["index": 1, "busy": busy] }
            if on.contains("bot_model_choice"), choosing.contains(bot) {
                let rows = list(bot)
                out["model_hold"] = cardStands(chatID) ? (hold ?? [:]) as Any : NSNull() as Any
                out["model_choice"] = ["on": true, "count": rows.count, "usable": rows.filter { $0["ok"] as? Bool == true }.count, "models": rows,
                                       "pinned": pins[chatID] ?? NSNull()] as [String: Any]
            }
        }
        if let pending = now.pending { out["pending"] = ["bot": pending.map(Self.faceJSON) ?? NSNull()] as [String: Any] }
        if let name = now.deleted { out["deleted"] = ["name": name] }
        if now.movedTo != nil || now.movedFrom != nil {
            func named(_ id: String?) -> Any { id.map { ["id": $0, "name": Self.projectNames[$0] ?? "Project"] } ?? NSNull() }
            out["moved"] = ["to": named(now.movedTo), "from": named(now.movedFrom)]
        }
        return out
    }

    // MARK: A bot that picks its model, in a chat

    /// The bot that answers here and picks its model from its own list.
    private func chooser(_ chatID: String) -> String? {
        guard on.contains("chat_bot"), on.contains("bot_model_choice"), let bot = answerers[chatID]?.bot, choosing.contains(bot) else { return nil }
        return bot
    }

    /// A message here waits for one of the bot's models.
    func isWaiting(_ chatID: String) -> Bool { cardStands(chatID) && !(hold?["id"] is NSNull) }

    /// A card stands here, for a waiting message or for a model without a price.
    private func cardStands(_ chatID: String) -> Bool { chooser(chatID) != nil && hold?["session_id"] as? String == chatID }

    static let pricePause = "Paused: gpt-mini has no known price, and you have a monthly limit. Add its price or pick another model."

    /// Nothing starts while the bot's model has no price (409, nothing stored).
    func refusePrice(_ chatID: String) throws {
        if hold?["session_id"] as? String == chatID, hold?["reason"] as? String == "price" { throw APIError.server(status: 409, detail: Self.pricePause) }
    }

    /// What the desktop checks before it takes a message.
    func vet(_ chatID: String, modelKey: String?) throws {
        guard let bot = chooser(chatID) else { return }
        try refusePrice(chatID)
        if isWaiting(chatID) {
            throw APIError.server(status: 409, detail: "Your last message is still waiting for a model. Cancel it to send another.")
        }
        if let modelKey, !list(bot).contains(where: { $0["key"] as? String == modelKey }) {
            throw APIError.server(status: 409, detail: "That model is not on \(Self.face(bot).shownName)'s list.")
        }
    }

    /// The model picker: only the bot's own list, or nil for its own pick again.
    func setModel(_ chatID: String, endpoint: String?, model: String?) throws {
        guard let bot = chooser(chatID) else { return }
        guard let endpoint else {
            pins[chatID] = nil
            return
        }
        guard let row = list(bot).first(where: { $0["endpoint_id"] as? String == endpoint && (model == nil || $0["model"] as? String == model) }) else {
            throw APIError.server(status: 409, detail: "That model is not on \(Self.face(bot).shownName)'s list. Add it in Access first.")
        }
        pins[chatID] = row["key"] as? String
        if hold?["reason"] as? String == "price", hold?["session_id"] as? String == chatID { hold = nil }
    }

    /// The same in the bot's own conversation, by its thread. No model: it picks again.
    func setModel(bot: String, thread: String, endpoint: String?, model: String?) throws {
        guard choice(bot: bot) != nil else { return }
        guard let endpoint else {
            pins[thread] = nil
            return
        }
        guard let row = list(bot).first(where: { $0["endpoint_id"] as? String == endpoint && (model == nil || $0["model"] as? String == model) }) else {
            throw APIError.server(status: 409, detail: "That model is not on \(Self.face(bot).shownName)'s list. Add it in Access first.")
        }
        pins[thread] = row["key"] as? String
        if hold?["reason"] as? String == "price", hold?["session_id"] as? String == thread { hold = nil }
    }

    /// The turn found no model free: its message waits. Answers whether it does.
    func holds(_ chatID: String) -> Bool {
        guard chooser(chatID) != nil, let reason = nextWaits else { return false }
        nextWaits = nil
        hold = Self.holdRow(reason, chat: chatID)
        return true
    }

    /// The waiting message was cut out of the chat.
    func cut(_ chatID: String) { if hold?["session_id"] as? String == chatID { hold = nil } }

    /// The model this reply names: the one asked for, the one set here, or the bot's own pick.
    func chatPick(_ chatID: String, prompt: String, key: String?) -> BotModelPickDTO? {
        guard let bot = chooser(chatID) else { return nil }
        if let key = key ?? pins[chatID] { return picked(key) }
        return pick(bot: bot, prompt: prompt)
    }

    func holdNow(chat: String) -> BotModelHoldDTO? {
        guard cardStands(chat), let hold else { return nil }
        return (try? JSONSerialization.data(withJSONObject: hold)).flatMap { try? KJSON.decode(BotModelHoldDTO.self, from: $0) }
    }

    private func set(_ chatID: String, bot: String?) {
        let before = answerers[chatID]?.bot
        pins[chatID] = nil
        cut(chatID)
        answerers[chatID] = Answerer(bot: bot)
        guard before != bot else { return }
        made += 1
        let id = "line-\(made)"
        answerers[chatID]?.line = id
        var line: [String: Any] = ["id": id, "undo": true]
        line["bot"] = bot.map(Self.faceJSON)
        line["before"] = before.map(Self.faceJSON)
        if let data = try? JSONSerialization.data(withJSONObject: line), let made = try? KJSON.decode(ChatAnswererLineDTO.self, from: data) {
            chats?.write(line: made, in: chatID)
        }
    }

    private func bot(_ method: String, _ rest: [String], _ query: [String: String?], _ body: [String: Any]) throws -> Any {
        switch rest.first ?? "" {
        case "bots" where rest.count == 1:
            return ["bots": noBots ? [] : Self.bots.filter { !archivedBots.contains($0) }.map { id -> [String: Any] in
                Self.faceJSON(id).merging(["status": status(id), "model": "Sonnet 5.6"]) { old, _ in old }
            }]
        case "bots":
            let mine = answerers.filter { $0.value.bot == rest[1] }.keys.sorted()
            return ["chats": mine.compactMap { id -> [String: Any]? in
                guard let row = chats?.row(id) else { return nil }
                var item: [String: Any] = ["id": id, "title": row.title, "updated_at": Date().timeIntervalSince1970 - 7200]
                item["project"] = row.projectID.flatMap { Self.projectNames[$0] }
                return item
            }]
        case "chats":
            guard rest.count > 1 else { throw missing() }
            let id = rest[1]
            let act = rest.count > 2 ? rest[2] : ""
            if act == "access" {
                let bot = (query["bot_id"] ?? nil) ?? answerers[id]?.bot ?? "quill"
                let project = chats?.row(id)?.projectID
                var gives: [String: Any] = ["messages": "Everything said here"]
                if let project { gives["project"] = ["id": project, "name": Self.projectNames[project] ?? "Project"]; gives["folder"] = "bike-shop" }
                return ["bot": Self.faceJSON(bot), "status": status(bot), "model": ["name": "Sonnet 5.6", "connected": true],
                        "brings": ["approvals": "Asks first", "approval_mode": "ask", "connections": ["Email", "Calendar"], "memory": "Its own notes"],
                        "gives": gives, "not_shared": ["Drive"]]
            }
            if method == "POST" {
                switch act {
                case "undo":
                    if let line = body["line_id"] as? String {
                        guard let back = chats?.takeBack(line: line, in: id) else { throw APIError.server(status: 409, detail: "Who answers has changed since.") }
                        answerers[id] = Answerer(bot: back.before?.id)
                    } else {
                        answerers[id]?.pending = nil
                    }
                case "ask-kairos" where isWaiting(id):
                    hold = nil
                    chats?.resume(id, key: nil, byKairos: true)
                    return ["turn_id": "sample-resumed"]
                case "ask-kairos" where answerers[id]?.busy == nil:
                    throw APIError.server(status: 409, detail: "That message is not waiting any more.")
                case "ask-kairos": answerers[id]?.busy = nil
                default:
                    let wanted = body["bot_id"] as? String
                    if let wanted, archivedBots.contains(wanted) { throw missing("That bot is not available") }
                    if chats?.busyWhy(id) != nil {
                        if answerers[id] == nil { answerers[id] = Answerer() }
                        if answerers[id]?.bot == wanted { answerers[id]?.pending = nil } else { answerers[id]?.pending = .some(wanted) }
                    } else {
                        set(id, bot: wanted)
                    }
                }
            }
            return answererJSON(id)
        default: throw missing()
        }
    }

    // MARK: Models per job

    private static func model(_ endpoint: String, _ id: String, _ name: String, _ good: String, _ account: String, _ provider: String, _ kind: String, _ mark: String) -> [String: Any] {
        ["key": "\(endpoint)|\(id)", "endpoint_id": endpoint, "model": id, "good_for": good, "name": name, "account": account, "provider": provider,
         "kind": kind, "mark": mark, "ok": true]
    }
    private static let every = [
        model("ep-claude", "claude-opus-5-6", "Opus 5.6", "hard", "Claude, Personal", "Claude", "claude_cli", "claude"),
        model("ep-claude", "claude-sonnet-5-6", "Sonnet 5.6", "everyday", "Claude, Personal", "Claude", "claude_cli", "claude"),
        model("ep-claude", "claude-haiku-5-5", "Haiku 5.5", "quick", "Claude, Personal", "Claude", "claude_cli", "claude"),
        model("ep-codex", "gpt-6.1-sol", "GPT-6.1 Sol", "hard", "ChatGPT", "ChatGPT", "codex_cli", "openai"),
        model("ep-codex", "gpt-6.1-sol-mini", "GPT-6.1 Sol mini", "quick", "ChatGPT", "ChatGPT", "codex_cli", "openai"),
        model("ep-qwen", "qwen", "Qwen local", "quick", "This computer", "Qwen", "local", "qwen"),
    ]
    private static func works(_ row: [String: Any]) -> [String: Any] {
        var row = row
        row["ok"] = true
        for key in ["why", "why_text", "until"] { row[key] = nil }
        return row
    }

    private func list(_ bot: String) -> [[String: Any]] {
        if let known = lists[bot] { return known }
        let first = [Self.every[1], Self.every[0], Self.every[4], Self.every[5]]
        lists[bot] = first
        return first
    }

    private func lose(all: Bool) {
        lists["quill"] = list("quill").map { row in
            var row = row
            let kind = row["kind"] as? String
            if kind == "local" { row.merge(["ok": false, "why": "not_running", "why_text": "Not running"]) { _, new in new } }
            else if all || kind == "codex_cli" { row.merge(["ok": false, "why": "signed_out", "why_text": "Signed out"]) { _, new in new } }
            return row
        }
    }

    private func view(_ bot: String) -> [String: Any] {
        let rows = list(bot).enumerated().map { n, row in row.merging(["default": n == 0]) { _, new in new } }
        let first: Any = nothingConnected ? NSNull() : rows.first.map { $0 as Any } ?? NSNull()
        return ["bot_id": bot, "offered": bot != "kip", "on": choosing.contains(bot), "default": first,
                "models": choosing.contains(bot) ? rows : Array(rows.prefix(1)), "usable": rows.filter { $0["ok"] as? Bool == true }.count,
                "connected": !nothingConnected, "max": 12]
    }

    private func models(_ method: String, _ bot: String, _ act: String, _ body: [String: Any]) throws -> Any {
        if act == "addable" {
            let mine = Set(list(bot).compactMap { $0["key"] as? String })
            var accounts: [(String, String, [[String: Any]])] = []
            for row in nothingConnected ? [] : Self.every {
                let name = row["account"] as? String ?? "", marked = row.merging(["listed": mine.contains(row["key"] as? String ?? "")]) { _, new in new }
                if let at = accounts.firstIndex(where: { $0.0 == name }) { accounts[at].2.append(marked) } else { accounts.append((name, row["kind"] as? String ?? "", [marked])) }
            }
            return ["accounts": accounts.map { ["account": $0.0, "kind": $0.1, "models": $0.2] }]
        }
        guard method == "POST" else { return view(bot) }
        var rows = list(bot)
        let at = rows.firstIndex { $0["key"] as? String == body["key"] as? String }
        switch body["op"] as? String {
        case "on": choosing.insert(bot)
        case "off": choosing.remove(bot)
        case "add":
            guard var row = Self.every.first(where: { $0["endpoint_id"] as? String == body["endpoint_id"] as? String && $0["model"] as? String == body["model"] as? String }) else { throw APIError.server(status: 400, detail: "That model is not connected.") }
            if let good = body["good_for"] { row["good_for"] = good }
            rows.insert(row, at: min(rows.count, body["at"] as? Int ?? rows.count))
        case "remove":
            guard let at else { break }
            if at == 0 { throw APIError.server(status: 400, detail: "Make another the default to remove it.") }
            rows.remove(at: at)
        case "good_for": if let at { rows[at]["good_for"] = body["good_for"] }
        case "default": if let at { rows.insert(rows.remove(at: at), at: 0) }
        default: throw APIError.server(status: 400, detail: "Unknown change.")
        }
        lists[bot] = rows
        return view(bot)
    }

    static func pickJSON(_ name: String = "Opus 5.6", reason: String = "long write-up") -> [String: Any] {
        let row = every.first { $0["name"] as? String == name } ?? every[0]
        return row.merging(["by": "bot", "reason": reason, "detail": "A long write-up with sources, so the strongest model.", "work": "hard",
                            "not_used": [["name": "Qwen local", "why": "not_running"]], "at": 1000.0]) { _, new in new }
    }

    /// The model a sample reply says it used, while this bot picks.
    func pick(bot: String, prompt: String) -> BotModelPickDTO? {
        guard on.contains("bot_model_choice"), choosing.contains(bot) else { return nil }
        let long = prompt.count > 60
        let json = long ? Self.pickJSON() : Self.pickJSON("Sonnet 5.6", reason: "everyday job").merging(["detail": "An everyday job, so the default."]) { _, new in new }
        return (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? KJSON.decode(BotModelPickDTO.self, from: $0) }
    }

    /// "Run again with": the pick as the desktop would write it.
    func picked(_ key: String) -> BotModelPickDTO? {
        guard let row = Self.every.first(where: { $0["key"] as? String == key }) else { return nil }
        let json = row.merging(["by": "you", "reason": "you chose it", "detail": "You chose it for this reply."]) { _, new in new }
        return (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? KJSON.decode(BotModelPickDTO.self, from: $0) }
    }

    /// Who answers, as the chat itself says it: nothing in a chat no bot ever answered in (routes/session_routes.py: get_session).
    func answerer(_ chatID: String) -> ChatAnswererDTO? {
        guard on.contains("chat_bot"), answerers[chatID] != nil else { return nil }
        return (try? JSONSerialization.data(withJSONObject: answererJSON(chatID))).flatMap { try? KJSON.decode(ChatAnswererDTO.self, from: $0) }
    }

    func choice(bot: String) -> BotModelChoiceDTO? {
        guard on.contains("bot_model_choice"), choosing.contains(bot) else { return nil }
        let rows = list(bot)
        let json: [String: Any] = ["on": true, "count": rows.count, "usable": rows.filter { $0["ok"] as? Bool == true }.count, "models": rows, "pinned": pins["t-\(bot)"] ?? NSNull()]
        return (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? KJSON.decode(BotModelChoiceDTO.self, from: $0) }
    }

    func holdNow(bot: String) -> BotModelHoldDTO? {
        guard on.contains("bot_model_choice"), bot == "quill", let hold, hold["session_id"] as? String == "t-quill" else { return nil }
        return (try? JSONSerialization.data(withJSONObject: hold)).flatMap { try? KJSON.decode(BotModelHoldDTO.self, from: $0) }
    }

    static func holdRow(_ reason: String, chat: String = "t-quill") -> [String: Any] {
        let words: (String, String)
        switch reason {
        case "price": words = ("Paused: gpt-mini has no known price", "You have a monthly limit. Add its price or pick another model.")
        case "none": words = ("Connect a model", "Quill needs one to work. Any one will do. The job starts after.")
        case "limit": words = ("Quill’s models are used up until 16:00", "This job starts then by itself.")
        case "failed": words = ("Still not connected", "Claude did not answer. Nothing was run.")
        default: words = ("None of Quill’s models is connected", "This job is waiting. Claude needs you to sign in again.")
        }
        if reason == "price" {
            return ["id": NSNull(), "kind": "chat", "bot_id": "quill", "bot_name": "Quill", "session_id": chat, "state": "paused", "reason": "price",
                    "title": words.0, "body": words.1, "price": ["endpoint_id": "ep-metered", "model": "gpt-mini", "name": "gpt-mini"], "fix": [Any]()]
        }
        return ["id": "hold-1", "kind": "chat", "bot_id": "quill", "bot_name": "Quill", "session_id": chat, "index": 2,
                "state": reason == "failed" ? "failed" : "waiting", "reason": reason == "failed" ? "lost" : reason, "title": words.0, "body": words.1,
                "fix": [["endpoint_id": "ep-claude", "account": "Claude, Personal", "provider": "Claude", "kind": "claude_cli", "name": "Sonnet 5.6", "why": "signed_out"]]]
    }

    private func holds(_ method: String, _ rest: [String], _ body: [String: Any]) throws -> Any {
        guard method == "POST" else { return ["holds": hold.map { [$0] } ?? []] }
        guard rest.count == 2, hold?["id"] as? String == rest[0] else { throw missing("This job is no longer waiting.") }
        let chat = hold?["session_id"] as? String ?? ""
        if rest[1] == "cancel" {
            hold = nil
            if chooser(chat) != nil { chats?.gaveUp(chat) }
            return ["cancelled": true]
        }
        var with = "Sonnet 5.6", key: String?
        if rest[1] == "use" {
            let all = Self.every.first { $0["endpoint_id"] as? String == body["endpoint_id"] as? String && $0["model"] as? String == body["model"] as? String }
            with = all?["name"] as? String ?? with
            key = all?["key"] as? String ?? key
            if let all, !list("quill").contains(where: { $0["key"] as? String == all["key"] as? String }) { lists["quill"]?.append(all) }
        }
        var going = hold ?? [:]
        going.merge(["state": "going", "title": "Starting with \(with)", "body": ""]) { _, new in new }
        hold = nil
        if chooser(chat) != nil { chats?.resume(chat, key: rest[1] == "use" ? key : nil, byKairos: false) }
        return ["hold": going]
    }
}
