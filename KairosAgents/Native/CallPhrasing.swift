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

    /// The body of POST .../turn. A desktop is asked for pieces only when it has them and its own voice speaks: the
    /// phone's voice takes no pace and no pauses, so it goes on as before.
    static func turnBody(_ text: String, typed: Bool, pieces: Bool, requestID: String = UUID().uuidString) -> [String: Any] {
        var body: [String: Any] = ["text": text, "request_id": requestID]
        if typed { body["typed"] = true }
        if pieces { body["speech_plan"] = true }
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
