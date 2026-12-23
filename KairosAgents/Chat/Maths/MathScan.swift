import Foundation

// Maths in a reply, part 1: finding it. A formula is written `\( \)` or `$ $` inside a line, `\[ \]`, `$$ $$` or a
// ```math / ```latex fence on its own. Money, shell names and code are never maths. The rules are the desktop's
// (jarvis-app static/js/chatMathModel.js), so one reply reads the same on both: change them together.

nonisolated enum MathScan {
    /// One formula in a piece of text: where it is (character offsets, marks included) and what is inside the marks.
    nonisolated struct Span: Equatable, Sendable {
        var start: Int
        var end: Int
        var tex: String
        var display: Bool
    }

    nonisolated struct Found: Sendable {
        var spans: [Span] = []
        /// The first mark that opens a formula nothing closes: a streaming reply is shown only up to here.
        var open: Int?
        /// The first `$$` or `\[` nothing closes on this text: its other half may be on a later line.
        var openDisplay: Int?
    }

    /// A quick no for nearly every line: maths needs a dollar sign or a backslash.
    static func mayHold(_ text: String) -> Bool { text.utf8.contains { $0 == 36 || $0 == 92 } }

    static func isMathFence(_ language: String) -> Bool { ["math", "latex"].contains(language.lowercased()) }

    // MARK: Finding formulas in one piece of text

    static func scan(_ c: [Character]) -> Found {
        var found = Found()
        let n = c.count
        var i = 0
        while i < n {
            switch c[i] {
            case "`":
                i = afterCode(c, from: i)
            case "]" where i + 1 < n && c[i + 1] == "(":
                // A link's address.
                var j = i + 2
                while j < n && c[j] != ")" && c[j] != "\n" { j += 1 }
                i = j < n && c[j] == ")" ? j + 1 : i + 2
            case "h" where starts(c, at: i, "http://") || starts(c, at: i, "https://"):
                while i < n && !c[i].isWhitespace && c[i] != ")" { i += 1 }
            case "\\":
                guard i + 1 < n else {
                    if found.open == nil { found.open = i }
                    return found
                }
                guard c[i + 1] == "(" || c[i + 1] == "[" else { i += 2; continue }
                let display = c[i + 1] == "["
                if let end = closing(c, from: i + 2, mark: display ? "\\]" : "\\)") {
                    let inside = String(c[(i + 2)..<end])
                    if bracketsAreMaths(inside, block: display) {
                        found.spans.append(Span(start: i, end: end + 2, tex: trimmed(inside), display: display))
                        i = end + 2
                    } else {
                        i += 2
                    }
                } else {
                    let rest = String(c[(i + 2)...])
                    if found.open == nil, trimmed(rest).count <= 3 || bracketsAreMaths(rest, block: display), !hasGap(rest) { found.open = i }
                    if display { found.openDisplay = i; return found }
                    i += 2
                }
            case "$":
                var run = i
                while run < n && c[run] == "$" { run += 1 }
                if run - i > 2 { i = run; continue }
                if run - i == 2 {
                    if let end = closing(c, from: i + 2, mark: "$$") {
                        let inside = String(c[(i + 2)..<end])
                        if !trimmed(inside).isEmpty, inside.count <= longest, !hasGap(inside) {
                            found.spans.append(Span(start: i, end: end + 2, tex: trimmed(inside), display: true))
                            i = end + 2
                        } else {
                            i += 2
                        }
                        continue
                    }
                    if found.open == nil, !hasGap(String(c[(i + 2)...])) { found.open = i }
                    found.openDisplay = i
                    return found
                }
                // One dollar: money unless everything says otherwise.
                if i > 0, isWord(c[i - 1]) { i += 1; continue }
                if let end = closing(c, from: i + 1, mark: "$") {
                    // The closing dollar touches the formula and nothing that would make it a price or a name ("$HOME/$USER").
                    let inside = String(c[(i + 1)..<end])
                    if end + 1 == n || !(isWord(c[end + 1]) || c[end + 1] == "$"), dollarsAreMaths(inside) {
                        found.spans.append(Span(start: i, end: end + 1, tex: inside, display: false))
                        i = end + 1
                        continue
                    }
                } else if found.open == nil, dollarMayStillClose(String(c[(i + 1)...])) {
                    found.open = i
                }
                i += 1
            default:
                i += 1
            }
        }
        return found
    }

    /// A streaming reply up to a formula that has not finished arriving, so its source never flashes past.
    static func holdBack(_ text: String) -> String {
        guard mayHold(text) else { return text }
        let c = Array(text)
        guard let cut = scan(c).open else { return text }
        var kept = String(c[..<cut])
        while kept.last?.isWhitespace == true { kept.removeLast() }
        return kept
    }

    private static func starts(_ c: [Character], at i: Int, _ word: String) -> Bool {
        let w = Array(word)
        return i + w.count <= c.count && Array(c[i..<(i + w.count)]) == w
    }

    /// Past a run of code: the same number of backticks closes it. An unclosed run is plain text.
    private static func afterCode(_ c: [Character], from i: Int) -> Int {
        var start = i
        while start < c.count && c[start] == "`" { start += 1 }
        var j = start
        while j < c.count {
            guard c[j] == "`" else { j += 1; continue }
            var end = j
            while end < c.count && c[end] == "`" { end += 1 }
            if end - j == start - i { return end }
            j = end
        }
        return start
    }

    /// Where a closing mark is, past anything a backslash escapes.
    private static func closing(_ c: [Character], from: Int, mark: String) -> Int? {
        let mark = Array(mark)
        var i = from
        while i + mark.count <= c.count {
            if c[i] == mark[0], mark.count == 1 || c[i + 1] == mark[1] { return i }
            i += c[i] == "\\" ? 2 : 1
        }
        return nil
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func isWord(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber || c == "_") }
    /// A blank line: no formula goes across one.
    private static func hasGap(_ text: String) -> Bool { has(text, "\\n[ \\t]*\\n") }

    // MARK: What reads as maths

    private static let longest = 8000
    private static let signs = "[\\\\^_=<>+*|{}]"

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    /// The words left once commands (`\frac`, `\text{…}`) are out of it.
    private static func bare(_ tex: String) -> String {
        var out = tex
        for pattern in ["\\\\(?:text[a-z]*|mathrm|mathit|mathbf|mathsf|operatorname\\*?|mbox)\\s*\\{[^{}]*\\}", "\\\\[a-zA-Z]+", "[_^]\\{[^{}]*\\}"] {
            out = out.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return out
    }

    /// Between single dollars: a formula, or two prices with words between them?
    static func dollarsAreMaths(_ tex: String) -> Bool {
        guard let first = tex.first, let last = tex.last, !first.isWhitespace, !last.isWhitespace, tex.count <= longest, !hasGap(tex), !tex.contains("`") else { return false }
        let words = bare(tex)
        if has(tex, "^[0-9]"), has(words, "[A-Za-z]{3,}|\\s[A-Za-z]{2,}(?:\\s|$)") { return false }
        if has(tex, signs) { return true }
        return !(tex.contains(where: \.isWhitespace) && has(words, "(?:^|\\s)[A-Za-z]{2,}(?=[\\s,.;:]|$)"))
    }

    /// Between `\( \)` or `\[ \]`: Markdown also escapes plain brackets this way ("\[1\]", "\(optional\)").
    static func bracketsAreMaths(_ tex: String, block: Bool) -> Bool {
        let inner = trimmed(tex)
        guard !inner.isEmpty, inner.count <= longest, !hasGap(inner) else { return false }
        if has(inner, signs) { return true }
        if block { return has(inner, "[-/]") && has(inner, "[A-Za-z]") && !has(inner, "[A-Za-z]{3,}") }
        return !has(inner, "[A-Za-z]{3,}")
    }

    /// Whether one open dollar at the end of a streaming reply can still be a formula: three characters, or once a maths
    /// sign follows. A price goes straight to the screen.
    private static func dollarMayStillClose(_ tex: String) -> Bool {
        guard let first = tex.first else { return true }
        if first.isWhitespace || tex.contains("\n") || tex.count > 400 { return false }
        if first.isASCII, first.isNumber {
            if !has(tex, "[\\\\^_=]") { return false }
        } else if tex.count > 3, !has(tex, "[\\\\^_=+]") {
            return false
        }
        return dollarsAreMaths(trimmed(tex))
    }

    // MARK: Formulas over several lines

    /// The reply's lines with every `$$ … $$` and `\[ … \]` pulled onto one line, so a formula's own lines are not
    /// read as list items or headings. `open` is a formula at the end of a streaming reply (`arriving`) that nothing
    /// closes yet; in a finished one an open mark is only text.
    static func joined(_ text: String, arriving: Bool = false) -> (lines: [String], open: String?) {
        let lines = text.components(separatedBy: "\n")
        var out: [String] = []
        var fenced = false
        var i = 0
        while i < lines.count {
            var line = lines[i]
            if trimmed(line).hasPrefix("```") {
                fenced.toggle()
                out.append(line)
                i += 1
                continue
            }
            guard !fenced, mayHold(line) else {
                out.append(line)
                i += 1
                continue
            }
            var next = i + 1
            while true {
                let c = Array(line)
                guard let at = scan(c).openDisplay else { break }
                let mark = c[at] == "$" ? "$$" : "\\]"
                let head = String(c[..<at])
                let quoted = trimmed(head).hasPrefix(">")
                var body = [withoutComment(Array(c[(at + 2)...]))]
                var rest: String?
                var k = next
                while k < lines.count {
                    var inner = trimmed(lines[k])
                    if quoted, inner.hasPrefix(">") { inner = trimmed(String(inner.dropFirst())) }
                    if inner.isEmpty || inner.hasPrefix("```") { break }
                    k += 1
                    let chars = Array(inner)
                    if let end = closing(chars, from: 0, mark: mark) {
                        body.append(withoutComment(Array(chars[..<end])))
                        rest = String(chars[(end + 2)...])
                        break
                    }
                    body.append(withoutComment(chars))
                }
                let inside = trimmed(body.joined(separator: " "))
                let reads = mark == "$$" ? !inside.isEmpty : bracketsAreMaths(inside, block: true)
                if let rest {
                    guard reads else { break }
                    line = head + String(c[at..<(at + 2)]) + " " + inside + " " + mark + rest
                    next = k
                    continue
                }
                // Only the very end of a reply is held back.
                let ends = lines[k...].allSatisfy { trimmed($0).isEmpty } && lines.count - k <= 1
                if arriving, ends, reads || inside.count <= 3 {
                    if !isMark(head) { out.append(head) }
                    return (out, inside)
                }
                break
            }
            out.append(line)
            i = next
        }
        return (out, nil)
    }

    /// Nothing before the formula but a list or quote mark.
    private static func isMark(_ head: String) -> Bool {
        let text = trimmed(head)
        if text.isEmpty || [">", "-", "*", "+"].contains(text) { return true }
        guard let last = text.last, last == "." || last == ")" else { return false }
        return text.dropLast().allSatisfy(\.isNumber)
    }

    /// TeX drops everything after an unescaped % on a line.
    private static func withoutComment(_ c: [Character]) -> String {
        var i = 0
        while i < c.count {
            if c[i] == "\\" { i += 2; continue }
            if c[i] == "%" { return String(c[..<i]) }
            i += 1
        }
        return String(c)
    }

    /// The fence's inside without a second set of marks around it.
    static func unwrapped(_ source: String) -> String {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("$$", "$$"), ("\\[", "\\]"), ("\\(", "\\)"), ("$", "$")]
        where text.count > open.count + close.count && text.hasPrefix(open) && text.hasSuffix(close) {
            let inside = String(text.dropFirst(open.count).dropLast(close.count))
            if !inside.contains(open) { return inside.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return text
    }

    /// The formulas of a fence: one, or several with a blank line between them.
    static func formulas(_ source: String) -> [String] {
        var out: [String] = []
        var current: [String] = []
        for raw in source.components(separatedBy: "\n") {
            let line = withoutComment(Array(raw)).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !current.isEmpty {
                    out.append(current.joined(separator: " "))
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { out.append(current.joined(separator: " ")) }
        return out.map(unwrapped)
    }

    // MARK: Blocks and table cells

    nonisolated enum Piece: Equatable, Sendable { case text(String), maths(String) }

    /// A paragraph cut around the formulas that stand on their own.
    static func pieces(_ text: String) -> [Piece] {
        guard mayHold(text) else { return [.text(text)] }
        let c = Array(text)
        let spans = scan(c).spans.filter(\.display)
        guard !spans.isEmpty else { return [.text(text)] }
        var out: [Piece] = []
        var at = 0
        func add(_ range: Range<Int>) {
            let words = String(c[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { out.append(.text(words)) }
        }
        for span in spans {
            add(at..<span.start)
            var tex = span.tex
            at = span.end
            // The full stop or comma after a formula stays with it.
            if at < c.count, ".,;:".contains(c[at]), at + 1 == c.count || c[at + 1].isWhitespace {
                tex += c[at] == ":" ? "\\colon" : String(c[at])
                at += 1
            }
            out.append(.maths(tex))
        }
        add(at..<c.count)
        return out
    }

    /// A table row's cells. A bar inside a formula (`$|x|$`, `$P(A \| B)$`) does not start a new cell.
    static func cells(_ row: String) -> [String] {
        let c = Array(row)
        var owner = [Bool](repeating: false, count: c.count)
        for span in scan(c).spans {
            var depth = 0
            var loose = 0
            for i in span.start..<span.end {
                if "([{".contains(c[i]) { depth += 1 }
                if ")]}".contains(c[i]) { depth -= 1 }
                if c[i] == "|", c[i - 1] != "\\", depth == 0 { loose += 1 }
            }
            if loose % 2 == 0 { for i in span.start..<span.end { owner[i] = true } }
        }
        var out: [String] = []
        var cell = ""
        for i in c.indices {
            if c[i] == "|", !owner[i] {
                out.append(cell)
                cell = ""
            } else if owner[i], c[i] == "\\", i + 1 < c.count, c[i + 1] == "|" {
                continue
            } else {
                cell.append(c[i])
            }
        }
        out.append(cell)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
