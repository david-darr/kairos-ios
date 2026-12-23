import Foundation

// Maths in a reply: a formula in words, for VoiceOver and Read aloud. "x squared plus 1 over 2".

nonisolated enum MathSpeech {
    static func words(_ node: MathNode) -> String {
        say(node).split(separator: " ").joined(separator: " ")
            .replacingOccurrences(of: " ,", with: ",").replacingOccurrences(of: " ;", with: ";").replacingOccurrences(of: ",,", with: ",")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;"))
    }

    /// Text with every formula put into words, for reading aloud. One that cannot be read is said as it is written.
    static func plain(_ text: String) -> String {
        guard MathScan.mayHold(text) || text.contains("```") else { return text }
        func words(_ tex: String) -> String { (try? MathParser.parse(tex)).map(Self.words) ?? tex }
        // The maths fences first: every other fence is code and is left alone.
        var out: [String] = []
        var maths: [String]?
        for line in MathScan.joined(text).lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let inner = maths {
                if trimmed.hasPrefix("```") {
                    out.append(MathScan.formulas(inner.joined(separator: "\n")).map(words).joined(separator: ".\n"))
                    maths = nil
                } else {
                    maths = inner + [line]
                }
            } else if trimmed.hasPrefix("```"), MathScan.isMathFence(trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)) {
                maths = []
            } else {
                out.append(line)
            }
        }
        if let maths { out.append(contentsOf: maths) }
        let c = Array(out.joined(separator: "\n"))
        var said = ""
        var at = 0
        for span in MathScan.scan(c).spans {
            said += String(c[at..<span.start]) + words(span.tex)
            at = span.end
        }
        return said + String(c[at...])
    }

    // MARK: Pieces

    /// One letter or number, so a power or a fraction of it needs no "end".
    private static func simple(_ node: MathNode) -> Bool {
        switch node {
        case .glyph, .number, .text, .accent: return true
        case .op(let op): return !op.symbol
        case .row(let nodes), .styled(_, let nodes):
            let seen = nodes.filter { if case .space = $0 { return false } else { return true } }
            return seen.isEmpty || (seen.count == 1 && simple(seen[0])) || (seen.count == 2 && seen.allSatisfy(isPlain))
        case .scripts(let base, let sub, let sup):
            return (base.map(simple) ?? true) && (sub.map(simple) ?? true) && (sup.map(simple) ?? true)
        case .classed(_, let inside), .boxed(let inside), .cancel(let inside): return simple(inside)
        default: return false
        }
    }

    /// "2x", "dx": two letters or numbers side by side.
    private static func isPlain(_ node: MathNode) -> Bool {
        switch node {
        case .number: return true
        case .glyph(_, let kind, _): return kind == .ord
        case .scripts(let base, _, _): return base.map(isPlain) ?? false && simple(node)
        default: return false
        }
    }

    private static func isGlyph(_ node: MathNode?, _ words: String...) -> Bool {
        if case .glyph(_, _, let say)? = node { return words.contains(say) }
        return false
    }

    private static func say(_ nodes: [MathNode]) -> String {
        var out: [String] = []
        var index = 0
        while index < nodes.count {
            let node = nodes[index]
            // "f(x)" is "f of x"; "sin(x)" is "sine of x".
            if index + 1 < nodes.count, isGlyph(nodes[index + 1], "open paren"), takesArgument(node) {
                var depth = 0
                var end = index + 1
                while end < nodes.count {
                    if isGlyph(nodes[end], "open paren") { depth += 1 }
                    if closes(nodes[end]) { depth -= 1 }
                    if depth == 0 { break }
                    end += 1
                }
                if end < nodes.count, isGlyph(nodes[end], "close paren") {
                    let inside = Array(nodes[(index + 2)..<end])
                    out.append(say(node))
                    out.append(simple(.row(inside)) || inside.allSatisfy(isListed) ? "of \(say(inside))" : "of, open paren \(say(inside)) close paren")
                    index = end + 1
                    continue
                }
            }
            out.append(say(node))
            index += 1
        }
        return out.joined(separator: " ")
    }

    private static func isListed(_ node: MathNode) -> Bool {
        if case .glyph(_, let kind, _) = node { return kind == .ord || kind == .punct }
        return simple(node)
    }

    private static func closes(_ node: MathNode) -> Bool {
        if case .scripts(let base?, _, _) = node { return isGlyph(base, "close paren") }
        return isGlyph(node, "close paren")
    }

    private static func takesArgument(_ node: MathNode) -> Bool {
        switch node {
        case .glyph(_, _, let say): return ["f", "g", "h", "F", "G", "P", "phi", "psi", "capital phi", "capital gamma"].contains(say)
        case .op(let op): return !op.symbol
        case .scripts(let base?, _, _): return takesArgument(base)
        default: return false
        }
    }

    private static func say(_ node: MathNode) -> String {
        switch node {
        case .glyph(_, _, let say): return say
        case .number(let text): return digits(text)
        case .text(let text): return text
        case .op(let op): return op.symbol || op.say.hasPrefix("the ") ? op.say + " of" : op.say
        case .row(let nodes), .styled(_, let nodes): return say(nodes)
        case .space, .phantom: return ""
        case .classed(_, let inside), .boxed(let inside): return say(inside)
        case .cancel(let inside): return "crossed out \(say(inside))"
        case .frac(let top, let bottom, let line, _, let left, _):
            if !line { return left == nil ? "\(say(top)) above \(say(bottom))" : "\(say(top)) choose \(say(bottom))" }
            let above = simple(top) ? say(top) : "\(say(top)), all"
            return simple(bottom) ? "\(above) over \(say(bottom))" : "\(above) over, \(say(bottom)), end fraction,"
        case .root(let inside, let degree):
            let name: String = switch degree.map(say) {
            case nil, "2": "the square root"
            case "3": "the cube root"
            case let other?: "the root of order \(other)"
            }
            return simple(inside) ? "\(name) of \(say(inside))" : "\(name) of, \(say(inside)), end root,"
        case .scripts(let base, let sub, let sup): return scripts(base, sub, sup)
        case .fence(let left, let parts, let middles, let right):
            let inside = parts.enumerated().map { $0.offset == 0 ? say($0.element) : bracket(middles[$0.offset - 1], opens: true) + " " + say($0.element) }.joined(separator: " ")
            if left == "|", right == "|" { return "the absolute value of \(inside), end absolute value," }
            if left == "‖", right == "‖" { return "the norm of \(inside), end norm," }
            return "\(bracket(left, opens: true)) \(inside) \(bracket(right, opens: false))"
        case .bigDelimiter(let mark, _, let kind): return bracket(mark, opens: kind != .close)
        case .accent(let accent, let inside):
            let names: [MathAccent: String] = [
                .hat: "hat", .widehat: "hat", .bar: "bar", .overline: "bar", .vec: "vector", .overrightarrow: "vector", .dot: "dot", .ddot: "double dot",
                .dddot: "triple dot", .tilde: "tilde", .widetilde: "tilde", .check: "check", .breve: "breve", .acute: "acute", .grave: "grave",
                .ring: "ring", .underline: "underlined", .overleftarrow: "left arrow",
            ]
            let name = names[accent] ?? ""
            return name == "vector" ? "vector \(say(inside))" : "\(say(inside)) \(name)"
        case .brace(_, let inside): return say(inside)
        case .stack(let base, let over, let under):
            return ([say(base)] + [over.map { "with \(say($0)) above" }, under.map { "with \(say($0)) below" }].compactMap { $0 }).joined(separator: " ")
        case .arrow(_, let over, let under, let word):
            return ([word] + [over, under].compactMap { $0 }.map { "by \(say($0))" }).joined(separator: " ")
        case .grid(let grid): return table(grid)
        }
    }

    private static func scripts(_ base: MathNode?, _ sub: MathNode?, _ sup: MathNode?) -> String {
        if case .op(let op)? = base {
            let limit = op.say == "the limit"
            var out = op.say
            if let sub {
                let low = say(sub)
                if limit {
                    out += " as " + low.replacingOccurrences(of: " to ", with: " approaches ")
                } else if op.symbol {
                    out += (sup == nil ? " over " : " from ") + low
                } else {
                    out += op.limits ? " over " + low : " base " + low
                }
            }
            if let sup { out += op.symbol || op.limits ? " to " + say(sup) : power(sup) }
            return op.symbol || op.limits ? out + " of" : out
        }
        if case .brace(_, let inside)? = base {
            return ([say(inside)] + [sub, sup].compactMap { $0 }.map { ", labelled \(say($0))," }).joined()
        }
        var out = base.map(say) ?? ""
        if let sub { out += simple(sub) ? " sub \(say(sub))" : " sub, \(say(sub)), end sub," }
        if let sup { out += power(sup) }
        return out
    }

    private static func power(_ node: MathNode) -> String {
        let said = say(node)
        switch said {
        case "2": return " squared"
        case "3": return " cubed"
        case "prime": return " prime"
        case "prime prime": return " double prime"
        case "T", "top", "intercal": return " transpose"
        case "star", "times": return " star"
        case "dagger": return " dagger"
        case "composed with", "degrees": return " degrees"
        case "plus": return " plus"
        case "minus": return " minus"
        default: break
        }
        if said.hasPrefix("prime ") { return " prime" + power(.text(String(said.dropFirst(6)))) }
        return simple(node) || said.split(separator: " ").count <= 2 ? " to the \(said)" : " to the power \(said), end power,"
    }

    private static func bracket(_ mark: String, opens: Bool) -> String {
        switch mark {
        case "": return ""
        case "(", ")": return mark == "(" ? "open paren" : "close paren"
        case "[", "]": return mark == "[" ? "open bracket" : "close bracket"
        case "{", "}": return mark == "{" ? "open brace" : "close brace"
        case "⟨", "⟩": return mark == "⟨" ? "open angle bracket" : "close angle bracket"
        case "⌊", "⌋": return mark == "⌊" ? "the floor of" : "end floor"
        case "⌈", "⌉": return mark == "⌈" ? "the ceiling of" : "end ceiling"
        case "|": return opens ? "bar" : "end bar"
        case "/": return "over"
        default: return MathSymbols.byText[mark]?.say ?? "bar"
        }
    }

    private static func table(_ grid: MathGrid) -> String {
        let rows = grid.rows.map { $0.map(say) }
        switch grid.kind {
        case .aligned, .gathered, .stack:
            return rows.map { $0.joined(separator: " ") }.joined(separator: "; ")
        case .cases:
            return "cases: " + rows.map { $0.joined(separator: ", ") }.joined(separator: "; ") + "; end cases"
        case .matrix, .small, .array:
            let columns = rows.map(\.count).max() ?? 0
            let name = grid.left == "|" ? "determinant" : "matrix"
            let lines = rows.enumerated().map { "row \($0.offset + 1): " + $0.element.joined(separator: ", ") }
            return "\(rows.count) by \(columns) \(name), " + lines.joined(separator: "; ") + "; end \(name)"
        }
    }

    /// Bold and other styled digits back to plain ones.
    private static func digits(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            guard scalar.value >= 0x1D7CE, scalar.value <= 0x1D7FF else { return scalar }
            return Unicode.Scalar(48 + (scalar.value - 0x1D7CE) % 10) ?? scalar
        }))
    }
}
