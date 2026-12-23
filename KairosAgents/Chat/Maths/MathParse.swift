import CoreGraphics
import Foundation

// Maths in a reply, part 2: reading TeX into a small tree. Anything not known here throws, and the reply then shows the
// source instead of a wrong or partial formula.

/// How an atom sits next to its neighbours (TeX's classes): the space between two atoms comes from the pair.
nonisolated enum MathClass: Int, Sendable { case ord, op, bin, rel, open, close, punct, inner }

nonisolated enum MathAlign: Sendable { case left, center, right }

nonisolated enum MathAccent: String, Sendable {
    case hat, widehat, bar, vec, dot, ddot, dddot, tilde, widetilde, check, breve, acute, grave, ring
    case overline, underline, overrightarrow, overleftarrow
}

/// A letter's style: `\mathbf`, `\mathbb` and the rest.
nonisolated enum MathVariant: Sendable { case auto, upright, bold, boldItalic, italic, double, script, fraktur, sans, mono }

nonisolated struct MathOperator: Sendable {
    /// "∑", or a name like "lim".
    var text: String
    /// A big symbol that grows in a block; false for a name.
    var symbol: Bool
    /// Limits go above and below in a block (sum, lim), or always (`\limits`), or never.
    var limits: Bool
    var always = false
    var say: String
}

nonisolated struct MathGrid: Sendable {
    nonisolated enum Kind: Sendable { case matrix, small, cases, aligned, gathered, array, stack }
    var kind: Kind
    var rows: [[MathNode]]
    var align: [MathAlign] = []
    var left: String?
    var right: String?
    /// Column gaps with an upright line (`{cc|c}`), and rows with a line above (`\hline`).
    var bars: Set<Int> = []
    var lines: Set<Int> = []
}

nonisolated indirect enum MathNode: Sendable {
    /// One character, already in its style, and how it is read aloud.
    case glyph(String, MathClass, say: String)
    case number(String)
    /// Upright words with their spaces.
    case text(String)
    case op(MathOperator)
    case row([MathNode])
    /// `level`: 0 forces the block size, 1 the line size.
    case frac(MathNode, MathNode, line: Bool, level: Int?, left: String?, right: String?)
    case scripts(MathNode?, sub: MathNode?, sup: MathNode?)
    case root(MathNode, degree: MathNode?)
    /// `\left … \middle … \right`: parts between the brackets.
    case fence(String, [MathNode], middles: [String], String)
    case bigDelimiter(String, CGFloat, MathClass)
    case accent(MathAccent, MathNode)
    case brace(over: Bool, MathNode)
    case stack(MathNode, over: MathNode?, under: MathNode?)
    /// An arrow as long as what is written on it.
    case arrow(String, over: MathNode?, under: MathNode?, say: String)
    case grid(MathGrid)
    case space(CGFloat)
    /// `\displaystyle` and the rest of its group.
    case styled(Int, [MathNode])
    case classed(MathClass, MathNode)
    case boxed(MathNode)
    case cancel(MathNode)
    case phantom(MathNode, width: Bool, height: Bool)

    static let empty = MathNode.row([])
}

nonisolated struct MathUnreadable: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

nonisolated struct MathParser {
    private enum Stop { case end, brace, bracket, fence, cell }

    private let s: [Character]
    private var i = 0
    private var depth = 0
    private var variant = MathVariant.auto

    private init(_ source: String) { s = Array(source) }

    /// Reads a whole formula, or says why it cannot.
    static func parse(_ source: String) throws -> MathNode {
        guard source.utf8.count <= 12_000 else { throw MathUnreadable("too long") }
        var parser = MathParser(source)
        let rows = try parser.rows(until: nil)
        if rows.rows.count == 1, rows.rows[0].count == 1 { return rows.rows[0][0] }
        // `a \\ b` with no environment around it: lines under each other.
        let aligned = rows.rows.contains { $0.count > 1 }
        return .grid(MathGrid(kind: aligned ? .aligned : .gathered, rows: rows.rows))
    }

    // MARK: Rows

    private var atEnd: Bool { i >= s.count }
    private var peek: Character? { i < s.count ? s[i] : nil }

    private mutating func skipSpaces() { while i < s.count, s[i].isWhitespace { i += 1 } }

    private func at(_ word: String) -> Bool {
        let w = Array(word)
        guard i + w.count <= s.count, Array(s[i..<(i + w.count)]) == w else { return false }
        // `\right` is not the start of `\rightarrow`.
        if let last = w.last, last.isLetter, i + w.count < s.count, s[i + w.count].isASCII, s[i + w.count].isLetter { return false }
        return true
    }

    private mutating func row(until stop: Stop) throws -> [MathNode] {
        depth += 1
        defer { depth -= 1 }
        guard depth <= 40 else { throw MathUnreadable("too deep") }
        let before = variant
        defer { variant = before }
        var out: [MathNode] = []
        while true {
            skipSpaces()
            guard let c = peek else {
                if stop == .end || stop == .cell { return out }
                throw MathUnreadable("a bracket is left open")
            }
            if c == "}" {
                guard stop == .brace else { throw MathUnreadable("a stray }") }
                i += 1
                return out
            }
            if c == "]", stop == .bracket {
                i += 1
                return out
            }
            if stop == .cell, c == "&" || at("\\\\") || at("\\cr") || at("\\end") { return out }
            if stop == .fence, at("\\right") || at("\\middle") { return out }
            if c == "&" || at("\\\\") { throw MathUnreadable("a line break outside a table") }
            if at("\\over") || at("\\choose") || at("\\atop") {
                let command = try self.command()
                let below = try row(until: stop)
                let choose = command == "choose"
                return [.frac(.row(out), .row(below), line: command == "over", level: nil, left: choose ? "(" : nil, right: choose ? ")" : nil)]
            }
            if c == "\\" {
                let start = i
                let name = try command()
                let levels = ["displaystyle": 0, "textstyle": 1, "scriptstyle": 2, "scriptscriptstyle": 3]
                if let level = levels[name] {
                    out.append(.styled(level, try row(until: stop)))
                    return out
                }
                let styles: [String: MathVariant] = ["rm": .upright, "bf": .bold, "it": .italic, "sf": .sans, "tt": .mono, "cal": .script]
                if let style = styles[name] {
                    variant = style
                    continue
                }
                if ["label", "color"].contains(name) {
                    _ = try rawGroup()
                    continue
                }
                if ["nonumber", "notag", "allowbreak", "nobreak", "relax", "displaylimits", "strut", "mathstrut"].contains(name) { continue }
                if name == "tag" {
                    if peek == "*" { i += 1 }
                    out.append(.space(2))
                    out.append(.text("(" + (try rawGroup()) + ")"))
                    continue
                }
                i = start
            }
            out.append(try withScripts())
        }
    }

    /// Rows of cells up to `\end{name}`, or to the end of the source when `name` is nil.
    private mutating func rows(until name: String?) throws -> (rows: [[MathNode]], lines: Set<Int>) {
        var rows: [[MathNode]] = [[]]
        var lines: Set<Int> = []
        while true {
            if rows[rows.count - 1].isEmpty {
                skipSpaces()
                while at("\\hline") || at("\\hdashline") || at("\\toprule") || at("\\midrule") || at("\\bottomrule") {
                    _ = try command()
                    lines.insert(rows.count - 1)
                    skipSpaces()
                }
            }
            let cell = try row(until: .cell)
            rows[rows.count - 1].append(cell.count == 1 ? cell[0] : .row(cell))
            guard rows.count <= 200, rows[rows.count - 1].count <= 60 else { throw MathUnreadable("too large") }
            skipSpaces()
            if atEnd {
                guard name == nil else { throw MathUnreadable("\\begin without \\end") }
                break
            }
            if peek == "&" {
                i += 1
            } else if at("\\end") {
                guard let name else { throw MathUnreadable("\\end without \\begin") }
                _ = try command()
                guard try rawGroup() == name else { throw MathUnreadable("\\end does not match \\begin") }
                break
            } else {
                _ = try command()
                if peek == "*" { i += 1 }
                // `\\[4pt]`: extra space, which a phone does without.
                if peek == "[", let end = s[i...].firstIndex(of: "]"), end - i < 12,
                   s[(i + 1)..<end].contains(where: \.isNumber), s[(i + 1)..<end].contains(where: \.isLetter) { i = end + 1 }
                rows.append([])
            }
        }
        if rows.count > 1, let last = rows.last, last.count == 1, case .row(let nodes) = last[0], nodes.isEmpty { rows.removeLast() }
        return (rows, lines)
    }

    // MARK: Atoms

    private mutating func withScripts() throws -> MathNode {
        var base: MathNode?
        if peek != "^", peek != "_", peek != "'", peek != "’" { base = try atom() }
        var sub: MathNode?
        var sup: [MathNode] = []
        var raised = false
        while true {
            skipSpaces()
            if at("\\limits") || at("\\nolimits") {
                let name = try command()
                guard case .op(var op)? = base else { throw MathUnreadable("\\\(name) needs an operator") }
                op.limits = name == "limits"
                op.always = op.limits
                base = .op(op)
            } else if peek == "'" || peek == "’" {
                i += 1
                sup.append(.glyph("′", .ord, say: "prime"))
            } else if peek == "^" {
                guard !raised else { throw MathUnreadable("two powers") }
                i += 1
                raised = true
                sup.append(try argument())
            } else if peek == "_" {
                guard sub == nil else { throw MathUnreadable("two indices") }
                i += 1
                sub = try argument()
            } else {
                break
            }
        }
        if sub == nil, sup.isEmpty { return base ?? .empty }
        return .scripts(base, sub: sub, sup: sup.isEmpty ? nil : (sup.count == 1 ? sup[0] : .row(sup)))
    }

    /// What follows a command, `^` or `_`: a group in braces, or one single thing.
    private mutating func argument() throws -> MathNode {
        skipSpaces()
        guard let c = peek else { throw MathUnreadable("something is missing at the end") }
        if c == "{" {
            i += 1
            let nodes = try row(until: .brace)
            return nodes.count == 1 ? nodes[0] : .row(nodes)
        }
        if c.isNumber {
            i += 1
            return .number(String(c))
        }
        if "}&^_".contains(c) { throw MathUnreadable("something is missing before \(c)") }
        depth += 1
        defer { depth -= 1 }
        guard depth <= 40 else { throw MathUnreadable("too deep") }
        return try atom()
    }

    private mutating func optionalArgument() throws -> MathNode? {
        skipSpaces()
        guard peek == "[" else { return nil }
        i += 1
        return .row(try row(until: .bracket))
    }

    /// The text of a `{…}` group as it is written.
    private mutating func rawGroup() throws -> String {
        skipSpaces()
        guard peek == "{" else { throw MathUnreadable("a { is missing") }
        i += 1
        let start = i
        var open = 1
        while i < s.count {
            if s[i] == "\\" { i += 2; continue }
            if s[i] == "{" { open += 1 }
            if s[i] == "}" {
                open -= 1
                if open == 0 {
                    i += 1
                    return String(s[start..<(i - 1)])
                }
            }
            i += 1
        }
        throw MathUnreadable("a { is left open")
    }

    private mutating func command() throws -> String {
        guard peek == "\\" else { throw MathUnreadable("a command is missing") }
        i += 1
        guard let first = peek else { throw MathUnreadable("a lone \\ at the end") }
        guard first.isASCII, first.isLetter else {
            i += 1
            return String(first)
        }
        let start = i
        while i < s.count, s[i].isASCII, s[i].isLetter { i += 1 }
        var name = String(s[start..<i])
        if peek == "*", ["operatorname", "hspace"].contains(name) {
            i += 1
            name += "*"
        }
        return name
    }

    private func letter(_ c: Character) -> MathNode {
        let name = String(c)
        let say = variant == .bold || variant == .boldItalic ? "bold \(name)" : name
        return .glyph(MathLetters.styled(c, variant), .ord, say: say)
    }

    private mutating func atom() throws -> MathNode {
        skipSpaces()
        guard let c = peek else { throw MathUnreadable("something is missing at the end") }
        if c == "{" {
            i += 1
            return .row(try row(until: .brace))
        }
        if c == "\\" { return try commandAtom() }
        if c.isASCII, c.isNumber { return .number(number()) }
        i += 1
        if c.isASCII, c.isLetter { return letter(c) }
        if let known = MathSymbols.characters[c] { return .glyph(known.text, known.kind, say: known.say) }
        if c == "~" { return .space(0.28) }
        if c == "$" || c == "#" { throw MathUnreadable("a stray \(c)") }
        if let scalar = c.unicodeScalars.first, c.unicodeScalars.count == 1, let greek = MathLetters.greek(scalar.value, variant) {
            return .glyph(greek, .ord, say: MathSymbols.greekNames[c] ?? String(c))
        }
        if let known = MathSymbols.byText[String(c)] { return .glyph(known.text, known.kind, say: known.say) }
        if let big = MathSymbols.operators.values.first(where: { $0.symbol && $0.text == String(c) }) { return .op(big) }
        // Any other sign or letter is drawn as it is.
        return c.isLetter ? .text(String(c)) : .glyph(String(c), .ord, say: String(c))
    }

    /// Digits with their decimal point, and commas only between groups of three ("1,000", not "f(1,2)").
    private mutating func number() -> String {
        var out = ""
        /// Digits since the start or the last comma; nil once a decimal point is in.
        var group: Int? = 0
        while let c = peek {
            if c.isASCII, c.isNumber {
                group = group.map { $0 + 1 }
                out.append(c)
                i += 1
            } else if c == ".", i + 1 < s.count, s[i + 1].isASCII, s[i + 1].isNumber {
                out.append(c)
                group = nil
                i += 1
            } else if c == ",", let run = group, out.contains(",") ? run == 3 : run <= 3, i + 3 < s.count, s[(i + 1)...(i + 3)].allSatisfy({ $0.isASCII && $0.isNumber }),
                      i + 4 >= s.count || !s[i + 4].isNumber {
                out.append(c)
                group = 0
                i += 1
            } else {
                break
            }
        }
        switch variant {
        case .auto, .italic, .upright, .script, .fraktur: return out
        default: return String(out.map { Character(MathLetters.styled($0, variant)) })
        }
    }

    private mutating func delimiter() throws -> String {
        skipSpaces()
        guard let c = peek else { throw MathUnreadable("a bracket is missing") }
        if c == "\\" {
            let name = try command()
            guard let found = MathSymbols.delimiters["\\" + name] else { throw MathUnreadable("\\\(name) is not a bracket") }
            return found
        }
        i += 1
        guard let found = MathSymbols.delimiters[String(c)] else { throw MathUnreadable("\(c) is not a bracket") }
        return found
    }

    private mutating func group(in style: MathVariant) throws -> MathNode {
        let before = variant
        variant = style
        defer { variant = before }
        return try argument()
    }

    private mutating func commandAtom() throws -> MathNode {
        let name = try command()
        if let space = MathSymbols.spaces[name] { return .space(space) }
        if let op = MathSymbols.operators[name] { return .op(op) }
        if let accent = MathSymbols.accents[name] { return .accent(accent, try argument()) }
        if let style = MathSymbols.styles[name] { return try group(in: style) }
        if let symbol = MathSymbols.commands[name] {
            if symbol.greek, let c = symbol.text.unicodeScalars.first, let styled = MathLetters.greek(c.value, variant) {
                return .glyph(styled, .ord, say: symbol.say)
            }
            return .glyph(symbol.text, symbol.kind, say: symbol.say)
        }
        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            let top = try argument()
            let bottom = try argument()
            return .frac(top, bottom, line: true, level: name == "frac" ? nil : (name == "tfrac" ? 1 : 0), left: nil, right: nil)
        case "binom", "dbinom", "tbinom":
            let top = try argument()
            let bottom = try argument()
            return .frac(top, bottom, line: false, level: name == "binom" ? nil : (name == "tbinom" ? 1 : 0), left: "(", right: ")")
        case "sqrt":
            let degree = try optionalArgument()
            return .root(try argument(), degree: degree)
        case "left":
            let left = try delimiter()
            var parts: [MathNode] = []
            var middles: [String] = []
            while true {
                parts.append(.row(try row(until: .fence)))
                let next = try command()
                let mark = try delimiter()
                if next == "right" { return .fence(left, parts, middles: middles, mark) }
                middles.append(mark)
            }
        case "big", "Big", "bigg", "Bigg", "bigl", "Bigl", "biggl", "Biggl", "bigr", "Bigr", "biggr", "Biggr", "bigm", "Bigm", "biggm", "Biggm":
            let size: CGFloat = name.hasPrefix("bigg") ? 2.4 : name.hasPrefix("Bigg") ? 3.0 : name.hasPrefix("big") ? 1.2 : 1.8
            let kind: MathClass = name.hasSuffix("l") ? .open : name.hasSuffix("r") ? .close : name.hasSuffix("m") ? .rel : .ord
            return .bigDelimiter(try delimiter(), size, kind)
        case "text", "textrm", "textnormal", "mbox", "hbox", "textbf", "textit", "textsf", "texttt", "textup", "emph":
            return try words(try rawGroup())
        case "operatorname", "operatorname*":
            let text = try plain(try rawGroup())
            return .op(MathOperator(text: text, symbol: false, limits: name.hasSuffix("*"), say: text))
        case "textcolor":
            _ = try rawGroup()
            return try argument()
        case "overbrace": return .brace(over: true, try argument())
        case "underbrace": return .brace(over: false, try argument())
        case "overset", "stackrel":
            let over = try argument()
            return .stack(try argument(), over: over, under: nil)
        case "underset":
            let under = try argument()
            return .stack(try argument(), over: nil, under: under)
        case "xrightarrow", "xleftarrow", "xRightarrow", "xLeftarrow", "xleftrightarrow", "xmapsto":
            let under = try optionalArgument()
            let marks = ["xrightarrow": "→", "xleftarrow": "←", "xRightarrow": "⇒", "xLeftarrow": "⇐", "xleftrightarrow": "↔", "xmapsto": "↦"]
            return .arrow(marks[name] ?? "→", over: try argument(), under: under, say: name.lowercased().contains("left") && name != "xleftrightarrow" ? "from" : "to")
        case "substack":
            skipSpaces()
            guard peek == "{" else { throw MathUnreadable("a { is missing") }
            var inner = MathParser(try rawGroup())
            inner.depth = depth + 1
            guard inner.depth < 40 else { throw MathUnreadable("too deep") }
            return .grid(MathGrid(kind: .stack, rows: try inner.rows(until: nil).rows))
        case "pmod", "pod", "mod":
            let inside = try argument()
            let word: [MathNode] = name == "pod" ? [] : [.text("mod"), .space(0.33)]
            if name == "mod" { return .row([.space(0.8)] + word + [inside]) }
            return .row([.space(0.6), .glyph("(", .open, say: "open paren")] + word + [inside, .glyph(")", .close, say: "close paren")])
        case "bmod": return .classed(.bin, .text("mod"))
        case "not":
            skipSpaces()
            let start = i
            guard let c = peek else { throw MathUnreadable("\\not needs a sign") }
            let key = c == "\\" ? try command() : String(c)
            if c != "\\" { i += 1 }
            guard let known = MathSymbols.negated[key] else {
                i = start
                throw MathUnreadable("\\not before \(key)")
            }
            return .glyph(known.text, .rel, say: known.say)
        case "mathop":
            let inside = try argument()
            return .classed(.op, inside)
        case "mathrel": return .classed(.rel, try argument())
        case "mathbin": return .classed(.bin, try argument())
        case "mathord": return .classed(.ord, try argument())
        case "mathopen": return .classed(.open, try argument())
        case "mathclose": return .classed(.close, try argument())
        case "mathpunct": return .classed(.punct, try argument())
        case "mathinner": return .classed(.inner, try argument())
        case "hspace", "hspace*", "mspace", "hskip", "kern", "mkern", "mskip": return .space(try length(braces: name.hasPrefix("hspace") || name == "mspace"))
        case "boxed", "fbox": return .boxed(try argument())
        case "cancel", "bcancel", "xcancel", "sout": return .cancel(try argument())
        case "phantom": return .phantom(try argument(), width: true, height: true)
        case "hphantom": return .phantom(try argument(), width: true, height: false)
        case "vphantom": return .phantom(try argument(), width: false, height: true)
        case "smash", "mathstrut": return try argument()
        case "begin": return try environment(try rawGroup())
        default: throw MathUnreadable("\\\(name) is not known")
        }
    }

    /// `\hspace{1em}`, `\kern 3pt`: in ems.
    private mutating func length(braces: Bool) throws -> CGFloat {
        skipSpaces()
        var text = ""
        if braces || peek == "{" {
            text = try rawGroup()
        } else {
            while let c = peek, "0123456789.-+".contains(c) { text.append(c); i += 1 }
            var unit = ""
            while let c = peek, c.isLetter, unit.count < 2 { unit.append(c); i += 1 }
            text += unit
        }
        text = text.filter { !$0.isWhitespace }
        guard let value = Double(text.dropLast(2)), abs(value) < 1000 else { throw MathUnreadable("a length is not readable") }
        let perEm: [String: Double] = ["em": 1, "ex": 0.45, "mu": 1.0 / 18, "pt": 0.1, "px": 0.075, "cm": 2.8, "mm": 0.28, "in": 7.2]
        guard let factor = perEm[String(text.suffix(2))] else { throw MathUnreadable("a length is not readable") }
        return CGFloat(min(20, max(-2, value * factor)))
    }

    /// The words of a `\text{…}`, which may hold a formula between dollar signs.
    private func words(_ raw: String) throws -> MathNode {
        let parts = raw.replacingOccurrences(of: "\\$", with: "\u{1}").components(separatedBy: "$")
        guard parts.count % 2 == 1 else { throw MathUnreadable("a stray $") }
        var out: [MathNode] = []
        for (index, part) in parts.enumerated() where !part.isEmpty {
            let source = part.replacingOccurrences(of: "\u{1}", with: "\\$")
            if index % 2 == 0 {
                out.append(.text(try plain(source)))
            } else {
                var inner = MathParser(source)
                inner.depth = depth + 1
                out.append(.row(try inner.row(until: .end)))
            }
        }
        return out.count == 1 ? out[0] : .row(out)
    }

    /// Words with TeX's escapes undone.
    private func plain(_ raw: String) throws -> String {
        var out = ""
        let c = Array(raw)
        var k = 0
        while k < c.count {
            if c[k] == "\\" {
                guard k + 1 < c.count, "$%_&#{} ,;:".contains(c[k + 1]) else { throw MathUnreadable("a command inside words") }
                out.append(",;: ".contains(c[k + 1]) ? " " : c[k + 1])
                k += 2
                continue
            }
            if c[k] == "~" { out.append("\u{a0}") } else if c[k] != "{", c[k] != "}" { out.append(c[k]) }
            k += 1
        }
        return out.replacingOccurrences(of: "``", with: "“").replacingOccurrences(of: "''", with: "”")
    }

    private mutating func environment(_ name: String) throws -> MathNode {
        let base = name.hasSuffix("*") ? String(name.dropLast()) : name
        var align: [MathAlign] = []
        var bars: Set<Int> = []
        if base == "array" || base == "subarray" || base == "tabular" {
            for c in try rawGroup() {
                switch c {
                case "l": align.append(.left)
                case "c": align.append(.center)
                case "r": align.append(.right)
                case "|": bars.insert(align.count)
                case " ": break
                default: throw MathUnreadable("array columns are not readable")
                }
            }
        } else if base == "alignedat" || base == "alignat" {
            _ = try rawGroup()
        } else if ["aligned", "gathered", "split"].contains(base), peek == "[" {
            _ = try optionalArgument()
        }
        let before = variant
        variant = .auto
        defer { variant = before }
        depth += 1
        defer { depth -= 1 }
        let body = try rows(until: name)
        func grid(_ kind: MathGrid.Kind, _ left: String? = nil, _ right: String? = nil) -> MathNode {
            .grid(MathGrid(kind: kind, rows: body.rows, align: align, left: left, right: right, bars: bars, lines: body.lines))
        }
        switch base {
        case "matrix": return grid(.matrix)
        case "pmatrix": return grid(.matrix, "(", ")")
        case "bmatrix": return grid(.matrix, "[", "]")
        case "Bmatrix": return grid(.matrix, "{", "}")
        case "vmatrix": return grid(.matrix, "|", "|")
        case "Vmatrix": return grid(.matrix, "‖", "‖")
        case "smallmatrix": return grid(.small)
        case "cases", "dcases": return grid(.cases, "{", nil)
        case "rcases": return grid(.cases, nil, "}")
        case "aligned", "align", "alignedat", "alignat", "split", "eqnarray", "flalign": return grid(.aligned)
        case "gathered", "gather", "equation", "multline", "displaymath", "math": return grid(.gathered)
        case "array", "subarray", "tabular": return grid(base == "subarray" ? .stack : .array)
        default: throw MathUnreadable("\\begin{\(name)} is not known")
        }
    }
}
