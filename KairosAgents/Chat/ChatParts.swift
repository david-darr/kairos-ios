import SwiftUI
import UIKit

// Pieces both kinds of chat share: formatted replies, requests answered inline, the queue,
// staged attachments and the find bar.

// MARK: - Formatted text

/// A reply's Markdown as native text: headings, lists, quotes, code and tables, with inline bold, italic,
/// code, links and formulas (Maths/). Nothing is a web view.
struct MarkdownText: View {
    let text: String
    var streaming = false
    var size: CGFloat = 16.5
    @Environment(\.chatOpening) private var opening

    nonisolated enum Block: Hashable, Sendable {
        case paragraph(String)
        case heading(level: Int, text: String)
        case bullet(text: String, depth: Int, checked: Bool?)
        case numbered(mark: String, text: String)
        case code(language: String, text: String)
        case quote(String)
        case rule
        /// A Markdown table: the header row and the body rows (the divider row dropped).
        case table(header: [String], rows: [[String]])
        /// A ```mermaid block.
        case diagram(String)
        /// A quote that is a note (`> [!NOTE]`, `> **Note:**`): a gold bar on a tile.
        case note(String)
        /// A formula on its own: `$$ … $$`, `\[ … \]` or a ```math fence.
        case math(String)
        /// The same at the end of a streaming reply, with its closing mark still to come.
        case mathOpen(String)
    }

    var body: some View {
        // A very long answer shows its beginning. One being written shows all of it: it must not get shorter while it grows.
        let head = streaming ? nil : LongText.head(text, over: LongText.reply, to: LongText.replyHead)
        if opening?.plain == true {
            // Only words: whatever closed the app the last time is not drawn again.
            VStack(alignment: .leading, spacing: 2) {
                Text(LongText.short(text)).font(KFont.ui(size)).foregroundStyle(Palette.ink)
                if !LongText.fits(text, LongText.sent) { ShowAll(text: text, sent: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            drawn(head ?? text, cutShort: head != nil)
        }
    }

    private func drawn(_ words: String, cutShort: Bool) -> some View {
        #if DEBUG
        // "-kBreaks <words>": an answer that holds them closes the app the way iOS does, for the tap checks.
        if let breaks = UserDefaults.standard.string(forKey: "kBreaks"), words.contains(breaks) { kill(getpid(), SIGKILL) }
        #endif
        // Cached by text: a finished reply is parsed once, not again on every token another reply streams.
        let blocks = ReplyCache.parse(words, arriving: streaming)
        return VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { offset, block in
                view(for: block, last: offset == blocks.count - 1)
            }
            if blocks.isEmpty && streaming {
                Text("▍").font(KFont.ui(size)).foregroundStyle(Palette.goldText)
            }
            if cutShort { ShowAll(text: text, sent: false) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    func view(for block: Block, last: Bool) -> some View {
        switch block {
        case .paragraph(let text):
            MathText(text: text, size: size, arriving: last && streaming, cursor: last && streaming, copies: true)
                .lineSpacing(4)
                .foregroundStyle(Palette.ink)
                .tint(Palette.goldText)
                .textSelection(.enabled)
        case .heading(let level, let text):
            MathText(text: text, size: level <= 1 ? size + 5 : (level == 2 ? size + 3 : size + 1), weight: .semibold, style: .headline,
                     arriving: last && streaming)
                .foregroundStyle(Palette.ink)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
        case .bullet(let text, let depth, let checked):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                if let checked {
                    Image(systemName: checked ? "checkmark.square" : "square")
                        .font(.system(size: 13))
                        .foregroundStyle(checked ? Palette.success : Palette.inkFaint)
                } else {
                    Circle().fill(Palette.goldText).frame(width: 5, height: 5).offset(y: -3)
                }
                MathText(text: text, size: size, arriving: last && streaming)
                    .lineSpacing(3)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.goldText)
            }
            .padding(.leading, CGFloat(depth) * 16 + 2)
        case .numbered(let mark, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(mark).font(KFont.ui(size, .medium)).foregroundStyle(Palette.goldText).monospacedDigit()
                MathText(text: text, size: size, arriving: last && streaming)
                    .lineSpacing(3)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.goldText)
            }
        case .code(let language, let text):
            SyntaxCodeBlock(language: language, text: text, streaming: last && streaming)
        case .table(let header, let rows):
            TableCard(header: header, rows: rows)
        case .diagram(let source):
            if last && streaming {
                SyntaxCodeBlock(language: "mermaid", text: source, streaming: true)
            } else {
                DiagramCard(source: source)
            }
        case .note(let text):
            NoteCallout(text: text, size: size, arriving: last && streaming)
        case .math(let source):
            MathBlock(source: source, size: size)
        case .mathOpen:
            // It is drawn once it is whole; nothing of its source flashes past.
            Text("▍").font(KFont.ui(size)).foregroundStyle(Palette.ink).accessibilityHidden(true)
        case .quote(let text):
            HStack(spacing: 10) {
                Capsule().fill(Palette.gold.opacity(0.7)).frame(width: 3)
                MathText(text: text, size: size - 0.5, arriving: last && streaming)
                    .lineSpacing(3)
                    .foregroundStyle(Palette.inkDim)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule:
            Palette.line.frame(height: 1).padding(.vertical, 3)
        }
    }

    nonisolated static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        var out = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        // Inline code is a small chip: mono 14, gold text, on the tile colour.
        for run in out.runs where run.inlinePresentationIntent?.contains(.code) == true {
            out[run.range].font = .system(size: 14, design: .monospaced)
            out[run.range].foregroundColor = Palette.goldText
            out[run.range].backgroundColor = Palette.surface2
        }
        for run in out.runs where run.link != nil {
            out[run.range].underlineStyle = Text.LineStyle(pattern: .solid, color: Palette.linkLine)
        }
        return out
    }

    /// `arriving`: the text is a reply still streaming in, so an unfinished formula at its end is kept back.
    /// `earlier`: what the reply said before this text, already read (`ArrivingReply`).
    nonisolated static func parse(_ text: String, arriving: Bool = false, after earlier: [Block] = []) -> [Block] {
        var blocks = earlier
        var paragraph: [String] = []
        var code: [String]?
        var language = ""

        func flush() {
            if !paragraph.isEmpty {
                for piece in MathScan.pieces(paragraph.joined(separator: "\n")) {
                    switch piece {
                    case .text(let words): blocks.append(.paragraph(words))
                    case .maths(let tex): blocks.append(.math(tex))
                    }
                }
                paragraph = []
            }
        }
        func fence(_ body: String) -> Block {
            if MathScan.isMathFence(language) { return .math(body) }
            return language.lowercased() == "mermaid" ? .diagram(body) : .code(language: language, text: body)
        }

        // A formula written over several lines comes as one, so its own lines are not read as lists.
        let (lines, open) = MathScan.mayHold(text) ? MathScan.joined(text, arriving: arriving) : (text.components(separatedBy: "\n"), nil)
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let lines = code {
                    blocks.append(fence(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(raw)
                continue
            }
            if line.isEmpty {
                flush()
                continue
            }
            if line.hasPrefix("#") {
                let hashes = line.prefix { $0 == "#" }.count
                let rest = line.dropFirst(hashes)
                if hashes <= 6, rest.hasPrefix(" ") {
                    flush()
                    blocks.append(.heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces)))
                    continue
                }
            }
            if line == "---" || line == "***" || line == "___" {
                flush()
                blocks.append(.rule)
                continue
            }
            if line.hasPrefix("> ") || line == ">" {
                flush()
                let quoted = String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces)
                let lower = quoted.lowercased()
                if lower.hasPrefix("[!note]") || lower.hasPrefix("[!tip]") || lower.hasPrefix("**note") {
                    let rest = quoted.drop { $0 != "]" && $0 != ":" }.dropFirst()
                        .trimmingCharacters(in: CharacterSet(charactersIn: "* ").union(.whitespaces))
                    blocks.append(.note(rest))
                } else if case .note(let earlier)? = blocks.last {
                    // The following lines of the same note.
                    blocks[blocks.count - 1] = .note(earlier.isEmpty ? quoted : earlier + "\n" + quoted)
                } else {
                    blocks.append(.quote(quoted))
                }
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flush()
                let indent = raw.prefix { $0 == " " || $0 == "\t" }.count
                var item = String(line.dropFirst(2))
                var checked: Bool?
                if item.hasPrefix("[ ] ") {
                    checked = false
                    item = String(item.dropFirst(4))
                } else if item.lowercased().hasPrefix("[x] ") {
                    checked = true
                    item = String(item.dropFirst(4))
                }
                blocks.append(.bullet(text: item, depth: min(3, indent / 2), checked: checked))
                continue
            }
            let digits = line.prefix { $0.isNumber }
            if !digits.isEmpty, digits.count <= 3 {
                let rest = line.dropFirst(digits.count)
                if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                    flush()
                    blocks.append(.numbered(mark: String(digits) + ".", text: String(rest.dropFirst(2))))
                    continue
                }
            }
            if line.hasPrefix("|") && line.hasSuffix("|") && line.count > 1 {
                // A table row. The first row is the header; the divider row is dropped.
                let cells = MathScan.cells(String(line.dropFirst().dropLast()))
                if cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0 == "-" || $0 == ":" } }) { continue }
                flush()
                if case .table(let header, let rows)? = blocks.last {
                    blocks[blocks.count - 1] = .table(header: header, rows: rows + [cells])
                } else {
                    blocks.append(.table(header: cells, rows: []))
                }
                continue
            }
            paragraph.append(line)
        }
        if let lines = code {
            let body = lines.joined(separator: "\n")
            // "```" and "```ma" may still become a formula: no empty code card flashes first.
            let starting = lines.isEmpty && ["math", "latex"].contains { $0.hasPrefix(language.lowercased()) }
            blocks.append(arriving && (starting || MathScan.isMathFence(language)) ? .mathOpen(body) : fence(body))
        }
        flush()
        if let open { blocks.append(.mathOpen(open)) }
        return blocks
    }
}

/// A block of code with its language and a Copy button.
struct CodeBlock: View {
    let language: String
    let text: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if language != "table" {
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
            }
            ScrollView(.horizontal) {
                Text(text)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 11)
                    .padding(.top, language == "table" ? 11 : 0)
            }
            .scrollIndicators(.hidden)
        }
        .kCard(radius: 14)
    }
}

// MARK: - Requests

/// How a card's choices are laid out. Every choice the desktop offers is on the card; the shortest yes is the filled one.
nonisolated struct RequestChoices: Equatable, Sendable {
    var no: [PendingRequest.Choice]
    var yes: PendingRequest.Choice?
    var lasting: [PendingRequest.Choice]

    init(_ choices: [PendingRequest.Choice]) {
        no = choices.filter { !$0.allows }
        let allow = choices.filter(\.allows)
        yes = allow.first { $0.scope == "once" } ?? allow.first
        let first = yes?.id
        lasting = allow.filter { $0.id != first }
    }
}

/// Show all on a request: what its text shortens, in full, so nobody allows what they could not read to the end.
struct WholeStep: View {
    let parts: [PendingRequest.Part]
    @State private var open = false
    @State private var page = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if open {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    VStack(alignment: .leading, spacing: 4) {
                        if !part.label.isEmpty {
                            Text(part.label).font(KFont.ui(13.5, .medium, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                        }
                        // A long one scrolls in its own box, so Allow and Deny stay near.
                        if Self.long(part.value) {
                            ScrollView { words(part.value) }.frame(height: 260).background(Palette.ground, in: box)
                        } else {
                            words(part.value).background(Palette.ground, in: box)
                        }
                    }
                }
            }
            Button {
                Haptics.tap()
                if WholeText.opensInPlace(parts) { withAnimation(Motion.snappy) { open.toggle() } } else { page = true }
            } label: {
                Text(open ? "Show less" : "Show all")
                    .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.goldText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("held-show-all")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $page) { WholeRequestPage(parts: parts) }
    }

    private var box: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, design: .monospaced))
            .foregroundStyle(Palette.ink)
            .textSelection(.enabled)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func long(_ text: String) -> Bool { text.count > 500 || text.filter { $0 == "\n" }.count > 12 }
}

/// What an approval's card says while a call can take the answer by voice.
struct RequestVoice: Equatable {
    /// The words that approve it. nil: this one is answered with the buttons.
    var phrase: String?
    /// "Listening. Say “no” to decline."
    var status: String?
    /// What became of the last words: "Didn’t catch that…".
    var note: String?
    var listening = false
    /// Answered by voice: true approved, false declined. The buttons are done.
    var settled: Bool?
}

/// An approval or a question from the model or a bot, answered right in the conversation.
struct RequestCard: View {
    let request: PendingRequest
    let onChoice: (PendingRequest.Choice) -> Void
    let onRespond: (_ answers: [String: QuestionAnswer], _ skip: Bool) -> Void
    /// On a call only: the phrase to say, and how it went.
    var voice: RequestVoice? = nil

    @State private var answers: [String: QuestionAnswer] = [:]
    @State private var sent = false
    @State private var wholeTarget = false
    /// The answer that went out was a no.
    @State private var refused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Image(systemName: request.kind == .question ? "questionmark.bubble" : (request.isCommand ? "terminal" : "checkmark.shield"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.needsText)
                    .frame(width: 34, height: 34)
                    .background(Palette.needs.opacity(0.2), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.title)
                        .font(KFont.ui(16.5, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if request.kind == .approval {
                        Text("On your desktop")
                            .font(KFont.ui(13.5, relativeTo: .footnote))
                            .foregroundStyle(Palette.inkFaint)
                    }
                }
                Spacer(minLength: 6)
                if let expires = request.expiresAt {
                    Text("until \(expires.formatted(date: .omitted, time: .shortened))")
                        .font(KFont.ui(12, relativeTo: .caption))
                        .foregroundStyle(Palette.inkFaint)
                        .accessibilityLabel("Waits until \(expires.formatted(date: .omitted, time: .shortened))")
                }
            }

            if let target = request.target, !target.isEmpty {
                Text(target)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(wholeTarget ? nil : 4)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                    // What is allowed can be read to its end before it is allowed.
                    .onTapGesture { withAnimation(Motion.snappy) { wholeTarget.toggle() } }
                    .accessibilityHint(wholeTarget ? "" : "Tap to read all of it")
            }
            if !request.detail.isEmpty {
                Text(LongText.head(request.detail, over: WholeText.detail, to: WholeText.detail).map { $0 + " …" } ?? request.detail)
                    .font(KFont.ui(15, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            let whole = WholeText.parts(request)
            if !sent, request.became == nil, !whole.isEmpty { WholeStep(parts: whole).id(request.id) }

            if let voice, !sent, voice.settled == nil { spoken(voice) }

            if let became = request.became {
                Label(became.line, systemImage: became.state == "failed" ? "xmark.circle.fill" : became.state == "done" ? "checkmark.circle.fill"
                      : became.state == "waiting" ? "clock" : "arrow.triangle.2.circlepath")
                    .font(KFont.ui(14.5, .medium, relativeTo: .subheadline))
                    .foregroundStyle(became.state == "done" ? Palette.success : became.state == "failed" ? Palette.ink : Palette.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if sent {
                Label(refused ? "Declined" : "Sent", systemImage: refused ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .font(KFont.ui(14.5, .medium, relativeTo: .subheadline))
                    .foregroundStyle(refused ? Palette.inkDim : Palette.success)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            } else if let voice, let approved = voice.settled {
                Label(voice.note ?? (approved ? "Approved." : "Declined."), systemImage: approved ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(KFont.ui(14.5, .medium, relativeTo: .subheadline))
                    .foregroundStyle(approved ? Palette.success : Palette.inkDim)
            } else if request.kind == .question {
                questions
            } else {
                choices
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kCard(radius: 14, raised: true)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.needs, lineWidth: 1.2))
        .animation(Motion.bouncy, value: sent)
        .onChange(of: request.id) { sent = false; refused = false; answers = [:]; wholeTarget = false }
    }

    /// The phrase that approves it, and what the call is doing or made of the last words.
    private func spoken(_ voice: RequestVoice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            if voice.phrase != nil {
                Image(systemName: voice.listening ? "waveform" : "speaker.wave.2")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.goldText)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let phrase = voice.phrase {
                    Text("To approve, say “\(phrase)”")
                        .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink)
                }
                if let line = voice.note ?? voice.status {
                    Text(line)
                        .font(KFont.ui(13.5, relativeTo: .footnote))
                        .foregroundStyle(voice.note == nil ? Palette.inkFaint : Palette.ink)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// No and yes beside each other, yes the wider; any longer-lasting yes is a quiet line under them. Words too long for
    /// one row (a large text size) stack.
    private var choices: some View {
        let row = RequestChoices(request.choices)
        return VStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    ForEach(row.no) { choiceButton($0, filled: false).frame(maxWidth: row.yes == nil ? .infinity : 128) }
                    if let yes = row.yes { choiceButton(yes, filled: true) }
                }
                VStack(spacing: 8) {
                    if let yes = row.yes { choiceButton(yes, filled: true) }
                    ForEach(row.no) { choiceButton($0, filled: false) }
                }
            }
            ForEach(row.lasting) { choice in
                Button { choose(choice) } label: {
                    Text(choice.label)
                        .font(KFont.ui(15, .medium, relativeTo: .subheadline))
                        .foregroundStyle(Palette.inkDim)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.97))
            }
        }
    }

    private func choose(_ choice: PendingRequest.Choice) {
        if choice.allows { Haptics.success() } else { Haptics.warning() }
        refused = !choice.allows
        sent = true
        onChoice(choice)
    }

    private func choiceButton(_ choice: PendingRequest.Choice, filled: Bool) -> some View {
        Button { choose(choice) } label: {
            Text(choice.label)
                .font(KFont.ui(16, .semibold, relativeTo: .subheadline))
                .lineLimit(1)
                .foregroundStyle(filled ? ChatsAccent.ink : Palette.ink)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(filled ? AnyShapeStyle(ChatsAccent.fill) : AnyShapeStyle(Palette.ground), in: Capsule())
                .overlay { if !filled { Capsule().strokeBorder(Palette.line, lineWidth: 1) } }
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(request.questions) { question in
                VStack(alignment: .leading, spacing: 8) {
                    if !question.header.isEmpty { Chip(text: question.header, filled: false) }
                    Text(question.text)
                        .font(KFont.ui(16, .medium))
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(question.options, id: \.self) { option in
                        optionRow(question, option)
                    }
                    TextField(question.options.isEmpty ? "Your answer" : "Other: type your own answer", text: typed(question), axis: .vertical)
                        .font(KFont.ui(15.5))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1...4)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(Palette.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityLabel("Your own answer to: \(question.text)")
                }
            }
            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    sent = true
                    onRespond([:], true)
                } label: {
                    Text("Skip")
                        .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Palette.ink.opacity(0.1), in: Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.97))
                Button {
                    Haptics.success()
                    sent = true
                    onRespond(answers, false)
                } label: {
                    Text("Send answer")
                        .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Palette.onGold)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Palette.gold, in: Capsule())
                        .opacity(complete ? 1 : 0.45)
                }
                .buttonStyle(PressStyle(scale: 0.97))
                .disabled(!complete)
            }
        }
    }

    /// Every question has an answer.
    private var complete: Bool {
        request.questions.allSatisfy { !(answers[$0.id]?.isEmpty ?? true) }
    }

    private func typed(_ question: PendingRequest.Question) -> Binding<String> {
        Binding(
            get: { answers[question.id]?.typed ?? "" },
            set: { answers[question.id, default: QuestionAnswer()].typed = $0 }
        )
    }

    private func optionRow(_ question: PendingRequest.Question, _ option: PendingRequest.Option) -> some View {
        let on = answers[question.id]?.picked.contains(option.label) ?? false
        return Button {
            Haptics.select()
            var answer = answers[question.id] ?? QuestionAnswer()
            if question.multiple {
                if on { answer.picked.remove(option.label) } else { answer.picked.insert(option.label) }
            } else {
                answer.picked = on ? [] : [option.label]
            }
            withAnimation(Motion.snappy) { answers[question.id] = answer }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: question.multiple ? (on ? "checkmark.square.fill" : "square") : (on ? "largecircle.fill.circle" : "circle"))
                    .font(.system(size: 18))
                    .foregroundStyle(on ? Palette.goldText : Palette.inkFaint)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label).font(KFont.ui(15.5)).foregroundStyle(Palette.ink)
                    if !option.detail.isEmpty {
                        Text(option.detail).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .background(on ? Palette.gold.opacity(0.16) : Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - The queue

/// Messages typed while a reply runs, above the composer: edit one, remove one, send the next now.
struct QueueStrip: View {
    let items: [QueuedMessage]
    let paused: Bool
    /// "Send now": the first waiting message. nil hides the button.
    var sendNow: ((QueuedMessage) -> Void)?
    var sendNowTitle = "Send next now"
    let edit: (QueuedMessage) -> Void
    let remove: (QueuedMessage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(paused ? "Queue paused · \(items.count) waiting" : "Queued · sends when the reply finishes")
                    .font(KFont.ui(12.5, .medium, relativeTo: .caption))
                    .foregroundStyle(paused ? Palette.needsText : Palette.inkFaint)
                Spacer(minLength: 6)
                if let sendNow, let first = items.first {
                    Button { sendNow(first) } label: {
                        Text(sendNowTitle)
                            .font(KFont.ui(12.5, .semibold, relativeTo: .caption))
                            .foregroundStyle(Palette.goldText)
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
            }
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Image(systemName: "clock").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.inkFaint)
                    Text(item.text.isEmpty ? "(attachment)" : LongText.short(item.text))
                        .font(KFont.ui(14.5, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button { edit(item) } label: {
                        Image(systemName: "pencil").font(.system(size: 14, weight: .medium)).frame(width: 38, height: 38).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Edit this queued message")
                    Button { remove(item) } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 38, height: 38).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Remove this queued message")
                }
                .foregroundStyle(Palette.inkDim)
                .buttonStyle(PressStyle())
                .padding(.leading, 12)
                .padding(.trailing, 2)
                .frame(minHeight: 44)
                .kCard(radius: 15)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .animation(Motion.snappy, value: items)
    }
}

// MARK: - Attachments

/// Photos, videos and files picked for the next message, in the composer: a picture of each, its upload as a ring,
/// a way to try a failed one again, and a cross to take it out.
struct StagedStrip: View {
    let items: [StagedAttachment]
    /// Picked items still being made ready (a video copying out of Photos).
    var preparing = 0
    let remove: (StagedAttachment) -> Void
    let retry: (StagedAttachment) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 2) {
                ForEach(items) { item in
                    chip(item)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                if preparing > 0 {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(0.08))
                        ProgressView().tint(Palette.inkDim)
                    }
                    .frame(width: 60, height: 60)
                    .padding(.top, 10)
                    .padding(.trailing, 10)
                    .accessibilityLabel(preparing == 1 ? "Getting 1 item ready" : "Getting \(preparing) items ready")
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
        .animation(Motion.snappy, value: items.map(\.id))
    }

    private func chip(_ item: StagedAttachment) -> some View {
        Button {
            if item.isFailed {
                Haptics.tap()
                retry(item)
            }
        } label: {
            if StagedStrip.picture(item.file) != nil { tile(item) } else { fileChip(item) }
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .disabled(!item.isFailed)
        .accessibilityLabel(StagedStrip.spoken(item))
        .accessibilityHint(item.isFailed ? "Tap to upload it again" : "")
        .overlay(alignment: .topTrailing) {
            Button {
                Haptics.tap()
                remove(item)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    // Solid in every look: it sits on photos and on a file's chip alike.
                    .foregroundStyle(Palette.night)
                    .frame(width: 22, height: 22)
                    .background(Palette.cream, in: Circle())
                    .overlay(Circle().strokeBorder(Palette.night.opacity(0.25), lineWidth: 1))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.88))
            .offset(x: 12, y: -12)
            .accessibilityLabel("Remove \(item.file.name)")
        }
        .padding(.top, 10)
        .padding(.trailing, 10)
    }

    /// What one chip draws, top to bottom of the stack. Kept apart from the drawing so it can be checked.
    nonisolated enum TileLayer: Hashable, Sendable {
        /// The photo, or a video's first moment.
        case picture
        /// A file's type ("PDF").
        case badge
        /// A file's name, when nothing else has to be said first.
        case name
        case playBadge
        case progressRing
        /// "Retry" on a picture, or a red arrow in place of a file's type. No words ever sit on other words.
        case retry
    }

    nonisolated static func layers(_ item: StagedAttachment, hasPicture: Bool) -> [TileLayer] {
        var layers: [TileLayer] = []
        if hasPicture {
            layers.append(.picture)
        } else {
            layers.append(.badge)
            if !item.isFailed { layers.append(.name) }
        }
        switch item.phase {
        case .uploading: layers.append(.progressRing)
        case .ready: if item.file.kind == .video { layers.append(.playBadge) }
        case .failed: layers.append(.retry)
        }
        return layers
    }

    /// A file: its type (the ring while it goes up, an arrow when it did not), its name and a short line.
    private func fileChip(_ item: StagedAttachment) -> some View {
        let layers = StagedStrip.layers(item, hasPicture: false)
        return HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(item.isFailed ? Palette.danger.opacity(0.18) : Palette.gold.opacity(0.14))
                if layers.contains(.retry) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.danger)
                } else if layers.contains(.progressRing) {
                    Circle().stroke(Palette.ink.opacity(0.2), lineWidth: 3).frame(width: 24, height: 24)
                    Circle()
                        .trim(from: 0, to: max(0.04, item.progress))
                        .stroke(Palette.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(Motion.snappy, value: item.progress)
                        .frame(width: 24, height: 24)
                } else {
                    Text(item.file.ext.isEmpty ? "FILE" : String(item.file.ext.prefix(4)))
                        .font(KFont.ui(11.5, .semibold, relativeTo: .caption2))
                        .foregroundStyle(Palette.goldText)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .padding(.horizontal, 3)
                }
            }
            .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.file.name)
                    .font(KFont.ui(14, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(StagedStrip.shortLine(item))
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(item.isFailed ? Palette.danger : Palette.inkFaint)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .frame(maxWidth: 150, alignment: .leading)
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .frame(minHeight: 60)
        .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(item.isFailed ? Palette.danger : Palette.line, lineWidth: item.isFailed ? 1.5 : 1))
    }

    /// The faint line under a file's name.
    nonisolated static func shortLine(_ item: StagedAttachment) -> String {
        switch item.phase {
        case .uploading: return "Uploading \(Int((item.progress * 100).rounded()))%"
        case .failed: return "Not sent. Tap to retry"
        case .ready:
            guard let size = item.file.size, size > 0 else { return "Ready" }
            return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        }
    }

    /// A photo, or a video's first moment.
    private func tile(_ item: StagedAttachment) -> some View {
        let layers = StagedStrip.layers(item, hasPicture: true)
        return ZStack {
            if let picture = StagedStrip.picture(item.file) { Image(uiImage: picture).resizable().scaledToFill() }
            if item.phase == .uploading { Color.black.opacity(0.4) }
            if item.isFailed { Color.black.opacity(0.35) }
            VStack(spacing: 4) {
                if layers.contains(.progressRing) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.3), lineWidth: 3)
                        Circle()
                            .trim(from: 0, to: max(0.04, item.progress))
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(Motion.snappy, value: item.progress)
                    }
                    .frame(width: 26, height: 26)
                }
                if layers.contains(.retry) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .bold))
                        Text("Retry").font(KFont.ui(11, .semibold, relativeTo: .caption2))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Palette.danger, in: Capsule())
                }
                if layers.contains(.playBadge) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Color.black.opacity(0.5), in: Circle())
                }
            }
        }
        .frame(width: 60, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(item.isFailed ? Palette.danger : Palette.line, lineWidth: item.isFailed ? 1.5 : 1)
        )
    }

    /// The picture a chip shows: the photo itself, or a video's first moment.
    static func picture(_ file: ChatFile) -> UIImage? {
        if file.kind == .image, let data = file.local { return UIImage(data: data) }
        if let poster = file.poster { return UIImage(data: poster) }
        return nil
    }

    /// "Photo 1, uploading, 40 percent".
    static func spoken(_ item: StagedAttachment) -> String {
        switch item.phase {
        case .uploading: return "\(item.file.name), uploading, \(Int((item.progress * 100).rounded())) percent"
        case .ready: return "\(item.file.name), ready to send"
        case .failed(let why): return "\(item.file.name) did not upload. \(why)"
        }
    }
}

/// Files sent with a message: pictures and videos as tiles (up to four, then how many more), other files as chips
/// with their size, as the desktop's chat shows them. Tap one to open it full screen.
struct SentMedia: View {
    let files: [ChatFile]
    let load: (ChatFile) async throws -> Data
    /// The chat these files belong to while the phone is paired (real thumbnails); nil keeps the drawn cards.
    var thumbChat: String? = nil
    /// The person's own message sits on the right, a bot's on the left.
    var mine = true
    let open: (ChatFile) -> Void

    private var media: [ChatFile] { files.filter { $0.kind == .image || $0.kind == .video } }
    private var others: [ChatFile] { files.filter { $0.kind != .image && $0.kind != .video } }

    var body: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 6) {
            if !media.isEmpty { grid }
            if !others.isEmpty { chips }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    @ViewBuilder
    private var grid: some View {
        let shown = Array(media.prefix(4))
        let hidden = media.count - shown.count
        switch shown.count {
        case 1:
            tile(shown[0], width: 228, height: 178, more: 0)
        case 2:
            HStack(spacing: 4) {
                ForEach(shown) { tile($0, width: 140, height: 140, more: 0) }
            }
        default:
            let columns = [GridItem(.fixed(122), spacing: 4), GridItem(.fixed(122), spacing: 4)]
            LazyVGrid(columns: columns, alignment: mine ? .trailing : .leading, spacing: 4) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { offset, file in
                    tile(file, width: 122, height: 122, more: offset == shown.count - 1 ? hidden : 0)
                }
            }
            .frame(width: 248)
        }
    }

    private func tile(_ file: ChatFile, width: CGFloat, height: CGFloat, more: Int) -> some View {
        Button { open(file) } label: {
            ZStack {
                if file.kind == .video, let poster = file.poster, let image = UIImage(data: poster) {
                    Color(hex: 0xF4F1EC)
                    Image(uiImage: image).resizable().scaledToFill()
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.black.opacity(0.45), in: Circle())
                } else {
                    FileArt(file: file, load: load, thumbChat: thumbChat)
                }
                if more > 0 {
                    Color.black.opacity(0.5)
                    Text("+\(more)")
                        .font(KFont.ui(22, .semibold, relativeTo: .title3))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .accessibilityLabel(more > 0 ? "\(file.name) and \(more) more. Open" : (file.kind == .video ? "Play \(file.name)" : "Open \(file.name)"))
    }

    private var chips: some View {
        HStack(spacing: 6) {
            ForEach(others) { file in
                Button { open(file) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc")
                            .font(.system(size: 12, weight: .medium))
                        Text(file.name).font(KFont.ui(12.5, relativeTo: .caption)).lineLimit(1)
                        if let size = file.size {
                            Text(ChatFile.sizeText(size)).font(KFont.ui(11.5, relativeTo: .caption2)).foregroundStyle(Palette.inkFaint)
                        }
                    }
                    .foregroundStyle(Palette.inkDim)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                    .background(Palette.ink.opacity(0.08), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Open \(file.name)")
            }
        }
        .frame(maxWidth: 310, alignment: mine ? .trailing : .leading)
    }
}

// MARK: - Find

/// Find in chat: a field, "n of m", previous and next.
struct FindBar: View {
    @Binding var query: String
    let position: Int
    let count: Int
    let previous: () -> Void
    let next: () -> Void
    let close: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.inkFaint)
            TextField("Find in chat", text: $query)
                .font(KFont.ui(15.5))
                .foregroundStyle(Palette.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .onSubmit(previous)
            Text(query.isEmpty ? "" : (count == 0 ? "No matches" : "\(position) of \(count)"))
                .font(KFont.ui(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.inkFaint)
                .monospacedDigit()
            Button(action: previous) { Image(systemName: "chevron.up").frame(width: 34, height: 40).contentShape(Rectangle()) }
                .disabled(count == 0)
                .accessibilityLabel("Previous match")
            Button(action: next) { Image(systemName: "chevron.down").frame(width: 34, height: 40).contentShape(Rectangle()) }
                .disabled(count == 0)
                .accessibilityLabel("Next match")
            Button(action: close) { Image(systemName: "xmark").frame(width: 34, height: 40).contentShape(Rectangle()) }
                .accessibilityLabel("Close find")
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(Palette.ink)
        .buttonStyle(PressStyle())
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(height: 46)
        .kGlass(Capsule())
        .onAppear { focused = true }
    }
}
