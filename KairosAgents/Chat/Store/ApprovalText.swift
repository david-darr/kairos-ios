import Foundation

// Answering an approval card in words, and changing a chat's permission or model in words
// (jarvis-app specs/phone-api.md, "Header changes typed in words", steps 1 to 5).
//
// The desktop reads a plain message such as "yes", "use sonnet" or "change chat permission to auto" before any model.
// While a turn runs and an approval card waits, "yes" or "no" answers that card, but only when the send names it
// (`approval_id`). The phone must name the card that was on screen when the person began the draft, never the one on
// screen when Send is pressed: a "continue" begun before a card appeared, or a "yes" written for card A after card B
// replaced it, would otherwise approve a card nobody read. Everything here is plain values, so the checks page can
// run it without a desktop.

/// How the words came. The desktop reads `typed` words as commands; `voice` words (dictated and sent without the
/// person reading them) can lower the permission or change the model, but never raise it or answer an approval.
nonisolated enum ApprovalTextOrigin: String, Hashable, Sendable {
    case typed
    case voice
}

/// Seconds on a clock that keeps going while the phone sleeps and that no change of the phone's date can move.
/// Used for the one-second rule and the ten-minute Full access offer.
nonisolated enum ApprovalTextClock {
    private static let origin = ContinuousClock.now

    static func now() -> TimeInterval {
        let elapsed = origin.duration(to: ContinuousClock.now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }
}

/// Which approval card the person can see, and since when (step 1).
/// The second counts from when the card is on screen with the app in the foreground: a card that arrived in the
/// background, or under a sheet, starts its second again when the person can see it.
nonisolated struct ApprovalTextCardClock: Hashable, Sendable {
    /// The card on screen now, and the moment it became visible.
    private(set) var shownID: String?
    private(set) var shownSince: TimeInterval = 0

    static let minimumSeconds: TimeInterval = 1

    /// The chat's card and whether the person can see it now (app active, this chat on screen, nothing over it).
    mutating func update(card: String?, visible: Bool, now: TimeInterval) {
        guard visible, let card else {
            shownID = nil
            return
        }
        if shownID != card {
            shownID = card
            shownSince = now
        }
    }

    /// The card a draft begun now may answer: on screen for at least a second. A clock that went backwards
    /// gives a negative time, so nothing binds.
    func eligible(now: TimeInterval) -> String? {
        guard let shownID else { return nil }
        return now - shownSince >= ApprovalTextCardClock.minimumSeconds ? shownID : nil
    }
}

/// The composer's words, and the card the draft was begun under (step 1 and 2).
nonisolated struct ApprovalTextDraft: Hashable, Sendable {
    private(set) var text = ""
    /// The card this draft may answer, recorded when the draft began. nil: it can answer no card.
    private(set) var card: String?
    /// The person selected all of these words (the box's selection covered the whole text). The next change the
    /// person makes to exactly these words, if it keeps none of them, replaces the whole draft.
    private(set) var wholeSelection: String?
    /// Goes up each time the app fills or clears the box, so the screen drops its stored selection.
    private(set) var fills = 0

    /// The person changed the box (typing, the keyboard's own dictation, paste, autocorrect).
    /// A draft begins when an empty box gets words, or when the person selected all of the old words and typed or
    /// pasted over them; it is bound to the card that has been visible for a second at that moment, or to none.
    /// A whole-text change the person did not select for (a dictation revising itself, an IME commit, an undo) is
    /// an edit of the same draft and keeps its record.
    mutating func typed(_ new: String, eligible: String?) {
        guard new != text else { return }
        let old = text
        let selectedAll = wholeSelection == old && !old.isEmpty
        text = new
        wholeSelection = nil
        if new.isEmpty {
            card = nil
        } else if old.isEmpty || (selectedAll && !new.contains(old)) {
            card = eligible
        }
        // Any other edit keeps the draft's record as it was.
    }

    /// The box's selection changed. `coversAll`: it runs from the first character to the last of non-empty text.
    mutating func selected(coversAll: Bool) {
        if coversAll, !text.isEmpty {
            wholeSelection = text
        } else if wholeSelection == text {
            // The person moved the caret (or narrowed the selection) before changing anything.
            wholeSelection = nil
        }
    }

    /// The app put words in the box itself: a queued message taken back, a failed send brought back, a starter,
    /// the app's own dictation. Such words never answer a card.
    mutating func filled(_ new: String) {
        text = new
        card = nil
        wholeSelection = nil
        fills &+= 1
    }

    mutating func clear() { filled("") }
}

/// What Send does while a turn runs (step 2).
nonisolated enum ApprovalTextDecision: Hashable, Sendable {
    /// No approval card waits: send, or queue behind the running reply, as always.
    case ordinary
    /// Answer the card in words now: POST /api/chat/live with this `approval_id`.
    case answer(approvalID: String)
    /// Send nothing and queue nothing: keep the words and say why.
    case hold
}

nonisolated enum ApprovalTextRule {
    static let holdLine = "A request is waiting. Answer it with the buttons, or type your answer again."

    /// `waiting` is the approval card the chat shows now (an approval on the desktop's permission channel), nil when
    /// none. `draft` is the composer's record, used only when `text` is the composer's own words. The card id sent is
    /// always the one recorded when the draft began, never `waiting` itself.
    static func decide(text: String, draft: ApprovalTextDraft, waiting: String?, hasFiles: Bool,
                       origin: ApprovalTextOrigin) -> ApprovalTextDecision {
        guard let waiting else { return .ordinary }
        let fromComposer = draft.text.trimmingCharacters(in: .whitespacesAndNewlines) == text
        guard origin == .typed, fromComposer, !hasFiles, let bound = draft.card, bound == waiting else { return .hold }
        return .answer(approvalID: bound)
    }

    /// Whether a card is one the desktop lets the person answer in words: an approval on the permission channel.
    static func answerable(_ request: PendingRequest?) -> String? {
        guard let request, request.kind == .approval, request.channel == .permission else { return nil }
        return request.id
    }

    /// What the phone does with the desktop's answer to a send that named a card (step 3).
    static func reply(to answer: ApprovalTextAnswer) -> ApprovalTextReply {
        // Any answer with a turn id was sent: the turn had ended, so the words went as an ordinary message, or a
        // permission or model command was applied and its line arrives on the live stream.
        if answer.turnID != nil { return .sent }
        // An answer with neither (a partial body, a proxy, a newer desktop) did nothing we can see: keep the words.
        guard let control = answer.control else { return .kept(unclearLine) }
        if control.kind == "approval", control.outcome == "allow" || control.outcome == "deny" { return .answered }
        return .kept(control.line.isEmpty ? unclearLine : control.line)
    }

    static let unclearLine = "That was not sent. Answer the request with its buttons."

    /// L3: while words are held under a card, Stop stays reachable beside Send (the box is not empty, so the round
    /// button stays Send). `stop` is the round button showing Stop; `stopBeside` an extra Stop next to Send.
    /// What the round button says to VoiceOver. While a card waits, a press may answer it or keep the words,
    /// never queue them.
    static func sendLabel(stop: Bool, busy: Bool, waiting: String?) -> String {
        if stop { return "Stop the reply" }
        if waiting != nil { return "Send. A request is waiting: your words answer it, or stay in the box" }
        return busy ? "Add to the queue" : "Send"
    }

    static func buttons(running: Bool, hasDraft: Bool, waiting: String?) -> (stop: Bool, stopBeside: Bool) {
        (stop: running && !hasDraft, stopBeside: running && hasDraft && waiting != nil)
    }
}

/// Whether the person can see the waiting card now (step 1, R2-L1): the app in front, the chat on screen, nothing
/// over it (the chat's own sheets, or the app's: Search or You, Jump to, a call, notification settings, the
/// notification ask), and the card itself in the visible part of the conversation (not scrolled away or under the
/// keyboard).
nonisolated enum ApprovalTextVisibility {
    /// `tabShown`: the chat's own tab is the one selected (other tabs stay alive, hidden, under it).
    static func canSee(open: Bool, active: Bool, chatCovered: Bool, shellCovered: Bool, cardInView: Bool,
                       tabShown: Bool = true) -> Bool {
        open && active && tabShown && !chatCovered && !shellCovered && cardInView
    }

    /// The card counts as in view when its top band (its title and the start of what it asks) is wholly on screen
    /// above the keyboard and composer. A card taller than the space left with the keyboard up still counts; a card
    /// below the fold or scrolled away does not.
    static let anchorHeight: Double = 44
    static let anchorThreshold: Double = 1

    /// The same rule in numbers, for the checks: the anchor band [cardTop, cardTop + anchorHeight] inside the
    /// visible part of the conversation.
    static func anchorInView(cardTop: Double, viewportTop: Double, viewportBottom: Double) -> Bool {
        cardTop >= viewportTop && cardTop + anchorHeight <= viewportBottom
    }
}

/// The composer's selection: whether it covers exactly all of the words now in the box.
nonisolated enum ApprovalTextSelection {
    /// An exact match only. A range measured against other words (stale, or set before the new words land) never
    /// matches, and comparing indices never reads the text, so a range out of bounds cannot trap.
    static func isWhole(_ range: Range<String.Index>, of text: String) -> Bool {
        !text.isEmpty && range.lowerBound == text.startIndex && range.upperBound == text.endIndex
    }
}

/// The desktop's `text_control`: what a typed command did (services/chat_text_controls.py).
nonisolated struct ApprovalTextControl: Hashable, Sendable {
    /// "approval", "permission" or "model".
    var kind: String
    /// An approval's outcome: "allow", "deny", "not_an_answer", "stale", "gone" or "ambiguous".
    var outcome: String?
    var line: String
    /// A stale answer: the id of the card that waits now.
    var waitingID: String?
    /// "auto" on a request to raise to Full access, which only the person's button may confirm.
    var confirm: String?
    var confirmSeconds: Double?
    var changed: Bool?
    var mode: String?
    var previous: String?

    init(kind: String, outcome: String? = nil, line: String, waitingID: String? = nil, confirm: String? = nil,
         confirmSeconds: Double? = nil, changed: Bool? = nil, mode: String? = nil, previous: String? = nil) {
        self.kind = kind
        self.outcome = outcome
        self.line = line
        self.waitingID = waitingID
        self.confirm = confirm
        self.confirmSeconds = confirmSeconds
        self.changed = changed
        self.mode = mode
        self.previous = previous
    }

    init?(_ dto: ChatTextControlDTO?) {
        guard let dto else { return nil }
        self.init(kind: dto.kind ?? "", outcome: dto.outcome, line: dto.line ?? "", waitingID: dto.waitingId,
                  confirm: dto.confirm, confirmSeconds: dto.confirmSeconds, changed: dto.changed, mode: dto.mode,
                  previous: dto.previous)
    }

    /// A saved message's `text_control`. The typed command's own message carries `true`, which is not a control.
    init?(json: JSONValue?) {
        guard let json, json.object != nil else { return nil }
        self.init(kind: json["kind"]?.string ?? "", outcome: json["outcome"]?.string, line: json["line"]?.string ?? "",
                  waitingID: json["waiting_id"]?.string, confirm: json["confirm"]?.string,
                  confirmSeconds: json["confirm_seconds"]?.double, changed: json["changed"]?.bool,
                  mode: json["mode"]?.string, previous: json["previous"]?.string)
    }

    /// The line asks the person to confirm Full access with a button.
    var asksFullAccess: Bool { confirm == "auto" }
}

/// The answer to POST /api/chat/live: a turn, a `text_control`, or both.
nonisolated struct ApprovalTextAnswer: Hashable, Sendable {
    var turnID: String?
    var control: ApprovalTextControl?
}

nonisolated enum ApprovalTextReply: Hashable, Sendable {
    /// Sent as a message, or a command was applied: clear the box, no error.
    case sent
    /// The card was answered (allowed or denied): clear the box; the card leaves with the live stream.
    case answered
    /// Nothing was run: keep the words and show this line.
    case kept(String)
}

/// The "Switch to Full access" offer on a line that asked for it (step 5). It is made only from a line that arrived on
/// the live stream while the chat was open, and lasts `seconds` from when it arrived on this phone.
nonisolated struct ApprovalTextOffer: Hashable, Sendable {
    var line: String
    /// The permission mode the chat had when the line was written ("base").
    var previous: String
    var arrivedAt: TimeInterval
    var seconds: TimeInterval

    static let defaultSeconds: TimeInterval = 600
    static let endedLine = "Offer ended. Use the permission control."

    init?(control: ApprovalTextControl, arrivedAt: TimeInterval) {
        guard control.asksFullAccess else { return nil }
        line = control.line
        previous = control.previous ?? "base"
        self.arrivedAt = arrivedAt
        let offered = control.confirmSeconds ?? ApprovalTextOffer.defaultSeconds
        seconds = offered > 0 ? offered : ApprovalTextOffer.defaultSeconds
    }

    /// Live while its time lasts and the chat's mode is still the one the line was written under.
    func isLive(now: TimeInterval, mode: String) -> Bool {
        let age = now - arrivedAt
        return age >= 0 && age < seconds && mode == previous
    }

    /// Seconds left, for the view to know when to redraw.
    func remaining(now: TimeInterval) -> TimeInterval { max(0, seconds - (now - arrivedAt)) }
}
