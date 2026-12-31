#if DEBUG
import SwiftUI

// Debug only: the checks for how a call says a phrased reply and how it takes an approval by voice, with a made-up
// desktop and a made-up recogniser, and the call screen with a made-up request (pictures and tap tests). No real voice
// is heard or made here; that needs a real phone.

/// A recogniser that "hears" what it is given, in order.
nonisolated final class MadeUpEar: CallListening, @unchecked Sendable {
    private let lock = NSLock()
    private var next: [CallHeard?] = []
    private var wait = 0.0

    func will(hear heard: CallHeard?, after seconds: Double = 0) { lock.withLock { next.append(heard); wait = seconds } }
    func ready(ask: Bool) async -> Bool { true }
    func hear(_ wav: Data) async -> CallHeard? {
        let seconds = lock.withLock { wait }
        if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
        return lock.withLock { next.isEmpty ? nil : next.removeFirst() }
    }
}

/// A desktop that answers as core/voice_approval.py does, for requests that are made up.
final class MadeUpVoiceDesk {
    static let phrases = ["confirm amber 47", "confirm cedar 52", "confirm quartz 18", "confirm olive 63"]
    private(set) var offered: [String] = []
    private(set) var sent: [CallHeard] = []
    private var phrase: String?
    /// Refuse the next offer with these words, as the desktop's 409 does.
    var refuse: String?
    /// Answer the next words with this result, whatever they are.
    var force: String?
    var fail = false
    /// How long it takes to answer.
    var wait = 0.0
    var onAnswer: ((String) -> Void)?

    var routes: CallApprover.Desk {
        CallApprover.Desk(offer: { try await self.offer($0) }, hear: { try await self.hear($0) })
    }

    private func offer(_ id: String) async throws -> CallOfferDTO {
        if let refuse { throw APIError.server(status: 409, detail: refuse) }
        let words = Self.phrases[offered.count % Self.phrases.count]
        offered.append(id)
        phrase = words
        return CallOfferDTO(requestId: id, readback: "Run a command.", phrase: words, expiresAt: Date().timeIntervalSince1970 + 120,
                            say: "Run a command. To approve, say \"\(words)\". Say \"no\" to decline. Anything else leaves it waiting.")
    }

    private func hear(_ heard: CallHeard) async throws -> CallHearDTO {
        sent.append(heard)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        if fail { throw APIError.offline(APIError.noAnswer) }
        let result = force ?? judge(heard)
        force = nil
        if ["approved", "declined", "expired", "changed"].contains(result) { phrase = nil }
        onAnswer?(result)
        return CallHearDTO(result: result)
    }

    private func judge(_ heard: CallHeard) -> String {
        guard let phrase else { return "no_offer" }
        let words = CallAnswerWords.words(heard.text)
        guard !heard.noise, let sure = heard.confidence, sure >= 0.85, !words.isEmpty, words.count <= 8 else { return "unclear" }
        let key = CallAnswerWords.words(phrase)
        guard let at = words.indices.first(where: { Array(words[$0...].prefix(key.count)) == key }) else {
            let no = Set(words).intersection(Self.declines)
            return !no.isEmpty && Set(words).isSubset(of: Self.declines.union(Self.fillers)) ? "declined" : "not_confirmed"
        }
        let near = Array(words[max(0, at - 3)..<at]) + Array(words[(at + key.count)...].prefix(2))
        return Self.negations.isDisjoint(with: near) ? "approved" : "not_confirmed"
    }

    private static let declines: Set<String> = ["no", "nope", "cancel", "reject", "decline", "deny", "stop"]
    private static let fillers: Set<String> = ["thanks", "thank", "you", "please", "it", "that", "i", "do", "say"]
    private static let negations: Set<String> = ["no", "not", "dont", "don't", "never", "cancel", "stop", "wait", "nope", "reject", "decline", "deny"]
}

/// An approver with everything around it made up, and a clock the check moves by hand.
private final class ApproverRig {
    let approver = CallApprover()
    let desk = MadeUpVoiceDesk()
    let ear = MadeUpEar()
    var now = Date()
    var hears = true
    var free = true
    var request: PendingRequest?
    private(set) var read: [String] = []
    private(set) var stopped = 0

    init(_ request: PendingRequest?) {
        self.request = request
        approver.open(desk: desk.routes, ear: ear, call: CallApprover.Call(read: { self.read.append($0) }, stopReading: { self.stopped += 1 }, changed: {}))
    }

    static func approval(_ id: String, title: String = "Run a command", detail: String = "Delete the build folder before building again.",
                         target: String? = "rm -rf build", channel: PendingRequest.Channel = .permission) -> PendingRequest {
        PendingRequest(id: id, kind: .approval, channel: channel, title: title, detail: detail, target: target,
                       choices: [PendingRequest.Choice(id: "once", label: "Allow once", allows: true),
                                 PendingRequest.Choice(id: "reject", label: "Deny", allows: false)])
    }

    func tick(_ seconds: Double = 0) {
        now = now.addingTimeInterval(seconds)
        approver.tick(request: request, canHear: hears, floorFree: free, now: now)
    }

    /// Ask, read it out, and wait until the microphone is open again.
    func toListening() async throws {
        tick()
        try expect(await waitUntil { self.approver.stage == .ready }, "no read-back came (\(approver.stage))")
        tick()
        try expect(approver.stage == .reading && approver.deaf, "it was not read out")
        approver.readingEnded(whole: true, now: now)
        tick(CallApprover.quiet + 0.01)
        try expect(approver.stage == .listening && !approver.deaf, "it does not listen")
    }

    /// The person says `text` now, and the recogniser is `sure` of it.
    func say(_ text: String?, sure: Double? = 0.95, noise: Bool = false, after: Double = 0) async -> CallApprover.Verdict {
        ear.will(hear: text.map { CallHeard(text: $0, confidence: sure, noise: noise) }, after: after)
        guard let spoken = approver.spoken(from: now, over: false, voiceEnded: now.addingTimeInterval(-5)) else { return .other }
        return await approver.hear(Data(), spoken)
    }
}

enum CallVoiceChecks {
    private static func lines(_ json: [String]) throws -> [CallLineDTO] {
        try json.map { try KJSON.decode(CallLineDTO.self, from: Data($0.utf8)) }
    }

    private static func sound(_ parts: [(Float, Double)]) -> [Float] {
        parts.flatMap { CallSamples.blocks(level: $0.0, seconds: $0.1).flatMap { $0 } }
    }

    static func run() async -> [CheckOutcome] {
        await runChecks(hearing + phrasing + approving)
    }

    // MARK: Hearing

    /// A calculated voice (220 Hz, four syllables a second) and calculated noise, the same as in the script that ran them
    /// through the desktop's own rules (speechSegments.js). The times below are the desktop's answers.
    private enum Part { case voice(Double, Int), flat(Double, Int), none(Int), rising(Double, Int, over: Int) }

    private static func calculated(_ parts: [Part]) -> [Double] {
        var out: [Double] = []
        for part in parts {
            switch part {
            case .none(let ms): out += [Double](repeating: 0, count: ms * 16)
            case .flat(let level, let ms): for _ in 0..<(ms * 16) { out.append(out.count.isMultiple(of: 2) ? level : -level) }
            case .rising(let level, let ms, let over):
                for at in 0..<(ms * 16) { out.append((out.count.isMultiple(of: 2) ? level : -level) * min(1, 0.1 + 0.9 * Double(at) / Double(over * 16))) }
            case .voice(let level, let ms):
                for at in 0..<(ms * 16) {
                    let tone = sin(2 * Double.pi * 220 * Double(out.count) / 16000)
                    out.append(level * tone * (0.25 + 0.75 * abs(sin(Double.pi * 4 * Double(at) / 16000))))
                }
            }
        }
        return out
    }

    /// Sounds at the same time, in the recorder's blocks.
    private static func together(_ sounds: [Double]...) -> [[Float]] {
        let length = sounds[0].count / 128 * 128
        return stride(from: 0, to: length, by: 128).map { start in
            (start..<(start + 128)).map { at in Float(sounds.reduce(0) { $0 + (at < $1.count ? $1[at] : 0) }) }
        }
    }

    private static func clicks(_ level: Double, from: Int, length: Int) -> [Double] {
        var out = [Double](repeating: 0, count: length * 16)
        for ms in stride(from: from, to: length, by: 400) {
            for at in 0..<128 { out[ms * 16 / 128 * 128 + at] = at.isMultiple(of: 2) ? level : -level }
        }
        return out
    }

    private static func turns(_ blocks: [[Float]]) -> [String] {
        var segmenter = SpeechSegmenter(), out: [String] = []
        for (at, block) in blocks.enumerated() {
            for event in segmenter.push(block).events {
                switch event {
                case .started: out.append("start \(at * 8)")
                case .segment: out.append("end \(at * 8)")
                case .pause, .hear, .covered: break
                }
            }
        }
        return out
    }

    /// `sure`: what the words of each short sound said about it, if anything.
    private static func over(_ blocks: [[Float]], sure: Bool? = nil) -> [String] {
        func ms(_ parts: [[Float]]) -> Int { parts.reduce(0) { $0 + $1.count } / 16 }
        var detector = BargeInDetector(), out: [String] = []
        detector.reset(ambient: 0.002)
        for (at, block) in blocks.enumerated() {
            switch detector.push(block).event {
            case .duck?: out.append("duck \(at * 8)")
            case .clear(let parts)?:
                out.append("short \(at * 8) \(ms(parts))")
                if let sure { detector.harder(sure: sure) }
            case .barge(let parts, _)?: out.append("hold \(at * 8) \(ms(parts))")
            case nil: break
            }
        }
        return out
    }

    private static func piece(_ json: String) throws -> CallLineDTO { try KJSON.decode(CallLineDTO.self, from: Data(json.utf8)) }

    private static var hearing: [(String, () async throws -> String)] { [
        ("hearing.end-of-speech", {
            let said = calculated([.none(600), .voice(0.1, 1500), .none(3000)]), room = calculated([.flat(0.001, 5100)])
            let quiet = turns(together(said, room))
            try expect(quiet == ["start 656", "end 2800"], "a quiet room: \(quiet)")
            let small = turns(together(said, room, clicks(0.05, from: 2400, length: 5100)))
            try expect(small == ["start 656", "end 2800"], "small sounds in the room: \(small)")
            let hiss = turns(together(said, calculated([.flat(0.001, 600), .flat(0.0038, 4500)])))
            try expect(hiss == ["start 656", "end 2800"], "a hiss under the voice: \(hiss)")
            return "0.7 s after the last word, also with clicks and a hiss, as on the desktop"
        }),
        ("turn.stays-open", {
            var quiet = CallOpenTurn(id: "a", text: "Switch it on.", early: false)
            try expect(quiet.close() == .nothing && quiet.close() == nil, "no sound in 0.6 s is nothing, told once")
            var noise = CallOpenTurn(id: "b", text: "Switch it on.", early: false)
            noise.began(1)
            try expect(noise.close() == nil, "a sound that began in time is waited for")
            noise.began(2)
            try expect(noise.sounds == [1], "one that began later is not")
            try expect(noise.known(1, .nothing, please: "Please.") == .nothing && noise.extra == ["Please."], "a please is nothing and keeps its words")
            var early = CallOpenTurn(id: "c", text: "Do it.", early: true, sounds: [3, 4])
            try expect(early.isSlow(3) == nil && early.isSlow(4) == .late && early.isSlow(4) == nil, "late once, when every sound is slow")
            try expect(early.known(3, .nothing) == nil && early.known(4, .nothing) == .nothing, "nothing when the last is read")
            var lost = CallOpenTurn(id: "d", text: "Send it.", early: true, sounds: [5, 6])
            try expect(lost.known(5, .unread) == .unread && lost.known(6, .nothing) == nil, "unread is told at once and ends it")
            let start = Date()
            try expect(CallOpenTurn.joins(began: start.addingTimeInterval(9), ended: start) && !CallOpenTurn.joins(began: start.addingTimeInterval(11), ended: start), "10 s apart is another sentence")
            return "nothing after 0.6 s, a sound waited for, late, unread, 10 s apart"
        }),
        ("turn.words", {
            for words in ["Please.", "Thank you so much!", "if you can", "Thanks"] { try expect(Backchannel.isCourtesy(words), "courtesy: \(words)") }
            for words in ["Please stop.", "No thanks, the other one.", "Thank Sam"] { try expect(!Backchannel.isCourtesy(words), "more than courtesy: \(words)") }
            for words in ["Yes.", "Go ahead, please.", "Stop, stop!", "Never mind."] { try expect(Backchannel.saysAll(words), "says all: \(words)") }
            for words in ["Yes, but not that one.", "Switch it to dark mode."] { try expect(!Backchannel.saysAll(words), "may go on: \(words)") }
            let open = CallOpenTurn(id: "r", text: "Yes.", early: false), early = CallOpenTurn(id: "r", text: "Yes.", early: true)
            let waits = CallReply.turnBody("Switch it on.", typed: false, pieces: false, requestID: "r", open: open)
            let yes = CallReply.turnBody("Yes.", typed: false, pieces: false, requestID: "r", open: open)
            let ahead = CallReply.turnBody("Yes.", typed: false, pieces: false, requestID: "r", open: early)
            let older = CallReply.turnBody("Yes.", typed: false, pieces: false, requestID: "r")
            try expect(waits["open"] as? String == "waits" && yes["open"] as? String == "yes", "open: \(waits), \(yes)")
            try expect(ahead["leftover"] as? Bool == true && ahead["open"] == nil, "early: \(ahead)")
            try expect(older["open"] == nil && older["leftover"] == nil, "without the feature: \(older)")
            return "courtesy, a plain yes, and what a turn carries"
        }),
        ("hearing.whole-sentence", {
            func end(_ sound: [[Float]], sure: Bool = false, whole: Bool = true) -> String {
                var segmenter = SpeechSegmenter(), out: [String] = []
                segmenter.setQuickTurns(true)
                for (at, block) in sound.enumerated() {
                    var events = segmenter.push(block).events
                    var next = 0
                    while next < events.count {
                        switch events[next] {
                        case .hear(let id, _): out.append("hear \(at * 8)"); if whole { events += segmenter.whole(id, sure: sure) }
                        case .covered: out.append("covered")
                        case .segment: out.append("end \(at * 8)")
                        default: break
                        }
                        next += 1
                    }
                }
                return out.joined(separator: ", ")
            }
            let said = calculated([.none(600), .voice(0.1, 1500), .none(3000)]), room = calculated([.flat(0.001, 5100)])
            let quiet = together(said, room)
            let cases: [(String, String, String)] = [
                ("words that are whole", end(quiet), "hear 2296, covered, end 2696"),
                ("found the same a second time", end(quiet, sure: true), "hear 2296, covered, end 2296"),
                ("words that are not whole", end(quiet, whole: false), "hear 2296, covered, end 2800"),
            ]
            for (name, found, wanted) in cases { try expect(found == wanted, "\(name): \(found)") }
            let on = end(together(calculated([.none(600), .voice(0.1, 1500), .none(400), .voice(0.1, 600), .none(2500)]), calculated([.flat(0.001, 5600)])))
            try expect(on.components(separatedBy: "end").count == 2 && on.hasPrefix("hear 2296, hear "), "the person goes on: \(on)")
            return "0.6 s after a whole sentence, at once when heard the same twice, and not while the person goes on"
        }),
        ("hearing.over-the-voice", {
            func heard(_ parts: [Part], sure: Bool? = nil) -> String {
                let sound = calculated(parts)
                return over(together(sound, calculated([.flat(0.001, sound.count / 16)])), sure: sure).joined(separator: ", ")
            }
            let quietly = Part.voice(0.003, 2400), loudly = Part.voice(0.02, 2400)
            let cough: [Part] = [loudly, .flat(0.2, 160), .none(800), .flat(0.05, 320), .none(800)]
            let cases: [(String, [Part], Bool?, String)] = [
                ("its own voice after a pause", [.voice(0.04, 900), .none(600), .voice(0.04, 1500)], nil, ""),
                ("its own voice, as loud as before", [loudly, .flat(0.014, 320), .none(800)], nil, ""),
                ("a word", [quietly, .voice(0.1, 260), .none(940)], nil, "duck 2472, hold 2616 528"),
                ("a short stop", [quietly, .flat(0.05, 104), .none(896)], nil, "duck 2472, short 2848 760"),
                ("a nod", [quietly, .voice(0.1, 170), .none(1030)], nil, "duck 2472, short 2920 832"),
                ("a quiet person", [quietly, .flat(0.012, 320), .none(800)], nil, "duck 2472, hold 2616 528, duck 2696, short 3064 448"),
                ("a person over loud echo, without the echo before", [loudly, .flat(0.05, 320), .none(800)], nil, "duck 2472, hold 2616 304, duck 2696, short 3064 448"),
                ("a person after a cough", cough, false, "duck 2472, short 2904 592, duck 3432, hold 3576 304, duck 3656, short 4024 448"),
                ("the same after its own loud words", cough, true, "duck 2472, short 2904 592"),
                ("a voice that rises slowly over loud echo", [loudly, .rising(0.05, 320, over: 120), .none(600)], nil, "duck 2512, hold 2656 304"),
                ("one that rises all the way", [loudly, .rising(0.05, 320, over: 320), .none(600)], nil, "duck 2568, hold 2712 304"),
                ("one that rises slowly over quiet echo", [quietly, .rising(0.05, 320, over: 160), .none(600)], nil, "duck 2480, hold 2624 528, duck 2704, short 3064 440"),
            ]
            for (name, parts, sure, wanted) in cases {
                let found = heard(parts, sure: sure)
                try expect(found == wanted, "\(name): \(found)")
            }
            return "\(cases.count) sounds, each as the desktop hears it"
        }),
        ("hearing.short-silence-over-it", {
            let sound = together(calculated([.voice(0.1, 600), .none(1500)]), calculated([.flat(0.001, 2100)]))
            for (quick, wanted) in [(false, "1296 760"), (true, "992 760")] {
                var segmenter = SpeechSegmenter(), found = ""
                _ = segmenter.begin(parts: Array(sound.prefix(50)), voiced: 3520, quick: quick)
                for (at, block) in sound.enumerated().dropFirst(50) {
                    for event in segmenter.push(block).events { if case .segment(let pcm, _) = event { found = "\(at * 8) \(pcm.count / 16)" } }
                }
                try expect(found == wanted, "over the voice \(quick): \(found)")
            }
            return "0.4 s of quiet ends what is said over the voice, 0.7 s any other sentence"
        }),
        ("hearing.a-short-word", {
            let saying = ["Good morning.", "The shop opens at nine and the van is ready."]
            let cases: [(String, Backchannel.Over)] = [("Stop.", .turn), ("no", .turn), ("Kip", .turn), ("The car.", .noise), ("да", .noise), ("shop", .echo),
                                                       ("Yeah.", .nod), ("ah ha", .nod), ("", .noise), ("not that one", .turn)]
            for (text, wanted) in cases {
                let found = Backchannel.over(text, asked: false, spoken: saying, names: ["Kip", "Kairos"], short: true)
                try expect(found == wanted, "\"\(text)\" is \(found), not \(wanted)")
            }
            try expect(Backchannel.isBackchannel("Ah ha.", asked: true), "ah ha answers a question")
            return "\(cases.count) cases: only a word for it stops the reply"
        }),
        ("hearing.what-was-said-over-it", {
            let saying = ["Good morning.", "The shop opens at nine and the van is ready."]
            let cases: [(String, Bool, Backchannel.Over)] = [
                ("Stop.", false, .turn), ("no", false, .turn), ("Kip?", false, .turn), ("What about Friday", false, .turn),
                ("Mm-hm.", false, .nod), ("yeah, got it", false, .nod), ("Yeah", true, .turn), ("", false, .noise), ("[coughing]", false, .noise),
                ("Thank you.", false, .noise), ("the van is ready", false, .echo), ("is it red", false, .turn), ("да, хорошо", false, .turn),
                ("好的", false, .turn), ("the ban is reddy", false, .echo), ("not that one", false, .turn),
            ]
            for (text, asked, wanted) in cases {
                let found = Backchannel.over(text, asked: asked, spoken: saying, names: ["Kip", "Kairos"])
                try expect(found == wanted, "\"\(text)\" is \(found), not \(wanted)")
            }
            return "\(cases.count) cases: only words for it stop the reply"
        }),
        ("screen.speaking-only-with-sound", {
            let cases: [(Bool, Bool, Bool, CallSession.Phase)] = [
                (false, true, false, .speaking), (false, false, true, .speaking), (true, true, false, .listening),
                (true, false, true, .thinking), (true, true, true, .listening), (true, false, false, .speaking),
            ]
            for (long, held, dry, wanted) in cases {
                let found = CallSession.shownSpeaking(long: long, held: held, dry: dry)
                try expect(found == wanted, "long \(long), held \(held), dry \(dry) shows \(found), not \(wanted)")
            }
            return "held shows listening, nothing left shows thinking, a short gap stays speaking"
        }),
        ("hearing.an-unfinished-sentence", {
            for text in ["Book a table for", "send it to my", "And then we, um", "First the tires,", "I was thinking…"] {
                try expect(Backchannel.leavesOpen(text), "\"\(text)\" does not wait")
            }
            for text in ["What is this for?", "And", "By then", "Book a table.", "Send it to Maya", "", "Да, и"] {
                try expect(!Backchannel.leavesOpen(text), "\"\(text)\" waits")
            }
            for text in ["Call me if the tap still drips by then.", "See you on Friday then.", "I will see Mr. Brown on Friday then.",
                         "She said \"by then.\"", "But it was a lot easier back then."] {
                try expect(!Backchannel.leavesOpen(text), "\"\(text)\" waits")
            }
            for text in ["I will be home by then", "Open the window first and then.", "If the bus is late, then.", "So if it rains, then.",
                         "Unless it rains, then.", "If you see Mr. Brown, then.", "And only then."] {
                try expect(Backchannel.leavesOpen(text), "\"\(text)\" does not wait")
            }
            return "words that stop in the middle wait for the rest"
        }),
        ("hearing.goes-on-where-it-was", {
            var written = CallReply(), phrased = CallReply()
            _ = written.take(try piece(#"{"type":"text","delta":"The shop opens at nine. The van is ready. Bring the key."}"#))
            try expect(written.rest(after: ["The shop opens at nine."]).text.trimmingCharacters(in: .whitespaces) == "The van is ready. Bring the key.", "written: \(written.rest(after: ["The shop opens at nine."]))")
            try expect(written.rest(after: []).text == written.text && written.rest(after: ["Another one."]).text == written.text, "a sentence that is not there leaves words out")
            for words in ["The shop opens at nine,", "and the van is ready.", "Bring the key."] { _ = phrased.take(try piece(#"{"type":"speech","text":"\#(words)"}"#)) }
            try expect(phrased.rest(after: ["The shop opens at nine,"]).pieces.map(\.text) == ["and the van is ready.", "Bring the key."], "phrased pieces")
            return "a reply held back is not said again from the start"
        }),
        ("hearing.which-reply-was-stopped", {
            let turn = try piece(#"{"type":"text","delta":"On it.","generation":4}"#), old = try piece(#"{"type":"text","delta":"On it."}"#)
            let odd = try piece(#"{"type":"text","delta":"On it.","generation":"x"}"#)
            try expect(turn.generation == 4 && old.generation == nil && odd.generation == nil && odd.delta == "On it.", "the reply's number")
            let named = APIClient.interruptBody(spoken: true, heard: ["On it."], reply: 4), plain = APIClient.interruptBody(spoken: true, heard: nil, reply: nil)
            try expect(named["generation"] as? Int == 4 && named["heard"] as? [String] == ["On it."], "\(named)")
            try expect(plain.count == 1 && plain["spoken"] as? Bool == true, "a desktop without numbers gets another request: \(plain)")
            return "named by its number, where the desktop gives one"
        }),
        ("hearing.captions", {
            let long = "The shop on the corner opens at nine tomorrow and they have both tires in stock, the chain comes on Thursday, and I can book the repair for Friday morning if that still works for you after the meeting."
            let parts = CallCaption.parts(long)
            try expect(parts.joined(separator: " ") == long, "words are missing: \(parts)")
            try expect(parts.count >= 2 && parts.allSatisfy { $0.count <= CallCaption.limit + 12 }, "parts of \(parts.map(\.count))")
            try expect(CallCaption.parts("Yes. The van is ready.") == ["Yes. The van is ready."] && CallCaption.parts(" ").isEmpty, "a short one was cut")
            try expect(KipCall.words(.speaks, clock: "0:09", caption: parts[1], isYou: false).words == parts[1], "Kip's page cuts it again")
            let whole = parts.indices.dropFirst().reduce(0.0) { $0 + CallCaption.seconds(parts, until: $1, sound: 12, pace: nil) }
            try expect(whole < 12 && whole > 4, "the last part comes after \(whole) of 12 s")
            return "\(parts.count) parts, whole words, nothing left out"
        }),
        ("hearing.times", {
            var times = CallTimes()
            let start = Date(timeIntervalSince1970: 1_766_480_000)
            try expect(!times.heard(CallTimes.Turn(), now: start) && times.line == nil, "work told on its own was counted")
            for extra in [0.0, 2.0] {
                let turn = CallTimes.Turn(spoken: start, decided: start + 0.7, words: start + 1.2, first: start + 2.1 + extra)
                try expect(times.heard(turn, now: start + 2.4 + extra), "a spoken turn was not counted")
            }
            try expect(times.line == "Last answer after 4.4 s: 0.7 pause, 0.5 your words, 2.9 thinking, 0.3 voice. Middle of 2: 4.4 s, slowest 4.4 s.", times.line ?? "nothing")
            return times.line ?? ""
        }),
        ("work.in-words", {
            func event(_ json: String) throws -> JSONValue? { try piece(json).job }
            var work = CallWork()
            try expect(!work.isRunning && CallWork.words(work.title, running: false) == "Thinking…", "no work, and it works")
            work.started(try event(#"{"type":"job","job":{"task_id":"t1","title":"Order brake pads"}}"#))
            try expect(work.title == "Order brake pads" && CallWork.words(work.title, running: true) == "Working · Order brake pads", work.title ?? "nothing")
            // A record read just before the work began does not know it yet.
            work.read([])
            work.read([CallJobDTO(taskId: "t2", title: nil, status: "running")])
            try expect(work.isRunning && work.title == nil && CallWork.words(work.title, running: true) == "Working…", "work without a name")
            work.read([CallJobDTO(taskId: "t2", title: nil, status: "failed")])
            try expect(work.title == "Order brake pads", "the older work was forgotten")
            func shows(_ phase: CallSession.Phase, step: String? = nil, isYou: Bool = false) -> CallBState {
                CallBState.derive(phase: phase, muted: false, live: true, captions: true, caption: "Until six.", captionIsYou: isYou, chatActivity: step, work: work)
            }
            try expect(shows(.thinking).working == "Order brake pads" && shows(.thinking, step: "Reading plan.md").working == "Reading plan.md", "the chat's call")
            try expect(shows(.listening).working == "Order brake pads" && shows(.listening).orb == .listening, "it hides that it listens, or its work")
            try expect(shows(.listening, isYou: true).caption == "Until six." && shows(.speaking).caption == "Until six.", "the work covers words being said")
            let kip = KipCall.words(.listens, clock: "0:09", caption: "On it.", isYou: false, work: work)
            try expect(kip.line == "Working · 0:09" && kip.words == "Order brake pads" && kip.mood == .listening, "\(kip)")
            try expect(KipCall.words(.works, clock: "0:09", caption: nil, isYou: false).line == "Thinking · 0:09", "Kip thinks")
            work.finished("t1")
            try expect(!work.isRunning && shows(.thinking).word == "THINKING" && shows(.thinking).caption == "Until six.", "finished work stays")
            return "the step or the work's name, until it is done"
        }),
        ("work.told-once", {
            func message(_ json: String) throws -> ChatMessageDTO { try KJSON.decode(ChatMessageDTO.self, from: Data(json.utf8)) }
            let answer = try message(#"{"role":"assistant","content":"The pads are ordered.","ts":1766480000}"#)
            let aloud = try message(#"{"role":"assistant","content":"Done: the pads are ordered.","ts":1766480002,"call_line":true,"work_result":true}"#)
            let failed = try message(#"{"role":"assistant","content":"That did not work.","ts":1766480004,"call_line":true}"#)
            let listed = TranscriptParsing.entries([answer, aloud, failed], modelName: "")
            try expect(listed.map(\.text) == ["The pads are ordered.", "That did not work."] && listed.map(\.index) == [0, 2], "\(listed.map(\.text))")
            try expect(TranscriptParsing.callLine(aloud, call: "c1") == nil && TranscriptParsing.callLine(failed, call: "c1") != nil, "the live line")
            return "finished work stands as its own answer; work that failed keeps its line"
        }),
        ("small-view.places", {
            try expect(CallSpot.of(.topPill, chosen: "") == .top && CallSpot.of(.capsule, chosen: "") == .bottom, "it does not start where it was")
            try expect(CallSpot.of(.topPill, chosen: "bottom") == .bottom && CallSpot.of(.capsule, chosen: "top") == .top, "it does not stay where it was put")
            try expect(CallSpot.of(.ownPage, chosen: "top") == nil && CallSpot.of(.ownChatBar, chosen: "top") == nil && CallSpot.of(.none, chosen: "top") == nil, "it shows twice")
            try expect(CallSpot.top.after(way: 100, rest: 300) == .bottom && CallSpot.bottom.after(way: -100, rest: -300) == .top && CallSpot.bottom.after(way: 100, rest: 200) == .bottom, "a drag ends in the wrong place")
            try expect(CallSpot.top.after(way: 45, rest: 400) == .top && CallSpot.top.after(way: 90, rest: 20) == .top, "a slip, or a drag taken back, moves it")
            return "top or bottom, the same for a chat, a bot and Kip"
        }),
    ] }

    // MARK: Natural phrasing

    private static var phrasing: [(String, () async throws -> String)] { [
        ("phrasing.asks-only-when-it-can", {
            let asks = CallReply.turnBody("Hi", typed: false, pieces: true, requestID: "r1")
            let old = CallReply.turnBody("Hi", typed: false, pieces: false, requestID: "r1")
            try expect(asks["speech_plan"] as? Bool == true, "it does not ask")
            try expect(Set(old.keys) == ["text", "request_id"], "an older desktop gets something new: \(old.keys.sorted())")
            return "speech_plan only when the desktop has it and its voice speaks"
        }),
        ("phrasing.pieces-in-order", {
            var reply = CallReply()
            let said = try lines([
                #"{"type":"text","delta":"The shop opens at nine, ","planned":true}"#,
                #"{"type":"speech","text":"The shop opens at nine,","pace":0.95,"generation":3}"#,
                #"{"type":"text","delta":"and the van is ready.","planned":true}"#,
                #"{"type":"speech","text":"and the van is ready.","pace":0.95,"generation":3}"#,
                #"{"type":"speech","text":"There's more in the chat. Want the rest?","offer":true,"pace":0.95}"#,
                #"{"type":"done","text":"The shop opens at nine, and the van is ready.","reply_ms":900}"#,
            ]).compactMap { reply.take($0) }
            try expect(said == [.piece(CallPiece(text: "The shop opens at nine,", pace: 0.95)), .piece(CallPiece(text: "and the van is ready.", pace: 0.95)),
                                .piece(CallPiece(text: "There's more in the chat. Want the rest?", pace: 0.95, offer: true))],
                       "said \(said)")
            try expect(reply.text == "The shop opens at nine, and the van is ready.", "the written reply is \(reply.text)")
            return "three pieces as sent, the written words never said twice"
        }),
        ("phrasing.old-desktop", {
            var reply = CallReply(), chunker = SentenceChunker(), said: [String] = []
            for line in try lines([#"{"type":"text","delta":"The shop opens at nine. The van"}"#, #"{"type":"text","delta":" is ready."}"#]) {
                if case .words(let words)? = reply.take(line) { said += chunker.feed(words) }
            }
            said += chunker.finish()
            try expect(said == ["The shop opens at nine.", "The van is ready."] && reply.pieces.isEmpty, "said \(said)")
            let body = CallSentence(index: 0, sentence: said[0])?.speakBody(model: "m", voice: "v") ?? [:]
            try expect(Set(body.keys) == ["text", "model", "voice"], "its voice is sent something new: \(body.keys.sorted())")
            return "sentences cut on the phone, no pace, as before"
        }),
        ("phrasing.pace-to-the-voice", {
            let slow = CallSentence(index: 0, piece: CallPiece(text: "Slowly now.", pace: 0.9))?.speakBody(model: "m", voice: "v") ?? [:]
            let none = CallSentence(index: 0, piece: CallPiece(text: "As it is."))?.speakBody(model: "m", voice: "v") ?? [:]
            try expect(slow["pace"] as? Double == 0.9 && none["pace"] == nil, "pace \(String(describing: slow["pace"])), \(String(describing: none["pace"]))")
            try expect(CallPiece(text: "x", pace: 9).pace == 1.3 && CallPiece(text: "x", pace: 0.1).pace == 0.75, "a pace the desktop refuses")
            return "each piece's own pace, inside what the voice takes"
        }),
        ("phrasing.captions-plain", {
            let piece = CallSentence(index: 0, piece: CallPiece(text: "*laughs* That was **close** [sighs], but it holds (chuckles)."))
            try expect(piece?.caption == "That was close, but it holds.", "the caption reads \(piece?.caption ?? "nothing")")
            try expect(piece?.text == "*laughs* That was **close** [sighs], but it holds (chuckles).", "the piece was changed on its way to the voice")
            try expect(CallSentence(index: 0, piece: CallPiece(text: "[laughs]")) == nil, "a stage direction alone is said")
            try expect(SpokenText.plain("Bring the [blue] one (the small one).") == "Bring the [blue] one (the small one).", "ordinary brackets were dropped")
            return "no stage directions, no markdown; the voice gets the piece as sent"
        }),
        ("phrasing.interrupted", {
            var queue = [CallPiece(text: "The shop opens at nine,"), CallPiece(text: "and the van is ready."), CallPiece(text: "It leaves at ten."),
                         CallPiece(text: "Want the rest?", offer: true)].enumerated().compactMap { CallSentence(index: $0.offset, piece: $0.element) }
            queue[0].began = true
            queue[1].began = true
            try expect(CallSentence.heard(queue) == ["The shop opens at nine,", "and the van is ready."], "heard \(CallSentence.heard(queue))")
            queue[2].began = true
            queue[3].began = true
            try expect(CallSentence.heard(queue).count == 3, "the offer of the rest was reported as part of the reply")
            return "only what was heard is reported, never the offer"
        }),
    ] }

    // MARK: Approving by voice

    private static var approving: [(String, () async throws -> String)] { [
        ("approve.said", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            try expect(rig.desk.offered == ["r1"] && rig.read.count == 1 && rig.read[0].contains("confirm amber 47"), "read \(rig.read)")
            try expect(rig.approver.cardVoice?.phrase == "confirm amber 47" && rig.approver.cardVoice?.listening == true, "the card has no phrase")
            let verdict = await rig.say("Confirm amber 47", sure: 0.93)
            try expect(verdict == .answer, "the answer went on to the bot")
            try expect(rig.desk.sent == [CallHeard(text: "Confirm amber 47", confidence: 0.93, noise: false)], "sent \(rig.desk.sent)")
            try expect(rig.approver.cardVoice?.settled == true && rig.approver.note?.text == "Approved." && rig.approver.phrase == nil, "no Approved")
            rig.tick()
            rig.tick(1)
            try expect(rig.desk.offered.count == 1, "it was read out again")
            return "read out, heard, sent as heard, Approved."
        }),
        ("approve.every-result", {
            let kept: Set<String> = ["unclear", "not_confirmed"]
            for (result, words) in [("approved", "Approved."), ("declined", "Declined."), ("unclear", "Didn’t catch that."), ("not_confirmed", "Not confirmed."),
                                    ("expired", "The time to answer by voice is up."), ("changed", "The request changed"),
                                    ("not_paired", "cannot approve by voice"), ("no_offer", "That did not count."), ("something new", "That did not count.")] {
                let rig = ApproverRig(ApproverRig.approval("r1"))
                try await rig.toListening()
                rig.desk.force = result
                let verdict = await rig.say("confirm amber 47")
                try expect(verdict == .answer, "\(result): the words went to the bot")
                try expect(rig.approver.note?.text.contains(words) == true, "\(result) says \(rig.approver.note?.text ?? "nothing")")
                try expect((rig.approver.stage == .listening) == kept.contains(result), "\(result): listening is \(rig.approver.stage)")
                try expect((rig.approver.cardVoice?.settled == true) == (result == "approved"), "\(result) reads as approved")
            }
            return "nine answers, each in plain words; only approved reads as approved"
        }),
        // The desktop's own rule: the phrase counts inside a short sentence, unless a no is near it.
        ("approve.said-in-a-sentence", {
            for (words, result) in [("Okay, confirm amber 47 please.", "Approved."), ("No thank you.", "Declined."), ("Please decline that.", "Declined."),
                                    ("Don’t confirm amber 47.", "Not confirmed."), ("Confirm amber 47? No.", "Not confirmed.")] {
                let rig = ApproverRig(ApproverRig.approval("r1"))
                try await rig.toListening()
                _ = await rig.say(words)
                try expect(rig.approver.note?.text.hasPrefix(result) == true, "\(words): \(rig.approver.note?.text ?? "nothing")")
            }
            return "approved, declined and not confirmed as voice_approval.py says"
        }),
        ("approve.unclear", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            _ = await rig.say("confirm amber 47", sure: nil)
            try expect(rig.desk.sent.last?.body["confidence"] is NSNull, "a missing confidence was filled in: \(rig.desk.sent.last?.body ?? [:])")
            try expect(rig.approver.note?.text.hasPrefix("Didn’t catch that") == true && rig.approver.stage == .listening, "a missing confidence counted")
            _ = await rig.say("confirm amber 47", sure: 0.6)
            try expect(rig.approver.cardVoice?.settled == nil, "0.6 was enough")
            _ = await rig.say("confirm amber 47", sure: 0.99, noise: true)
            try expect(rig.desk.sent.last?.body["noise"] as? Bool == true && rig.approver.cardVoice?.settled == nil, "noise was not told")
            _ = await rig.say("yes")
            try expect(rig.approver.note?.text.hasPrefix("Not confirmed") == true, "a plain yes: \(rig.approver.note?.text ?? "nothing")")
            return "none, low and noisy never approve; a plain yes is not confirmed"
        }),
        ("approve.confidence-as-heard", {
            try expect(CallHeard(text: "a b", words: [0.96, 0.5], noise: false).confidence.map { abs($0 - 0.5) < 0.001 } == true, "one guessed word was hidden")
            try expect(CallHeard(text: "a b", words: [0, 0], noise: false).confidence == nil, "unrated words got a confidence")
            try expect(CallHeard(text: "a", words: [], noise: false).confidence == nil, "no words got a confidence")
            let long = CallHeard(text: String(repeating: "a", count: 900), confidence: 1, noise: false).body["text"] as? String
            try expect(long?.count == 300, "too long for the desktop")
            return "as sure as the least sure word; none stays none"
        }),
        ("approve.noise", {
            try expect(!CallHeard.noisy(sound([(0.003, 0.4), (0.12, 1.2), (0.003, 0.16)])), "a quiet room reads as noisy")
            try expect(CallHeard.noisy(sound([(0.05, 0.4), (0.12, 1.2), (0.05, 0.16)])), "a loud room reads as quiet")
            try expect(CallHeard.noisy(sound([(0.02, 0.4), (0.05, 1.2), (0.02, 0.16)])), "a voice close to the room reads as clear")
            try expect(CallHeard.noisy([]), "nothing reads as clear")
            return "measured from the sound itself"
        }),
        ("approve.own-voice", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            rig.tick()
            try expect(await waitUntil { rig.approver.stage == .ready }, "no read-back")
            rig.tick()
            rig.ear.will(hear: CallHeard(text: "confirm amber 47", confidence: 1, noise: false))
            // While it reads, and just after, the microphone is off; words that slip through are its own.
            guard let during = rig.approver.spoken(from: rig.now, over: false, voiceEnded: nil) else { throw CheckFailed("lost") }
            try expect(rig.approver.deaf && during.own, "words during the read-back count")
            _ = await rig.approver.hear(Data(), during)
            rig.approver.readingEnded(whole: true, now: rig.now)
            try expect(rig.approver.deaf, "the microphone opened at once")
            rig.tick(CallApprover.quiet - 0.05)
            try expect(rig.approver.deaf, "the microphone opened too soon")
            rig.tick(0.1)
            let ended = rig.now
            let after = rig.approver.spoken(from: ended.addingTimeInterval(0.3), over: false, voiceEnded: ended)
            let over = rig.approver.spoken(from: ended.addingTimeInterval(3), over: true, voiceEnded: ended)
            let unseen = rig.approver.spoken(from: nil, over: false, voiceEnded: nil)
            let clear = rig.approver.spoken(from: ended.addingTimeInterval(0.7), over: false, voiceEnded: ended)
            try expect(after?.own == true && over?.own == true && unseen?.own == true && clear?.own == false, "\([after?.own, over?.own, unseen?.own, clear?.own])")
            for spoken in [after, over, unseen].compactMap({ $0 }) { _ = await rig.approver.hear(Data(), spoken) }
            try expect(rig.desk.sent.isEmpty && rig.approver.cardVoice?.settled == nil, "its own voice was sent: \(rig.desk.sent)")
            // Written out by the desktop, the phrase is still kept from the bot.
            try expect(rig.approver.keeps("Confirm amber 47.", after!), "the phrase went to the bot")
            return "deaf while reading and 0.6 s after; words over or right after a voice are never sent"
        }),
        ("approve.tap-while-listening", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            guard let open = rig.approver.spoken(from: rig.now, over: false, voiceEnded: nil) else { throw CheckFailed("lost") }
            rig.approver.tapped()
            try expect(rig.approver.stage == .idle && rig.approver.phrase == nil && rig.approver.cardVoice == nil, "the offer went on after the tap")
            rig.ear.will(hear: CallHeard(text: "confirm amber 47", confidence: 1, noise: false))
            _ = await rig.approver.hear(Data(), open)
            try expect(rig.desk.sent.isEmpty, "words were sent after the tap")
            try expect(rig.approver.keeps("confirm amber 47", open), "words said as the answer went to the bot after the tap")
            rig.tick(1)
            try expect(rig.desk.offered.count == 1, "it was offered again")
            return "the tap is the answer; nothing more is sent"
        }),
        ("approve.tap-while-reading-or-checking", {
            let reading = ApproverRig(ApproverRig.approval("r1"))
            reading.tick()
            try expect(await waitUntil { reading.approver.stage == .ready }, "no read-back")
            reading.tick()
            reading.approver.tapped()
            try expect(reading.stopped == 1 && !reading.approver.deaf, "it went on reading after the tap")
            let checking = ApproverRig(ApproverRig.approval("r1"))
            try await checking.toListening()
            checking.desk.wait = 0.2
            async let verdict = checking.say("confirm amber 47")
            try expect(await waitUntil { checking.desk.sent.count == 1 }, "nothing was sent")
            checking.approver.tapped()
            _ = await verdict
            try expect(checking.approver.note == nil && checking.approver.cardVoice == nil, "a late answer showed: \(checking.approver.note?.text ?? "")")
            return "the reading stops; a late answer is not shown"
        }),
        ("approve.two-in-a-row", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            _ = await rig.say("confirm amber 47")
            rig.request = ApproverRig.approval("r2", title: "Send the email", target: nil)
            rig.free = false
            rig.tick(0.2)
            try expect(rig.approver.last?.text == "Approved." && rig.approver.note == nil, "the first one's answer was lost or put on the second")
            try expect(rig.approver.stage == .idle, "the second was read over somebody talking")
            rig.free = true
            try await rig.toListening()
            try expect(rig.approver.phrase == "confirm cedar 52" && rig.desk.offered == ["r1", "r2"], "the second has no phrase of its own")
            _ = await rig.say("confirm amber 47")
            try expect(rig.approver.cardVoice?.settled == nil, "the first phrase approved the second")
            _ = await rig.say("no")
            try expect(rig.approver.note?.text == "Declined.", "no did not decline")
            rig.request = nil
            rig.tick(0.2)
            try expect(rig.approver.last?.text == "Declined." && rig.approver.request == nil, "the answer left with its card")
            rig.tick(6)
            try expect(rig.approver.last == nil, "the answer stays")
            return "each has its own read-back and phrase"
        }),
        ("approve.not-by-voice", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            rig.desk.refuse = "That one cannot be approved by voice. Approve it on screen."
            rig.tick()
            try expect(await waitUntil { rig.approver.note != nil }, "it does not say so")
            try expect(rig.approver.note?.text == rig.desk.refuse && rig.approver.cardVoice?.phrase == nil && rig.read.isEmpty, "\(rig.approver.note?.text ?? "")")
            rig.desk.refuse = nil
            rig.tick(5)
            rig.tick(5)
            try expect(rig.desk.offered.isEmpty, "it kept asking")
            try expect(CallApprover.refusal(APIError.server(status: 404, detail: "Not available on this Kairos.")).text.contains("Use the buttons"), "404 says something else")
            // A bot's card without its live request: the buttons only, and nothing is asked.
            let card = ApproverRig(ApproverRig.approval("card-1", channel: .botCard(revision: 2)))
            card.tick()
            card.tick(1)
            try expect(card.approver.stage == .idle && card.approver.request != nil && card.approver.cardVoice == nil, "a card's id was offered")
            return "the desktop's own reason, once; the buttons stay"
        }),
        ("approve.muted-or-held", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            rig.hears = false
            rig.tick()
            try expect(rig.approver.stage == .idle && rig.approver.request != nil && rig.approver.cardVoice == nil, "muted, it still offers")
            rig.hears = true
            rig.tick()
            try expect(await waitUntil { rig.approver.stage == .ready }, "unmuted, it does not offer")
            rig.tick()
            rig.hears = false
            rig.tick()
            try expect(rig.stopped == 1 && rig.approver.stage == .idle, "muted, it reads on")
            rig.hears = true
            try await rig.toListening()
            rig.hears = false
            rig.tick()
            try expect(rig.approver.cardVoice == nil, "muted, the phrase still shows")
            try expect(await rig.say("confirm amber 47") == .other && rig.desk.sent.isEmpty, "muted, words were sent")
            rig.hears = true
            rig.tick()
            try expect(rig.approver.cardVoice?.phrase == "confirm cedar 52", "the phrase did not come back")
            return "only the buttons while nothing can be heard"
        }),
        ("approve.other-words", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            try expect(await rig.say("what is the weather tomorrow") == .other, "a question was kept from the bot")
            try expect(rig.approver.stage == .listening && rig.approver.note == nil, "a question ended or marked the offer")
            try expect(await rig.say("so I was thinking we could move the whole thing to Friday afternoon") == .other, "conversation was kept from the bot")
            try expect(await rig.say(nil) == .other && rig.approver.stage == .listening, "a cough ended the offer")
            try expect(await rig.say("confirm amber 57") == .answer && rig.approver.note?.text.hasPrefix("Not confirmed") == true, "a near miss went to the bot")
            return "other speech goes to the bot and leaves it waiting"
        }),
        ("approve.the-bot-asked", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            guard let answer = rig.approver.spoken(from: rig.now, over: false, voiceEnded: nil, asked: true) else { throw CheckFailed("lost") }
            rig.ear.will(hear: CallHeard(text: "No.", confidence: 0.99, noise: false))
            try expect(await rig.approver.hear(Data(), answer) == .other && rig.desk.sent.isEmpty, "no to the bot's question declined the request")
            try expect(!rig.approver.keeps("No.", answer) && rig.approver.stage == .listening, "the bot never hears the no")
            rig.ear.will(hear: CallHeard(text: "confirm amber 47", confidence: 0.99, noise: false))
            try expect(await rig.approver.hear(Data(), answer) == .answer && rig.approver.cardVoice?.settled == true, "the phrase itself no longer counts")
            return "a plain yes or no answers the bot; the phrase still approves"
        }),
        ("approve.meant-as-an-answer", {
            let phrase = "confirm amber 47"
            for words in ["Confirm amber 47.", "confirm", "yes", "Okay, go ahead.", "No thanks", "amber 47", "Don’t confirm amber 47",
                          "wait, don't confirm amber 47 because I want to look at it first"] {
                try expect(CallAnswerWords.meant(words, phrase: phrase), "\(words) goes to the bot")
            }
            for words in ["Can you confirm the time?", "What did it say?", "I would like to stop by the shop later and pick up the van", "Move it to Friday", ""] {
                try expect(!CallAnswerWords.meant(words, phrase: phrase), "\(words) is kept from the bot")
            }
            return "eight answers, five that are not"
        }),
        ("approve.time-is-up", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            rig.tick(CallApprover.lasts + 2)
            try expect(rig.approver.note?.text.hasPrefix("The time to answer by voice is up") == true && rig.approver.phrase == nil, "\(rig.approver.stage)")
            rig.tick(1)
            try expect(rig.desk.offered.count == 1, "it was offered again by itself")
            return "after two minutes, the buttons"
        }),
        ("approve.changed-request", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            rig.request = ApproverRig.approval("r1", target: "rm -rf dist")
            rig.tick()
            try expect(rig.approver.phrase == nil, "the old phrase still stands for the changed request")
            try await rig.toListening()
            try expect(rig.desk.offered.count == 2 && rig.approver.phrase == "confirm cedar 52", "the changed one was not read out")
            rig.request = nil
            rig.tick()
            try expect(rig.approver.stage == .idle && rig.approver.cardVoice == nil, "answered elsewhere, it still listens")
            return "read out again as it is now; answered elsewhere, it ends"
        }),
        ("approve.no-answer", {
            let rig = ApproverRig(ApproverRig.approval("r1"))
            try await rig.toListening()
            rig.desk.fail = true
            try expect(await rig.say("confirm amber 47") == .answer, "the words went to the bot")
            try expect(rig.approver.note?.text.contains("did not answer") == true && rig.approver.cardVoice?.settled == nil, "\(rig.approver.note?.text ?? "")")
            let unread = ApproverRig(ApproverRig.approval("r1"))
            unread.tick()
            try expect(await waitUntil { unread.approver.stage == .ready }, "no read-back")
            unread.tick()
            unread.approver.readingEnded(whole: false, now: unread.now)
            try expect(unread.approver.phrase == nil && unread.approver.note?.text.contains("could not be read out") == true, "it listens for a request nobody heard")
            return "nothing is claimed; the buttons stay"
        }),
        ("approve.old-desktop", {
            let approver = CallApprover()
            approver.tick(request: ApproverRig.approval("r1"), canHear: true, floorFree: true)
            try expect(approver.request == nil && approver.stage == .idle && approver.cardVoice == nil, "something shows on a desktop without it")
            try expect(approver.spoken(from: Date(), over: false, voiceEnded: nil) == nil, "words were set aside")
            try expect(!approver.deaf && !approver.expectsAnswer(), "the call's microphone or turns changed")
            return "nothing shows and nothing changes"
        }),
        ("approve.waiting-in-the-chat", {
            let store = ChatStore.shared, id = "check-approve"
            defer { store.debugSetRun(id, nil) }
            var call = CallCenter.Session(uuid: UUID(), bot: CallCenter.chatCallBot)
            call.chatID = id
            call.chatCall = true
            try expect(CallSession.waitingApproval(call) == nil && CallSession.waitingApproval(nil) == nil, "something waits in an empty chat")
            store.debugSetRun(id, RunState(turnID: "t1", prompt: "Build it", request: ApproverRig.approval("r1")))
            try expect(CallSession.waitingApproval(call)?.voiceID == "r1", "the chat's request is not found")
            var question = ApproverRig.approval("q1")
            question.kind = .question
            store.debugSetRun(id, RunState(turnID: "t1", prompt: "Build it", request: question))
            try expect(CallSession.waitingApproval(call) == nil, "a question reads as an approval")
            return "the running turn's approval, never a question"
        }),
    ] }
}

// MARK: - The call screen with a made-up request

/// Call B, or a bot's call, with a made-up approval. `.tryIt` has a row of buttons that "say" things, for the tap tests.
struct CallApprovePage: View {
    enum Look: String { case reading, listening, unclear, approved, buttons, long, bot, tryIt = "try" }
    let look: Look

    private let chatID = "debug-call-approve"
    @State private var desk = MadeUpVoiceDesk()
    @State private var ear = MadeUpEar()
    @State private var waiting: [PendingRequest] = []
    @State private var toBot = 0
    /// Copied from the desk and the card, which the screen does not watch.
    @State private var sent = 0
    @State private var tapped = 0
    private var calls = CallCenter.shared
    private var voice = CallSession.shared

    init(look: Look) { self.look = look }

    private var requests: [PendingRequest] {
        let first = PendingRequest(
            id: "made-1", kind: .approval, channel: .permission, title: "Run a command",
            detail: look == .long ? "Delete the build folder, fetch the packages again and build the site from the start, because the last build used an old copy of the price list." : "Delete the build folder before building again.",
            target: look == .long ? "rm -rf build node_modules && npm ci && npm run build -- --mode production --base /shop/" : "rm -rf build",
            choices: [PendingRequest.Choice(id: "once", label: "Allow once", allows: true),
                      PendingRequest.Choice(id: "session", label: "Allow for this chat", allows: true, scope: "session"),
                      PendingRequest.Choice(id: "reject", label: "Deny", allows: false)])
        let second = PendingRequest(
            id: "made-2", kind: .approval, channel: .permission, title: "Send the email", detail: "To the bike shop, about Friday’s pick-up.", target: nil,
            choices: [PendingRequest.Choice(id: "once", label: "Allow once", allows: true), PendingRequest.Choice(id: "reject", label: "Deny", allows: false)])
        return look == .tryIt ? [first, second] : [first]
    }

    var body: some View {
        Group {
            if look == .bot {
                CallScreen(bot: SampleData.kip, state: CallChecks.listening, muted: false, speaker: true, level: nil, orb: .listening,
                           type: { _ in true }, approver: voice.approver,
                           minimize: {}, toggleSpeaker: {}, toggleMute: {}, hangUp: {}, tryAgain: {}, close: {})
            } else {
                CallBView(sessionID: chatID)
            }
        }
        .safeAreaInset(edge: .top) { if look == .tryIt { words } }
        .task { await run() }
    }

    private var words: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                say("Say phrase", sure: 0.95) { voice.approver.phrase ?? "" }
                say("Mumble", sure: 0.4) { voice.approver.phrase ?? "" }
                say("Say no", sure: 0.95) { "no" }
                say("Say other", sure: 0.95) { "what is the weather tomorrow" }
            }
            Text("Sent \(sent), to the bot \(toBot), tapped \(tapped)").font(KFont.ui(12)).foregroundStyle(Palette.inkFaint)
        }
        .padding(.horizontal, 8)
    }

    private func say(_ title: String, sure: Double, _ text: @escaping () -> String) -> some View {
        Button(title) {
            let said = text()
            ear.will(hear: CallHeard(text: said, confidence: sure, noise: false))
            Task {
                guard let spoken = voice.approver.spoken(from: Date(), over: false, voiceEnded: nil),
                      await voice.approver.hear(Data(), spoken) == .answer else { toBot += 1; return }
            }
        }
        .font(KFont.ui(12)).buttonStyle(.bordered).tint(Palette.gold)
    }

    private func run() async {
        CallSession.debugAnswers = []
        waiting = requests
        // The sample desktop's first read would end a turn put in place before it.
        try? await Task.sleep(for: .seconds(1))
        if look != .bot { voice.debugLive(calls.session?.uuid) }
        let approver = voice.approver
        desk.onAnswer = { result in
            guard look == .tryIt, result == "approved" || result == "declined" else { return }
            next(after: 0.8)
        }
        approver.open(desk: desk.routes, ear: ear, call: CallApprover.Call(
            read: { words in
                if look != .bot { voice.debugSpeak(words) }
                guard look != .reading else { return }
                Task {
                    // Long enough for a tap to land while it reads.
                    try? await Task.sleep(for: .seconds(look == .tryIt ? 3 : 0.2))
                    approver.readingEnded(whole: true)
                    if look != .bot { voice.debugSpeak(nil) }
                }
            },
            stopReading: { if look != .bot { voice.debugSpeak(nil) } }, changed: {}))
        show()
        var answered = 0, pictured = false
        while !Task.isCancelled {
            approver.tick(request: look == .bot ? waiting.first : ChatStore.shared.runs[chatID]?.request,
                          canHear: !calls.muted && look != .buttons, floorFree: true)
            if sent != desk.sent.count { sent = desk.sent.count }
            if tapped != CallSession.debugAnswers.count { tapped = CallSession.debugAnswers.count }
            if CallSession.debugAnswers.count > answered {
                answered = CallSession.debugAnswers.count
                // The answered card stays long enough for a check on a slow machine to read it.
                next(after: 4)
            }
            if !pictured, approver.stage == .listening, look == .unclear || look == .approved {
                pictured = true
                ear.will(hear: CallHeard(text: approver.phrase ?? "", confidence: look == .approved ? 0.95 : 0.4, noise: false))
                if let spoken = approver.spoken(from: Date(), over: false, voiceEnded: nil) { _ = await approver.hear(Data(), spoken) }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func show() {
        guard look != .bot else { return }
        var run = RunState(turnID: "debug-call-turn", prompt: "Clean the build and run it again", request: waiting.first)
        run.steps = [StepLine(id: "s1", text: "Read the build script", done: true)]
        ChatStore.shared.debugSetRun(chatID, run)
    }

    /// The desktop took an answer: the next request, or none.
    private func next(after seconds: Double) {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !waiting.isEmpty { waiting.removeFirst() }
            show()
        }
    }
}
#endif
