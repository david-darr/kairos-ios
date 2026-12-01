import SwiftUI

/// Checks for answering an approval card in words and for permission and model changes typed in words
/// (jarvis-app specs/phone-api.md, text controls steps 1 to 5). This project has no test target: `all` runs with the
/// decoders on the checks page (`DecodeChecksView`), and the debug page `chat.approval-checks` also runs the real
/// `ModelChatState` through the send rules against the sample desktop.
nonisolated enum ApprovalTextChecks {
    private static func must(_ holds: Bool, _ what: String) throws {
        if !holds { throw SampleMismatch(what) }
    }

    // The desktop's own answers (services/chat_text_controls.py and scripts/test_text_controls_phone.py).
    static let staleAnswer = """
    {"text_control": {"kind": "approval", "outcome": "stale", "line": "The approval you answered is no longer waiting. Another one is: Run rm -rf build. Nothing was run. Read it, then answer it.", "waiting_id": "p-2"}}
    """
    static let allowAnswer = """
    {"text_control": {"kind": "approval", "outcome": "allow", "line": "Approved: Run ls", "request_id": "p-1"}}
    """
    static let confirmAnswer = """
    {"turn_id": "6f1c", "text_control": {"kind": "permission", "changed": false, "mode": "base", "previous": "base", "confirm": "auto", "confirm_seconds": 600, "line": "Full access lets tools in this chat run without asking. To switch, confirm with Switch to Full access, or pick it in the permission control."}}
    """
    static let liveUpdate = """
    {"type": "update", "sessionId": "s-1", "turnId": "6f1c", "revision": 3, "changes": {"textControl": {"kind": "permission", "changed": true, "mode": "base", "previous": "auto", "raised": false, "line": "Permission set to Supervised."}}}
    """
    static let savedChat = """
    {"id": "s-1", "title": "New Chat", "permission_mode": "base", "messages": [
      {"role": "user", "content": "change chat permission to auto", "ts": 1796000000, "display_only": true, "text_control": true},
      {"role": "assistant", "content": "Full access lets tools in this chat run without asking. To switch, confirm with Switch to Full access, or pick it in the permission control.", "ts": 1796000000, "display_only": true, "kind": "text_control",
       "text_control": {"kind": "permission", "changed": false, "mode": "base", "previous": "base", "confirm": "auto", "confirm_seconds": 600, "line": "Full access lets tools in this chat run without asking. To switch, confirm with Switch to Full access, or pick it in the permission control."}},
      {"role": "user", "content": "use sonnet", "ts": 1796000100, "display_only": true, "text_control": true},
      {"role": "assistant", "content": "Model changed to Sonnet 4.5 on Claude.", "ts": 1796000100, "display_only": true, "kind": "text_control",
       "text_control": {"kind": "model", "changed": true, "status": "changed", "line": "Model changed to Sonnet 4.5 on Claude."}}
    ]}
    """

    static let all: [DecodeCheck] = [
        DecodeCheck("words.decode-answer") {
            let stale = try KJSON.decode(ChatStartDTO.self, from: staleAnswer)
            try must(stale.turnId == nil, "a card answer has no turn id")
            let control = ApprovalTextControl(stale.textControl)
            try must(control?.outcome == "stale" && control?.waitingID == "p-2", "stale outcome or waiting_id lost")
            let allow = try KJSON.decode(ChatStartDTO.self, from: allowAnswer)
            try must(ApprovalTextControl(allow.textControl)?.outcome == "allow", "allow lost")
            let plain = try KJSON.decode(ChatStartDTO.self, from: #"{"turn_id": "t-9"}"#)
            try must(plain.turnId == "t-9" && plain.textControl == nil, "a plain turn answer")
            return "turn_id optional; stale with waiting_id; allow"
        },
        DecodeCheck("words.reply-rules") {
            func reply(_ turn: String?, _ kind: String?, _ outcome: String?) -> ApprovalTextReply {
                let control = kind.map { ApprovalTextControl(kind: $0, outcome: outcome, line: "line \(outcome ?? $0)") }
                return ApprovalTextRule.reply(to: ApprovalTextAnswer(turnID: turn, control: control))
            }
            try must(reply(nil, "approval", "allow") == .answered && reply(nil, "approval", "deny") == .answered, "allow or deny not answered")
            for outcome in ["not_an_answer", "stale", "gone", "ambiguous"] {
                try must(reply(nil, "approval", outcome) == .kept("line \(outcome)"), "\(outcome) did not keep the words")
            }
            // R-L2 and R2-L3: any answer with a turn id was sent, with or without a command's line.
            try must(reply("t", nil, nil) == .sent && reply("t", "permission", nil) == .sent && reply("t", "model", nil) == .sent,
                     "a turn id was not counted as sent")
            return "allow, deny answered; 4 outcomes kept; turn id always sent"
        },
        DecodeCheck("words.decode-confirm") {
            let answer = try KJSON.decode(ChatStartDTO.self, from: confirmAnswer)
            let control = try BotSamples.need(ApprovalTextControl(answer.textControl), "text_control")
            try must(answer.turnId == "6f1c" && control.asksFullAccess && control.confirmSeconds == 600 && control.previous == "base",
                     "confirm, confirm_seconds or previous lost")
            try must(ApprovalTextRule.reply(to: ApprovalTextAnswer(turnID: answer.turnId, control: control)) == .sent, "not sent")
            return "confirm auto, 600 s, previous base, counted as sent"
        },
        DecodeCheck("words.decode-live") {
            let packet = try KJSON.decode(ChatLivePacketDTO.self, from: liveUpdate)
            let change = TranscriptParsing.change(try BotSamples.need(packet.changes, "changes"))
            try must(change.textControl?.line == "Permission set to Supervised." && change.textControl?.changed == true, "textControl lost")
            try must(change.status == nil && !change.requestChanged, "the update changed more than the line")
            return change.textControl?.line ?? ""
        },
        DecodeCheck("words.decode-saved-lines") {
            let chat = try KJSON.decode(ChatSessionDTO.self, from: savedChat)
            let entries = TranscriptParsing.entries(chat.messages ?? [], modelName: "Claude")
            try must(entries.count == 4, "\(entries.count) entries")
            try must(entries[0].isUser && entries[0].control == nil, "the typed command became a control line")
            try must(entries[1].control?.asksFullAccess == true && entries[1].failure == nil, "the confirm line lost its control")
            try must(entries[3].control?.kind == "model" && entries[3].text == "Model changed to Sonnet 4.5 on Claude.", "the model line")
            return "2 lines drawn display-only, commands kept as sent"
        },
        DecodeCheck("words.request-body") {
            let answer = APIClient.chatStartBody(sessionId: "s-1", message: "yes", attachmentIds: [], requestId: "r-1",
                                                 approvalId: "p-1", origin: "typed")
            try must(answer["approval_id"] as? String == "p-1" && answer["origin"] as? String == "typed"
                     && answer["request_id"] as? String == "r-1" && answer["session_id"] as? String == "s-1"
                     && answer["message"] as? String == "yes", "the answer's body")
            let spoken = APIClient.chatStartBody(sessionId: "s-1", message: "use sonnet", attachmentIds: [], requestId: "r-2",
                                                 approvalId: nil, origin: ApprovalTextOrigin.voice.rawValue)
            try must(spoken["approval_id"] == nil && spoken["origin"] as? String == "voice", "a dictated send")
            return "session_id, message, approval_id, origin, request_id"
        },
        DecodeCheck("words.one-second-rule") {
            var clock = ApprovalTextCardClock()
            clock.update(card: "A", visible: true, now: 100)
            try must(clock.eligible(now: 100.5) == nil, "bound before a second")
            try must(clock.eligible(now: 101) == "A", "not bound after a second")
            try must(clock.eligible(now: 99) == nil, "a clock set back bound")
            clock.update(card: "A", visible: true, now: 150)
            try must(clock.eligible(now: 150.2) == "A", "the same card restarted its second")
            // R2-L1: in the background or under a sheet, the second starts again when the card can be seen.
            clock.update(card: "A", visible: false, now: 160)
            try must(clock.eligible(now: 170) == nil, "bound while not visible")
            clock.update(card: "A", visible: true, now: 200)
            try must(clock.eligible(now: 200.5) == nil && clock.eligible(now: 201.2) == "A", "foreground did not restart the second")
            clock.update(card: "B", visible: true, now: 300)
            try must(clock.eligible(now: 300.4) == nil, "a replacing card had no second of its own")
            return "1 s from visible; background, sheet, new card restart it"
        },
        DecodeCheck("words.draft-binding") {
            var draft = ApprovalTextDraft()
            draft.typed("y", eligible: "A")
            draft.typed("yes", eligible: "B")
            try must(draft.card == "A", "the card was not the one when the draft began")
            draft.typed("", eligible: "B")
            try must(draft.card == nil, "an empty box kept its card")
            draft.typed("con", eligible: nil)
            draft.typed("continue", eligible: "A")
            try must(draft.card == nil, "a draft begun before the card bound to it")
            draft.filled("continue")
            try must(draft.card == nil, "code-filled text was bound")
            draft.typed("continue", eligible: "A")
            try must(draft.card == nil, "the same text again (a paste) bound")
            draft.typed("continue please", eligible: "A")
            try must(draft.card == nil, "an insert keeping the old words bound")
            draft.selected(coversAll: true)
            draft.typed("yes", eligible: "A")
            try must(draft.card == "A", "typing over all of it did not start a fresh draft")
            draft.filled("ok")
            draft.typed("ok ok", eligible: "A")
            try must(draft.card == nil, "an insert over a stale selection that kept the old words bound")
            return "bound at start; code, paste, insert unbound; typed over binds"
        },
        DecodeCheck("words.send-or-hold") {
            var bound = ApprovalTextDraft()
            bound.typed("yes", eligible: "A")
            var unbound = ApprovalTextDraft()
            unbound.typed("yes", eligible: nil)
            try must(ApprovalTextRule.decide(text: "yes", draft: bound, waiting: nil, hasFiles: false, origin: .typed) == .ordinary, "no card")
            try must(ApprovalTextRule.decide(text: "yes", draft: bound, waiting: "A", hasFiles: false, origin: .typed) == .answer(approvalID: "A"), "bound")
            try must(ApprovalTextRule.decide(text: "yes", draft: bound, waiting: "B", hasFiles: false, origin: .typed) == .hold, "B replaced A")
            try must(ApprovalTextRule.decide(text: "yes", draft: unbound, waiting: "A", hasFiles: false, origin: .typed) == .hold, "unbound")
            try must(ApprovalTextRule.decide(text: "yes", draft: bound, waiting: "A", hasFiles: true, origin: .typed) == .hold, "with files")
            try must(ApprovalTextRule.decide(text: "yes", draft: bound, waiting: "A", hasFiles: false, origin: .voice) == .hold, "dictated")
            try must(ApprovalTextRule.decide(text: "ok", draft: bound, waiting: "A", hasFiles: false, origin: .typed) == .hold, "not the box's words")
            let question = PendingRequest(id: "q", kind: .question, channel: .permission, title: "", detail: "")
            let botCard = PendingRequest(id: "c", kind: .approval, channel: .botCard(revision: 1), title: "", detail: "")
            try must(ApprovalTextRule.answerable(question) == nil && ApprovalTextRule.answerable(botCard) == nil, "only approvals on the permission channel")
            return "answer only the draft's own card; otherwise hold"
        },
        DecodeCheck("M1 words.card-in-view") {
            try must(!ApprovalTextVisibility.canSee(open: true, active: true, chatCovered: false, shellCovered: false, cardInView: false),
                     "a card below the fold or under the keyboard counted as seen")
            try must(ApprovalTextVisibility.canSee(open: true, active: true, chatCovered: false, shellCovered: false, cardInView: true),
                     "a card on screen did not count")
            var clock = ApprovalTextCardClock()
            clock.update(card: "A", visible: false, now: 100)
            try must(clock.eligible(now: 160) == nil, "bound while the card was out of view")
            clock.update(card: "A", visible: true, now: 160)
            try must(clock.eligible(now: 160.5) == nil && clock.eligible(now: 161) == "A", "the second did not start when it came into view")
            return "the second starts when the card itself is in view"
        },
        DecodeCheck("L1 words.app-covers") {
            try must(!ApprovalTextVisibility.canSee(open: true, active: true, chatCovered: false, shellCovered: true, cardInView: true),
                     "a card under Search, You, Jump to, a call or the notification ask counted as seen")
            var clock = ApprovalTextCardClock()
            clock.update(card: "A", visible: true, now: 10)
            clock.update(card: "A", visible: false, now: 11)
            clock.update(card: "A", visible: true, now: 70)
            try must(clock.eligible(now: 70.3) == nil, "closing a cover did not restart the second")
            return "app-wide sheets and covers stop and restart the second"
        },
        DecodeCheck("L2 words.select-all-type-over") {
            var held = ApprovalTextDraft()
            held.typed("y", eligible: nil)
            held.typed("yes", eligible: nil)
            held.selected(coversAll: true)
            held.typed("y", eligible: "A")
            held.typed("yes", eligible: "A")
            try must(held.card == "A", "select all and \"yes\" over a held \"yes\" stayed held")
            var said = ApprovalTextDraft()
            said.typed("Okay", eligible: nil)
            said.typed("Yes", eligible: "A")
            try must(said.card == nil, "a dictation revising its whole text bound")
            var ime = ApprovalTextDraft()
            ime.typed("ni", eligible: nil)
            ime.typed("你", eligible: "A")
            try must(ime.card == nil, "an IME commit bound")
            var undo = ApprovalTextDraft()
            undo.filled("continue")
            undo.typed("x", eligible: nil)
            undo.typed("continue", eligible: "A")
            try must(undo.card == nil, "shake-to-undo bringing back app-filled words bound")
            var moved = ApprovalTextDraft()
            moved.typed("yes", eligible: nil)
            moved.selected(coversAll: true)
            moved.selected(coversAll: false)
            moved.typed("ye", eligible: "A")
            try must(moved.card == nil, "a selection given up before the change still counted")
            return "only the person's select-all then type binds"
        },
        DecodeCheck("L3 words.stop-while-held") {
            let held = ApprovalTextRule.buttons(running: true, hasDraft: true, waiting: "A")
            try must(held.stopBeside && !held.stop, "held words hid Stop")
            try must(!ApprovalTextRule.buttons(running: true, hasDraft: true, waiting: nil).stopBeside, "an extra Stop with no card")
            try must(ApprovalTextRule.buttons(running: true, hasDraft: false, waiting: "A").stop, "an empty box lost Stop")
            return "Stop beside Send while words are held"
        },
        DecodeCheck("L4 words.empty-answer-kept") {
            let reply = ApprovalTextRule.reply(to: ApprovalTextAnswer(turnID: nil, control: nil))
            try must(reply == .kept(ApprovalTextRule.unclearLine), "an answer with neither turn_id nor text_control cleared the box")
            let blank = try KJSON.decode(ChatStartDTO.self, from: "{}")
            try must(blank.turnId == nil && blank.textControl == nil, "an empty body")
            return ApprovalTextRule.unclearLine
        },
        DecodeCheck("N1 words.hidden-tab") {
            try must(!ApprovalTextVisibility.canSee(open: true, active: true, chatCovered: false, shellCovered: false,
                                                    cardInView: true, tabShown: false),
                     "a chat left on a hidden tab counted its card as seen")
            var clock = ApprovalTextCardClock()
            clock.update(card: "A", visible: true, now: 0)
            clock.update(card: "A", visible: false, now: 2)
            clock.update(card: "A", visible: true, now: 62)
            try must(clock.eligible(now: 62.4) == nil && clock.eligible(now: 63) == "A", "switching back did not restart the second")
            return "a hidden tab never counts; switching back restarts the second"
        },
        DecodeCheck("N2 words.selection-exact") {
            let old = "continue"
            let stale = old.startIndex..<old.endIndex
            try must(!ApprovalTextSelection.isWhole(stale, of: "x"), "a selection measured on other words counted as select-all")
            try must(ApprovalTextSelection.isWhole("yes".startIndex..<"yes".endIndex, of: "yes"), "an exact select-all did not count")
            let yes = "yes"
            try must(!ApprovalTextSelection.isWhole(yes.startIndex..<yes.index(before: yes.endIndex), of: yes), "a partial selection counted")
            try must(!ApprovalTextSelection.isWhole("".startIndex..<"".endIndex, of: ""), "an empty box counted")
            // The undo case: words typed over app-filled ones, then undo writes the old selection before the old words.
            var draft = ApprovalTextDraft()
            draft.filled("continue")
            let fills = draft.fills
            draft.selected(coversAll: true)
            draft.typed("x", eligible: nil)
            draft.selected(coversAll: ApprovalTextSelection.isWhole(stale, of: draft.text))
            draft.typed("continue", eligible: "A")
            try must(draft.card == nil, "undo after a type-over bound app-filled words")
            draft.filled("")
            try must(draft.fills == fills + 1 && draft.wholeSelection == nil, "a fill did not reset the selection")
            return "exact whole-text match only; fills reset the selection"
        },
        DecodeCheck("N3 words.tall-card-anchor") {
            // A 380 pt card with 250 pt left above the keyboard: 60% of it (228 pt) never fits under the old rule.
            try must(ApprovalTextVisibility.anchorInView(cardTop: 40, viewportTop: 0, viewportBottom: 250),
                     "a tall card whose top is in view did not count")
            try must(!ApprovalTextVisibility.anchorInView(cardTop: 230, viewportTop: 0, viewportBottom: 250),
                     "a card below the fold counted")
            try must(!ApprovalTextVisibility.anchorInView(cardTop: -60, viewportTop: 0, viewportBottom: 250),
                     "a card scrolled past its top counted")
            try must(ApprovalTextVisibility.anchorThreshold == 1, "the anchor is not measured whole")
            return "the card's top 44 pt, wholly in view"
        },
        DecodeCheck("words.send-label") {
            let waiting = ApprovalTextRule.sendLabel(stop: false, busy: true, waiting: "A")
            try must(waiting != "Add to the queue" && waiting.contains("request is waiting"), "said \(waiting)")
            try must(ApprovalTextRule.sendLabel(stop: false, busy: true, waiting: nil) == "Add to the queue", "the queue label")
            try must(ApprovalTextRule.sendLabel(stop: true, busy: true, waiting: "A") == "Stop the reply", "the Stop label")
            return waiting
        },
        DecodeCheck("words.full-access-window") {
            let line = ApprovalTextControl(kind: "permission", line: "Full access lets tools...", confirm: "auto", confirmSeconds: 600, previous: "base")
            let offer = try BotSamples.need(ApprovalTextOffer(control: line, arrivedAt: 1000), "offer")
            try must(offer.isLive(now: 1000, mode: "base") && offer.isLive(now: 1599, mode: "base"), "not live within 600 s")
            try must(!offer.isLive(now: 1600, mode: "base"), "live after 600 s")
            try must(!offer.isLive(now: 999, mode: "base"), "live with the clock set back")
            try must(!offer.isLive(now: 1100, mode: "auto"), "live once the mode changed")
            try must(ApprovalTextOffer(control: ApprovalTextControl(kind: "permission", line: "Permission set to Supervised."), arrivedAt: 0) == nil,
                     "an offer from a line that asked for none")
            return "600 s from arrival, only while the mode is base"
        },
    ]
}

#if DEBUG
@MainActor
extension ApprovalTextChecks {
    /// The real `ModelChatState` (on the sample desktop, which records what it was sent), driven through the rules.
    static func run() async -> [CheckOutcome] {
        await runChecks(all.map { check in (check.id, { try check.run() }) } + flows)
    }

    private static func card(_ id: String) -> PendingRequest {
        PendingRequest(id: id, kind: .approval, channel: .permission, title: "Run rm -rf build", detail: "",
                       choices: [PendingRequest.Choice(id: "once", label: "Allow once", allows: true)])
    }

    /// A chat with a running turn waiting on `cardID`, on screen from `shownAt`.
    private static func chatWaiting(on cardID: String, shownAt: TimeInterval) -> (ModelChatState, String) {
        let chatID = "check-words-" + UUID().uuidString
        let chat = ChatStore.shared.modelChat(chatID)
        ChatStore.shared.debugSetRun(chatID, RunState(turnID: "t-" + chatID, prompt: "Clean the build", request: card(cardID)))
        chat.screenChanged(open: true, visible: true, now: shownAt)
        return (chat, chatID)
    }

    private static func finish(_ chatID: String, _ chat: ModelChatState) {
        chat.screenChanged(open: false, visible: false)
        ChatStore.shared.debugSetRun(chatID, nil)
    }

    static let flows: [(String, () async throws -> String)] = [
        ("flow.hold-unbound", {
            let (chat, chatID) = chatWaiting(on: "card-A", shownAt: 100)
            defer { finish(chatID, chat) }
            SampleBackend.lastModelSend = nil
            chat.typed("continue", now: 100.3)
            chat.sendComposer()
            try expect(SampleBackend.lastModelSend == nil, "words begun within the card's first second were sent")
            try expect(chat.queue.isEmpty, "the words were queued")
            try expect(chat.composer.text == "continue", "the words left the box")
            try expect(chat.notice == ApprovalTextRule.holdLine, "said \(chat.notice ?? "nothing")")
            return "nothing sent or queued; \"\(chat.notice ?? "")\""
        }),
        ("flow.answer-bound", {
            let (chat, chatID) = chatWaiting(on: "card-A", shownAt: 100)
            defer { finish(chatID, chat) }
            SampleBackend.lastModelSend = nil
            chat.typed("y", now: 101.5)
            chat.typed("yes", now: 101.7)
            chat.sendComposer()
            try expect(await waitUntil { !chat.answeringInWords }, "the answer never came back")
            let sent = try BotSamples.need(SampleBackend.lastModelSend, "nothing was sent")
            try expect(sent.chatID == chatID && sent.text == "yes" && sent.approvalID == "card-A" && sent.origin == .typed,
                       "sent \(sent)")
            try expect(!sent.requestID.isEmpty && chat.queue.isEmpty, "no request id, or queued")
            try expect(chat.composer.text.isEmpty, "the box was not cleared after allow")
            return "POST approval_id card-A, origin typed; box cleared"
        }),
        ("flow.not-an-answer-kept", {
            let (chat, chatID) = chatWaiting(on: "card-A", shownAt: 100)
            defer { finish(chatID, chat) }
            chat.typed("what does it do?", now: 102)
            chat.sendComposer()
            try expect(await waitUntil { !chat.answeringInWords }, "the answer never came back")
            try expect(chat.composer.text == "what does it do?", "the words left the box")
            try expect(chat.notice?.hasPrefix("An approval is waiting") == true, "said \(chat.notice ?? "nothing")")
            return chat.notice ?? ""
        }),
        ("flow.card-replaced-holds", {
            let (chat, chatID) = chatWaiting(on: "card-A", shownAt: 100)
            defer { finish(chatID, chat) }
            SampleBackend.lastModelSend = nil
            chat.typed("yes", now: 102)
            // Card A was answered elsewhere and card B took its place.
            ChatStore.shared.debugSetRun(chatID, RunState(turnID: "t-" + chatID, prompt: "Clean the build", request: card("card-B")))
            chat.screenChanged(open: true, visible: true, now: 103)
            chat.sendComposer()
            try expect(SampleBackend.lastModelSend == nil, "a yes written for A went to B")
            try expect(chat.notice == ApprovalTextRule.holdLine, "said \(chat.notice ?? "nothing")")
            // Typing the answer again over the old words, once B has been seen for a second, answers B.
            chat.selectionChanged(coversAll: true)
            chat.typed("ok", now: 104.5)
            chat.sendComposer()
            try expect(await waitUntil { !chat.answeringInWords }, "the answer never came back")
            try expect(SampleBackend.lastModelSend?.approvalID == "card-B", "typed over did not answer B")
            return "held under B; typed over, answers B"
        }),
        ("flow.app-filled-unbound", {
            let (chat, chatID) = chatWaiting(on: "card-A", shownAt: 100)
            defer { finish(chatID, chat) }
            SampleBackend.lastModelSend = nil
            // A queued "continue" taken back to edit, a starter, a restored draft: all go through `fill`.
            chat.fill("continue")
            chat.typed("continue", now: 105)
            chat.sendComposer()
            try expect(SampleBackend.lastModelSend == nil && chat.queue.isEmpty, "app-filled words answered the card")
            return "queue edit and restored words never answer"
        }),
        ("flow.background-restarts", {
            let (chat, chatID) = chatWaiting(on: "card-A", shownAt: 100)
            defer { finish(chatID, chat) }
            SampleBackend.lastModelSend = nil
            chat.screenChanged(open: true, visible: false, now: 100.5)
            // Back in front ten minutes later; the person starts typing at once.
            chat.screenChanged(open: true, visible: true, now: 700)
            chat.typed("ok", now: 700.3)
            chat.sendComposer()
            try expect(SampleBackend.lastModelSend == nil, "a card seen only in the background was answered")
            try expect(chat.notice == ApprovalTextRule.holdLine, "said \(chat.notice ?? "nothing")")
            return "the second counts from the foreground"
        }),
        ("flow.voice-never-answers", {
            let (chat, chatID) = chatWaiting(on: "card-A", shownAt: 100)
            SampleBackend.lastModelSend = nil
            chat.typed("yes", now: 102)
            chat.send("yes", origin: .voice)
            try expect(SampleBackend.lastModelSend == nil, "dictated words answered a card")
            finish(chatID, chat)
            chat.fill("")
            // With no card and no turn, dictated words go as voice.
            chat.send("use sonnet", origin: .voice)
            try expect(await waitUntil { SampleBackend.lastModelSend != nil }, "nothing was sent")
            try expect(SampleBackend.lastModelSend?.origin == .voice && SampleBackend.lastModelSend?.approvalID == nil,
                       "sent \(String(describing: SampleBackend.lastModelSend))")
            return "held under a card; otherwise origin voice"
        }),
        ("M1 flow.card-out-of-view", {
            let (chat, chatID) = chatWaiting(on: "card-A", shownAt: 100)
            defer { finish(chatID, chat) }
            SampleBackend.lastModelSend = nil
            // The card arrived below the fold (scrolled up, or under the keyboard): the chat is in front, the card is not.
            chat.screenChanged(open: true, visible: ApprovalTextVisibility.canSee(
                open: true, active: true, chatCovered: false, shellCovered: false, cardInView: false), now: 100.1)
            chat.typed("continue", now: 105)
            chat.sendComposer()
            try expect(SampleBackend.lastModelSend == nil, "a card the person never saw was answered")
            chat.fill("")
            chat.screenChanged(open: true, visible: true, now: 106)
            chat.typed("yes", now: 106.4)
            try expect(chat.composer.card == nil, "bound before the card was a second in view")
            chat.fill("")
            chat.typed("yes", now: 107.1)
            try expect(chat.composer.card == "card-A", "not bound after a second in view")
            return "held while out of view; binds a second after it scrolls in"
        }),
        ("L5 flow.newer-line-ends-offer", {
            let chatID = "check-offer2-" + UUID().uuidString
            let chat = ChatStore.shared.modelChat(chatID)
            let confirm = ApprovalTextControl(kind: "permission", line: "Full access lets tools in this chat run without asking.",
                                              confirm: "auto", confirmSeconds: 600, changed: false, mode: "base", previous: "base")
            var run = RunState(turnID: "t-offer2", prompt: "set permission mode to auto", text: confirm.line, status: .done)
            run.control = confirm
            ChatStore.shared.debugSetRun(chatID, run)
            defer { ChatStore.shared.debugSetRun(chatID, nil) }
            chat.screenChanged(open: true, visible: true, now: 10)
            defer { chat.screenChanged(open: false, visible: false) }
            chat.controlArrived(confirm, now: 1000)
            let line = try BotSamples.need(chat.transcript.last, "no line")
            try expect(chat.offerIsLive(line, now: 1100), "no button at first")
            // "switch to supervised" two minutes later: the mode stays base, a newer line arrives.
            let later = ApprovalTextControl(kind: "permission", line: "Permission is already Supervised.", changed: false,
                                            mode: "base", previous: "base")
            chat.controlArrived(later, now: 1120)
            try expect(chat.offer == nil && !chat.offerIsLive(line, now: 1130), "an older line kept its button after a newer one")
            return "any newer permission or model line ends the offer"
        }),
        ("flow.offer-live-only", {
            let chatID = "check-offer-" + UUID().uuidString
            let chat = ChatStore.shared.modelChat(chatID)
            let control = ApprovalTextControl(kind: "permission", line: "Full access lets tools in this chat run without asking.",
                                              confirm: "auto", confirmSeconds: 600, changed: false, mode: "base", previous: "base")
            var run = RunState(turnID: "t-offer", prompt: "change chat permission to auto", text: control.line, status: .done)
            run.control = control
            ChatStore.shared.debugSetRun(chatID, run)
            defer { ChatStore.shared.debugSetRun(chatID, nil) }
            // Arrived while the chat was not open (another device, a reload): no button.
            chat.controlArrived(control, now: 50)
            try expect(chat.offer == nil, "an offer from a line that arrived with the chat closed")
            chat.screenChanged(open: true, visible: true, now: 60)
            defer { chat.screenChanged(open: false, visible: false) }
            chat.controlArrived(control, now: 1000)
            let line = try BotSamples.need(chat.transcript.last, "no line")
            try expect(line.control?.asksFullAccess == true, "the live line has no control")
            try expect(chat.offerIsLive(line, now: 1300), "no button within the window")
            try expect(!chat.offerIsLive(line, now: 1600), "a button after 600 s")
            chat.acceptOffer(line, now: 1700)
            try expect(chat.notice == ApprovalTextOffer.endedLine && !chat.offerAccepted, "a late press did something")
            return "live 600 s from arrival on screen; then \"\(ApprovalTextOffer.endedLine)\""
        }),
    ]
}

/// The checks page for this area: the decoders, the rules, and the real chat state.
struct ApprovalTextChecksPage: View {
    var page = 1
    var body: some View {
        ChecksPage(title: "Approval in words", page: page, run: ApprovalTextChecks.run)
    }
}

/// Pictures: a chat whose card holds a draft begun before it, and a "Switch to Full access" line, live or ended.
/// The turn is put in place after the chat's first read, because the sample desktop's first read sends a snapshot of
/// its own turns, which would end it.
struct ApprovalTextDebugChat: View {
    nonisolated enum Look { case hold, offer, ended }
    let look: Look
    @State private var chat: ModelChatState?
    @State private var chatID = "debug-words-" + UUID().uuidString

    var body: some View {
        Group {
            if let chat {
                ModelChatView(chatID: chatID, debugState: chat)
            } else {
                Color.clear.kScreen()
            }
        }
        .onAppear {
            if chat == nil { chat = ChatStore.shared.modelChat(chatID) }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            guard let chat else { return }
            switch look {
            case .hold:
                let card = PendingRequest(
                    id: "debug-card", kind: .approval, channel: .permission, title: "Run a command",
                    detail: "Delete the build folder before building again.", target: "rm -rf build",
                    choices: [PendingRequest.Choice(id: "once", label: "Allow once", allows: true),
                              PendingRequest.Choice(id: "reject", label: "Reject", allows: false)])
                var run = RunState(turnID: "debug-turn", prompt: "Clean the build and run the tests", request: card)
                run.text = "I'll clear the old build first."
                run.steps = [StepLine(id: "s1", text: "Read the build script", done: true)]
                ChatStore.shared.debugSetRun(chatID, run)
                chat.screenChanged(open: true, visible: true)
                // A "continue" begun before the card came (the app filled it, as a queue edit does): Send holds it.
                chat.fill("continue")
                try? await Task.sleep(for: .seconds(1.5))
                chat.sendComposer()
            case .offer, .ended:
                let control = ApprovalTextControl(
                    kind: "permission",
                    line: "Full access lets tools in this chat run without asking. To switch, confirm with Switch to Full access, or pick it in the permission control.",
                    confirm: "auto", confirmSeconds: 600, changed: false, mode: "base", previous: "base")
                var run = RunState(turnID: "debug-offer", prompt: "change chat permission to auto", text: control.line, status: .done)
                run.control = control
                ChatStore.shared.debugSetRun(chatID, run)
                if look == .offer { chat.controlArrived(control) }
            }
        }
    }
}
#endif
