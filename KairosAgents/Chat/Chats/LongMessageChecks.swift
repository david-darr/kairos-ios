#if DEBUG
import Foundation

/// Long messages in pieces: nothing is lost, nothing is longer than a piece, and short ones are left alone. All made up.
enum LongMessageChecks {
    private static func letters(_ text: String) -> [Character] { text.filter { !$0.isWhitespace } }

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("long.the-shape", {
                let entries = PastedChat.entries("c-pasted") ?? []
                let mine = entries.filter(\.isUser), long = mine.filter { $0.text.count >= 42_000 }
                let total = entries.reduce(0) { $0 + $1.text.count }
                try expect(entries.count == 116 && mine.count == 58 && long.count == 17, "\(entries.count), \(mine.count), \(long.count)")
                try expect((1_300_000...1_480_000).contains(total), "\(total) characters")
                for entry in long {
                    let lines = entry.text.components(separatedBy: "\n")
                    try expect(entry.text.count <= 100_000 && (690...2_000).contains(lines.count), "\(entry.text.count) characters, \(lines.count) lines")
                    let longest = lines.map(\.count).max() ?? 0
                    try expect((400...2_000).contains(longest), "a line of \(longest)")
                }
                try expect(entries.map(\.steps.count).max() == 25, "steps")
                return "\(total) characters in 116 messages, 17 long ones"
            }),
            ("long.pieces-lose-nothing", {
                var count = 0
                let family = "👩‍👩‍👧‍👦"
                let texts = [PastedChat.transcript(1, characters: 100_000, lines: 2_000), PastedChat.transcript(2, characters: 60_000, lines: 1),
                             String(repeating: "a", count: 10_001), String(repeating: family, count: 5_000), String(repeating: "\n", count: 500),
                             String(repeating: "one\r\ntwo\r\n", count: 400), "short\n" + String(repeating: "word ", count: 3_000), " " + String(repeating: "b", count: 4_000)]
                for text in texts {
                    let pieces = LongText.pieces(text)
                    try expect(letters(pieces.joined()) == letters(text), "“\(text.prefix(20))” lost something")
                    // One break or space per piece at the most, the one it was cut at.
                    try expect(pieces.reduce(pieces.count) { $0 + $1.count } >= text.count, "“\(text.prefix(20))” lost more than its cuts")
                    for piece in pieces { try expect(LongText.fits(piece, LongText.piece), "a piece of \(piece.count) characters") }
                    count += pieces.count
                }
                return "\(texts.count) texts, \(count) pieces"
            }),
            ("long.short-stays-whole", {
                let whole = PastedChat.filler(2_000, from: 0), over = PastedChat.filler(2_001, from: 0)
                func lines(_ n: Int) -> String { (1...n).map { "Line \($0)" }.joined(separator: "\n") }
                func head(_ text: String) -> String? { LongText.head(text, over: LongText.sent, to: LongText.sentHead) }
                try expect(head("") == nil && head("Hello") == nil && head(whole) == nil && head(lines(40)) == nil, "a short one is cut")
                let cut = try unwrap(head(over)), few = try unwrap(head(lines(41)))
                try expect(cut.count <= 1_000 && cut.count > 900 && over.hasPrefix(cut), "\(cut.count) characters")
                try expect(few == lines(20), "\(few.suffix(20))")
                try expect(LongText.short("Hello") == "Hello" && LongText.short(over) == cut + " …", "the line without a button")
                return "2,000 characters or 40 lines whole; past that 20 lines"
            }),
            ("long.blocks", {
                let words = PastedChat.filler(9_000, from: 0), code = (1...500).map { "let a\($0) = \($0)" }.joined(separator: "\n")
                let rows = (1...130).map { ["\($0)", "x"] }
                let short: [MarkdownText.Block] = [.paragraph("a"), .code(language: "", text: "b"), .rule, .table(header: ["a"], rows: [["b"]])]
                try expect(LongText.split(short) == short, "short blocks changed")
                let split = LongText.split([.quote(words), .bullet(text: words, depth: 1, checked: nil), .code(language: "swift", text: code), .table(header: ["n", "v"], rows: rows)])
                var seenRows = 0, seenLines = 0, bullets = 0
                for block in split {
                    switch block {
                    case .quote(let text), .paragraph(let text): try expect(LongText.fits(text, LongText.piece), "\(text.count) characters")
                    case .bullet(let text, _, _): bullets += 1; try expect(LongText.fits(text, LongText.piece), "\(text.count) characters")
                    case .code(let language, let text): try expect(language == "swift" && LongText.fits(text, LongText.codePiece), "code"); seenLines += text.components(separatedBy: "\n").count
                    case .table(let header, let rows): try expect(header == ["n", "v"] && rows.count <= LongText.tablePiece, "table"); seenRows += rows.count
                    default: throw CheckFailed("\(block)")
                    }
                }
                try expect(bullets == 1 && seenRows == 130 && seenLines == 500, "\(bullets) bullets, \(seenRows) rows, \(seenLines) lines")
                return "\(split.count) blocks of 4"
            }),
            ("long.diagram", {
                let small = "graph TD\nA[Start] --> B{Open?}\nB -->|yes| C(Done)"
                let huge = "graph TD\n" + (0..<300).map { "n\($0) --> n\($0 + 1)" }.joined(separator: "\n")
                try expect(FlowDiagram.parse(small)?.nodes.count == 3 && FlowDiagram.parse(huge) == nil, "which one is drawn")
                return "3 steps drawn, 301 as their source"
            }),
            ("long.one-line", {
                let line = ChatFormat.oneLine(PastedChat.transcript(3, characters: 100_000, lines: 2_000))
                try expect(line.count == 140 && !line.contains("\n"), line)
                return "140 characters of 100,000"
            }),
        ])
    }

    private static func unwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw CheckFailed("nothing there") }
        return value
    }
}
#endif
