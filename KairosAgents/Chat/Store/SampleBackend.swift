import Foundation

/// A made-up desktop, so every screen works before one is paired ("Look around first").
/// It behaves like the real one: replies stream in, turns can be stopped, messages queue,
/// requests can be answered. Nothing here is real, and nothing leaves the phone.
final class SampleBackend: ChatBackend {
    let isSample = true
    var onEvent: ((StoreEvent) -> Void)?

    private struct Chat {
        var title: String
        var entries: [TranscriptEntry]
        var settings = SampleBackend.settings
        var starred = false
        var background: [BackgroundItem] = []
    }

    private struct BotThread {
        var entries: [BotEntry]
        var requests: [PendingRequest] = []
        var queue: [QueuedMessage] = []
        var queueRevision = 0
    }

    private var chats: [String: Chat] = [:]
    private var conversations = SampleData.conversations
    private var threads: [String: BotThread] = [:]
    private var runs: [String: RunState] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var announced = false
    /// Checks: the bot conversation last asked for.
    static var lastAskedThread: String?
    private var made = 0

    static let reply = "This is sample data. Connect your desktop to get a real answer."
    static let botReply = "This is sample data. Connect your desktop and I will answer for real."

    static let settings = ChatSettings(
        modelID: "ep-claude", modelName: "Claude", source: "Claude subscription", versionID: "claude-opus-5-5", versionName: "Opus 5.5",
        effort: "high", efforts: ["low", "medium", "high", "xhigh", "max"], fast: false,
        approval: "Ask first", approvals: ["Ask first", "Edits", "Auto", "Full access"])

    /// The connections, as the desktop's model choices list them.
    static let options = [
        ModelOption(id: "ep-claude", name: "Claude", source: "Claude subscription"),
        ModelOption(id: "ep-codex", name: "Codex", source: "Codex"),
        ModelOption(id: "ep-qwen", name: "Qwen local", source: "This PC", takesImages: false, mark: "qwen"),
    ]

    /// Each connection's own models, as the desktop's catalog lists them. A local model has none.
    static let catalogs: [String: [ModelVersion]] = [
        "ep-claude": [
            ModelVersion(id: "claude-opus-5-5", name: "Opus 5.5", efforts: ["low", "medium", "high", "xhigh", "max"]),
            ModelVersion(id: "claude-opus-5", name: "Opus 5", efforts: ["low", "medium", "high", "xhigh", "max"]),
            ModelVersion(id: "claude-sonnet-5-5", name: "Sonnet 5.5", efforts: ["low", "medium", "high"]),
            ModelVersion(id: "claude-fable-5-2", name: "Fable 5.2", efforts: ["low", "medium", "high", "xhigh", "max"]),
            ModelVersion(id: "claude-haiku-5-5", name: "Haiku 5.5", efforts: []),
        ],
        "ep-codex": [
            ModelVersion(id: "gpt-6.1-sol", name: "GPT-6.1 Sol", efforts: ["low", "medium", "high", "xhigh"]),
            ModelVersion(id: "gpt-6.1-sol-mini", name: "GPT-6.1 Sol mini", efforts: ["low", "medium", "high"]),
        ],
    ]

    static let projects = [
        ChatProject(id: "p-shop", name: "Bike shop", instructions: "Keep prices in dollars. The shop opens in March.", documentCount: 3),
        ChatProject(id: "p-home", name: "Home and garden", instructions: "Small budget. Do it ourselves where we can.", documentCount: 1),
    ]

    private var projects = SampleBackend.projects
    private var pinnedBots = ["scout"]
    private var botModels: [String: ChatSettings] = [:]
    private var waitingProjects: [String: String] = [:]

    init() {
        seedChats()
        let seeded = ["c-bike": "p-shop", "c-zip": "p-shop", "c-garden": "p-home"]
        for index in conversations.indices { conversations[index].projectID = seeded[conversations[index].id] }
        ChatsStandIn.shared.chats = self
    }

    // MARK: What the made-up desktop's archive and bots ask (ChatsStandIn)

    func row(_ id: String) -> Conversation? { conversations.first { $0.id == id } }

    /// Why a chat cannot be archived yet, or nil.
    func busyWhy(_ id: String) -> String? {
        guard let run = runs[id], run.isRunning else { return nil }
        return run.request == nil ? "working" : "needs_you"
    }

    /// An archived chat only the made-up archive knew is back in the list.
    func adopt(id: String, title: String, projectID: String?) {
        seed(id, title: title)
        guard row(id) == nil else { return }
        conversations.insert(Conversation(id: id, kind: .model, title: title, preview: "Here is what I found.", time: "now", projectID: projectID), at: 0)
    }

    private func seed(_ id: String, title: String) {
        guard chats[id] == nil else { return }
        if id == "c-clean" {
            var card = TranscriptEntry(id: "clean-3", role: .note, text: "24 chats to archive", index: 2)
            card.archiveBatch = "b-clean"
            chats[id] = Chat(title: title, entries: [
                TranscriptEntry(id: "clean-1", role: .user, text: "Archive the chats I have not opened in three months.", index: 0),
                TranscriptEntry(id: "clean-2", role: .assistant, text: "I found 24. Nothing moves until you press Apply.", index: 1), card])
        } else if id == "c-settings" {
            chats[id] = Chat(title: title, entries: [
                TranscriptEntry(id: "set-ask", role: .user, text: "Give me longer replies, and turn computer use on.", index: 0)]
                + ChatsStandIn.settingChanges.map { change in
                    var card = TranscriptEntry(id: "set-\(change.id)", role: .note, text: change.text)
                    card.settingChange = change.id
                    return card
                })
        } else if id == "c-connectors" {
            chats[id] = Chat(title: title, entries: [
                TranscriptEntry(id: "con-ask", role: .user, text: "Give my bots what they need for the Monday report.", index: 0)]
                + ChatsStandIn.connectorGrants.map { grant in
                    var card = TranscriptEntry(id: "con-\(grant.id)", role: .assistant, text: grant.text)
                    card.connectorGrant = grant.id
                    return card
                })
        } else {
            chats[id] = pair(title, "Can you help me with this: \(title.lowercased())?", "Here is what I found. The short version is that it is easier than it looks.")
        }
    }

    func write(line: ChatAnswererLineDTO, in id: String) {
        var entry = TranscriptEntry(id: line.id ?? UUID().uuidString, role: .note, text: ChatBotWords.line(line), time: Date())
        entry.answererLine = line
        chats[id]?.entries.append(entry)
    }

    /// Undo on the newest line: it goes, unless someone has written since.
    func takeBack(line: String, in id: String) -> ChatAnswererLineDTO? {
        guard let entries = chats[id]?.entries, let last = entries.last, last.id == line, let made = last.answererLine else { return nil }
        chats[id]?.entries.removeLast()
        return made
    }

    // MARK: Seeds

    private func seedChats() {
        chats["c-zip"] = Chat(title: "Check zip tie availability", entries: [
            TranscriptEntry(id: "zip-1", role: .user, text: "Find 8 inch black zip ties in stock near me today.", index: 0),
        ])
        runs["c-zip"] = RunState(
            turnID: "sample-zip", title: "Check zip tie availability",
            prompt: "Find 8 inch black zip ties in stock near me today.",
            text: "Two stores have them in stock within 5 miles. One has a 100 pack for $6.98, ready for pickup in 2 hours.",
            steps: SampleData.zipSteps.enumerated().map { StepLine(id: "zip-step-\($0.offset)", text: $0.element.text, done: $0.element.done) },
            startedAt: Date().addingTimeInterval(-120), provider: "Claude")

        var bike = Chat(title: "Bike shop launch", entries: [
            TranscriptEntry(id: "bike-1", role: .user, text: "Find three rivals' prices, design a booking page, and write a one-page plan.", index: 0),
            TranscriptEntry(id: "bike-2", role: .browser(site: "cyclerepair.example"), text: "Browsing"),
            TranscriptEntry(id: "bike-3", role: .backgroundTask(progress: 0.58), text: "Writing the one-page plan"),
            TranscriptEntry(
                id: "bike-4", role: .assistant, text: "I found three rival price lists and made the booking page. Sending both.",
                files: SampleData.documents.map(ChatFile.sample),
                sources: [SourceLink(site: "cyclerepair.example", title: "Tune-up prices, 2026", url: "https://cyclerepair.example/prices")],
                index: 1),
        ])
        bike.background = [
            BackgroundItem(id: "bike-browser", kind: "computer", label: "Browsing cyclerepair.example", status: "running",
                           activity: "Reading the price list", startedAt: Date().addingTimeInterval(-95), endedAt: nil),
            BackgroundItem(id: "bike-plan", kind: "subagent", label: "Writing the one-page plan", status: "running",
                           activity: "Drafting section 2", startedAt: Date().addingTimeInterval(-40), endedAt: nil),
        ]
        chats["c-bike"] = bike
        #if DEBUG
        // The chat-open recordings (Tools/screens/chat-open.txt): a long chat with lists and code, read at once or late.
        for id in ["c-long", "c-long-slow"] {
            chats[id] = Chat(title: "A long chat", entries: Self.longEntries())
        }
        chats["c-chips"] = Chat(title: "Shop notes", entries: ChatReferenceChecks.entries)
        if SpeedBench.on {
            for id in ["c-400", "c-400b"] { chats[id] = Chat(title: "400 messages", entries: Self.longEntries(200)) }
        }
        #endif

        chats["c-inbox"] = pair("Summarise my inbox", "Summarise my inbox from this morning.",
                                "Four need a reply. One is from the landlord, about the lease renewal, and wants an answer by Friday. The other three are newsletters you can skip.")
        chats["c-trip"] = pair("Weekend trip plan", "Plan a weekend trip within four hours of home.",
                               "Two routes, both under four hours.\n\n1. **The lake loop**: 3 h 10 min, a short hike and a swim.\n2. **The old rail trail**: 3 h 40 min, flat, good for bikes.")
        chats["c-garden"] = pair("Raised bed layout", "Lay out a 4 by 8 raised bed for tomatoes and herbs.",
                                 "A 4 by 8 plan with spacing for tomatoes.\n\n- Tomatoes along the north edge, 24 inches apart\n- Basil between them\n- Thyme and chives at the south corners")
        chats["c-inbox"]?.settings = Self.using("ep-codex", "gpt-6.1-sol-mini")
        chats["c-trip"]?.settings = Self.using("ep-qwen")
        chats["c-garden"]?.settings = Self.using("ep-claude", "claude-sonnet-5-5")
        #if DEBUG
        // A long title, a chat with no model, and a starred one waiting, for the pictures (`-kRowModels hard`).
        if UserDefaults.standard.string(forKey: "kRowModels") == "hard" {
            chats["c-trip"]?.settings = ChatSettings()
            for index in conversations.indices {
                if conversations[index].id == "c-bike" { conversations[index].title = "Everything we still have to do before the shop opens in March" }
                if conversations[index].id == "c-inbox" { conversations[index].unread = true; conversations[index].starred = true }
            }
            chats["c-inbox"]?.starred = true
        }
        // Quill has already answered in it, for the pictures (`-kAdditionsOpen bot-answers`).
        if ChatsStandIn.opening == "bot-answers" || ChatsStandIn.shared.gardenAnswered || ChatsStandIn.shared.isWaiting("c-garden") {
            let quill = ChatsStandIn.face("quill")
            write(line: ChatAnswererLineDTO(id: "garden-line", bot: quill, before: nil, undo: false), in: "c-garden")
            chats["c-garden"]?.entries[2].index = 2
            chats["c-garden"]?.entries.append(TranscriptEntry(id: "garden-ask", role: .user, text: "Now write the planting note for the fridge.", index: 3))
            var reply = TranscriptEntry(id: "garden-reply", role: .assistant, text: "It is ready. Tomatoes go in first, and the herbs a week later.", index: 4)
            reply.answeredBy = ChatAnsweredByDTO(id: quill.id, name: quill.name, job: quill.job)
            reply.pick = ChatsStandIn.shared.pick(bot: quill.id, prompt: "A planting note")
            reply.runID = "sample-run"
            // While it waits for a model it has no reply.
            if !ChatsStandIn.shared.isWaiting("c-garden") { chats["c-garden"]?.entries.append(reply) }
        }
        #endif

        // Two chats that exist to show a request waiting on the person.
        chats["c-approve"] = Chat(title: "Rebuild the shop site", entries: [
            TranscriptEntry(id: "approve-1", role: .user, text: "Rebuild the shop site and check that it still loads.", index: 0),
        ])
        runs["c-approve"] = RunState(
            turnID: "sample-approve", title: "Rebuild the shop site", prompt: "Rebuild the shop site and check that it still loads.",
            text: "I updated the image sizes. Next I need to run the build.",
            request: PendingRequest(
                id: "sample-approval", kind: .approval, channel: .sample, title: "Run a command",
                detail: "Kairos wants to run a command in the shop-site folder.", target: "npm run build",
                choices: [
                    PendingRequest.Choice(id: "once", label: "Allow once", allows: true),
                    PendingRequest.Choice(id: "session", label: "Allow for this chat", allows: true, scope: "session"),
                    PendingRequest.Choice(id: "reject", label: "Reject", allows: false),
                ],
                expiresAt: Date().addingTimeInterval(110)),
            steps: [StepLine(id: "approve-step-0", text: "Resized 14 images", done: true)],
            startedAt: Date().addingTimeInterval(-30), provider: "Claude")

        chats["c-question"] = Chat(title: "Plan the open day", entries: [
            TranscriptEntry(id: "question-1", role: .user, text: "Plan the shop's open day.", index: 0),
        ])
        runs["c-question"] = RunState(
            turnID: "sample-question", title: "Plan the open day", prompt: "Plan the shop's open day.",
            text: "I can plan this two ways. One thing first.",
            request: PendingRequest(
                id: "sample-question", kind: .question, channel: .sample, title: "Waiting for your answer", detail: "", target: nil,
                questions: [PendingRequest.Question(
                    id: "Which day works best?", text: "Which day works best?", header: "Day", multiple: false,
                    options: [
                        PendingRequest.Option(label: "Saturday", detail: "Busiest day, more walk-ins"),
                        PendingRequest.Option(label: "Sunday", detail: "Quieter, easier to staff"),
                    ])],
                expiresAt: Date().addingTimeInterval(1500)),
            startedAt: Date().addingTimeInterval(-20), provider: "Claude")
    }

    private func pair(_ title: String, _ question: String, _ answer: String) -> Chat {
        Chat(title: title, entries: [
            TranscriptEntry(id: "\(title)-1", role: .user, text: question, index: 0),
            TranscriptEntry(id: "\(title)-2", role: .assistant, text: answer, index: 1),
        ])
    }

    private func thread(_ botID: String) -> BotThread {
        if let thread = threads[botID] { return thread }
        let bot = SampleData.bot(botID)
        var entries: [BotEntry] = []
        for (index, message) in SampleData.thread(for: bot).enumerated() {
            let id = "\(botID)-\(index)"
            switch message.kind {
            case .mine(let text): entries.append(BotEntry(id: id, kind: .mine, text: text))
            case .theirs(let text): entries.append(BotEntry(id: id, kind: .theirs, text: text))
            case .status(let text): entries.append(BotEntry(id: id, kind: .status, text: text))
            case .receipt(let text): entries.append(BotEntry(id: id, kind: .receipt, text: text))
            }
        }
        #if DEBUG
        if botID == "kip", UserDefaults.standard.bool(forKey: "kKipNotice") {
            entries.append(BotEntry(id: "kip-notice", kind: .card(title: "Reminder"), text: "Send the report\n\nThe draft is ready in your Library.",
                                    notice: ChatNotice(kind: "Reminder", when: "3:00 PM", reminderID: "a")))
            entries += TranscriptParsing.botEntries((try? KJSON.decode([BotMessageDTO].self, from: KipChecks.cards)) ?? [], botName: "Kip")
        }
        #endif
        #if DEBUG
        // Long messages in a bot's chat, for the tap checks.
        if botID == "kip", UserDefaults.standard.bool(forKey: "kPastedHere") {
            for number in 1...8 {
                entries.append(BotEntry(id: "kip-long-\(number)", kind: number % 2 == 1 ? .mine : .theirs,
                                        text: PastedChat.transcript(number, characters: 60_000 + number * 5_000, lines: 1_500)))
            }
        }
        if botID == "kip", UserDefaults.standard.bool(forKey: "kKipBrief"), let brief = KipBrief(KipChecks.brief) {
            entries.append(BotEntry(id: "kip-brief", kind: .card(title: "Morning brief"), text: brief.lead, brief: brief))
        }
        #endif
        var thread = BotThread(entries: entries)
        if botID == "scout" {
            thread.requests = [PendingRequest(
                id: "sample-scout-topic", kind: .question, channel: .sample, title: "Scout is waiting for your answer", detail: "", target: nil,
                questions: [PendingRequest.Question(
                    id: "Which topic should I start with?", text: "Which topic should I start with?", header: "Topic", multiple: false,
                    options: [
                        PendingRequest.Option(label: "Repair cafes", detail: "Where neighbours fix bikes together"),
                        PendingRequest.Option(label: "E-bike batteries", detail: "How long they last and what they cost"),
                        PendingRequest.Option(label: "Bike lanes in small towns", detail: ""),
                    ])])]
        }
        #if DEBUG
        // Kip asks for a yes on his page (Features/Kip).
        if botID == "kip", UserDefaults.standard.bool(forKey: "kKipAsk") {
            thread.requests = [PendingRequest(id: "sample-kip-ask", kind: .approval, channel: .sample, title: "Send this mail to Sam Lee?", detail: "Yes, Saturday at ten works. I will bring the spare tubes.", target: nil,
                                              choices: [.init(id: "deny", label: "Deny", allows: false), .init(id: "allow", label: "Allow once", allows: true)])]
        }
        // A step the desktop holds, for the pictures and the tap checks.
        if botID == "quill", UserDefaults.standard.bool(forKey: "kHeldStep") {
            thread.requests = [(try? KJSON.decode(BotCardDTO.self, from: Self.heldStep)).flatMap(TranscriptParsing.request(card:))].compactMap { $0 }
        }
        // A mailing that waits for a yes: its text says "Show all opens every one", and one text is very long.
        if botID == "quill", UserDefaults.standard.bool(forKey: "kMailing") {
            thread.requests = [(try? KJSON.decode(BotCardDTO.self, from: Self.mailing)).flatMap(TranscriptParsing.request(card:))].compactMap { $0 }
        }
        #endif
        threads[botID] = thread
        return thread
    }

    #if DEBUG
    /// services/bot_cards.py: open_from_payload, with services/email_batches.py: describe and whole. Forty people, two on Cc.
    static var mailing: Data {
        var people: [String] = []
        for n in 1...40 { people.append("\(n). gardener\(n)@garden.example" + (n % 20 == 0 ? " (Cc board\(n)@garden.example)" : "") + ": Plot \(n)") }
        let asked = (people.joined(separator: "\n") + "\nThey have different texts. Show all opens every one.").prefix(400)
        var whole: [[String: Any]] = []
        for (n, person) in people.enumerated() {
            whole.append(["label": person, "value": n == 39 ? PastedChat.transcript(40, characters: 150_000, lines: 3_000) : "Dear gardener \(n + 1), your plot is ready on Monday."])
        }
        let card: [String: Any] = ["id": "mail-1", "bot_id": "quill", "thread_id": "t-quill", "kind": "approval", "status": "pending", "revision": 1,
                                   "title": "Send 40 emails from hello@garden.example, 5 min apart", "details": ["summary": String(asked), "target": "", "whole": whole],
                                   "choices": [["id": "once", "label": "Allow once", "behavior": "allow", "scope": "once"], ["id": "deny", "label": "Deny", "behavior": "deny", "scope": "once"]]]
        return (try? JSONSerialization.data(withJSONObject: card)) ?? Data()
    }

    /// services/parked_steps.py: as_card.
    static let heldStep = Data(#"{"id":"step-1","bot_id":"quill","thread_id":"t-quill","kind":"approval","parked":true,"status":"pending","waiting":true,"title":"Send an email","details":{"summary":"Quill wants to send the weekly plan.","lines":[{"label":"To","value":"sam@garden.example"},{"label":"Body","value":"Hello Sam, here is the plan for the raised beds…"}],"target":"","whole":[{"label":"Body","value":"Hello Sam, here is the plan for the raised beds. Monday: compost. Tuesday: the west bed.\nWednesday: seedlings. The last word is marigold."}]},"choices":[],"created_at":1764633600.5,"settled_at":null,"expires_at":null,"outcome":{}}"#.utf8)
    #endif

    private func threadID(_ botID: String) -> String { "t-" + botID }
    private func botID(ofThread id: String) -> String { String(id.dropFirst(2)) }

    // MARK: Home

    func loadHome() async throws -> HomeData {
        announce()
        var list = conversations
        for index in list.indices where list[index].kind == .model {
            list[index].starred = chats[list[index].id]?.starred ?? false
            list[index].answererID = ChatsStandIn.shared.attached(list[index].id)?.id
            list[index].model = rowModel(chat: list[index].id)
        }
        list.removeAll { ChatsStandIn.shared.isArchived($0.id) }
        // Starred chats first, then the list's own newest-first order.
        list = list.filter(\.starred) + list.filter { !$0.starred }
        return HomeData(bots: SampleData.allBots, pinned: pinnedBots, conversations: list, projects: projects)
    }

    /// The pins in a new order (Home's reorder in the sample).
    func pinOrder(_ ids: [String]) { pinnedBots = ids }

    func pinBot(_ id: String, pinned: Bool) async throws {
        pinnedBots.removeAll { $0 == id }
        if pinned { pinnedBots.append(id) }
    }

    func setChatProject(_ id: String, projectID: String?) async throws {
        if let index = conversations.firstIndex(where: { $0.id == id }) {
            conversations[index].projectID = projectID
        } else {
            // A brand new chat joins the list at its first message.
            waitingProjects[id] = projectID
        }
    }

    func createProject(name: String, instructions: String) async throws -> ChatProject {
        made += 1
        let project = ChatProject(id: "p-new-\(made)", name: name, instructions: instructions)
        projects.append(project)
        projects.sort { $0.name.lowercased() < $1.name.lowercased() }
        return project
    }

    /// The first read of anything tells the store what is running, as the live stream does when it opens.
    private func announce() {
        guard !announced else { return }
        announced = true
        onEvent?(.snapshot(runs))
    }

    func pollHome() async throws -> HomeData? { nil }

    func loadGlance() async throws -> Glance {
        Glance(usage: SampleData.usage.map { GlanceUsage(provider: $0.provider, percent: $0.percent, accountName: $0.account) },
               nextEvent: SampleData.nextEvent, needsYou: 2, running: 2)
    }

    func loadModelUsage() async throws -> [ModelUsageGroup] {
        let plan = try KJSON.decode(BotKnowPlanDTO.self, from: BotKnowledgeSamples.homeUsagePlan)
        return ModelUsageGroup.groups(plan)
    }

    func loadUsagePlan(refresh: Bool) async throws -> BotKnowPlanDTO {
        try KJSON.decode(BotKnowPlanDTO.self, from: ChatUsageChecks.planJSON)
    }

    #if DEBUG
    private static func longEntries(_ pairs: Int = 24) -> [TranscriptEntry] {
        (0..<pairs).flatMap { n -> [TranscriptEntry] in
            let code = "```swift\nfunc step\(n)(_ items: [Int]) -> Int {\n    items.filter { $0 > \(n) }.reduce(0, +)\n}\n```"
            let reply = n % 3 == 0
                ? "Here is step \(n).\n\n\(code)\n\nIt adds what is over \(n)."
                : n % 3 == 1 ? "## Step \(n)\n\n- Measure the chain\n- Clean it with a brush\n- Oil each link, then wipe off the rest\n\nThat is all of step \(n)."
                : "Step \(n) is short."
            return [TranscriptEntry(id: "long-u\(n)", role: .user, text: "What is step \(n)?", index: n * 2),
                    TranscriptEntry(id: "long-a\(n)", role: .assistant, text: reply, index: n * 2 + 1)]
        }
    }
    #endif

    // MARK: Model chats

    func openModelChat(_ id: String) async throws -> ModelChatSnapshot {
        announce()
        if chats[id] == nil, let title = ChatsStandIn.shared.seededTitle(id) { seed(id, title: title) }
        #if DEBUG
        if chats[id] == nil, let made = PastedChat.entries(id) { chats[id] = Chat(title: "Pasted calls", entries: made) }
        #endif
        guard let chat = chats[id] else { throw ChatFailure("That chat is not in the sample data.") }
        // Stands in for a desktop that answers after the screen is up.
        if id == "c-long-slow" { try? await Task.sleep(for: .milliseconds(900)) }
        if let index = conversations.firstIndex(where: { $0.id == id }) { conversations[index].unread = false }
        // A bot that does not pick now has no model line under its replies.
        let picks = ChatsStandIn.shared.attached(id).map { ChatsStandIn.shared.choice(bot: $0.id) != nil } ?? false
        var entries = chat.entries.map { entry in
            var entry = entry
            if !picks { entry.pick = nil }
            return entry
        }
        #if DEBUG
        // Pictures and tap checks of the quiet line under a reply that has no Undo.
        if UserDefaults.standard.bool(forKey: "kUndoLine"), let last = entries.lastIndex(where: \.isAssistant) {
            entries[last].undoMissing = UndoMissingDTO(line: "No Undo for this reply: the folder did not answer in time.", checkpoint: nil)
        }
        #endif
        return ModelChatSnapshot(title: chat.title, entries: entries, settings: chat.settings, starred: chat.starred,
                                 contextPercent: 15.8, background: chat.background,
                                 archivedAt: ChatsStandIn.shared.archivedAt(id), answerer: ChatsStandIn.shared.answerer(id))
    }

    /// The project the last new chat asked for, for the checks page.
    static var lastCreatedProject: String?

    func createModelChat(projectID: String?) async throws -> CreatedModelChat {
        SampleBackend.lastCreatedProject = projectID
        made += 1
        let id = "c-new-\(made)"
        chats[id] = Chat(title: "New chat", entries: [])
        if let projectID { waitingProjects[id] = projectID }
        return CreatedModelChat(id: id, folder: nil)
    }

    /// What the last model send carried, for the checks page (the request the desktop would get).
    nonisolated struct SentModel: Hashable, Sendable {
        var chatID: String
        var text: String
        var requestID: String
        var approvalID: String?
        var origin: ApprovalTextOrigin
        var answerBy: String?
        var modelKey: String?
        var references: [JSONValue] = []
    }
    static var lastModelSend: SentModel?

    func sendModel(chatID: String, text: String, references: [JSONValue], attachments: [StagedAttachment], requestID: String,
                   approvalID: String?, origin: ApprovalTextOrigin, answerBy: String?, modelKey: String?) async throws -> ApprovalTextAnswer {
        SampleBackend.lastModelSend = SentModel(chatID: chatID, text: text, requestID: requestID, approvalID: approvalID, origin: origin,
                                                answerBy: answerBy, modelKey: modelKey, references: references)
        if approvalID != nil {
            // Words answering a card, as the desktop reads them: yes or no answers, anything else keeps the words.
            let words = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            if ["yes", "y", "ok", "okay", "allow", "go ahead", "continue"].contains(words) {
                return ApprovalTextAnswer(control: ApprovalTextControl(kind: "approval", outcome: "allow", line: "Approved: the request"))
            }
            if ["no", "n", "deny", "reject", "stop"].contains(words) {
                return ApprovalTextAnswer(control: ApprovalTextControl(kind: "approval", outcome: "deny", line: "Denied: the request"))
            }
            return ApprovalTextAnswer(control: ApprovalTextControl(
                kind: "approval", outcome: "not_an_answer",
                line: "An approval is waiting, so nothing was run. Say yes or no, or use the buttons."))
        }
        guard var chat = chats[chatID] else { throw ChatFailure("That chat is not in the sample data.") }
        if runs[chatID]?.isRunning == true { throw ChatFailure("A reply is still running. Wait for it, or press Stop.") }
        try ChatsStandIn.shared.vet(chatID, modelKey: answerBy == "kairos" ? nil : modelKey)
        var entry = TranscriptEntry(id: "sent-\(requestID)", role: .user, text: text, time: Date())
        entry.files = attachments.map(\.file)
        entry.take(references)
        entry.index = (chat.entries.compactMap(\.index).max() ?? -1) + 1
        chat.entries.append(entry)
        if chat.title == "New chat" {
            chat.title = String(text.prefix(40))
            conversations.insert(Conversation(id: chatID, kind: .model, title: chat.title, preview: "Working on it", time: "now", working: true,
                                              projectID: waitingProjects[chatID]), at: 0)
        }
        chats[chatID] = chat
        ChatsStandIn.shared.wrote(chatID)
        let turnID = "sample-" + requestID
        begin(chatID, turnID: turnID, prompt: text, key: modelKey, byKairos: answerBy == "kairos")
        return ApprovalTextAnswer(turnID: turnID)
    }

    private func begin(_ chatID: String, turnID: String, prompt: String, key: String?, byKairos: Bool) {
        let desk = ChatsStandIn.shared
        var run = RunState(turnID: turnID, title: chats[chatID]?.title ?? "", prompt: prompt, startedAt: Date(), provider: "Claude")
        if !byKairos, let bot = desk.attached(chatID) {
            run.answeredBy = ChatAnsweredByDTO(id: bot.id, name: bot.name, job: bot.job)
            run.pick = desk.chatPick(chatID, prompt: prompt, key: key)
        }
        runs[chatID] = run
        onEvent?(.started(chatID: chatID, run: run))
        if !byKairos, desk.holds(chatID) {
            tasks[chatID] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.4))
                if !Task.isCancelled { self?.waits(chatID) }
            }
            return
        }
        play(chatID: chatID, turnID: turnID, steps: ["Reading your message"], reply: run.answeredBy == nil ? SampleBackend.reply : SampleBackend.botReply, delay: 0.5)
    }

    /// No model was free: the turn ends with nothing written, and its message waits.
    private func waits(_ chatID: String) {
        runs[chatID]?.status = .stopped
        guard let run = runs[chatID] else { return }
        var change = RunChange()
        change.status = .stopped
        onEvent?(.changed(chatID: chatID, turnID: run.turnID, change: change))
        onEvent?(.answererChanged(chatID: chatID))
        onEvent?(.modelHold(threadID: chatID, hold: ChatsStandIn.shared.holdNow(chat: chatID)))
    }

    /// The message that waited goes on: by the bot, or by Kairos.
    func resume(_ chatID: String, key: String?, byKairos: Bool) {
        guard let question = chats[chatID]?.entries.last(where: \.isUser), runs[chatID]?.isRunning != true else { return }
        made += 1
        begin(chatID, turnID: "sample-resumed-\(made)", prompt: question.wording, key: key, byKairos: byKairos)
    }

    /// The person cancelled the message that waited: it stays, with a line under it.
    func gaveUp(_ chatID: String) {
        made += 1
        var line = TranscriptEntry(id: "cancelled-\(made)", role: .note, text: "You cancelled this.", time: Date())
        line.index = (chats[chatID]?.entries.compactMap(\.index).max() ?? -1) + 1
        chats[chatID]?.entries.append(line)
        onEvent?(.answererChanged(chatID: chatID))
    }

    /// Stream a reply the way the desktop does: a step, then the words, then the end.
    private func play(chatID: String, turnID: String, steps: [String], reply: String, delay: Double) {
        tasks[chatID]?.cancel()
        tasks[chatID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            for (index, step) in steps.enumerated() {
                guard !Task.isCancelled, let self else { return }
                let id = "\(turnID)-step-\(index)"
                self.emitStep(chatID: chatID, turnID: turnID, id: id, text: step, finished: false)
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                self.emitStep(chatID: chatID, turnID: turnID, id: id, text: step, finished: true)
            }
            var first = true
            for word in reply.split(separator: " ") {
                try? await Task.sleep(for: .seconds(0.07))
                guard !Task.isCancelled, let self else { return }
                let piece = (first ? "" : " ") + String(word)
                first = false
                self.runs[chatID]?.text += piece
                self.onEvent?(.chunk(chatID: chatID, turnID: turnID, text: piece))
            }
            try? await Task.sleep(for: .seconds(0.25))
            guard !Task.isCancelled, let self else { return }
            self.finish(chatID: chatID, status: .done)
        }
    }

    private func emitStep(chatID: String, turnID: String, id: String, text: String, finished: Bool) {
        if var run = runs[chatID] {
            TranscriptParsing.apply(id: id, text: text, finished: finished, failed: false, to: &run.steps)
            runs[chatID] = run
        }
        onEvent?(.step(chatID: chatID, turnID: turnID, id: id, name: "", text: text, finished: finished, failed: false))
    }

    /// End the turn and save what it wrote, as the desktop would.
    private func finish(chatID: String, status: RunState.Status) {
        guard var run = runs[chatID], run.isRunning else { return }
        tasks[chatID]?.cancel()
        tasks[chatID] = nil
        run.status = status
        run.request = nil
        run.stopping = false
        runs[chatID] = run
        if chatID.hasPrefix("t-") {
            saveBotReply(threadID: chatID, run: run)
        } else if var chat = chats[chatID] {
            var entry = TranscriptEntry(id: "reply-\(run.turnID)", role: .assistant, text: run.text, time: Date())
            entry.index = (chat.entries.compactMap(\.index).max() ?? -1) + 1
            entry.answeredBy = run.answeredBy
            entry.pick = run.pick
            if run.pick != nil { entry.runID = "sample-run" }
            if status == .stopped {
                entry.failure = run.text.isEmpty ? "Stopped before a response started." : "Stopped. The partial reply was saved."
            }
            chat.entries.append(entry)
            chats[chatID] = chat
            if let index = conversations.firstIndex(where: { $0.id == chatID }) {
                conversations[index].working = false
                conversations[index].preview = ChatFormat.oneLine(run.text.isEmpty ? "Stopped" : run.text)
            }
            ChatsStandIn.shared.replyEnded(chatID)
        }
        var change = RunChange()
        change.status = status
        change.stopping = false
        change.requestChanged = true
        onEvent?(.changed(chatID: chatID, turnID: run.turnID, change: change))
        if !chatID.hasPrefix("t-") {
            onEvent?(.archiveChanged(chatID: chatID))
            onEvent?(.answererChanged(chatID: chatID))
        }
        if chatID.hasPrefix("t-"), status == .done { sendNextQueued(threadID: chatID) }
    }

    func stop(chatID: String, turnID: String?) async throws {
        guard let run = runs[chatID], run.isRunning, turnID == nil || turnID == run.turnID else { return }
        var change = RunChange()
        change.stopping = true
        onEvent?(.changed(chatID: chatID, turnID: run.turnID, change: change))
        try? await Task.sleep(for: .seconds(0.3))
        finish(chatID: chatID, status: .stopped)
    }

    func renameChat(_ id: String, title: String) async throws {
        chats[id]?.title = title
        if let index = conversations.firstIndex(where: { $0.id == id }) { conversations[index].title = title }
    }

    func starChat(_ id: String, starred: Bool) async throws {
        chats[id]?.starred = starred
    }

    func deleteChat(_ id: String) async throws {
        tasks[id]?.cancel()
        runs[id] = nil
        chats[id] = nil
        conversations.removeAll { $0.id == id }
    }

    func rewindChat(_ id: String, keep: Int) async throws {
        guard let chat = chats[id] else { throw ChatFailure("That chat is not in the sample data.") }
        guard let cut = chat.entries.firstIndex(where: { ($0.index ?? -1) >= keep }) else { return }
        chats[id]?.entries = Array(chat.entries.prefix(cut))
        ChatsStandIn.shared.cut(id)
    }

    func forkChat(_ id: String, throughIndex: Int) async throws -> String {
        guard let chat = chats[id] else { throw ChatFailure("That chat is not in the sample data.") }
        made += 1
        let forkID = "c-fork-\(made)"
        let kept = chat.entries.filter { ($0.index ?? Int.max) <= throughIndex }
        chats[forkID] = Chat(title: chat.title + " (fork)", entries: kept, settings: chat.settings)
        conversations.insert(Conversation(id: forkID, kind: .model, title: chat.title + " (fork)",
                                          preview: ChatFormat.oneLine(kept.last?.text ?? ""), time: "now"), at: 0)
        return forkID
    }

    func compactChat(_ id: String) async throws {
        try? await Task.sleep(for: .seconds(0.6))
    }

    func chatDetails(_ id: String) async throws -> ChatDetails {
        var details = ChatDetails()
        details.usedTokens = 79_000
        details.windowTokens = 500_000
        details.percent = 15.8
        details.windowEstimated = true
        details.parts = [
            ChatDetails.Part(id: "system", label: "Instructions", tokens: 10_000, estimated: true),
            ChatDetails.Part(id: "tools", label: "Tools", tokens: 15_000, estimated: true),
            ChatDetails.Part(id: "files", label: "Files", tokens: 5_000, estimated: true),
            ChatDetails.Part(id: "messages", label: "Messages", tokens: 49_000, estimated: true),
        ]
        details.model = "Opus 5.5"
        details.provider = "Claude subscription"
        details.rows = [
            .init(id: "Model", value: "Opus 5.5"), .init(id: "Provider", value: "Claude subscription"),
            .init(id: "Context window", value: "500K (estimated)"), .init(id: "Calls", value: "5"), .init(id: "Turns", value: "3"),
            .init(id: "Input", value: "182K"), .init(id: "Output", value: "6.4K"), .init(id: "Cache read", value: "150K"),
            .init(id: "Cache write", value: "21K"), .init(id: "Cache hit", value: "82%"), .init(id: "Tool calls", value: "7"),
            .init(id: "Compactions", value: "0"), .init(id: "First output", value: "0.6 s"), .init(id: "Speed", value: "48 tok/s"),
            .init(id: "Cost", value: "included (subscription)"),
        ]
        details.note = "Sample figures. Connect your desktop to see this chat's own."
        return details
    }

    func chatSummary(_ id: String, refresh: Bool) async throws -> String {
        try? await Task.sleep(for: .seconds(0.5))
        guard let chat = chats[id], let last = chat.entries.last(where: { $0.isAssistant }) else {
            throw ChatFailure("There is nothing to summarise yet.")
        }
        return "\(chat.title): " + ChatFormat.oneLine(last.text)
    }

    func chatLibrary(_ id: String) async throws -> ChatLibraryDTO? {
        guard id == "c-bike", UserDefaults.standard.string(forKey: "kChatLibrary") != "off" else { return nil }
        return try KJSON.decode(ChatLibraryDTO.self, from: """
        {"files": [{"id": "f1", "name": "opening-hours.txt", "origin": "sent", "url": "/chat-files/f1", "size": 412, "exists": true, "at": 1766300000},
                   {"id": "f2", "name": "old-logo.png", "origin": "generated", "url": "/generated-images/old-logo.png", "size": null, "exists": false, "at": 1766200000}],
         "images": [],
         "drafts": [{"id": "mk_1", "title": "Launch plan", "type": "document", "updated": 1766390000, "url": "/makes/mk_1", "versions": 3},
                    {"id": "mk_2", "title": "Price checker", "type": "app", "updated": 1766380000, "url": "/makes/mk_2", "versions": 1}]}
        """)
    }

    /// What the made-up drafts hold.
    static func draft(_ id: ChatLibrary.DraftID) -> Data {
        id.type == "app"
            ? Data("<!doctype html><meta name=viewport content='width=device-width'><body style='font:17px sans-serif;padding:24px;background:#fbf6ee;color:#1b1612'><h2>Price checker</h2><button style='font-size:17px;padding:12px 18px' onclick=\"this.textContent='Ride Lab, $58'\">Find the cheapest</button>".utf8)
            : Data("# Launch plan\n\nThe shop opens on **March 14**.\n\n## This week\n\n- Finish the booking page\n- Print the price list\n\n| Day | Hours |\n|---|---|\n| Weekdays | 9 to 6 |\n| Saturday | 10 to 4 |\n".utf8)
    }

    func chatFiles(_ id: String) async throws -> [ChatFile] {
        (chats[id]?.entries ?? []).flatMap(\.files)
    }

    // MARK: Model, effort, approval

    func modelOptions() async throws -> [ModelOption] { SampleBackend.options }

    func modelVersions(modelID: String) async throws -> [ModelVersion] {
        SampleBackend.catalogs[modelID] ?? []
    }

    func place(of id: String) async throws -> ChatPlace {
        if id.hasPrefix("t-") { return .bot(botID(ofThread: id)) }
        return chats[id] == nil ? .gone : .chat
    }

    func rowModel(chat id: String) -> ChatRowModel? { chats[id].flatMap { ChatRowModel($0.settings) } }

    func rowModel(endpointID: String?) -> ChatRowModel? {
        guard let option = SampleBackend.options.first(where: { $0.id == endpointID }) else { return nil }
        var settings = ChatSettings()
        settings.modelID = option.id
        settings.modelName = option.name
        settings.source = option.source
        settings.mark = option.mark
        return ChatRowModel(settings)
    }

    private static func using(_ optionID: String, _ versionID: String? = nil) -> ChatSettings {
        var settings = SampleBackend.settings
        guard let option = options.first(where: { $0.id == optionID }) else { return settings }
        let version = catalogs[optionID]?.first { $0.id == versionID }
        settings.modelID = option.id
        settings.modelName = option.name
        settings.source = option.source
        settings.mark = option.mark
        settings.versionID = version?.id
        settings.versionName = version?.name
        settings.efforts = version?.efforts ?? []
        settings.effort = nil
        return settings
    }

    func saveSettings(chatID: String, settings: ChatSettings) async throws -> ChatSettings {
        if let was = chats[chatID]?.settings, was.modelID != settings.modelID || was.versionID != settings.versionID {
            try ChatsStandIn.shared.setModel(chatID, endpoint: settings.modelID, model: settings.versionID)
        }
        chats[chatID]?.settings = settings
        return settings
    }

    func botModel(threadID: String) async throws -> ChatSettings {
        if let saved = botModels[threadID] { return saved }
        var settings = SampleBackend.settings
        settings.versionID = "claude-sonnet-5-5"
        settings.versionName = "Sonnet 5.5"
        settings.efforts = ["low", "medium", "high"]
        settings.effort = nil
        settings.approvals = []
        settings.followsBot = true
        return settings
    }

    func botChoice(threadID: String) async throws -> BotModelChoiceDTO? { ChatsStandIn.shared.choice(bot: botID(ofThread: threadID)) }

    func botHold(threadID: String) async throws -> BotModelHoldDTO? { ChatsStandIn.shared.holdNow(bot: botID(ofThread: threadID)) }

    func saveBotModel(threadID: String, settings: ChatSettings) async throws -> ChatSettings {
        let was = try await botModel(threadID: threadID)
        if was.modelID != settings.modelID || was.versionID != settings.versionID {
            try ChatsStandIn.shared.setModel(bot: botID(ofThread: threadID), thread: threadID, endpoint: settings.modelID, model: settings.versionID)
        }
        guard settings.modelID != nil else {
            botModels[threadID] = nil
            return try await botModel(threadID: threadID)
        }
        var saved = settings
        saved.followsBot = false
        botModels[threadID] = saved
        return saved
    }

    // MARK: Approvals and questions

    func answer(_ request: PendingRequest, choice: PendingRequest.Choice) async throws {
        if let botID = threads.first(where: { $0.value.requests.contains { $0.id == request.id } })?.key {
            threads[botID]?.requests.removeAll { $0.id == request.id }
            onEvent?(.botRequest(threadID: threadID(botID), request: request, open: false))
            return
        }
        guard let chatID = runs.first(where: { $0.value.request?.id == request.id })?.key, let run = runs[chatID] else { return }
        runs[chatID]?.request = nil
        var change = RunChange()
        change.requestChanged = true
        onEvent?(.changed(chatID: chatID, turnID: run.turnID, change: change))
        let rest = choice.allows ? " The build ran and the site loads." : " I left the build alone, as you asked."
        play(chatID: chatID, turnID: run.turnID, steps: choice.allows ? ["Running the build"] : [], reply: rest + " " + SampleBackend.reply, delay: 0.3)
    }

    func respond(_ request: PendingRequest, answers: [String: QuestionAnswer], skip: Bool) async throws {
        let said = request.questions.compactMap { question -> String? in
            guard let answer = answers[question.id], !answer.isEmpty else { return nil }
            return (answer.picked.sorted() + [answer.typed.trimmingCharacters(in: .whitespacesAndNewlines)]).filter { !$0.isEmpty }.joined(separator: ", ")
        }.joined(separator: "; ")

        if let botID = threads.first(where: { $0.value.requests.contains { $0.id == request.id } })?.key {
            threads[botID]?.requests.removeAll { $0.id == request.id }
            onEvent?(.botRequest(threadID: threadID(botID), request: request, open: false))
            if !skip, !said.isEmpty {
                _ = try await sendBot(threadID: threadID(botID), text: said, attachments: [], sendID: UUID().uuidString, leafID: nil,
                                      reply: "Starting with \(said). I will text you when the outline is ready.")
            }
            return
        }
        guard let chatID = runs.first(where: { $0.value.request?.id == request.id })?.key, let run = runs[chatID] else { return }
        runs[chatID]?.request = nil
        var change = RunChange()
        change.requestChanged = true
        onEvent?(.changed(chatID: chatID, turnID: run.turnID, change: change))
        let rest = skip || said.isEmpty ? " I will pick a day myself." : " \(said) it is."
        play(chatID: chatID, turnID: run.turnID, steps: [], reply: rest + " " + SampleBackend.reply, delay: 0.3)
    }

    // MARK: Files

    func upload(_ file: OutgoingFile, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        // The sample desktop takes a file in about a second, in steps, so the progress ring moves.
        for step in 1...6 {
            try await Task.sleep(for: .milliseconds(150))
            progress(Double(step) / 6)
        }
        return "sample-" + UUID().uuidString
    }

    func fileData(chatID: String, file: ChatFile) async throws -> Data {
        if let local = file.local { return local }
        if let draft = ChatLibrary.draftID(file.id) { return Self.draft(draft) }
        throw ChatFailure("Sample files are drawings. Connect your desktop to open real ones.")
    }

    // MARK: Bot conversations

    func openBotChat(botID: String, threadID: String?) async throws -> BotChatSnapshot {
        announce()
        SampleBackend.lastAskedThread = threadID
        let thread = self.thread(botID)
        if let index = conversations.firstIndex(where: { $0.kind == .bot(botID) }) { conversations[index].unread = false }
        let bot = SampleData.bot(botID)
        return BotChatSnapshot(
            threadID: self.threadID(botID),
            threads: [BotThreadSummary(id: self.threadID(botID), title: "Main conversation", preview: ChatFormat.oneLine(thread.entries.last?.text ?? ""),
                                       time: "now", unread: false, working: false, isMain: true)],
            entries: picked(botID, thread.entries), hasOlder: false, firstID: thread.entries.first?.id, leafID: thread.entries.last?.id,
            queue: thread.queue, queueRevision: thread.queueRevision, queuePaused: false, requests: thread.requests,
            modelLine: bot.model, lastID: thread.entries.last?.id,
            choice: ChatsStandIn.shared.choice(bot: botID), hold: ChatsStandIn.shared.holdNow(bot: botID))
    }

    /// While a bot picks its model, its replies say which one they used. With the setting off none of them do.
    private func picked(_ botID: String, _ entries: [BotEntry]) -> [BotEntry] {
        let choosing = ChatsStandIn.shared.choice(bot: botID) != nil
        var asked = ""
        return entries.map { entry in
            var entry = entry
            if entry.kind == .mine { asked = entry.text }
            if !choosing { entry.pick = nil } else if entry.kind == .theirs, entry.pick == nil {
                entry.pick = ChatsStandIn.shared.pick(bot: botID, prompt: asked)
                entry.runID = "sample-run"
            }
            return entry
        }
    }

    func rerunBot(threadID: String, modelKey: String) async throws {
        let botID = self.botID(ofThread: threadID)
        guard var thread = threads[botID], let last = thread.entries.lastIndex(where: { $0.kind == .theirs }) else { return }
        thread.entries[last].pick = ChatsStandIn.shared.picked(modelKey)
        threads[botID] = thread
        onEvent?(.botChanged(threadID: threadID))
    }

    /// The sample keeps one conversation per bot: a new one starts it over.
    func newBotThread(botID: String) async throws -> String {
        threads[botID] = BotThread(entries: [])
        return threadID(botID)
    }

    func olderBotMessages(threadID: String, before: String) async throws -> BotMessagePage {
        BotMessagePage(entries: [], hasOlder: false, firstID: nil, leafID: nil, lastID: nil)
    }

    func newestBotMessages(threadID: String) async throws -> BotMessagePage {
        let thread = self.thread(botID(ofThread: threadID))
        return BotMessagePage(entries: picked(botID(ofThread: threadID), thread.entries), hasOlder: false, firstID: thread.entries.first?.id,
                              leafID: thread.entries.last?.id, lastID: thread.entries.last?.id)
    }

    func sendBot(threadID: String, text: String, attachments: [StagedAttachment], sendID: String, leafID: String?) async throws -> BotSendOutcome {
        try await sendBot(threadID: threadID, text: text, attachments: attachments, sendID: sendID, leafID: leafID, reply: SampleBackend.botReply)
    }

    private func sendBot(threadID: String, text: String, attachments: [StagedAttachment], sendID: String, leafID: String?, reply: String) async throws -> BotSendOutcome {
        try ChatsStandIn.shared.refusePrice(threadID)
        let botID = self.botID(ofThread: threadID)
        var thread = self.thread(botID)
        if runs[threadID]?.isRunning == true {
            thread.queue.append(QueuedMessage(id: "q-" + sendID, text: text, attachments: attachments))
            thread.queueRevision += 1
            threads[botID] = thread
            onEvent?(.botQueue(threadID: threadID, items: thread.queue, revision: thread.queueRevision, paused: false))
            return BotSendOutcome(queued: true, turnID: nil, leafID: thread.entries.last?.id)
        }
        // A reply that follows the person's message replaces any old "is working" chip.
        thread.entries.removeAll { $0.kind == .status }
        thread.entries.append(BotEntry(id: "sent-" + sendID, kind: .mine, text: text, time: Date(), files: attachments.map(\.file)))
        threads[botID] = thread
        let turnID = "sample-" + sendID
        let run = RunState(turnID: turnID, title: SampleData.bot(botID).name, prompt: text, startedAt: Date(), provider: "Claude")
        runs[threadID] = run
        onEvent?(.started(chatID: threadID, run: run))
        play(chatID: threadID, turnID: turnID, steps: ["Reading your message"], reply: reply, delay: 0.5)
        return BotSendOutcome(queued: false, turnID: turnID, leafID: thread.entries.last?.id)
    }

    private func saveBotReply(threadID: String, run: RunState) {
        let botID = self.botID(ofThread: threadID)
        var thread = self.thread(botID)
        if !run.text.isEmpty {
            thread.entries.append(BotEntry(id: "reply-" + run.turnID, kind: .theirs, text: run.text, time: Date()))
        }
        if run.status == .stopped {
            thread.entries.append(BotEntry(id: "stopped-" + run.turnID, kind: .note, text: "Stopped"))
        }
        threads[botID] = thread
    }

    private func sendNextQueued(threadID: String) {
        let botID = self.botID(ofThread: threadID)
        guard var thread = threads[botID], !thread.queue.isEmpty else { return }
        let next = thread.queue.removeFirst()
        thread.queueRevision += 1
        threads[botID] = thread
        onEvent?(.botQueue(threadID: threadID, items: thread.queue, revision: thread.queueRevision, paused: false))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.4))
            _ = try? await self?.sendBot(threadID: threadID, text: next.text, attachments: next.attachments, sendID: UUID().uuidString, leafID: nil)
        }
    }

    func editQueued(threadID: String, queueID: String) async throws -> String {
        let botID = self.botID(ofThread: threadID)
        guard var thread = threads[botID], let index = thread.queue.firstIndex(where: { $0.id == queueID }) else { return "" }
        let item = thread.queue.remove(at: index)
        thread.queueRevision += 1
        threads[botID] = thread
        onEvent?(.botQueue(threadID: threadID, items: thread.queue, revision: thread.queueRevision, paused: false))
        return item.text
    }

    func removeQueued(threadID: String, queueID: String) async throws {
        _ = try await editQueued(threadID: threadID, queueID: queueID)
    }

    func steer(threadID: String, queueID: String, turnID: String?, revision: Int) async throws {
        if runs[threadID]?.isRunning == true {
            // Stopping for a steer does not pause the queue: the waiting message goes next.
            guard var run = runs[threadID] else { return }
            tasks[threadID]?.cancel()
            tasks[threadID] = nil
            run.status = .stopped
            runs[threadID] = run
            saveBotReply(threadID: threadID, run: run)
            var change = RunChange()
            change.status = .stopped
            onEvent?(.changed(chatID: threadID, turnID: run.turnID, change: change))
        }
        sendNextQueued(threadID: threadID)
    }

    func resumeQueue(threadID: String) async throws {
        sendNextQueued(threadID: threadID)
    }

    func interrupt(threadID: String, turnID: String) async throws {
        try await stop(chatID: threadID, turnID: turnID)
    }

    func markRead(threadID: String, messageID: String?) async throws {
        let botID = self.botID(ofThread: threadID)
        if let index = conversations.firstIndex(where: { $0.kind == .bot(botID) }) { conversations[index].unread = false }
    }

    func markChatSeen(_ chatID: String) {
        if let index = conversations.firstIndex(where: { $0.id == chatID }) { conversations[index].unread = false }
    }
}
