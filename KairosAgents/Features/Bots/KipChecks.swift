import UIKit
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

    /// Kip's cards as the desktop keeps them in his conversation (front_desk_cards.py).
    static let cards = """
    [{"id": "k1", "role": "assistant", "content": "", "kind": "fd_card", "ts": 1766480000, "fd_kind": "prep", "fd_key": "prep:1", "fd_status": "open",
      "fd_data": {"title": "Team meeting", "when_label": "9:00 AM", "lines": ["Bring the ride count from Saturday."], "join_url": "https://example.com/meet"}},
     {"id": "k2", "role": "assistant", "content": "", "kind": "fd_card", "ts": 1766480100, "fd_kind": "checkin", "fd_key": "checkin:1", "fd_status": "open",
      "fd_data": {"at": 1766480100, "summary": "Checked your mail. Nothing new needs you."}},
     {"id": "k3", "role": "assistant", "content": "", "kind": "fd_card", "ts": 1766480200, "fd_kind": "suggestion", "fd_key": "suggestion:1", "fd_status": "open",
      "fd_data": {"suggestion_id": "s1", "title": "Pack for the weekend ride", "detail": "Rain is likely on Saturday. I can make a short packing list.", "source_label": "From your calendar"}},
     {"id": "k4", "role": "assistant", "content": "", "kind": "fd_card", "ts": 1766480300, "fd_kind": "proactive", "fd_key": "kip-note:sample:1", "fd_status": "open",
      "fd_data": {"title": "Two things for today", "note_kind": "morning", "date": "2025-12-23", "items": [
        {"id": "1", "kind": "mail", "what": "Prepare a reply about the ride on Saturday", "why": "They asked a direct question.", "source": {"kind": "mail", "title": "Ride on Saturday?"},
         "status": "open", "actions": [{"id": "do-it", "label": "Do it"}, {"id": "not-now", "label": "Not now"}, {"id": "dont-suggest", "label": "Don't suggest this"}]}]}}]
    """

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
            ("cards.in-his-chat", {
                let rows = TranscriptParsing.botEntries(try KJSON.decode([BotMessageDTO].self, from: cards), botName: "Kip")
                try expect(rows.count == 4, "\(rows.count) of 4 cards show")
                try expect(rows[0].notice?.join?.absoluteString == "https://example.com/meet" && rows[0].notice?.when == "9:00 AM", "\(rows[0])")
                try expect(rows[1].kind == .note && rows[1].text == "Checked your mail. Nothing new needs you.", "\(rows[1])")
                try expect(rows[2].idea?.id == "s1" && rows[2].idea.flatMap { KipIdea.settled($0.status) } == nil, "\(rows[2])")
                try expect(rows[3].kipNote?.items.first?.actions.count == 3, "\(rows[3])")
                let hidden = KipIdea(json(#"{"suggestion_id": "s2", "title": "Old idea"}"#), status: "hidden")
                try expect(hidden.flatMap { KipIdea.settled($0.status) } == "Hidden", "an idea that was hidden asks again")
                // A meeting's link opens only on the web, over https.
                let odd = try KJSON.decode([BotMessageDTO].self, from: #"[{"id": "k9", "role": "assistant", "kind": "fd_card", "fd_kind": "prep", "fd_data": {"title": "Call", "lines": [], "join_url": "tel:555"}}]"#)
                try expect(TranscriptParsing.botEntries(odd, botName: "Kip").first?.notice?.join == nil, "a link that is not a web page")
                return "a meeting with Join, a check-in line, an idea, his daily note"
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
            // As kip_reminders.py answers for one that was finished on its card or on Today: 404.
            ("inbox.done-already", {
                let inbox = try KJSON.decode(KipInboxDTO.self, from: """
                {"filter": "all", "notices": [
                  {"key": "kip-reminder:r1:1766480000", "kind": "reminder", "label": "Reminder", "card": "reminder", "title": "Pick up the wheel", "at": 1766480000.0,
                   "status": "open", "unread": true, "reminder_id": "r1", "detail": "", "time_label": "9:00 AM"},
                  {"key": "prep:1", "kind": "update", "label": "Update", "card": "prep", "title": "Team meeting", "at": 1766470000.0,
                   "status": "open", "unread": false, "reminder_id": null, "detail": "", "time_label": "6:13 AM"}],
                 "counts": {"all": 2, "needs": 0, "reminders": 1, "ideas": 0}, "unread": 1, "new_from": "kip-reminder:r1:1766480000"}
                """)
                try expect(inbox.notices.map(\.reminderId) == ["r1", nil] && inbox.unread == 1 && inbox.counts?["reminders"] == 1, "\(inbox)")
                let hide = "POST /api/front-desk/notices/" + (try KipWire.segment(inbox.notices[0].key)) + "/hide"
                let desk = try DeskStub.client(["POST /api/front-desk/reminders/r1/done": DeskStub.Answer(status: 404, json: #"{"detail": "Reminder not found"}"#),
                                                hide: DeskStub.Answer(json: #"{"key": "kip-reminder:r1:1766480000", "status": "hidden"}"#)])
                try await desk.client.kipInboxDone(inbox.notices[0])
                try expect(DeskStub.log(desk.host) == ["POST /api/front-desk/reminders/r1/done", hide], "\(DeskStub.log(desk.host))")
                // Anything else that goes wrong is still said, and the notice stays.
                let broken = try DeskStub.client(["POST /api/front-desk/reminders/r1/done": DeskStub.Answer(status: 500, json: #"{"detail": "Could not save."}"#)])
                var why = ""
                do { try await broken.client.kipInboxDone(inbox.notices[0]) } catch { why = APIError.plain(error) }
                try expect(!why.isEmpty && DeskStub.log(broken.host).count == 1, "\(DeskStub.log(broken.host))")
                return "a reminder finished elsewhere leaves the Inbox with Done"
            }),
            ("inbox.waiting-step", {
                // kip_notices.py: _notices. A step waiting for an answer has no card, and may have nowhere to lead.
                let inbox = try KJSON.decode(KipInboxDTO.self, from: """
                {"filter": "all", "notices": [
                  {"key": "permission:5f5f5f5f", "kind": "needs", "label": "Needs you", "card": null, "title": "Run a command", "at": 1766480000.0,
                   "status": "open", "unread": true, "reminder_id": null, "detail": "From a routine.", "waiting": true, "target": null, "time_label": "9:00 AM"},
                  {"key": "expired:7a7a7a7a", "kind": "needs", "label": "Needs you", "card": null, "title": "Save a file", "at": 1766475000.0,
                   "status": "open", "unread": true, "reminder_id": null, "detail": "", "waiting": true, "target": {"tab": "chat", "sessionId": "abc123"}, "time_label": "7:36 AM"},
                  {"key": "prep:1", "kind": "update", "label": "Update", "card": "prep", "title": "Team meeting", "at": 1766470000.0,
                   "status": "open", "unread": true, "reminder_id": null, "detail": "", "time_label": "6:13 AM"}],
                 "counts": {"all": 3, "needs": 2, "reminders": 0, "ideas": 0}, "unread": 3, "new_from": "prep:1"}
                """)
                try expect(inbox.notices.map { $0.answerNote != nil } == [true, true, false], "\(inbox.notices)")
                try expect(KipInboxNotice.allRead(inbox.notices).map(\.unread) == [true, true, false], "\(KipInboxNotice.allRead(inbox.notices))")
                return "it says where to answer, and Mark everything read leaves it unread"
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
            ("page.words", {
                typealias Now = KipSaying.Now
                let morning = KipSaying.of(Now(hour: 8)), two = KipSaying.of(Now(needs: 2, hour: 8)), one = KipSaying.of(Now(needs: 1))
                try expect(morning.line == "Ready" && morning.words == "Good morning.\nNothing needs you.", morning.words)
                try expect(two.words == "Two things need you." && one.words == "One thing needs you.", two.words + one.words)
                let away = KipSaying.of(Now(away: true, needs: 2)), off = KipSaying.of(Now(enabled: false))
                try expect(away.line == "Offline" && away.words == "I go on when you are back online." && away.mood == .muted, away.words)
                try expect(off.line == "Off" && off.words == "I only answer when you write.", off.words)
                // What needs an answer goes before everything else, in amber.
                let asks = KipSaying.of(Now(away: true, working: true, waiting: true, ask: "Send this mail?"))
                try expect(asks.line == "Waiting for your yes" && asks.words == "Send this mail?" && asks.amber, asks.words)
                let works = KipSaying.of(Now(working: true, step: "Reading your calendar", seconds: 12))
                try expect(works.line == "Working · 12 s" && works.words == "Reading your calendar" && works.mood == .working, works.line)
                let speaks = KipSaying.of(Now(working: true, said: "First I looked. **Saturday** is free."))
                try expect(speaks.line == "Kip is answering" && speaks.words == "Saturday is free.", speaks.words)
                try expect(KipSaying.short(String(repeating: "a", count: 130), "x") == "x" && KipSaying.short("Done. ...", "") == "Done.", "a long or empty sentence")
                return "each state says the desktop's words; a question goes before the rest"
            }),
            ("page.call", {
                let listens = KipCall.words(.listens, clock: "3:18", caption: nil, isYou: false)
                let you = KipCall.words(.listens, clock: "3:18", caption: "Move the review to Friday.", isYou: true)
                let muted = KipCall.words(.muted, clock: "0:07", caption: "Earlier words.", isYou: false)
                try expect(listens.line == "Call · 3:18" && listens.words == "I am listening." && listens.mood == .listening, listens.line)
                try expect(you.words == "Move the review to Friday." && you.mood == .you, you.words)
                try expect(muted.line == "You are muted · 0:07" && muted.mood == .muted && !muted.words.contains("Earlier"), muted.words)
                return "the call's clock and words, and muted says so"
            }),
            ("page.seats", {
                for (tool, seat) in [("calendar_create", "calendar"), ("mcp__mail__send", "mail"), ("WebFetch", "browser"), ("vault_search", "vault"), ("Read", "files")] {
                    try expect(KipSaying.seat(ofTool: tool) == seat, "\(tool): \(KipSaying.seat(ofTool: tool) ?? "none")")
                }
                try expect(KipSaying.seat(ofTool: "think") == nil, "a step without a seat lights one")
                // The table brings the seat in use to the right front, the short way.
                let size = CGSize(width: 400, height: 348)
                for index in 0..<KipScene.seats {
                    let turn = KipScene.turn(to: index, from: 0.4), at = KipScene.seat(index, turn: turn, in: size)
                    try expect(abs(turn - 0.4) <= .pi + 0.001 && at.x > 300 && !KipScene.isBack(index, turn: turn), "seat \(index) at \(at)")
                }
                return "a step lights the seat it works with, and the table brings it forward"
            }),
            ("page.switch", {
                func page(_ json: String) throws -> Bool { KipPageModel.shows(try KJSON.decode(KipCompanionDTO.self, from: json)) }
                // 2.3.5 says nothing about its page, 2.4.0-beta.2 nothing about the table.
                try expect(try page(#"{"bot_id":"kip"}"#) && page(#"{"page":{"designed":true,"notices":true}}"#) && page(#"{"page":{"designed":true,"table":true,"later":[1]}}"#) && page(#"{"page":{"designed":true,"table":false}}"#), "a desktop without the round table takes the phone's page away")
                try expect(try !page(#"{"page":{"table":true,"kip_phone_page":false}}"#) && page(#"{"page":{"kip_phone_page":true}}"#) && page(#"{"page":{"kip_phone_page":"later"}}"#), "kip_phone_page is read wrongly")
                try expect(!KipPageModel.shared.offered, "the new page shows without a desktop")
                return "only kip_phone_page false keeps the page as it was"
            }),
            ("page.one-settings", {
                func companion(_ json: String) throws -> KipCompanionDTO { try KJSON.decode(KipCompanionDTO.self, from: json) }
                try expect(try KipDetailsWords.oneButton(companion(#"{"page":{"table":true}}"#)) && !KipDetailsWords.oneButton(companion(#"{"page":{"designed":true}}"#))
                           && !KipDetailsWords.oneButton(companion(#"{"page":{"table":false}}"#)) && !KipDetailsWords.oneButton(companion(#"{"bot_id":"kip"}"#)), "page.table is read wrongly")
                let now = Date(timeIntervalSince1970: 1_800_000_000)
                try expect(KipDetailsWords.status("needs", needs: 1, checked: nil) == "One thing needs you" && KipDetailsWords.status("idle", needs: 0, checked: nil) == ""
                           && KipDetailsWords.status("idle", needs: 0, checked: now.addingTimeInterval(-300), now: now) == "Checked your day 5 minutes ago", "the status line")
                try expect(KipDetailsWords.prep(nil) == [] && KipDetailsWords.prep(.init(checkedAt: 1_800_000_000 - 7200, paused: "No model"), now: now) == ["Last checked 2 hours ago", "No model"]
                           && KipDetailsWords.prep(.init(), now: now) == ["Not checked yet"], "the last check")
                return "only a round table computer gets Details first"
            }),
            ("page.hands", {
                func move(_ json: String) throws -> KipMove { KipMoves.of(try KJSON.decode(KipStep.self, from: json)) }
                try expect(try move(#"{"do":"open","what":"mail"}"#) == .show(.mail, day: nil) && move(#"{"do":"open","what":"day","id":"2026-12-31"}"#) == .show(.calendar, day: "2026-12-31")
                           && move(#"{"do":"open","what":"note","find":"garden"}"#) == .pick(.vault, words: "garden") && move(#"{"do":"open","what":"automation","id":"7"}"#) == .show(.task("7"), day: nil), "open is read wrongly")
                try expect(try move(#"{"do":"open","what":"browser","id":"https://example.com"}"#) == .no(KipMoves.elsewhere) && move(#"{"do":"write","body":"Hi"}"#) == .no(KipMoves.cannot)
                           && move(#"{"do":"later"}"#) == .no(KipMoves.cannot), "what the phone cannot do is not refused")
                try expect(try move(#"{"do":"section","what":"activity"}"#) == .section(.activity) && move(#"{"do":"section","what":"settings"}"#) == .settings(.details) && move(#"{"do":"back"}"#) == .back, "moves")
                let lines = [KipContent.Line(id: "1", title: "Garden"), .init(id: "2", title: "Garden wall"), .init(id: "3", title: "Ride", note: "the garden way")]
                try expect(KipMoves.match(lines, "garden") == [0] && KipMoves.match(lines, "wall") == [1] && KipMoves.match(lines, "way ride") == [2] && KipMoves.match(lines, "boat") == [] && KipMoves.match(lines, " ") == [], "names are matched wrongly")
                let open = KipMoves.open(.mailItem("2"), content: KipContent(title: "Saturday", text: "Still on?"), big: false, section: "overview")
                try expect(open["kind"] as? String == "mail" && open["back"] as? Bool == true && open["title"] as? String == "Saturday" && open["text"] as? String == "Still on?", "\(open)")
                try expect(KipMoves.open(nil, content: nil, big: false, section: "memory")["section"] as? String == "memory", "nothing open")
                return "steps are read, names matched and the answer says what stands there"
            }),
            ("figure.word", {
                func said(_ json: String) throws -> Bool { KipFigureStore.isKnight(try KJSON.decode(KipCompanionDTO.self, from: json).figure?.string) }
                try expect(try said(#"{"figure":"knight"}"#), "the desktop's knight is not taken")
                try expect(try !said(#"{"bot_id":"kip"}"#) && !said(#"{"figure":"classic"}"#) && !said(#"{"figure":"later"}"#) && !said(#"{"figure":7}"#) && !said(#"{"figure":null}"#),
                           "he is the knight without the desktop's word")
                return "only the desktop's own word makes him the knight"
            }),
            ("figure.picked-style", {
                try expect(KipFigureStore.drawn("knight", chosen: false, style: "pixel") == "classic" && KipFigureStore.drawn("knight", chosen: false, style: "flat") == "knight"
                           && KipFigureStore.drawn("knight", chosen: false, style: "hidden") == "knight" && KipFigureStore.drawn("knight", chosen: true, style: "pixel") == "knight"
                           && KipFigureStore.drawn("knight", chosen: nil, style: "pixel") == "knight" && KipFigureStore.drawn(nil, chosen: false, style: "pixel") == "classic", "the figure drawn")
                return "a picked style keeps him classic until a figure is chosen"
            }),
            ("figure.pictures", {
                var seen = Set<String>()
                for look in KipFigure.Look.allCases {
                    for size in [12, 16, 20, 21.9, 22, 24, 28, 32, 40, 44, 47.9, 48, 50, 64, 72, 96, 184] as [CGFloat] {
                        let name = KipFigure.picture(look, size: size)
                        try expect(UIImage(named: name) != nil, "\(name) is missing")
                        try expect(name.hasSuffix(look.rawValue) == (size >= 22), "\(name) at \(size)")
                        seen.insert(name)
                    }
                }
                try expect(UIImage(named: "kip-mark") != nil, "the one-colour helmet is missing")
                let dark = UIImage(named: "kip-48-idle", in: nil, compatibleWith: UITraitCollection(userInterfaceStyle: .dark))?.pngData()
                let light = UIImage(named: "kip-48-idle", in: nil, compatibleWith: UITraitCollection(userInterfaceStyle: .light))?.pngData()
                try expect(dark != nil && light != nil && dark != light, "one picture for dark and light")
                return "\(seen.count) pictures, each for dark and light"
            }),
            ("page.work", {
                let work = try KJSON.decode(KipWorkDTO.self, from: """
                {"groups": {"needs_input": [{"id": "t1", "title": "Packing list", "next_step": "Which bag?", "state": "needs_input", "thread_id": "m1", "updated_at": 1766480000}],
                 "working": [], "failed": [], "ready_for_review": [], "resolved": []}, "loose": {"questions": [{"id": "q1", "body": "Shall I go on?"}], "approvals": []},
                 "up_next": [], "coming_up": [], "needs_input_count": 2}
                """)
                let lines = KipPageModel.lines((work.groups?.needsInput ?? []) + (work.loose?.questions ?? []))
                try expect(lines.map(\.title) == ["Packing list", "Shall I go on?"] && lines[0].note == "Which bag?" && lines[0].thread == "m1", "\(lines)")
                return "work and loose questions as lines, each with its conversation"
            }),
            ("page.rules", {
                typealias Rules = KipRulesModel
                for (now, next, more) in [("never", "ask", true), ("ask", "auto", true), ("never", "auto", true), ("auto", "ask", false), ("ask", "never", false), ("ask", "later", true)] {
                    try expect(Rules.isMore(next, than: now) == more, "\(now) to \(next)")
                }
                let rules = Rules.shared
                await rules.load()
                rules.set("spend_money", "auto")
                try expect(rules.kinds?["spend_money"] == "never" && rules.needsComputer.contains("spend_money"), "the phone let Kip spend")
                rules.protect("never_delete", false)
                try expect(rules.safety?.neverDelete == true && rules.needsComputer.contains("never_delete"), "the phone switched a protection off")
                rules.closeCard("spend_money"); rules.closeCard("never_delete")
                let read = try KJSON.decode(KipSafetyDTO.self, from: #"{"ask_before_send":true,"never_spend":false,"never_delete":true,"outside_text_is_data":true}"#)
                try expect(read.askBeforeSend == true && read.neverSpend == false && read.neverDelete == true, "\(read)")
                return "stricter is saved here; more is only for the computer"
            }),
            ("page.memory-groups", {
                for (heading, group) in [("Notes", KipMemory.Group.you), ("People", .people), ("About this work", .projects), ("Preferences", .work), ("Corrections", .work)] {
                    try expect(KipMemory.group(heading) == group, heading)
                }
                try expect(KipMemory.group(nil) == .you, "a note without a heading is lost")
                return "every note stands under one of the four"
            }),
            ("page.day", {
                let day = Calendar.current.startOfDay(for: Date()), text = Date.ISO8601FormatStyle(timeZone: .current)
                func event(_ title: String, _ hours: Double, _ length: Double) -> CalEventDTO {
                    CalEventDTO(title: title, start: day.addingTimeInterval(hours * 3600).formatted(text), end: day.addingTimeInterval((hours + length) * 3600).formatted(text))
                }
                let lines = KipReads.dayLines([event("Late", 19, 1), event("Early", 9, 1), event("Before", -20, 2), event("Over midnight", -1, 3), event("Tomorrow", 30, 1)], day: day)
                try expect(lines.map(\.title) == ["Over midnight", "Early", "Late"], "\(lines.map(\.title))")
                return "only this day's, in order, with one that began before midnight"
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
            ("kip.talk", {
                func shows(_ kind: String, id: String? = nil, title: String? = nil) -> KipShows { KipShows(kind: kind, id: id, title: title) }
                var talk = KipTalk()
                guard case .open(let list) = talk.heard(shows("chats"), call: "c1", busy: false, current: nil), list.thing == .chats("") else { throw SampleMismatch("a list did not open") }
                guard case .offer(let note) = talk.heard(shows("note", id: "a.md", title: "Garden"), call: "c1", busy: true, current: .chats("")), note.title == "Garden", note.thing == .note("a.md")
                else { throw SampleMismatch("something replaced what the person was using") }
                try expect(talk.heard(shows("chats"), call: "c1", busy: false, current: .chats("")) == .nothing, "the same thing opened twice")
                _ = talk.heard(shows("mail"), call: "c1", busy: false, current: nil)
                talk.pulledDown(.mail)
                try expect(talk.heard(shows("mail"), call: "c1", busy: false, current: nil) == .nothing, "a closed thing came back in the same call")
                guard case .open = talk.heard(shows("mail"), call: "c2", busy: false, current: nil) else { throw SampleMismatch("a new call did not open it again") }
                for unknown in [shows("tab", id: "1"), shows("design", id: "1"), shows("draft"), shows("tasks"), shows("chat"), shows("bot"), shows("automation", id: "")] {
                    try expect(talk.heard(unknown, call: "c2", busy: false, current: nil) == .nothing, "\(unknown.kind) opened")
                }
                let day = try KJSON.decode(KipPanelPacket.self, from: Data(#"{"type":"kip_panel","owner":"o","page":"p","sessionId":"s","callId":"c","shows":{"kind":"day","id":"2027-01-08"}}"#.utf8))
                try expect(day.callId == "c" && day.id == nil && day.step == nil && KipTalk.offer(day.shows!)?.day == "2027-01-08", "the packet reads otherwise")
                return "a list, then the one thing; nothing over what is in use; closed stays closed for the call"
            }),
            ("kip.talk-rows", {
                func packet(_ shows: String) throws -> KipShows {
                    let read = try KJSON.decode(KipPanelPacket.self, from: Data((#"{"type":"kip_panel","owner":"o","page":"p","sessionId":"s","callId":"c","later":true,"shows":"# + shows + "}").utf8))
                    guard let shows = read.shows else { throw SampleMismatch("no shows") }
                    return shows
                }
                let mails = try packet(#"{"kind":"mail","rows":[{"id":"m1","title":"Hello","mail":{"subject":"Hello","from":"Sam","date":"2:10","account":"a","new":1}}],"within":2.5}"#)
                guard let list = KipTalk.offer(mails), case .found("mail", let rows) = list.thing else { throw SampleMismatch("the found mails did not show") }
                try expect(KipReads.foundContent("mail", rows).lines.first?.title == "Sam" && mails.within == 2.5, "the row reads otherwise")
                // Fields in a form this phone does not know leave the list as it was.
                let odd = try packet(#"{"kind":"notes","rows":"none","within":"soon","more":{"a":1}}"#)
                try expect(KipTalk.offer(odd)?.thing == .vault, "unknown fields broke the event")
                let letter = try packet(#"{"kind":"letter","id":"7","title":"Hello","mail":{"subject":"Hello","from":"Sam"}}"#)
                try expect(KipTalk.offer(letter)?.title == "Hello" && KipTalk.offer(try packet(#"{"kind":"letter","mail":{"subject":"x"}}"#)) == nil, "a named mail")
                var talk = KipTalk()
                talk.pulledDown(.mail, now: Date(timeIntervalSince1970: 100))
                let named = KipShows(kind: "note", id: "a.md", within: 5)
                guard case .offer = talk.heard(named, call: "", busy: false, current: nil, now: Date(timeIntervalSince1970: 103)) else { throw SampleMismatch("a late pick reopened the sheet") }
                guard case .open = talk.heard(named, call: "", busy: false, current: nil, now: Date(timeIntervalSince1970: 120)) else { throw SampleMismatch("a later one did not open") }
                return "found rows and a named mail show; newer fields do no harm"
            }),
            ("kip.allowed", {
                guard let running = KipThingSamples.allowed("running"), let done = KipThingSamples.allowed("done"), let failed = KipThingSamples.allowed("failed") else { throw SampleMismatch("no card") }
                try expect(running.became?.line == "Allowed. It is being done now." && running.became?.stands == nil, "\(running.became?.line ?? "")")
                try expect(done.became?.line == "Done once, as you allowed." && done.became?.stands == 8, "\(done.became?.line ?? "")")
                try expect(failed.became?.line == "Allowed. It was not sent: the address was refused." && failed.became?.stands == 30, "\(failed.became?.line ?? "")")
                // As an older desktop sends it: nothing is added.
                let older = try KJSON.decode(BotCardDTO.self, from: SampleBackend.heldStep)
                try expect(TranscriptParsing.request(card: older)?.became == nil && KipThingSamples.allowed("odd")?.became == nil, "a card without an outcome got one")
                let chats = KipReads.chatContent("Plan", [("user", "Hi", false), ("assistant", "step", true), ("system", "x", false), ("assistant", "Hello", false)])
                try expect(chats.text == "**You:** Hi\n\nHello", chats.text)
                return "allowed, then running, done or failed, on the card"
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
