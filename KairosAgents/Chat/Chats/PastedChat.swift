import Foundation

#if DEBUG
/// Made-up chats with whole call transcripts pasted into them, in the size and shape of a chat from a field report. They are
/// read the way a desktop's chat is: as its JSON, through `TranscriptParsing`.
nonisolated enum PastedChat {
    /// "c-pasted": 116 messages, 17 of the person's own 42,000 to 100,000 characters long (700 to 2,000 lines).
    /// "c-pasted-one": 276 messages, one of 99,000. "c-pasted-short": 24, one of 73,000.
    /// "c-prose": nothing pasted, but every answer is 8,000 characters. "c-pasted-reply": an answer of 90,000, and a line of 60,000.
    static func entries(_ id: String) -> [TranscriptEntry]? {
        guard let messages = messages(id),
              let data = try? JSONSerialization.data(withJSONObject: messages),
              let read = try? KJSON.decode([ChatMessageDTO].self, from: data) else { return nil }
        return TranscriptParsing.entries(read, modelName: "Sonnet")
    }

    static func messages(_ id: String) -> [[String: Any]]? {
        switch id {
        case "c-pasted": return chat(pairs: 58, pasted: spread)
        case "c-pasted-one": return chat(pairs: 138, pasted: [130: (99_000, 1_900)])
        case "c-pasted-short": return chat(pairs: 12, pasted: [4: (73_000, 1_400)])
        case "c-prose": return chat(pairs: 58, pasted: [:], answer: 8_000)
        case "c-pasted-reply": return chat(pairs: 6, pasted: [2: (60_000, 1)], replies: [4: (90_000, 1_800)])
        default: return nil
        }
    }

    /// Which of the person's messages are transcripts: characters and lines. The last two have nearly the same words.
    static let spread: [Int: (characters: Int, lines: Int)] = {
        var out: [Int: (characters: Int, lines: Int)] = [:]
        for n in 0..<15 { out[2 + n * 3] = (42_000 + n * 3_900, 700 + n * 88) }
        out[54] = (100_000, 2_000)
        out[55] = (99_800, 1_996)
        return out
    }()

    private static let tools = ["Read", "Bash", "Grep", "WebSearch"]

    static func chat(pairs: Int, pasted: [Int: (characters: Int, lines: Int)], answer: Int = 3_000,
                     replies: [Int: (characters: Int, lines: Int)] = [:]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        let start = 1_760_000_000.0
        for n in 0..<pairs {
            let at = start + Double(n) * 600
            var words = "Question \(n). "
            if let size = pasted[n] {
                words = transcript(n == 55 ? 54 : n, characters: size.characters, lines: size.lines)
            } else {
                words += filler(180, from: n * 37)
            }
            out.append(["role": "user", "content": words, "ts": at, "status": NSNull()])
            var steps: [[String: Any]] = []
            for step in 0..<(n % 26) {
                let began: Double = at + Double(step)
                let target = "notes/shop-\(step).md"
                let one: [String: Any] = ["name": tools[step % 4], "target": target, "ok": step % 9 != 8, "started_at": began, "ended_at": began + 0.8]
                steps.append(one)
            }
            let reply: String
            if let size = replies[n] { reply = transcript(n, characters: size.characters, lines: size.lines) } else { reply = prose(n, characters: answer) }
            var saved: [String: Any] = ["role": "assistant", "content": reply, "ts": at + 40, "status": "complete"]
            if !steps.isEmpty { saved["work"] = ["steps": steps, "seconds": 40] }
            out.append(saved)
        }
        return out
    }

    /// A pasted transcript: mostly short lines, one in fifty 400 to 1,300 characters long, a few list lines, links and emoji.
    static func transcript(_ number: Int, characters: Int, lines count: Int) -> String {
        let first = "Call \(number), written down.", last = "End of call \(number)."
        guard count > 2 else { return first + " " + filler(characters - first.count - last.count - 2, from: number) + " " + last }
        func long(_ line: Int) -> Int? { line % 50 == 7 ? 400 + (line * 37) % 901 : nil }
        let middle = count - 2
        let taken = (0..<middle).compactMap(long)
        let given: Int = first.count + last.count + count - 1 + taken.reduce(0, +)
        let short: Int = max(8, (characters - given) / max(1, middle - taken.count))
        var out = [first]
        for line in 0..<middle {
            var words = filler(long(line) ?? short, from: line * 131 + number * 17)
            if line % 18 == 3 { words = "- " + words.dropFirst(2) }
            if line % 400 == 11 { words = "https://example.com/call/\(line) " + words }
            if line % 300 == 5 { words = "🚲 " + words.dropFirst(2) }
            out.append(words)
        }
        out.append(last)
        let made = out.joined(separator: "\n")
        // What rounding left over goes on the line before the last.
        guard made.count < characters else { return made }
        out[count - 2] += " " + filler(characters - made.count - 1, from: 5)
        return out.joined(separator: "\n")
    }

    private static func prose(_ number: Int, characters: Int) -> String {
        var out = "## Answer \(number)\n\n"
        var part = 0
        while out.count < characters - 60 {
            let words = filler(420, from: number * 29 + part * 311)
            out += part % 3 == 2 ? "- \(words.prefix(90))\n- \(words.suffix(120))\n\n" : "Part \(part). \(words)\n\n"
            part += 1
        }
        return out + "That is all of answer \(number)."
    }

    private static let source = Array("""
    Mechanic: the chain is worn and the back brake rubs, so I would change both before the weekend. \
    Customer: how long will that take, and can I ride it home today? Mechanic: about an hour, and yes, if the new cable is in stock. \
    Customer: good, then please check the lights too, one of them went out on the way here. 
    """.utf8)

    static func filler(_ length: Int, from: Int) -> String {
        guard length > 0 else { return "" }
        let made = (0..<length).map { source[(from + $0) % source.count] }
        return String(decoding: made, as: UTF8.self)
    }
}
#endif
