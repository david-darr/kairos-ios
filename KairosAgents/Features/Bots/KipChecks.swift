#if DEBUG
import Foundation

/// Kip's notes, Inbox, drafts and brief, against made-up answers in the desktop's own shapes (`-kDebugView chat.kip-checks`).
@MainActor
enum KipChecks {
    static let brief: JSONValue = json("""
    {"date_label": "Wednesday", "greeting": "Good morning.", "morning_line": "One reply is waiting, and the ride is on Saturday.",
     "sections": [
       {"id": "mail", "label": "Important emails", "rows": [
         {"id": "mail-1", "text": "Sam: Ride on Saturday?", "note": "They asked a direct question.",
          "actions": [{"kind": "draft", "label": "Draft a reply", "arg": "mail-1"}, {"kind": "dismiss", "label": "Dismiss", "arg": "mail-1"}]},
         {"id": "mail-2", "text": "Bike shop: Your wheel is ready", "note": "", "actions": [{"kind": "draft", "label": "Draft a reply", "arg": "mail-2"}]}]},
       {"id": "routines", "label": "Routines", "rows": [{"id": "run:1", "text": "Weekly report", "note": "Finished", "actions": []}]},
       {"id": "ideas", "label": "Ideas", "rows": []},
       {"id": "day", "label": "Your day", "rows": [
         {"id": "day-1", "text": "Team meeting", "note": "9:00", "actions": [{"kind": "open_url", "label": "Join", "arg": "https://example.com/meet"}]}]}]}
    """)

    private static func json(_ text: String) -> JSONValue {
        (try? KJSON.decode(JSONValue.self, from: text)) ?? .null
    }

    static func run() async -> [CheckOutcome] {
        let live = KipLive.shared
        guard !live.paired else { return [CheckOutcome(id: "kip", passed: false, detail: "Only on the sample desktop")] }
        var said: [String] = []
        let say: (String) -> Void = { said.append($0) }
        live.debugReset()
        defer { live.debugReset() }
        return await runChecks([
            ("brief.rows", {
                guard let card = KipBrief(brief) else { throw CheckFailed("the brief was not read") }
                try expect(card.sections.map(\.id) == ["day", "mail"], "\(card.sections.map(\.id))")
                try expect(card.lead == "Good morning. One reply is waiting, and the ride is on Saturday.", card.lead)
                try expect(card.sections[1].rows.map(\.action) == ["draft", "draft"] && card.sections[0].rows[0].label == "Join", "\(card.sections)")
                try expect(KipBrief(json("{}")) == nil, "an empty card became a brief")
                return "the day, then the mail; routine runs and empty parts left out"
            }),
            ("draft.open", {
                let draft = live.draft(for: "mail-1")
                try expect(draft?.status == "draft" && draft?.to == "sam@example.com", "\(String(describing: draft))")
                try expect(live.draft(for: "mail-2") == nil, "a row with no draft offers one to open")
                try expect(live.openDrafts.count == 1, "\(live.openDrafts.count) drafts")
                return "Open draft only on the row Kip wrote a reply for"
            }),
            ("draft.sent", {
                guard let draft = live.draft(for: "mail-1") else { throw CheckFailed("no draft") }
                let why = await live.finish(draft, send: true)
                try expect(why == nil && live.openDrafts.isEmpty && live.draft(for: "mail-1")?.status == "sent", "\(why ?? "still open")")
                return "it leaves the list and its row says Sent"
            }),
            ("inbox.filters", {
                try expect(live.inbox("all").count == 4, "\(live.inbox("all").count) of 4")
                for (filter, kind) in [("needs", "needs"), ("reminders", "reminder"), ("ideas", "idea")] {
                    try expect(live.inbox(filter).map(\.kind) == [kind], "\(filter): \(live.inbox(filter).map(\.kind))")
                }
                return "All, Needs you, Reminders, Ideas"
            }),
            ("inbox.read", {
                let before = live.inboxUnread
                guard let first = live.inbox("all").first else { throw CheckFailed("empty") }
                live.read(first)
                try expect(before == 2 && live.inboxUnread == 1, "\(before), then \(live.inboxUnread)")
                live.readAll(say: say)
                try expect(live.inboxUnread == 0, "\(live.inboxUnread) left")
                return "one, then every one"
            }),
            ("inbox.not-now", {
                guard let first = live.inbox("needs").first else { throw CheckFailed("empty") }
                live.settle(first, .later, say: say)
                let gone = await waitUntil { live.inbox("needs").isEmpty }
                try expect(gone && said.last == "Kip will bring this back later.", "\(said)")
                return "it leaves the list and Kip says it comes back"
            }),
            ("note.answers", {
                for (index, action, status) in [(0, "do-it", "started"), (1, "dont-suggest", "dismissed")] {
                    guard let note = live.shownNotes.first else { throw CheckFailed("no note") }
                    live.answer(note, note.items[index], action: action, say: say)
                    let now = live.shownNotes[0].items[index]
                    try expect(now.status == status && now.actions.isEmpty, "\(now)")
                    try expect(said.last == KipLive.said(action), "\(said)")
                }
                return "Do it and Don't suggest this each settle their own suggestion"
            }),
            ("daily.switches", {
                live.setDaily("morning_on", false, say: say)
                try expect(live.shownDaily?.morningOn == false && live.shownDaily?.enabled == true, "\(String(describing: live.shownDaily))")
                guard let row = live.shownAccess.first else { throw CheckFailed("no account") }
                live.turnOff(row, kind: "mail", say: say)
                try expect(live.shownAccess.first?.switches?["mail"] == false && live.shownAccess.first?.switches?["calendar"] == true, "\(String(describing: live.shownAccess.first))")
                return "the morning note, and Mail in one account, off alone"
            }),
            ("forge.widgets-kept", {
                let store = ForgeStore.shared
                let before = store.widgets
                defer { store.widgets = before }
                store.widgets = [.git, .recent]
                try expect(ForgeStore.savedWidgets() == [.git, .recent], "\(ForgeStore.savedWidgets())")
                store.widgets = []
                try expect(ForgeStore.savedWidgets().isEmpty, "every card hidden came back")
                return "what was hidden stays hidden the next time"
            }),
            ("forge.file-colours", {
                try expect(CodeKind.of("src/app/main.py") == "py" && CodeKind.of("Makefile") == "" && CodeKind.of("a/.env") == "", "\(CodeKind.of("a/.env"))")
                let line = ReplyCache.colored("return 5  # five", language: CodeKind.of("main.py"))
                try expect(String(line.characters) == "return 5  # five" && line.runs.count > 3, "\(line.runs.count) colours")
                return "keywords, numbers and comments each in their own colour"
            }),
            ("steps.times", {
                func steps(_ json: String) throws -> [StepLine] { TranscriptParsing.savedSteps(try KJSON.decode(ChatWorkDTO.self, from: json)) }
                let older = try steps(#"{"steps":[{"name":"Read","ok":true,"seconds":12.4,"at":1000},{"name":"Bash","ok":null,"seconds":null,"at":1020}]}"#)
                try expect(older.map { $0.duration().map { Int($0.rounded()) } } == [12, 0] && older[1].ended == nil, "\(older)")
                let newer = try steps(#"{"steps":[{"name":"Read","ok":true,"seconds":1,"at":1000,"started_at":1000,"ended_at":1062}]}"#)
                try expect(newer[0].duration().map(ChatWorkCard.clock) == "1:02", "\(newer)")
                return "each step says how long it took; one that never finished says nothing"
            }),
            ("logo.names", {
                for (name, asset) in [("Gmail", "brand-gmail"), ("Google Calendar", "brand-googlecalendar"), ("google_drive", "brand-googledrive"), ("n8n official", "brand-n8n")] {
                    try expect(BrandLogo.of(name)?.asset == asset, "\(name): \(BrandLogo.of(name)?.asset ?? "none")")
                }
                try expect(BrandLogo.of("Slack") == nil && BrandLogo.of(nil) == nil, "a logo the app does not carry")
                return "the product's own logo, or its first letter"
            }),
        ])
    }
}
#endif
