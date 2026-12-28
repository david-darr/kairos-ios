import SwiftUI

// The quiet lines about work that went on in the background of a chat: "Background command finished: Export the prices".
// A command that finished is news for a moment: after five seconds in view it goes, and its space with it, several together.
// Everything else stays where it happened: a command that failed or was stopped, and helpers, agents and planned work.
// A chat opened again shows no finished commands. The same rule as the desktop's (static/js/finishedLines.js).

nonisolated struct BackgroundNote: Identifiable, Hashable, Sendable {
    var id: String
    var text: String
    var at: Date
    /// A command that finished well: the line goes again.
    var passes: Bool

    /// The desktop's records (core/chat_tasks.py: notes), in its own words (static/js/backgroundTasks.js).
    static func read(_ notes: [JSONValue]?) -> [BackgroundNote] {
        (notes ?? []).compactMap { note in
            guard let id = note["id"]?.string, let at = note["at"]?.double, let status = note["status"]?.string,
                  let label = note["label"]?.string, !label.isEmpty else { return nil }
            let verb = status == "done" ? "finished" : status == "failed" ? "failed" : "stopped", kind = note["kind"]?.string ?? ""
            let name = ["subagent": "subagent", "command": "command", "helper": "helper", "computer": "computer",
                        "app_server": "app server", "scheduled": "scheduled"][kind] ?? "task"
            return BackgroundNote(id: "\(id):\(Int(at.rounded()))", text: kind == "agent" ? "\(label) \(verb)" : "Background \(name) \(verb): \(label)",
                                  at: Date(timeIntervalSince1970: at), passes: kind == "command" && status == "done")
        }
    }

    /// The lines that stay, each after the last message from before it.
    static func place(_ notes: [BackgroundNote], in entries: [TranscriptEntry]) -> [TranscriptEntry] {
        guard !notes.isEmpty else { return entries }
        var result = entries
        for note in notes.sorted(by: { $0.at < $1.at }) {
            let entry = TranscriptEntry(id: "background-" + note.id, role: .note, text: note.text, time: note.at)
            let after = result.lastIndex { ($0.time ?? .distantFuture) <= note.at }
            // Older than everything here, or nothing here has a time: at the start, or at the end.
            let start = result.contains { $0.time != nil } ? 0 : result.count
            result.insert(entry, at: after.map { $0 + 1 } ?? start)
        }
        return result
    }
}

/// What one chat knows of its background lines.
nonisolated struct BackgroundNews: Sendable {
    private(set) var passing: [BackgroundNote] = []
    private(set) var staying: [BackgroundNote] = []
    /// Everything the desktop has listed since the chat was opened. nil: nothing yet, and the first list is no news.
    private var known: Set<String>?

    /// A list from the desktop. `open`: the chat is on screen.
    mutating func take(_ notes: [BackgroundNote], open: Bool) {
        staying = notes.filter { !$0.passes }
        if open, let known { passing += notes.filter { $0.passes && !known.contains($0.id) } }
        known = (known ?? []).union(notes.map(\.id))
    }

    mutating func pass() { passing = [] }

    /// The chat was left: what finishes from now on is not told when it opens again.
    mutating func close() {
        passing = []
        known = nil
    }
}

/// The lines that finished, at the end of the chat. The five seconds run only while they can be seen.
struct BackgroundPassing: View {
    let notes: [BackgroundNote]
    let seen: Bool
    let pass: () -> Void
    @State private var inView = false
    @State private var first: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let stay = 5.0

    private struct Watch: Equatable { var ids: [String], seen: Bool }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(notes) { note in
                Text(note.text)
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .onScrollVisibilityChange(threshold: 0.6) { inView = $0 }
        .task(id: Watch(ids: notes.map(\.id), seen: seen && inView)) {
            guard seen, inView else { return }
            // A later one is waited for, but not for ever: ten seconds after the first at most.
            let begun = first ?? Date()
            first = begun
            try? await Task.sleep(for: .seconds(min(Self.stay, max(0.5, Self.stay * 2 + begun.timeIntervalSinceNow))))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { pass() }
        }
        .onChange(of: notes.last?.id, initial: true) {
            if let text = notes.last?.text { AccessibilityNotification.Announcement(text).post() }
        }
    }
}

nonisolated enum BackgroundLinesCheck {
    static let checks: [DecodeCheck] = [
        DecodeCheck("chat.background-lines") {
            func notes(_ rows: String) throws -> [BackgroundNote] { BackgroundNote.read(try KJSON.decode([JSONValue].self, from: "[\(rows)]")) }
            let old = #"{"id":"command:1","kind":"command","label":"Export the prices","status":"done","at":100.2}"#
            let done = #"{"id":"command:2","kind":"command","label":"Sort the pictures","status":"done","at":200}"#
            let agent = #"{"id":"agent:5","kind":"agent","label":"The planner","status":"done","at":310}"#
            let bad = #"{"id":"command:3","kind":"command","label":"Build","status":"failed","at":150}"#
            let ended = #"{"id":"odd:4","kind":"odd","label":"Sync","status":"stopped","at":400}"#
            let all = try notes([old, done, bad, ended, agent, #"{"id":"broken"}"#].joined(separator: ","))
            func same<T: Equatable>(_ a: T, _ b: T, _ what: String) throws { guard a == b else { throw SampleMismatch("\(what): \(a)") } }
            try same(all.map(\.text), ["Background command finished: Export the prices", "Background command finished: Sort the pictures", "Background command failed: Build", "Background task stopped: Sync", "The planner finished"], "words")
            var news = BackgroundNews()
            news.take(try notes(old), open: true)
            try same(news.passing.count, 0, "an old one showed when the chat opened")
            news.take(all, open: true)
            try same(news.passing.map(\.text), ["Background command finished: Sort the pictures"], "news")
            try same(news.staying.count, 3, "failed, stopped and agents stay")
            news.take(all, open: true)
            try same(news.passing.count, 1, "told twice")
            news.pass(); news.take(all, open: true)
            try same([news.passing.count, news.staying.count], [0, 3], "after five seconds")
            news.close(); news.take(all, open: true)
            try same([news.passing.count, news.staying.count], [0, 3], "opened again")
            let talk = [("a", 90.0), ("b", 160), ("c", 300)].map { TranscriptEntry(id: $0.0, role: .assistant, text: "", time: Date(timeIntervalSince1970: $0.1)) }
            try same(BackgroundNote.place(news.staying, in: talk).map(\.id), ["a", "background-command:3:150", "b", "c", "background-agent:5:310", "background-odd:4:400"], "places")
            return "5 lines, news once, 3 stay in their place"
        },
    ]
}
