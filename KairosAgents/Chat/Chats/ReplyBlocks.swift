import SwiftUI
import UIKit

// Formatted replies (spec section 3, "Formatted replies"): tables, code blocks, diagrams and the note callout, drawn
// natively. MarkdownText (ChatParts.swift) parses; these draw. Parsing and colouring are cached by text, so a finished
// reply is not parsed again when another reply streams.

// MARK: - Cache

/// Parsed blocks and coloured code, kept by their source text. A streaming reply's text changes on every token, so it is
/// not kept: only its end is read again (`ArrivingReply`). Every finished reply hits.
@MainActor
enum ReplyCache {
    private static let blocks = NSCache<NSString, BlocksBox>()
    private static let code = NSCache<NSString, CodeBox>()

    private final class BlocksBox { let value: [MarkdownText.Block]; init(_ value: [MarkdownText.Block]) { self.value = value } }
    private final class CodeBox { let value: AttributedString; init(_ value: AttributedString) { self.value = value } }

    static func parse(_ text: String, arriving: Bool = false) -> [MarkdownText.Block] {
        if arriving { return LongText.split(grown(text)) }
        let key = text as NSString
        if let hit = blocks.object(forKey: key) { return hit.value }
        let parsed = LongText.split(MarkdownText.parse(text))
        blocks.setObject(BlocksBox(parsed), forKey: key)
        return parsed
    }

    /// The replies being written now, the one that grew last at the end. A few: a bot can write while a chat does.
    private static var growing: [ArrivingReply] = []
    /// How much text was read for replies still arriving, in bytes. For the checks.
    private(set) static var arrivingRead = 0

    private static func grown(_ text: String) -> [MarkdownText.Block] {
        let known = growing.indices.filter { growing[$0].begins(text) }.max { growing[$0].settled.utf8.count < growing[$1].settled.utf8.count }
        var reply = known.map { growing.remove(at: $0) } ?? ArrivingReply()
        let blocks = reply.read(text)
        arrivingRead += reply.lastRead
        growing = growing.suffix(3) + [reply]
        return blocks
    }

    static func colored(_ text: String, language: String) -> AttributedString {
        let key = (language + "\u{0}" + text) as NSString
        if let hit = code.object(forKey: key) { return hit.value }
        let made = SyntaxColors.color(text, language: language)
        code.setObject(CodeBox(made), forKey: key)
        return made
    }
}

/// A reply still arriving. What stands before its last blank line cannot change any more, so that is read once and a new
/// word costs the paragraph it is in, however long the reply is. It reads exactly as the whole text does.
nonisolated struct ArrivingReply: Sendable {
    /// The part already read, up to and with a blank line outside a block of code.
    private(set) var settled = ""
    private var blocks: [MarkdownText.Block] = []
    /// How many bytes the last reading went through.
    private(set) var lastRead = 0

    func begins(_ text: String) -> Bool {
        var text = text, settled = settled
        return text.withUTF8 { text in
            settled.withUTF8 { start in
                guard let have = text.baseAddress, let want = start.baseAddress else { return start.isEmpty }
                return text.count >= start.count && memcmp(have, want, start.count) == 0
            }
        }
    }

    mutating func read(_ text: String) -> [MarkdownText.Block] {
        if !begins(text) { self = ArrivingReply() }
        var rest = String(text[text.utf8.index(text.startIndex, offsetBy: settled.utf8.count)...])
        lastRead = rest.utf8.count
        if let more = Self.settles(rest) {
            let cut = rest.utf8.index(rest.startIndex, offsetBy: more)
            let part = String(rest[..<cut])
            blocks = MarkdownText.parse(part, after: blocks)
            settled += part
            rest = String(rest[cut...])
        }
        return MarkdownText.parse(rest, arriving: true, after: blocks)
    }

    /// Where the last blank line outside a block of code ends. A line counts once its own end is there. A formula never
    /// goes across a blank line (MathScan), so none is cut in two.
    private static func settles(_ text: String) -> Int? {
        guard !text.utf8.contains(13) else { return nil }
        var at = 0, fenced = false
        var found: Int?
        for line in text.components(separatedBy: "\n").dropLast() {
            at += line.utf8.count + 1
            let words = line.trimmingCharacters(in: .whitespaces)
            if words.hasPrefix("```") { fenced.toggle() } else if !fenced, words.isEmpty { found = at }
        }
        return found
    }
}

// MARK: - Table

/// A real grid in a 12 pt card: the header row in dim semibold, row lines, numbers right-aligned and tabular. Wider
/// than the screen, it scrolls sideways and the first column stays.
struct TableCard: View {
    let header: [String]
    let rows: [[String]]

    private static let rowHeight: CGFloat = 38
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var scale

    /// A row is taller when a formula in it is.
    private func height(_ cells: [String], head: Bool) -> CGFloat {
        guard cells.contains(where: MathScan.mayHold) else { return TableCard.rowHeight }
        let tallest = cells.map { formulas($0, head: head).height }.max() ?? 0
        return max(TableCard.rowHeight, (tallest + 18).rounded(.up))
    }

    private func formulas(_ cell: String, head: Bool) -> CGSize {
        MathText.measure(cell, size: head ? 13.5 : 14.5, style: .footnote, typeSize: typeSize, scale: scale)
    }

    var body: some View {
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        let numeric = (0..<columns).map { column in
            !rows.isEmpty && rows.allSatisfy { row in column < row.count && TableCard.isNumber(row[column]) }
        }
        let heights = [height(header, head: true)] + rows.map { height($0, head: false) }
        // A wide formula in the first column scrolls with the rest: kept in place it would fill the screen.
        let pinned = !rows.contains { !$0.isEmpty && formulas($0[0], head: false).width > 150 }
        HStack(alignment: .top, spacing: 0) {
            if columns > 0, pinned { column(0, numeric: numeric[0], heights) }
            if columns > (pinned ? 1 : 0) {
                if pinned { Palette.line.frame(width: 1) }
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach((pinned ? 1 : 0)..<columns, id: \.self) { index in column(index, numeric: numeric[index], heights) }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleText)
    }

    private func column(_ index: Int, numeric: Bool, _ heights: [CGFloat]) -> some View {
        VStack(alignment: numeric ? .trailing : .leading, spacing: 0) {
            cell(index < header.count ? header[index] : "", head: true, numeric: numeric, height: heights[0])
            ForEach(Array(rows.enumerated()), id: \.offset) { offset, row in
                Palette.line.frame(height: 1)
                cell(index < row.count ? row[index] : "", head: false, numeric: numeric, height: heights[offset + 1])
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func cell(_ text: String, head: Bool, numeric: Bool, height: CGFloat) -> some View {
        MathText(text: text, size: head ? 13.5 : 14.5, weight: head ? .semibold : .regular, style: .footnote, oneLine: true)
            .foregroundStyle(head ? Palette.inkDim : Palette.ink)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minWidth: 60, maxWidth: formulas(text, head: head).width > 0 ? .infinity : 260, minHeight: height, maxHeight: height,
                   alignment: numeric ? .trailing : .leading)
    }

    nonisolated static func isNumber(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "$€£%+−-*_"))
        return !trimmed.isEmpty && Double(trimmed) != nil
    }

    private var accessibleText: String {
        let lines = rows.map { row in zip(header, row).map { "\(MathSpeech.plain($0)): \(MathSpeech.plain($1))" }.joined(separator: ", ") }
        return "Table, \(rows.count) rows. " + lines.joined(separator: ". ")
    }
}

// MARK: - Code

/// Syntax colours from the palette: keywords gold, strings green, numbers blue, comments faint italic.
/// A small tokenizer, not a parser: good enough for a phone reading a reply.
nonisolated enum SyntaxColors {
    // Built from an array, so a word listed twice cannot trap at launch as a duplicate Set literal would.
    static let keywords = Set<String>([
        "func", "let", "var", "if", "else", "for", "while", "return", "import", "struct", "class", "enum", "case",
        "switch", "in", "guard", "async", "await", "try", "throw", "throws", "public", "private", "static", "self",
        "true", "false", "nil", "null", "none", "None", "True", "False", "def", "from", "as", "with", "lambda", "pass",
        "const", "function", "export", "default", "new", "this", "typeof", "interface", "type", "extends", "implements",
        "fn", "pub", "mut", "impl", "use", "mod", "match", "where", "and", "or", "not", "is", "elif", "yield", "break",
        "continue", "do", "package", "go", "select", "from", "SELECT", "FROM", "WHERE", "JOIN", "ON", "GROUP", "BY",
        "ORDER", "INSERT", "UPDATE", "DELETE", "INTO", "VALUES", "AND", "OR", "NOT", "AS",
    ])

    static func color(_ text: String, language: String) -> AttributedString {
        let hashComments = ["python", "py", "sh", "bash", "zsh", "ruby", "rb", "yaml", "yml", "toml", "r"].contains(language.lowercased())
        var out = AttributedString()
        let chars = Array(text)
        var index = 0

        func append(_ piece: String, _ kind: Kind) {
            var run = AttributedString(piece)
            switch kind {
            case .plain: run.foregroundColor = Palette.ink
            case .keyword: run.foregroundColor = Palette.goldText
            case .string: run.foregroundColor = Palette.success
            case .number: run.foregroundColor = Palette.working
            case .comment:
                run.foregroundColor = Palette.inkFaint
                run.font = .system(size: 13, design: .monospaced).italic()
            }
            out += run
        }

        while index < chars.count {
            let c = chars[index]
            // Comments: // or # (for the hash languages) to the end of the line.
            if (c == "/" && index + 1 < chars.count && chars[index + 1] == "/") || (hashComments && c == "#") {
                var end = index
                while end < chars.count && chars[end] != "\n" { end += 1 }
                append(String(chars[index..<end]), .comment)
                index = end
                continue
            }
            if c == "\"" || c == "'" || c == "`" {
                var end = index + 1
                while end < chars.count && chars[end] != c && chars[end] != "\n" {
                    if chars[end] == "\\" { end += 1 }
                    end += 1
                }
                end = min(chars.count, end + 1)
                append(String(chars[index..<end]), .string)
                index = end
                continue
            }
            if c.isNumber {
                var end = index
                while end < chars.count && (chars[end].isNumber || chars[end] == "." || chars[end] == "_") { end += 1 }
                append(String(chars[index..<end]), .number)
                index = end
                continue
            }
            if c.isLetter || c == "_" {
                var end = index
                while end < chars.count && (chars[end].isLetter || chars[end].isNumber || chars[end] == "_") { end += 1 }
                let word = String(chars[index..<end])
                append(word, keywords.contains(word) ? .keyword : .plain)
                index = end
                continue
            }
            var end = index
            while end < chars.count, !(chars[end].isLetter || chars[end].isNumber || "\"'`/#_".contains(chars[end])) { end += 1 }
            if end == index { end += 1 }
            append(String(chars[index..<end]), .plain)
            index = end
        }
        return out
    }

    nonisolated enum Kind { case plain, keyword, string, number, comment }
}

/// A code block: a header with the language and Copy, line numbers, syntax colours; long lines scroll sideways and
/// never wrap.
struct SyntaxCodeBlock: View {
    let language: String
    let text: String
    var streaming = false
    @State private var copied = false

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(KFont.ui(12, .medium, relativeTo: .caption))
                    .foregroundStyle(Palette.inkFaint)
                Spacer()
                Button {
                    UIPasteboard.general.string = text
                    Haptics.success()
                    withAnimation(Motion.snappy) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation(Motion.snappy) { copied = false }
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(KFont.ui(12, .medium, relativeTo: .caption))
                        .foregroundStyle(Palette.inkDim)
                        .frame(minHeight: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Copy code")
            }
            .padding(.horizontal, 12)
            HStack(alignment: .top, spacing: 10) {
                Text((1...max(1, lines.count)).map(String.init).joined(separator: "\n"))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Palette.inkFaint.opacity(0.7))
                    .multilineTextAlignment(.trailing)
                    .accessibilityHidden(true)
                ScrollView(.horizontal) {
                    // While the block is still arriving it is drawn plain: colouring waits until it is whole.
                    Text(streaming ? AttributedString(text) : ReplyCache.colored(text, language: language))
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: true, vertical: false)
                        .textSelection(.enabled)
                }
                .scrollIndicators(.hidden)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 11)
        }
        .kCard(radius: 12)
    }
}

// MARK: - Note callout

/// A note: a gold bar on a tile.
struct NoteCallout: View {
    let text: String
    var size: CGFloat = 16.5
    var arriving = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Capsule().fill(Palette.gold).frame(width: 3)
            MathText(text: text, size: size - 0.5, arriving: arriving)
                .lineSpacing(3)
                .foregroundStyle(Palette.ink)
                .tint(Palette.goldText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Palette.gold.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Diagram

/// A flowchart from a ```mermaid block: nodes, decisions and labelled edges.
nonisolated struct FlowDiagram: Hashable, Sendable {
    nonisolated struct Node: Hashable, Sendable { var id: String; var label: String; var decision: Bool }
    nonisolated struct Edge: Hashable, Sendable { var from: String; var to: String; var label: String? }

    var nodes: [Node] = []
    var edges: [Edge] = []

    /// Reads `graph TD` / `flowchart LR` lines: `A[Label] --> B{Question}`, `A -->|yes| C(Done)`, `A --- B`.
    /// Anything else is skipped, so an unknown diagram shows its source instead of a wrong picture.
    static func parse(_ source: String) -> FlowDiagram? {
        var diagram = FlowDiagram()
        var seen: [String: Int] = [:]
        let lines = source.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = lines.first(where: { !$0.isEmpty }),
              first.hasPrefix("graph") || first.hasPrefix("flowchart") else { return nil }

        func node(_ raw: String) -> String? {
            let text = raw.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            let id = String(text.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
            guard !id.isEmpty else { return nil }
            let rest = text.dropFirst(id.count)
            var label = id
            var decision = false
            if let open = rest.first, let close = ["[": "]", "(": ")", "{": "}"][String(open)], rest.hasSuffix(close) {
                label = String(rest.dropFirst().dropLast()).trimmingCharacters(in: CharacterSet(charactersIn: "[](){}\"' "))
                decision = open == "{"
            }
            if let at = seen[id] {
                if label != id { diagram.nodes[at].label = label; diagram.nodes[at].decision = decision }
            } else {
                seen[id] = diagram.nodes.count
                diagram.nodes.append(Node(id: id, label: label, decision: decision))
            }
            return id
        }

        for line in lines.dropFirst() where !line.isEmpty && !line.hasPrefix("%%") {
            let arrows = ["-->", "---", "-.->", "==>"]
            guard let arrow = arrows.first(where: { line.contains($0) }) else {
                _ = node(line)
                continue
            }
            let parts = line.components(separatedBy: arrow)
            var previous: String?
            for part in parts {
                var piece = part
                var label: String?
                if piece.hasPrefix("|"), let end = piece.dropFirst().firstIndex(of: "|") {
                    label = String(piece[piece.index(after: piece.startIndex)..<end])
                    piece = String(piece[piece.index(after: end)...])
                }
                guard let id = node(piece) else { continue }
                if let previous { diagram.edges.append(Edge(from: previous, to: id, label: label)) }
                previous = id
            }
        }
        // One picture of thousands of points each way takes more memory than a phone has: that one shows its source.
        guard !diagram.nodes.isEmpty, diagram.nodes.count <= FlowDiagram.most, diagram.edges.count <= FlowDiagram.most * 4 else { return nil }
        let size = FlowDiagramView.layout(diagram).size
        return size.width * size.height <= 4_000_000 ? diagram : nil
    }

    static let most = 200

    /// Each node's row from the top: its longest path from a start node.
    var levels: [String: Int] {
        var level: [String: Int] = [:]
        for node in nodes where !edges.contains(where: { $0.to == node.id }) { level[node.id] = 0 }
        if level.isEmpty, let first = nodes.first { level[first.id] = 0 }
        // Relax edges a bounded number of times, so a loop cannot run forever.
        for _ in 0..<nodes.count {
            var changed = false
            for edge in edges {
                guard let from = level[edge.from] else { continue }
                let next = from + 1
                if (level[edge.to] ?? -1) < next && next < nodes.count {
                    level[edge.to] = next
                    changed = true
                }
            }
            if !changed { break }
        }
        for node in nodes where level[node.id] == nil { level[node.id] = 0 }
        return level
    }

    /// The flow in words, for VoiceOver.
    var spoken: String {
        let names = Dictionary(nodes.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
        let steps = edges.map { edge in
            let to = names[edge.to] ?? edge.to
            return (names[edge.from] ?? edge.from) + (edge.label.map { ", if \($0), " } ?? " then ") + to
        }
        return "Diagram: " + (steps.isEmpty ? nodes.map(\.label).joined(separator: ", ") : steps.joined(separator: "; "))
    }
}

/// The diagram card: a header "Diagram" with Source (shows the code) and full screen; the picture drawn natively.
struct DiagramCard: View {
    let source: String
    @State private var showSource = false
    @State private var fullScreen = false

    var body: some View {
        let diagram = FlowDiagram.parse(source)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("Diagram").font(KFont.ui(12, .medium, relativeTo: .caption)).foregroundStyle(Palette.inkFaint)
                Spacer()
                if diagram != nil {
                    Button(showSource ? "Diagram" : "Source") { withAnimation(Motion.snappy) { showSource.toggle() } }
                        .font(KFont.ui(12, .medium, relativeTo: .caption))
                        .foregroundStyle(Palette.inkDim)
                        .frame(minWidth: 44, minHeight: 34)
                        .accessibilityLabel(showSource ? "Show the diagram" : "Show the source")
                    Button { fullScreen = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.inkDim)
                            .frame(width: 44, height: 34)
                    }
                    .accessibilityLabel("Open full screen")
                }
            }
            .padding(.horizontal, 12)
            if let diagram, !showSource {
                ScrollView(.horizontal) {
                    FlowDiagramView(diagram: diagram).padding(14)
                }
                .scrollIndicators(.hidden)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(diagram.spoken)
            } else {
                ScrollView(.horizontal) {
                    Text(source).font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.ink)
                        .fixedSize().padding(.horizontal, 12).padding(.bottom, 11)
                }
                .scrollIndicators(.hidden)
            }
        }
        .kCard(radius: 12)
        .fullScreenCover(isPresented: $fullScreen) {
            if let diagram {
                ZoomableDiagram(diagram: diagram) { fullScreen = false }
            }
        }
    }
}

/// The picture: rows top-down by level, nodes as 8 pt rounded boxes in the glass colours, decisions as diamonds,
/// edges faint with their labels.
struct FlowDiagramView: View {
    let diagram: FlowDiagram

    private static let nodeWidth: CGFloat = 132
    private static let nodeHeight: CGFloat = 44
    private static let rowGap: CGFloat = 46
    private static let columnGap: CGFloat = 18

    var body: some View {
        let layout = Self.layout(diagram)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for edge in diagram.edges {
                    guard let from = layout.centers[edge.from], let to = layout.centers[edge.to] else { continue }
                    let start = CGPoint(x: from.x, y: from.y + Self.nodeHeight / 2)
                    let end = CGPoint(x: to.x, y: to.y - Self.nodeHeight / 2)
                    var path = Path()
                    path.move(to: start)
                    path.addCurve(to: end, control1: CGPoint(x: start.x, y: (start.y + end.y) / 2),
                                  control2: CGPoint(x: end.x, y: (start.y + end.y) / 2))
                    context.stroke(path, with: .color(Palette.inkFaint.opacity(0.7)), lineWidth: 1.2)
                    var head = Path()
                    head.move(to: CGPoint(x: end.x - 4, y: end.y - 6))
                    head.addLine(to: end)
                    head.addLine(to: CGPoint(x: end.x + 4, y: end.y - 6))
                    context.stroke(head, with: .color(Palette.inkFaint.opacity(0.7)), lineWidth: 1.2)
                }
            }
            .frame(width: layout.size.width, height: layout.size.height)
            ForEach(diagram.edges, id: \.self) { edge in
                if let label = edge.label, let from = layout.centers[edge.from], let to = layout.centers[edge.to] {
                    Text(label)
                        .font(KFont.ui(11.5, relativeTo: .caption2))
                        .foregroundStyle(Palette.inkFaint)
                        .padding(.horizontal, 4)
                        .background(Palette.ground)
                        .position(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
                }
            }
            ForEach(diagram.nodes, id: \.id) { node in
                if let center = layout.centers[node.id] {
                    nodeView(node).position(center)
                }
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }

    private func nodeView(_ node: FlowDiagram.Node) -> some View {
        Text(node.label)
            .font(KFont.ui(12.5, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, node.decision ? 22 : 8)
            .frame(width: Self.nodeWidth, height: Self.nodeHeight)
            .background {
                if node.decision {
                    Diamond().fill(Palette.gold.opacity(0.16)).overlay(Diamond().stroke(Palette.gold.opacity(0.6), lineWidth: 1))
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surfaceRaised)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1))
                }
            }
    }

    static func layout(_ diagram: FlowDiagram) -> (centers: [String: CGPoint], size: CGSize) {
        let levels = diagram.levels
        var rows: [Int: [String]] = [:]
        for node in diagram.nodes { rows[levels[node.id] ?? 0, default: []].append(node.id) }
        let widest = rows.values.map(\.count).max() ?? 1
        let width = CGFloat(widest) * nodeWidth + CGFloat(max(0, widest - 1)) * columnGap
        let rowCount = (rows.keys.max() ?? 0) + 1
        let height = CGFloat(rowCount) * nodeHeight + CGFloat(max(0, rowCount - 1)) * rowGap
        var centers: [String: CGPoint] = [:]
        for (row, ids) in rows {
            let rowWidth = CGFloat(ids.count) * nodeWidth + CGFloat(max(0, ids.count - 1)) * columnGap
            let start = (width - rowWidth) / 2 + nodeWidth / 2
            for (column, id) in ids.enumerated() {
                centers[id] = CGPoint(x: start + CGFloat(column) * (nodeWidth + columnGap),
                                      y: CGFloat(row) * (nodeHeight + rowGap) + nodeHeight / 2)
            }
        }
        return (centers, CGSize(width: width, height: height))
    }
}

struct Diamond: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

/// The diagram full screen (View-diagram): a dotted canvas to pinch and drag, zoom − 100% + at the corner.
struct ZoomableDiagram: View {
    let diagram: FlowDiagram
    let close: () -> Void
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        ZStack {
            Canvas { context, size in
                let step: CGFloat = 18
                for x in stride(from: CGFloat(0), through: size.width, by: step) {
                    for y in stride(from: CGFloat(0), through: size.height, by: step) {
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)), with: .color(Palette.inkFaint.opacity(0.25)))
                    }
                }
            }
            .ignoresSafeArea()
            FlowDiagramView(diagram: diagram)
                .scaleEffect(scale * pinch)
                .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { scale = min(4, max(0.4, scale * $0.magnification)) })
                .simultaneousGesture(DragGesture().updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { offset.width += $0.translation.width; offset.height += $0.translation.height })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(diagram.spoken)
        }
        .overlay(alignment: .topLeading) {
            GlassIconButton(symbol: "chevron.left", label: "Back to the chat", action: close).padding(16)
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 4) {
                Button { scale = max(0.4, scale - 0.25) } label: { Image(systemName: "minus").frame(width: 40, height: 40) }
                    .accessibilityLabel("Zoom out")
                Text("\(Int((scale * 100).rounded()))%").font(KFont.ui(13, .medium)).monospacedDigit().frame(minWidth: 48)
                Button { scale = min(4, scale + 0.25) } label: { Image(systemName: "plus").frame(width: 40, height: 40) }
                    .accessibilityLabel("Zoom in")
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 6)
            .kGlass(Capsule())
            .padding(16)
        }
        .background(Palette.ground.ignoresSafeArea())
    }
}
