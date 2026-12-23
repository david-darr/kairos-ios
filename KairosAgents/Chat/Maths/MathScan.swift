import Foundation

// Maths in a reply, part 1: finding it. A formula is written `\( \)` or `$ $` inside a line, `\[ \]`, `$$ $$` or a
// ```math / ```latex fence on its own. Money, shell names and code are never maths. The desktop follows the same rules.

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
                if let end = closing(c, from: i + 2, mark: display ? "]" : ")") {
                    let inside = Array(c[(i + 2)..<end])
                    if readsAsMarked(inside, brackets: true) {
                        found.spans.append(Span(start: i, end: end + 2, tex: trimmed(inside), display: display))
                        i = end + 2
                    } else {
                        i += 2
                    }
                } else {
                    if found.open == nil, mayStillClose(Array(c[(i + 2)...])) { found.open = i }
                    if display { found.openDisplay = i; return found }
                    i += 2
                }
            case "$":
                var run = i
                while run < n && c[run] == "$" { run += 1 }
                if run - i > 2 { i = run; continue }
                if run - i == 2 {
                    if let end = closingDollars(c, from: i + 2) {
                        let inside = Array(c[(i + 2)..<end])
                        if readsAsMarked(inside, brackets: false) {
                            found.spans.append(Span(start: i, end: end + 2, tex: trimmed(inside), display: true))
                            i = end + 2
                        } else {
                            i += 2
                        }
                        continue
                    }
                    if found.open == nil, mayStillClose(Array(c[(i + 2)...])) { found.open = i }
                    found.openDisplay = i
                    return found
                }
                // One dollar: money unless everything says otherwise.
                if i > 0, c[i - 1].isASCII, c[i - 1].isLetter || c[i - 1].isNumber { i += 1; continue }
                var end = i + 1
                while end < n, c[end] != "$", c[end] != "\n", c[end] != "`" { end += c[end] == "\\" ? 2 : 1 }
                if end < n, c[end] == "$" {
                    let inside = Array(c[(i + 1)..<end])
                    let next: Character? = end + 1 < n ? c[end + 1] : nil
                    if let first = inside.first, let last = inside.last, !first.isWhitespace, !last.isWhitespace,
                       next != "$", !(next?.isNumber ?? false), looksLikeMaths(inside) {
                        found.spans.append(Span(start: i, end: end + 1, tex: String(inside), display: false))
                        i = end + 1
                        continue
                    }
                } else if end >= n, found.open == nil, dollarMayStillClose(Array(c[(i + 1)...])) {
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
        let found = scan(c)
        guard let cut = [found.open, found.openDisplay].compactMap({ $0 }).min() else { return text }
        // An open `$$` followed by plain words is not maths and is not held.
        if found.open == nil, let display = found.openDisplay, !mayStillClose(Array(c[min(c.count, display + 2)...])) { return text }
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

    /// The backslash of `\)` or `\]`. A blank line ends the search.
    private static func closing(_ c: [Character], from i: Int, mark: Character) -> Int? {
        var j = i
        while j < c.count {
            if c[j] == "\\" {
                if j + 1 < c.count && c[j + 1] == mark { return j }
                j += 2
                continue
            }
            if c[j] == "\n" && j + 1 < c.count && c[j + 1] == "\n" { return nil }
            j += 1
        }
        return nil
    }

    private static func closingDollars(_ c: [Character], from i: Int) -> Int? {
        var j = i
        while j < c.count {
            if c[j] == "\\" { j += 2; continue }
            if c[j] == "$" && j + 1 < c.count && c[j + 1] == "$" { return j }
            if c[j] == "\n" && j + 1 < c.count && c[j + 1] == "\n" { return nil }
            j += 1
        }
        return nil
    }

    private static func trimmed(_ c: [Character]) -> String {
        String(c).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: What reads as maths

    /// Small words that belong to a sentence, never to a formula: "$5 and 10$".
    private static let smallWords: Set<String> = [
        "and", "or", "to", "of", "in", "is", "at", "by", "for", "the", "per", "with", "than", "from", "on", "as", "if",
        "it", "be", "we", "a", "an", "are", "was", "not", "off", "each", "vs", "via", "but", "so",
    ]
    private static let operators = Set<Character>("+-*/=<>^_|!≤≥≠≈×·÷±∞∈∉→⇒√∑∫∏−∂∇⊂⊆∪∩")

    private static func letterRuns(_ c: [Character]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var i = 0
        while i < c.count {
            guard c[i].isLetter else { i += 1; continue }
            let start = i
            while i < c.count && c[i].isLetter { i += 1 }
            runs.append(start..<i)
        }
        return runs
    }

    private static func hasCommand(_ c: [Character]) -> Bool {
        for i in c.indices.dropLast() where c[i] == "\\" {
            if c[i + 1].isLetter || "{},;:!|\\".contains(c[i + 1]) { return true }
        }
        return false
    }

    /// The inside of a lone `$…$`: a command, or symbols that make sense together. Words, prices and shell names do not.
    static func looksLikeMaths(_ c: [Character]) -> Bool {
        guard let first = c.first, let last = c.last else { return false }
        if c.contains("`") { return false }
        if hasCommand(c) { return true }
        if c.contains(where: { "\"#@&?~;$“”‘’".contains($0) }) { return false }
        if c.count == 1 { return first.isLetter || first.isNumber || "<>=+−".contains(first) }
        if "/,:*).".contains(first) { return false }
        if "+-*/=<>,:(".contains(last), c.count < 2 || !"^_".contains(c[c.count - 2]) { return false }
        if last == "|", c.filter({ $0 == "|" }).count % 2 == 1 { return false }
        var depth = 0
        for ch in c {
            if "([{".contains(ch) { depth += 1 }
            if ")]}".contains(ch) { depth -= 1 }
            if depth < 0 { return false }
        }
        guard depth == 0 else { return false }

        let runs = letterRuns(c)
        let words = runs.map { String(c[$0]) }
        // "a" is a variable, unless longer words stand around it.
        let sentence = !c.contains("=") && words.contains { $0.count > 1 }
        if words.contains(where: { smallWords.contains($0.lowercased()) && ($0.count > 1 || ($0 == "a" && sentence)) }) { return false }
        for run in runs where run.count >= 3 && run.upperBound < c.count {
            // `my_var` and "follow-up" are names and words.
            if c[run.upperBound] == "_", !["log", "lim", "max", "min", "sup", "inf"].contains(String(c[run])) { return false }
            if c[run.upperBound] == "-", let next = runs.first(where: { $0.lowerBound == run.upperBound + 1 }), next.count >= 2 { return false }
        }
        for run in runs where run.count == 2 && run.upperBound < c.count && c[run.upperBound] == "_" {
            if let next = runs.first(where: { $0.lowerBound == run.upperBound + 1 }), next.count >= 2 { return false }
        }
        let used = Set(c).intersection(operators)
        let call = zip(c, c.dropFirst()).contains { $0.isLetter && $1 == "(" }
        if used.isEmpty && !call {
            if last == "." { return false }
            if runs.count == 1, runs[0].count == c.count { return c.count <= 3 }
            return words.allSatisfy { $0.count <= 2 }
        }
        if words.contains(where: { $0.count >= 4 }), !call, used.isSubset(of: ["-", "/", "!", "|"]) { return false }
        return true
    }

    /// Inside `\( \)`, `\[ \]` or `$$ $$` the marks already say maths; only plain words ("\[sic\]") and a footnote
    /// number ("\[1\]") are turned away.
    static func readsAsMarked(_ c: [Character], brackets: Bool) -> Bool {
        let body = c.filter { !$0.isWhitespace }
        guard !body.isEmpty else { return false }
        if hasCommand(c) { return true }
        if brackets, c.count == body.count, c.count <= 3, body.allSatisfy(\.isNumber), c.first != nil { return false }
        if body.contains(where: { $0.isNumber || operators.contains($0) }) { return true }
        return letterRuns(c).allSatisfy { $0.count <= 2 } || (body.count <= 3)
    }

    /// Whether an open `\(`, `\[` or `$$` can still turn out to be maths: not a long run, not a sentence.
    static func mayStillClose(_ c: [Character]) -> Bool {
        if c.count > 4000 { return false }
        if c.allSatisfy(\.isWhitespace) || hasCommand(c) { return true }
        if c.last == "\\" { return true }
        if c.contains(where: { operators.contains($0) }) { return true }
        return letterRuns(c).allSatisfy { $0.count <= 3 }
    }

    /// The same for one open dollar, where money is the likelier reading: held only while it is short and has no words.
    static func dollarMayStillClose(_ c: [Character]) -> Bool {
        guard let first = c.first else { return true }
        if first.isWhitespace || c.count > 160 || c.contains("\n") { return false }
        if first.isNumber, c.contains(where: \.isWhitespace), !c.contains(where: { "\\^_=".contains($0) }) { return false }
        // Letters that are part of a command, or inside \text{…}, are not words.
        var i = 0
        while i < c.count {
            if c[i] == "\\" {
                i += 1
                let start = i
                while i < c.count && c[i].isLetter { i += 1 }
                if i == start { i += 1; continue }
                if String(c[start..<i]).hasPrefix("text") || String(c[start..<i]).hasPrefix("operatorname") {
                    while i < c.count && c[i] != "}" { i += 1 }
                }
                continue
            }
            var end = i
            while end < c.count && c[end].isLetter { end += 1 }
            if end - i >= 3 { return false }
            i = max(end, i + 1)
        }
        return true
    }

    // MARK: Formulas over several lines

    /// The reply's lines with every `$$ … $$` and `\[ … \]` pulled onto one line, so a formula's own lines are not
    /// read as list items or headings. `open` is a formula at the very end that nothing closes: still arriving in a
    /// streaming reply (`arriving`), or left unfinished in a whole one.
    static func joined(_ text: String, arriving: Bool = false) -> (lines: [String], open: String?) {
        let lines = text.components(separatedBy: "\n")
        var out: [String] = []
        var fenced = false
        var i = 0
        while i < lines.count {
            var line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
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
                let dollars = c[at] == "$"
                let head = String(c[..<at])
                let bare = isMark(head)
                let quoted = head.trimmingCharacters(in: .whitespaces).hasPrefix(">")
                var body = [withoutComment(Array(c[(at + 2)...]))]
                var k = next
                var rest: String?
                var gap = false
                while k < lines.count, k - next < 300 {
                    var inner = lines[k].trimmingCharacters(in: .whitespacesAndNewlines)
                    if inner.hasPrefix("```") { break }
                    if quoted, inner.hasPrefix(">") { inner = String(inner.dropFirst()) }
                    k += 1
                    if inner.isEmpty {
                        // A blank line ends a sentence's formula; one that has its own lines may hold a gap.
                        if !bare { k -= 1; break }
                        if body.contains(where: { !$0.allSatisfy(\.isWhitespace) }) { gap = true }
                        continue
                    }
                    let chars = Array(inner)
                    if let end = dollars ? closingDollars(chars, from: 0) : closing(chars, from: 0, mark: "]") {
                        body.append(withoutComment(Array(chars[..<end])))
                        rest = String(chars[(end + 2)...])
                        break
                    }
                    body.append(withoutComment(chars))
                }
                let inside = body.joined(separator: " ").trimmingCharacters(in: .whitespaces)
                if let rest {
                    guard readsAsMarked(Array(inside), brackets: !dollars) else { break }
                    line = head + (dollars ? "$$" : "\\[") + " " + inside + " " + (dollars ? "$$" : "\\]") + rest
                    next = k
                    continue
                }
                let unfinished = arriving ? mayStillClose(Array(inside)) : bare && readsAsMarked(Array(inside), brackets: !dollars)
                if k >= lines.count, !gap, unfinished {
                    if !bare { out.append(head) }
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
        let text = head.trimmingCharacters(in: .whitespaces)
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
