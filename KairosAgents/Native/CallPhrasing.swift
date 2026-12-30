import Foundation

// How a call says a reply. A desktop that phrases replies (its feature voice_natural) sends what to say piece by piece,
// each with a pace, next to the written words; any other desktop sends only the words, which the phone cuts into
// sentences itself. The pauses are inside the audio the desktop makes for each piece, so playing the pieces in order
// is all the phone does. The desktop's own call screen is the reference (agentCall.js: consume).

/// One piece of a reply, phrased by the desktop: said as it is, never cut again.
nonisolated struct CallPiece: Equatable, Sendable {
    /// The slowest and fastest pace the desktop's voice takes (call_routes.py: Speak.pace).
    static let paces = 0.75...1.3

    var text: String
    var pace: Double?
    /// "There's more in the chat. Want the rest?": said, but not a part of the reply.
    var offer = false

    init(text: String, pace: Double? = nil, offer: Bool = false) {
        self.text = text
        self.pace = pace.map { min(Self.paces.upperBound, max(Self.paces.lowerBound, $0)) }
        self.offer = offer
    }
}

/// A reply as it streams in: what is written, and what is to be said.
nonisolated struct CallReply {
    enum Said: Equatable {
        /// Written words for the phone to cut into sentences.
        case words(String)
        case piece(CallPiece)
    }

    private(set) var text = ""
    private(set) var pieces: [CallPiece] = []

    /// What this line of the stream adds to what is said. nil: nothing (planned words are only read).
    mutating func take(_ event: CallLineDTO) -> Said? {
        switch event.type {
        case "text":
            let delta = event.delta ?? ""
            if text.count < 120_000 { text += delta }
            return event.planned == true || delta.isEmpty ? nil : .words(delta)
        case "speech":
            guard let words = event.text, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let piece = CallPiece(text: words, pace: event.pace, offer: event.offer == true)
            if pieces.count < 200 { pieces.append(piece) }
            return .piece(piece)
        default:
            return nil
        }
    }

    /// What is still to be said of a reply that was held back after `heard`: from the first sentence after those on. A
    /// sentence that is not found in it (another desktop's cleaning) stops the search, so nothing is ever left out.
    func rest(after heard: [String]) -> (text: String, pieces: [CallPiece]) {
        if !pieces.isEmpty {
            var from = 0
            for words in heard {
                guard from < pieces.count, pieces[from].text.trimmingCharacters(in: .whitespacesAndNewlines) == words else { break }
                from += 1
            }
            return (text, Array(pieces[from...]))
        }
        var from = text.startIndex
        for words in heard {
            guard let found = text.range(of: words, range: from..<text.endIndex) else { break }
            from = found.upperBound
        }
        return (String(text[from...]), [])
    }

    /// The body of POST .../turn. A desktop is asked for pieces only when it has them and its own voice speaks: the
    /// phone's voice takes no pace and no pauses, so it goes on as before.
    static func turnBody(_ text: String, typed: Bool, pieces: Bool, requestID: String = UUID().uuidString, open: CallOpenTurn? = nil) -> [String: Any] {
        var body: [String: Any] = ["text": text, "request_id": requestID]
        if typed { body["typed"] = true }
        if pieces { body["speech_plan"] = true }
        if let open {
            if open.early { body["leftover"] = true } else { body["open"] = Backchannel.saysAll(text) ? "yes" : "waits" }
        }
        return body
    }
}

/// One stretch of speech in the queue: a sentence the phone cut, or a piece the desktop phrased.
nonisolated struct CallSentence {
    let index: Int
    /// As the desktop wrote it: what is reported back as heard.
    let raw: String
    /// What the voice is given.
    let text: String
    /// What the captions show.
    let caption: String
    var pace: Double?
    var offer = false
    var started = false
    var done = false
    var began = false
    var held: [(Data, Double)] = []
    /// How long its sound is, as far as it has arrived.
    var seconds = 0.0

    /// A sentence the phone cut. nil when nothing in it can be said.
    init?(index: Int, sentence raw: String) {
        let clean = CallSession.clip(SpokenText.clean(raw), 1600)
        guard !clean.isEmpty else { return nil }
        self.index = index
        self.raw = raw
        text = clean
        caption = clean
    }

    /// A piece the desktop phrased: its words go to the voice untouched, and the caption drops stage directions.
    init?(index: Int, piece: CallPiece) {
        let words = piece.text.trimmingCharacters(in: .whitespacesAndNewlines), shown = SpokenText.plain(words)
        guard !shown.isEmpty else { return nil }
        self.index = index
        raw = words
        text = CallSession.clip(words, 1600)
        caption = shown
        pace = piece.pace
        offer = piece.offer
    }

    /// The body of POST /api/agent-calls/speak.
    func speakBody(model: String, voice: String) -> [String: Any] {
        var body: [String: Any] = ["text": text, "model": model, "voice": voice]
        if let pace { body["pace"] = pace }
        return body
    }

    /// What the desktop keeps of a reply the person talked over: everything that began, except the offer of the rest.
    static func heard(_ sentences: [CallSentence]) -> [String] {
        sentences.filter { $0.began && !$0.offer }.map(\.raw)
    }
}

/// Captions show whole words, and never more than fits: a long sentence is cut at its commas or between words, and its
/// parts follow one another with the voice.
nonisolated enum CallCaption {
    /// Fits four lines of the largest of the three text sizes, and the line under Kip's table.
    static let limit = 110

    static func parts(_ text: String, limit: Int = CallCaption.limit) -> [String] {
        var parts: [String] = [], part = ""
        func close() { if !part.isEmpty { parts.append(part); part = "" } }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init), whole = words.joined(separator: " ")
        if whole.count <= limit { return whole.isEmpty ? [] : [whole] }
        for word in words {
            if !part.isEmpty, part.count + 1 + word.count > limit { close() }
            // A single word longer than a part (an address) stands alone; the screen shortens it.
            part += part.isEmpty ? word : " " + word
            // A natural end late in the part is a better place than the middle of a phrase.
            if part.count > limit * 6 / 10, let last = word.last, ".!?;:,".contains(last) { close() }
        }
        close()
        // A last word on its own would only flash by.
        if parts.count > 1, let last = parts.last, last.count < 12, parts[parts.count - 2].count + 1 + last.count <= limit + 12 {
            parts.removeLast()
            parts[parts.count - 1] += " " + last
        }
        return parts
    }

    /// How long part `at - 1` stays: its share of the sentence's sound, or what its letters usually take (15 a second).
    static func seconds(_ parts: [String], until at: Int, sound: Double?, pace: Double?) -> Double {
        let letters = Double(parts[at - 1].count), all = Double(max(1, parts.reduce(0) { $0 + $1.count }))
        if let sound, sound > 0 { return sound * letters / all }
        return letters / (15 * (pace ?? 1))
    }
}

/// How long the steps between the end of the person's speech and the first sound of the answer took. No words, no chat, no
/// name: seconds only, kept while the app runs, so "slow" can be told apart into phone, network and desktop.
nonisolated struct CallTimes: Equatable, Sendable {
    struct Turn: Equatable, Sendable {
        /// The last sound of the person's voice.
        var spoken: Date?
        /// The phone took it for the end.
        var decided: Date?
        /// Their words came back from the desktop.
        var words: Date?
        /// The first words of the answer.
        var first: Date?
    }

    struct Answer: Equatable, Sendable {
        var pause: Double, words: Double, thinking: Double, voice: Double
        var all: Double { pause + words + thinking + voice }
    }

    private(set) var answers: [Answer] = []

    /// The answer can be heard now. True: it was the first sound of a turn that was spoken, and is counted.
    mutating func heard(_ turn: Turn, now: Date = Date()) -> Bool {
        guard let spoken = turn.spoken, let decided = turn.decided, let words = turn.words, let first = turn.first else { return false }
        answers.append(Answer(pause: decided.timeIntervalSince(spoken), words: words.timeIntervalSince(decided),
                              thinking: first.timeIntervalSince(words), voice: now.timeIntervalSince(first)))
        if answers.count > 50 { answers.removeFirst() }
        return true
    }

    var middle: Double? {
        guard !answers.isEmpty else { return nil }
        return answers.map(\.all).sorted()[answers.count / 2]
    }

    /// "Last answer after 2.4 s: 0.7 pause, 0.5 your words, 0.9 thinking, 0.3 voice. Middle of 6: 2.6 s, slowest 4.1 s."
    var line: String? {
        guard let last = answers.last, let middle, let slowest = answers.map(\.all).max() else { return nil }
        func say(_ value: Double) -> String { String(format: "%.1f", max(0, value)) }
        let now = "Last answer after \(say(last.all)) s: \(say(last.pause)) pause, \(say(last.words)) your words, \(say(last.thinking)) thinking, \(say(last.voice)) voice."
        return answers.count < 2 ? now : now + " Middle of \(answers.count): \(say(middle)) s, slowest \(say(slowest)) s."
    }
}

/// The work a call has started, by name, from the moment it starts until it is done.
nonisolated struct CallWork: Equatable, Sendable {
    private var titles: [String: String] = [:]
    private var order: [String] = []

    /// The call's own answer says it started, before the call's record is read again.
    mutating func started(_ job: JSONValue?) {
        guard let id = (job?["task_id"] ?? job?["taskId"])?.string else { return }
        keep(id, job?["title"]?.string)
    }

    mutating func read(_ jobs: [CallJobDTO]) {
        for job in jobs {
            if ["ready", "running", "backlog"].contains(job.status ?? "") { keep(job.taskId, job.title) } else { finished(job.taskId) }
        }
    }

    mutating func finished(_ id: String) {
        titles[id] = nil
        order.removeAll { $0 == id }
    }

    private mutating func keep(_ id: String, _ title: String?) {
        if titles[id] == nil { order.append(id) }
        titles[id] = title ?? ""
    }

    var isRunning: Bool { !order.isEmpty }
    /// The newest one's name. nil: nothing runs, or it has none.
    var title: String? { order.last.flatMap { titles[$0] }.flatMap { $0.isEmpty ? nil : $0 } }

    /// "Working · Order brake pads", or "Thinking…" while only the answer is on its way. For the one-line views.
    static func words(_ doing: String?, running: Bool) -> String {
        if let doing, !doing.isEmpty { return "Working · " + doing }
        return running ? "Working…" : "Thinking…"
    }
}
