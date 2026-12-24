import SwiftUI

/// The things a message was sent with (a note, a file, a chat): the desktop's composer writes one "@kind: name" line for each at
/// the end of what was typed. The model reads those lines and they are in the saved text; a person sees chips in their place.
/// The rule is the desktop's own (static/js/chatReferenceText.js).
nonisolated enum ChatReferenceText {
    /// The kinds that have a chip, and what it calls them. A comment on a file has none, on the desktop too.
    static let names = ["file": "File", "note": "Vault note", "chat": "Chat", "agent": "Agent", "skill": "Skill", "tool": "Tool",
                        "automation": "Automation", "document": "Document", "design_comment": "Design", "make_error": "App error",
                        "make_message": "App message", "make_change": "Change"]

    private static func kind(_ reference: JSONValue) -> String { reference["kind"]?.string ?? "" }
    private static func line(_ reference: JSONValue) -> String { "@\(kind(reference)): \(reference["label"]?.string ?? "")" }

    /// What each chip says, in the message's order.
    static func chips(_ references: [JSONValue]) -> [String] {
        references.compactMap { reference in names[kind(reference)].map { "\($0) · \(reference["label"]?.string ?? "")" } }
    }

    /// What is sent: the words, then a line for each.
    static func adding(_ references: [JSONValue], to words: String) -> String {
        [words, references.map(line).joined(separator: "\n")].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The words alone. Only the last lines, one for each reference and in their order, are taken off, never a line of the
    /// person's own. The kind must be the reference's; the name may differ, since things are renamed. `drawn` leaves the line of
    /// one without a chip where it is.
    static func words(_ text: String, _ references: [JSONValue], drawn: Bool = false) -> String {
        guard !references.isEmpty else { return text }
        let whole = references.map(line).joined(separator: "\n")   // a name of several lines
        var words: String
        var lines: [String]
        if text == whole || text.hasSuffix("\n\n" + whole) {
            words = String(text.dropLast(whole.count))
            lines = references.map(line)
        } else {
            let all = text.components(separatedBy: "\n"), from = all.count - references.count
            guard from >= 0, from == 0 || all[from - 1].isEmpty else { return text }
            lines = Array(all[from...])
            guard zip(references, lines).allSatisfy({ $1.hasPrefix("@\(kind($0)): ") }) else { return text }
            words = all[..<from].joined(separator: "\n")
        }
        if words.hasSuffix("\n\n") { words.removeLast(2) } else if words.hasSuffix("\n") { words.removeLast() }
        lines = drawn ? zip(references, lines).filter { names[kind($0.0)] == nil }.map { $0.1 } : []
        return [words, lines.joined(separator: "\n")].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The text ends like a message with a chip. Whether it is one, only the saved message says.
    static func mayName(_ text: String) -> Bool {
        guard let last = text.components(separatedBy: "\n").last, last.hasPrefix("@"), let colon = last.range(of: ": ") else { return false }
        return names[String(last[last.index(after: last.startIndex)..<colon.lowerBound])] != nil
    }
}

extension TranscriptEntry {
    /// The text as it is saved, with its chips' lines.
    nonisolated var wording: String { full ?? text }
    /// What the person typed, without any of those lines.
    nonisolated var typed: String { ChatReferenceText.words(wording, references) }
    /// Copy: the words, or the names where only chips were sent.
    nonisolated var copied: String { text.isEmpty ? wording : text }

    /// The message was sent with these: it shows them as chips and its text without their lines.
    nonisolated mutating func take(_ sent: [JSONValue]) {
        guard !sent.isEmpty else { return }
        references = sent
        let words = ChatReferenceText.words(text, sent, drawn: true)
        guard words != text else { return }
        full = text
        text = words
    }
}

/// The chips under a sent message, in the look of its files. They only say what went along.
struct SentReferences: View {
    let chips: [String]

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                Text(ChatFormat.oneLine(chip))
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .lineLimit(1)
                    .foregroundStyle(Palette.inkDim)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                    .background(Palette.ink.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .frame(maxWidth: 310, alignment: .trailing)
    }
}
