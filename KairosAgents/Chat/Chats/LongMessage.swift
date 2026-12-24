import SwiftUI

// Long messages. A whole pasted transcript in one `Text` is one picture tens of thousands of points high: iOS closes the app
// for the memory it takes (field report, build 50). So a message shows its beginning with "Show all", as the desktop does,
// and shown whole it is in pieces, of which only those near the screen are drawn.

nonisolated enum LongText {
    nonisolated struct Limit: Sendable {
        var characters: Int
        var lines: Int
    }

    /// The person's own message is shown whole up to here, and past it only its first lines.
    static let sent = Limit(characters: 2_000, lines: 40)
    static let sentHead = Limit(characters: 1_000, lines: 20)
    /// The same for an answer.
    static let reply = Limit(characters: 16_000, lines: 400)
    static let replyHead = Limit(characters: 6_000, lines: 150)
    /// No single `Text` is longer than this, wherever it is.
    static let piece = Limit(characters: 2_000, lines: 40)
    /// On the page of a whole message: smaller, because each piece just off the screen is drawn too.
    static let pagePiece = Limit(characters: 1_500, lines: 20)
    static let codePiece = Limit(characters: 6_000, lines: 80)
    static let tablePiece = 40

    static func fits(_ text: String, _ limit: Limit) -> Bool {
        // Nearly every text is settled by its bytes. Reading it by character is slow.
        if text.utf8.count <= limit.characters, text.utf8.reduce(1, { $1 == 10 || $1 == 13 ? $0 + 1 : $0 }) <= limit.lines { return true }
        var characters = 0, lines = 1
        for character in text {
            characters += 1
            if character.isNewline { lines += 1 }
            if characters > limit.characters || lines > limit.lines { return false }
        }
        return true
    }

    /// The beginning of a text longer than `whole`; nil when it is shown whole.
    static func head(_ text: String, over whole: Limit, to part: Limit) -> String? {
        fits(text, whole) ? nil : String(text[..<cut(text[...], part)])
    }

    /// For a line that has no room for "Show all".
    static func short(_ text: String) -> String { head(text, over: sent, to: sentHead).map { $0 + " …" } ?? text }

    /// The text in pieces, each within the limit. The line break or space where it is cut is left out, nothing else.
    static func pieces(_ text: String, _ limit: Limit = piece) -> [String] {
        if fits(text, limit) { return [text] }
        var out: [String] = []
        var rest = text[...]
        while !rest.isEmpty {
            let end = cut(rest, limit)
            out.append(String(rest[..<end]))
            rest = rest[end...]
            if let first = rest.first, first.isWhitespace { rest = rest.dropFirst() }
        }
        return out
    }

    /// Where the first piece ends: the last line break in reach, else the last space, else right there. Never at the start.
    private static func cut(_ text: Substring, _ limit: Limit) -> String.Index {
        var characters = 0, lines = 1
        var line: String.Index?, space: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if characters > 0 {
                if character.isNewline { line = index } else if character.isWhitespace { space = index }
            }
            if character.isNewline { lines += 1 }
            characters += 1
            if lines > limit.lines { return characters > 1 ? index : text.index(after: index) }
            if characters > limit.characters {
                // A line break only when it is not far back, so one endless line after a short one still fills its piece.
                if let line, text.distance(from: text.startIndex, to: line) * 2 > limit.characters { return line }
                return space ?? line ?? index
            }
            index = text.index(after: index)
        }
        return text.endIndex
    }

    /// A reply's blocks, none longer than a piece.
    static func split(_ blocks: [MarkdownText.Block]) -> [MarkdownText.Block] {
        blocks.contains(where: isLong) ? blocks.flatMap(parts) : blocks
    }

    private static func isLong(_ block: MarkdownText.Block) -> Bool {
        switch block {
        case .paragraph(let text), .heading(_, let text), .bullet(let text, _, _), .numbered(_, let text), .quote(let text), .note(let text):
            return !fits(text, piece)
        case .code(_, let text): return !fits(text, codePiece)
        case .table(_, let rows): return rows.count > tablePiece
        case .diagram, .math, .mathOpen, .rule: return false
        }
    }

    private static func parts(_ block: MarkdownText.Block) -> [MarkdownText.Block] {
        guard isLong(block) else { return [block] }
        /// The first piece keeps the block's look, the rest go on as plain paragraphs.
        func led(_ text: String, _ first: (String) -> MarkdownText.Block) -> [MarkdownText.Block] {
            pieces(text).enumerated().map { $0.offset == 0 ? first($0.element) : .paragraph($0.element) }
        }
        switch block {
        case .paragraph(let text): return pieces(text).map { .paragraph($0) }
        case .heading(let level, let text): return led(text) { .heading(level: level, text: $0) }
        case .bullet(let text, let depth, let checked): return led(text) { .bullet(text: $0, depth: depth, checked: checked) }
        case .numbered(let mark, let text): return led(text) { .numbered(mark: mark, text: $0) }
        case .quote(let text): return pieces(text).map { .quote($0) }
        case .note(let text): return pieces(text).map { .note($0) }
        case .code(let language, let text): return pieces(text, codePiece).map { .code(language: language, text: $0) }
        case .table(let header, let rows):
            return stride(from: 0, to: rows.count, by: tablePiece).map { .table(header: header, rows: Array(rows[$0..<min(rows.count, $0 + tablePiece)])) }
        case .diagram, .math, .mathOpen, .rule: return [block]
        }
    }
}

/// "Show all" under the beginning of a long message: the whole of it on a page of its own.
struct ShowAll: View {
    let text: String
    /// The person's own words, shown exactly as written. An answer is drawn as an answer.
    let sent: Bool
    @State private var open = false

    var body: some View {
        Button {
            Haptics.tap()
            open = true
        } label: {
            Text("Show all")
                .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Palette.goldText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("Opens the whole message")
        .accessibilityIdentifier("long-show-all")
        .sheet(isPresented: $open) { LongMessagePage(text: text, sent: sent) }
    }
}

/// A long message in full. Copy gives every word of it.
struct LongMessagePage: View {
    let text: String
    let sent: Bool
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            Text("Whole message")
                .font(KFont.ui(20, .semibold, relativeTo: .title3))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    Button {
                        UIPasteboard.general.string = text
                        Haptics.success()
                        withAnimation(Motion.snappy) { copied = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.4))
                            withAnimation(Motion.snappy) { copied = false }
                        }
                    } label: {
                        Text(copied ? "Copied" : "Copy")
                            .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                            .foregroundStyle(Palette.goldText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(copied ? "Copied" : "Copy the whole message")
                    .accessibilityIdentifier("long-copy")
                }
                .padding(.horizontal, 18)
                .padding(.top, 22)
                .padding(.bottom, 6)
            ScrollView {
                LongPieces(text: text, sent: sent)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
            }
            .accessibilityIdentifier("long-page")
        }
        .kSheet()
    }
}

/// A text of any length, for inside a ScrollView: it is read beside the main thread and drawn piece by piece as it is reached.
struct LongPieces: View {
    let text: String
    let sent: Bool
    @Environment(\.chatOpening) private var opening
    @State private var words: [String]?
    @State private var blocks: [MarkdownText.Block]?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: sent ? 0 : 9) {
            if let words {
                ForEach(Array(words.enumerated()), id: \.offset) { _, piece in
                    Text(piece)
                        .font(KFont.ui(16.5))
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let blocks {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    MarkdownText(text: "").view(for: block, last: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ProgressView().tint(Palette.inkDim).frame(maxWidth: .infinity).padding(.top, 60)
            }
        }
        .task(id: text) {
            let text = text
            if sent || opening?.plain == true {
                words = try? await ChatReading.aside { LongText.pieces(text, LongText.pagePiece) }
            } else {
                blocks = try? await ChatReading.aside { LongText.split(MarkdownText.parse(text)) }
            }
        }
    }
}

// MARK: - A chat that closed the app

/// Nothing can catch a fault while a message is being drawn: the app is gone. So a chat leaves a mark while it opens. When the
/// app closed under it, it opens the next time in plain words, without pictures, tables or formulas, and says so.
@Observable
final class ChatOpening {
    let key: String
    /// Only the words of each message are drawn.
    private(set) var plain: Bool
    @ObservationIgnored private var marked = false
    @ObservationIgnored private var stay: Task<Void, Never>?

    /// So long after it came up, a chat is taken to have opened.
    private static let settles: Duration = .seconds(8)
    private static var known: [String: ChatOpening] = [:]
    /// The chats that closed this build of the app.
    private static var broke: Set<String> = remembered()

    private init(key: String) {
        self.key = key
        plain = Self.broke.contains(key)
    }

    static func of(_ key: String) -> ChatOpening {
        if let one = known[key] { return one }
        let made = ChatOpening(key: key)
        known[key] = made
        return made
    }

    /// The chat is about to be drawn.
    func begin() {
        #if DEBUG
        // The tap checks stop the app at any moment, so only the one about this asks for it ("-kOpensSafely YES").
        guard UserDefaults.standard.bool(forKey: "kOpensSafely") else { return }
        #endif
        guard !marked else { return }
        marked = true
        // To the disk at once: the app may be gone a moment later.
        try? Data(key.utf8).write(to: Self.mark, options: .atomic)
        stay = Task { [weak self] in
            try? await Task.sleep(for: Self.settles)
            guard !Task.isCancelled else { return }
            self?.settled()
        }
    }

    /// It opened, or the person left it or the app: what closes the app from here on was not this chat opening.
    func settled() {
        stay?.cancel()
        stay = nil
        guard let data = try? Data(contentsOf: Self.mark), data == Data(key.utf8) else { return }
        try? FileManager.default.removeItem(at: Self.mark)
    }

    func left() {
        settled()
        marked = false
    }

    /// "Show as usual". Should it close the app again, it is plain again.
    func showAsUsual() {
        Self.broke.remove(key)
        Self.keep()
        marked = false
        begin()
        plain = false
    }

    // MARK: On this phone

    private static let folder: URL = {
        let folder = URL.applicationSupportDirectory.appending(path: "chat-opening", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    private static var mark: URL { folder.appending(path: "opening") }
    private static var list: URL { folder.appending(path: "plain.json") }
    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    private nonisolated struct Kept: Codable { var build: String; var chats: [String] }

    /// Read once, before the first chat of this launch leaves its own mark. A new build tries every chat again.
    private static func remembered() -> Set<String> {
        let kept = (try? Data(contentsOf: list)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }
        var chats = Set(kept?.build == build ? kept?.chats ?? [] : [])
        if let data = try? Data(contentsOf: mark) {
            chats.insert(String(decoding: data, as: UTF8.self))
            try? FileManager.default.removeItem(at: mark)
            write(chats)
        }
        return chats
    }

    private static func keep() { write(broke) }

    private static func write(_ chats: Set<String>) {
        guard let data = try? JSONEncoder().encode(Kept(build: build, chats: chats.sorted())) else { return }
        try? data.write(to: list, options: .atomic)
    }
}

extension EnvironmentValues {
    /// The chat a message is drawn in, while it is on screen. nil anywhere else.
    @Entry var chatOpening: ChatOpening? = nil
}

private struct OpensSafely: ViewModifier {
    let key: String?
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let opening = key.map(ChatOpening.of)
        // Before anything of it is drawn.
        let _ = opening?.begin()
        content
            .environment(\.chatOpening, opening)
            .onChange(of: phase) { if phase != .active { opening?.settled() } }
            .onDisappear { opening?.left() }
    }
}

extension View {
    /// On the screen of a chat. `key`: which one, nil while it is not made yet.
    func opensSafely(_ key: String?) -> some View { modifier(OpensSafely(key: key)) }
}

/// At the end of a chat shown in plain words: why, and the way back.
struct PlainChatLine: View {
    @Environment(\.chatOpening) private var opening

    var body: some View {
        if let opening, opening.plain {
            VStack(spacing: 0) {
                Text("This chat closed the app last time, so it shows plain text.")
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
                    .multilineTextAlignment(.center)
                Button {
                    Haptics.tap()
                    opening.showAsUsual()
                } label: {
                    Text("Show as usual")
                        .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                        .foregroundStyle(Palette.goldText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("plain-show-usual")
            }
            .frame(maxWidth: .infinity)
        }
    }
}
