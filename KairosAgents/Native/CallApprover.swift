import Foundation
import Observation

// Answering an approval by voice on a call (the desktop's feature voice_approval, core/voice_approval.py).
//
// The desktop decides, always. The phone asks it to read a waiting request back, says that aloud, listens, and sends
// what was heard with how sure the recogniser was. It never turns words into an answer itself. What the phone does
// decide is only where words go: words that were meant as the answer are kept from the bot, anything else goes on to it.
//
// The phone must not hear itself read the phrase out. While it reads, and for a moment after, the microphone is off
// altogether (`deaf`), and words that began over any other voice of the call, or right after it, are never sent as an
// answer (`Spoken.own`).

/// Whether words were meant as the answer to an open read-back. Only used to keep them from the bot.
nonisolated enum CallAnswerWords {
    /// The desktop reads more words than this as conversation (voice_approval.py: MAX_WORDS).
    static let most = 8

    private static let short: Set<String> = ["yes", "yeah", "yep", "yup", "ok", "okay", "sure", "go", "ahead", "approve", "approved", "allow", "confirm",
        "confirmed", "no", "nope", "not", "don't", "dont", "cancel", "reject", "decline", "deny", "stop", "never", "please", "thanks", "thank", "you",
        "it", "that", "this", "i", "do", "say", "said"]

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) && $0 != "'" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }.filter { !$0.isEmpty }
    }

    /// - Parameter asked: the call has just asked the person something else, so only words from the phrase itself count.
    static func meant(_ text: String, phrase: String, asked: Bool = false) -> Bool {
        let said = words(text), key = words(phrase)
        guard !said.isEmpty, !key.isEmpty else { return false }
        if said.count >= key.count, (0...(said.count - key.count)).contains(where: { Array(said[$0..<($0 + key.count)]) == key }) { return true }
        guard said.count <= most else { return false }
        // The colour or the number was made for this one request; "confirm" alone is an ordinary word.
        if !Set(said).isDisjoint(with: key.filter { $0 != "confirm" }) { return true }
        return !asked && said.allSatisfy(short.contains)
    }
}

@Observable
final class CallApprover {
    /// The desktop's two routes for this call.
    struct Desk {
        var offer: (_ requestID: String) async throws -> CallOfferDTO
        var hear: (_ heard: CallHeard) async throws -> CallHearDTO
    }

    /// What the approver needs of the call.
    struct Call {
        /// Say this in the call's own voice, then call `readingEnded`.
        var read: (String) -> Void
        var stopReading: () -> Void
        /// The microphone may have to open or close, and a waiting turn may go.
        var changed: () -> Void
    }

    enum Stage: Equatable {
        case idle
        /// Asking the desktop for the read-back.
        case asking
        /// The read-back is here and waits for the call to go quiet.
        case ready
        case reading
        /// Read out; the microphone stays off until the last of it has left the room.
        case settling
        case listening
        /// The desktop has the words.
        case checking
    }

    struct Note: Equatable {
        enum Kind { case plain, approved, declined }
        var text: String
        var kind: Kind = .plain
        /// No answer by voice is possible for this request any more.
        var final = false
    }

    /// Where one utterance stood when it ended.
    struct Spoken: Equatable, Sendable {
        let offer: Int
        let phrase: String
        /// It began while the call was speaking, or too soon after: it may be the call's own voice.
        let own: Bool
        /// The call had just asked something else: a plain "no" answers that, and must not decline the request.
        var asked = false
    }

    enum Verdict { case answer, other }

    /// How long after its own voice the phone listens again.
    static let quiet = 0.6
    /// How long an offer lasts (voice_approval.py: OFFER_SECONDS). Counted here from when it came, so the two clocks need
    /// not agree; the desktop has the last word anyway.
    static let lasts = 120.0
    /// How often one request is read out before it is left to the buttons.
    static let tries = 3

    /// The approval waiting in this call's conversation. The call screen shows its card.
    private(set) var request: PendingRequest?
    private(set) var stage: Stage = .idle
    private(set) var phrase: String?
    private(set) var note: Note?
    /// How the request before this one was answered, for a few seconds.
    private(set) var last: Note?
    /// Words can be heard: not muted, not on hold, and the recogniser is there.
    private(set) var canHear = false

    @ObservationIgnored private var desk: Desk?
    @ObservationIgnored private var ear: CallListening?
    @ObservationIgnored private var call: Call?
    /// Goes up whenever an offer is over, so anything still on its way for it is dropped.
    @ObservationIgnored private var offer = 0
    @ObservationIgnored private var expires = Date.distantFuture
    @ObservationIgnored private var reading = ""
    @ObservationIgnored private var hearFrom = Date.distantPast
    @ObservationIgnored private var listeningSince = Date.distantPast
    @ObservationIgnored private var lastUntil = Date.distantPast
    @ObservationIgnored private var tried: [String: Int] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?

    init() {}

    /// The microphone is off: the phone is reading an approval out, or only just did.
    var deaf: Bool { stage == .reading || stage == .settling }

    /// Someone is about to answer, so finished work waits a little before the call speaks of it.
    func expectsAnswer(_ now: Date = Date()) -> Bool {
        deaf || stage == .checking || (stage == .listening && canHear && now.timeIntervalSince(listeningSince) < 12)
    }

    func open(desk: Desk, ear: CallListening, call: Call) {
        close()
        self.desk = desk
        self.ear = ear
        self.call = call
    }

    func close() {
        endOffer()
        desk = nil; ear = nil; call = nil
        request = nil; note = nil; last = nil; canHear = false; tried = [:]
    }

    /// A request read out is that request as it was: another title, detail or target needs a read-back of its own.
    private static func key(_ request: PendingRequest) -> String {
        [request.voiceID ?? request.id, request.title, request.detail, request.target ?? ""].joined(separator: "\u{1}")
    }

    // MARK: The call's clock

    /// Several times a second during a call: what waits, whether words can be heard, whether nobody is talking.
    func tick(request next: PendingRequest?, canHear hears: Bool, floorFree: Bool, now: Date = Date()) {
        guard desk != nil else { return }
        if next.map(Self.key) != request.map(Self.key) {
            endOffer()
            // "Approved." outlives its card by a moment; anything else said about the last request goes with it.
            if let note, note.kind != .plain { last = note; lastUntil = now.addingTimeInterval(5) }
            note = nil
            request = next
        } else if request != next {
            request = next
        }
        if canHear != hears { canHear = hears }
        if last != nil, now >= lastUntil { last = nil }

        switch stage {
        case .asking, .ready, .reading, .settling:
            // Muted or on hold before the listening began: this read-back is over, and it starts afresh afterwards.
            if !hears { endOffer(); return }
        default:
            break
        }
        switch stage {
        case .idle:
            if hears, floorFree { begin() }
        case .ready:
            if floorFree { read() }
        case .settling:
            guard now >= hearFrom else { return }
            stage = .listening
            listeningSince = now
            call?.changed()
        case .listening:
            if now >= expires { finish(Self.words(for: "expired", phrase: "")) }
        case .asking, .reading, .checking:
            break
        }
    }

    private func begin() {
        guard let request, let id = request.voiceID, let desk, note?.final != true else { return }
        let key = Self.key(request)
        guard tried[key, default: 0] < Self.tries else { return }
        tried[key, default: 0] += 1
        stage = .asking
        note = nil
        let mine = offer
        task = Task {
            do {
                let made = try await desk.offer(id)
                guard self.offer == mine, self.stage == .asking else { return }
                guard let phrase = made.phrase, !phrase.isEmpty, let say = made.say ?? made.readback, !say.isEmpty else {
                    self.finish(Note(text: "This one cannot be answered by voice. Use the buttons.", final: true))
                    return
                }
                self.phrase = phrase
                self.reading = say
                self.expires = Date().addingTimeInterval(Self.lasts)
                self.stage = .ready
            } catch {
                guard self.offer == mine, self.stage == .asking else { return }
                self.finish(Self.refusal(error))
            }
        }
    }

    private func read() {
        stage = .reading
        call?.read(reading)
    }

    /// The read-back is over. `whole`: every word of it was heard; a phrase nobody heard the reason for is not offered.
    func readingEnded(whole: Bool, now: Date = Date()) {
        guard stage == .reading else { return }
        guard whole else {
            finish(Note(text: "It could not be read out. Use the buttons.", final: true))
            return
        }
        hearFrom = now.addingTimeInterval(Self.quiet)
        stage = .settling
    }

    // MARK: Words

    /// Where an utterance that just ended stands. nil: no approval is being answered.
    /// - Parameters:
    ///   - from: the first sound kept of it. nil when its beginning was never seen.
    ///   - over: it began over the call's own voice.
    ///   - voiceEnded: when the call last stopped speaking.
    ///   - asked: the last thing it said was a question.
    func spoken(from: Date?, over: Bool, voiceEnded: Date?, asked: Bool = false) -> Spoken? {
        guard let phrase, stage == .listening || stage == .checking || deaf else { return nil }
        let own = over || deaf || from.map { from in voiceEnded.map { from < $0.addingTimeInterval(Self.quiet) } ?? false } ?? true
        return Spoken(offer: offer, phrase: phrase, own: own, asked: asked)
    }

    /// Hear one utterance and let the desktop decide. `.other`: it was not an answer, so it goes on as usual.
    func hear(_ wav: Data, _ spoken: Spoken) async -> Verdict {
        guard let ear, let desk, offer == spoken.offer, stage == .listening, canHear, !spoken.own else { return .other }
        stage = .checking
        let heard = await ear.hear(wav)
        guard let heard, !heard.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            listenAgain(spoken)
            return .other
        }
        let meant = CallAnswerWords.meant(heard.text, phrase: spoken.phrase, asked: spoken.asked)
        if spoken.asked, !meant {
            listenAgain(spoken)
            return .other
        }
        // Tapped, muted or gone while it was being recognised: nothing is sent.
        guard offer == spoken.offer, stage == .checking, canHear else {
            listenAgain(spoken)
            return meant ? .answer : .other
        }
        let result: String
        do {
            result = try await desk.hear(heard).result ?? ""
        } catch {
            // The desktop may have taken the answer all the same, so nothing is said about how it went.
            if offer == spoken.offer { finish(Note(text: "Your desktop did not answer. Check the request, or use the buttons.", final: true)) }
            return meant ? .answer : .other
        }
        let settled = result == "approved" || result == "declined"
        // A tap got there first: what the desktop says about the words no longer matters.
        guard offer == spoken.offer else { return meant || settled ? .answer : .other }
        switch result {
        case "unclear", "not_confirmed":
            stage = .listening
            if meant { note = Self.words(for: result, phrase: spoken.phrase) }
        default:
            finish(Self.words(for: result, phrase: spoken.phrase))
        }
        return meant || settled ? .answer : .other
    }

    private func listenAgain(_ spoken: Spoken) {
        if offer == spoken.offer, stage == .checking { stage = .listening }
    }

    /// Words that were not sent as an answer, now written out by the desktop. True: they were meant as one, so they
    /// stay out of the conversation.
    func keeps(_ text: String, _ spoken: Spoken) -> Bool {
        guard CallAnswerWords.meant(text, phrase: spoken.phrase, asked: spoken.asked) else { return false }
        if offer == spoken.offer, stage == .listening, canHear { note = Self.words(for: "unclear", phrase: spoken.phrase) }
        return true
    }

    // MARK: Ending

    /// The person answered on the card: that is the answer, and the voice offer is over.
    func tapped() {
        guard let request else { return }
        tried[Self.key(request)] = Self.tries
        note = nil
        endOffer()
    }

    private func finish(_ note: Note) {
        self.note = note
        if let request, note.final { tried[Self.key(request)] = Self.tries }
        endOffer()
    }

    private func endOffer() {
        offer += 1
        task?.cancel()
        task = nil
        phrase = nil
        reading = ""
        let was = stage
        stage = .idle
        if was == .reading { call?.stopReading() }
        if was != .idle { call?.changed() }
    }

    /// Each answer of the desktop in plain words.
    static func words(for result: String, phrase: String) -> Note {
        switch result {
        case "approved": return Note(text: "Approved.", kind: .approved, final: true)
        case "declined": return Note(text: "Declined.", kind: .declined, final: true)
        case "unclear": return Note(text: "Didn’t catch that. Say it again, or use the buttons.")
        case "not_confirmed": return Note(text: "Not confirmed. Say “\(phrase)”, or use the buttons.")
        case "expired": return Note(text: "The time to answer by voice is up. Use the buttons.", final: true)
        case "changed": return Note(text: "The request changed, so your words did not count. Use the buttons.", final: true)
        case "not_paired": return Note(text: "This \(Device.noun) cannot approve by voice. Use the buttons.", final: true)
        default: return Note(text: "That did not count. Use the buttons.", final: true)
        }
    }

    /// The desktop would not offer it: 409 says why, in words meant for the person.
    static func refusal(_ error: Error) -> Note {
        if case APIError.server(status: 409, let detail) = error, !detail.isEmpty { return Note(text: detail, final: true) }
        return Note(text: "Not available by voice right now. Use the buttons.", final: true)
    }

    // MARK: The card

    /// What the card says about answering by voice. nil: only its buttons.
    var cardVoice: RequestVoice? {
        guard request != nil else { return nil }
        let open = canHear ? phrase : nil
        let note = canHear || note?.final == true ? note : nil
        guard open != nil || note != nil else { return nil }
        var status: String?
        if open != nil {
            switch stage {
            case .reading, .ready, .settling: status = "Reading it to you"
            case .listening: status = "Listening. Say “no” to decline."
            case .checking: status = "Checking what you said"
            case .idle, .asking: break
            }
        }
        return RequestVoice(phrase: open, status: note == nil ? status : nil, note: note?.text,
                            listening: open != nil && stage == .listening, settled: note?.kind == .approved ? true : note?.kind == .declined ? false : nil)
    }
}
