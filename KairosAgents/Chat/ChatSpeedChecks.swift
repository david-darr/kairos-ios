#if DEBUG
import SwiftUI
import UIKit

/// Checks that opening a long chat and a reply that streams do no work twice. What they cost in milliseconds is for
/// Shell/SpeedBench.swift: a Mac's speed is not a check. Everything here is made up.
enum ChatSpeedChecks {
    /// One of everything a reply can hold, with what makes a blank line special: a table and a note go on after one,
    /// a formula ends at one, and a block of code keeps it.
    private static let reply = """
        ## Plan für März ☀️

        It costs $5, or $6 with tax.
        See `$HOME`.

        | Shop | Tune-up |
        |---|---|
        | Corner Cycles | $65 |

        | Ride Lab | $58 |

        > [!NOTE] Closed

        > on Sunday
        > and Monday

        - [x] Measure the chain
          - Oil it

        1. First

        ```swift
        let a = 1

        # not a heading
        ```

        So $x^2$ and
        $$
        a = b

        \\[ y = 1
        + 2 \\]

        ```math
        \\frac{1}{2}
        ```
        ---
        *The* end 👩‍🔧 of $n
        """

    /// What replies are made of, put together in any order: marks left open, lists and tables cut by a blank line, a link
    /// explained further down.
    private static let pieces = ["Word ", "two words, ", "\n", "\n", "\n\n", "\n\n", " \n", "\t\n", "| a | b |\n", "|---|---|\n", "| $x$ | c |\n",
                                 "```\n", "\n```swift\n", "\n```math\n", "\n```\n", "let a = 1\n", "$$", "\n$$\n", "$x^2$ ", "\\[", "\\]\n", "a = b\n", "% ",
                                 "> said\n", "> [!NOTE] so\n", "> $$\n", "- item\n", "  - [ ] deeper\n", "- [x] ", "1. one\n", "## Head\n", "---\n", "`$", "`",
                                 "**", "[shop][1] ", "\n[1]: https://example.com\n", "é", "👩‍🔧", "\r\n"]

    /// Opens a conversation three times and expects that nothing of its screen is kept once it is closed.
    static func closes(_ what: String, rows: Bool = true, _ screen: () -> AnyView) async throws {
        let scene = try require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "no scene")
        // One of an earlier check may still be closing: counted from there, it would hide what opens and what stays.
        // Only on this branch, without the repair: what earlier checks left stays, so each kind is counted from there.
        try? await Task.sleep(for: .seconds(4))
        let before = ChatRowCount.places
        for _ in 1...3 {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .normal - 1
            window.rootViewController = UIHostingController(rootView: screen())
            window.isHidden = false
            let opened = await waitUntil(8) { ChatRowCount.places > before && (!rows || ChatRowCount.alive > 0) }
            let seen = "\(ChatRowCount.places) screens, \(ChatRowCount.alive) rows"
            try? await Task.sleep(for: .milliseconds(800))
            window.isHidden = true
            window.rootViewController = nil
            try expect(opened, "\(what) was not drawn: \(seen)")
        }
        try expect(await waitUntil(8) { ChatRowCount.places <= before }, "\(ChatRowCount.places - before) screens of \(what) stayed after 3 were closed")
    }

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("arriving.reads-as-the-whole", {
                var count = 0
                // A letter at a time, then in pieces that end in the middle of lines and marks.
                for step in [1, 7, 23] {
                    var text = ""
                    for (at, letter) in reply.enumerated() {
                        text.append(letter)
                        guard at % step == 0 || text.count == reply.count else { continue }
                        let grown = ReplyCache.parse(text, arriving: true), whole = MarkdownText.parse(text, arriving: true)
                        try expect(grown == whole, "after “\(text.suffix(20))”: \(grown.suffix(2)), not \(whole.suffix(2))")
                        count += 1
                    }
                }
                try expect(ReplyCache.parse(reply) == MarkdownText.parse(reply), "the finished reply")
                return "\(count) states of one reply"
            }),
            ("arriving.any-order", {
                var seed: UInt64 = 7, count = 0
                for reply in 1...150 {
                    var text = ""
                    for _ in 1...40 {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        text += pieces[Int((seed >> 33) % UInt64(pieces.count))]
                        let grown = ReplyCache.parse(text, arriving: true), whole = MarkdownText.parse(text, arriving: true)
                        try expect(grown == whole, "reply \(reply), after \(text.suffix(60).debugDescription): \(grown.suffix(2)), not \(whole.suffix(2))")
                        count += 1
                    }
                }
                return "\(count) states of 150 replies"
            }),
            ("arriving.two-at-once", {
                var one = "", two = ""
                for part in 1...40 {
                    one += "The first says \(part).\n\n"
                    two += "The second says \(part).\n\n- so\n"
                    try expect(ReplyCache.parse(one, arriving: true) == MarkdownText.parse(one, arriving: true), "the first at \(part)")
                    try expect(ReplyCache.parse(two, arriving: true) == MarkdownText.parse(two, arriving: true), "the second at \(part)")
                }
                // Cut back at a tool call: what was settled is not there any more.
                let cut = String(one.prefix(60))
                try expect(ReplyCache.parse(cut, arriving: true) == MarkdownText.parse(cut, arriving: true), "after a cut")
                return "each reads as its own"
            }),
            ("arriving.costs-its-end-only", {
                var text = "", whole = 0
                let before = ReplyCache.arrivingRead
                for part in 1...300 {
                    text += part % 6 == 0 ? "It ends here.\n\n" : "The shop could open late on Sunday. "
                    whole += text.utf8.count
                    _ = ReplyCache.parse(text, arriving: true)
                }
                let read = ReplyCache.arrivingRead - before
                try expect(read * 20 < whole, "read \(read) bytes of \(whole)")
                return "read \(read / 1000) KB; whole each time is \(whole / 1000) KB"
            }),
            ("reply.draws-its-own-row", {
                let store = ChatStore.shared
                let scene = try require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "no scene")
                let window = UIWindow(windowScene: scene)
                window.windowLevel = .normal - 1
                window.rootViewController = UIHostingController(rootView: ModelChatView(chatID: "c-long").environment(AppRouter()).environment(ChromeState()))
                window.isHidden = false
                defer { window.isHidden = true; window.rootViewController = nil; store.debugSetRun("c-long", nil) }
                let chat = store.modelChat("c-long")
                try expect(await waitUntil(8) { chat.phase == .loaded && ChatRowCount.drawn >= chat.entries.count }, "the chat was not drawn")
                var run = RunState(turnID: "check-rows", prompt: "And on Sunday?", text: "It")
                store.debugSetRun("c-long", run)
                try? await Task.sleep(for: .milliseconds(600))
                let start = ChatRowCount.drawn, screens = ChatRowCount.screens
                for part in 1...20 {
                    run.text += " word \(part)"
                    store.debugSetRun("c-long", run)
                    try? await Task.sleep(for: .milliseconds(50))
                }
                let drawn = ChatRowCount.drawn - start
                try expect(drawn >= 5 && drawn <= 40, "\(drawn) rows drawn for 20 words, with \(chat.entries.count) messages above")
                let around = ChatRowCount.screens - screens
                try expect(around <= 3, "the bars and the box were drawn \(around) times for 20 words")
                // What the bars and the box say about the turn still reaches them while it runs.
                let news: [(String, (inout RunState) -> Void)] = [
                    ("a stop", { $0.stopping = true }), ("a step", { $0.steps = [StepLine(id: "s1", text: "Read the opening hours", done: false)] }),
                    ("what the model says it does", { $0.providerDetail = "Looking it up" })]
                for (what, change) in news {
                    let seen = ChatRowCount.screens
                    change(&run)
                    store.debugSetRun("c-long", run)
                    try expect(await waitUntil { ChatRowCount.screens > seen }, "\(what) did not reach the bars")
                }
                // The end of the reply is news to every row: each may be edited or tried again now.
                let told = ChatRowCount.drawn
                run.status = .done
                store.debugSetRun("c-long", run)
                try expect(await waitUntil { ChatRowCount.drawn - told >= chat.entries.count }, "the rows did not hear of the end")
                return "\(drawn) rows drawn for 20 words, the screen around them \(around)"
            }),
            ("reply.draws-its-own-row-bot", {
                let store = ChatStore.shared
                // What a row keeps must not keep the screen: the rows of the chat before went when it closed.
                try expect(await waitUntil(8) { ChatRowCount.alive == 0 }, "\(ChatRowCount.alive) rows stayed after a chat closed")
                let scene = try require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "no scene")
                let window = UIWindow(windowScene: scene)
                window.windowLevel = .normal - 1
                window.rootViewController = UIHostingController(rootView: BotChatView(botID: "quill").environment(AppRouter()).environment(ChromeState()))
                window.isHidden = false
                let chat = store.botChat("quill")
                defer { window.isHidden = true; window.rootViewController = nil; if let id = chat.threadID { store.debugSetRun(id, nil) } }
                try expect(await waitUntil(8) { chat.phase == .loaded && !chat.transcript.isEmpty && ChatRowCount.alive > 0 }, "the chat was not drawn")
                let id = try require(chat.threadID, "no conversation"), above = chat.transcript.count
                var run = RunState(turnID: "check-bot-rows", prompt: "And on Sunday?", text: "It")
                store.debugSetRun(id, run)
                try? await Task.sleep(for: .milliseconds(600))
                let start = ChatRowCount.drawn
                for part in 1...20 {
                    run.text += " word \(part)"
                    store.debugSetRun(id, run)
                    try? await Task.sleep(for: .milliseconds(50))
                }
                let drawn = ChatRowCount.drawn - start
                try expect(drawn >= 5 && drawn <= 25, "\(drawn) rows drawn for 20 words, with \(above) messages above")
                store.debugSetRun(id, nil)
                window.isHidden = true
                window.rootViewController = nil
                try expect(await waitUntil(8) { ChatRowCount.alive == 0 }, "\(ChatRowCount.alive) rows stayed after the bot's chat closed")
                return "\(drawn) rows drawn for 20 words, \(above) messages above, none kept after"
            }),
            ("closed.nothing-stays", {
                let screens: [(String, () -> AnyView)] = [("a chat", { AnyView(ModelChatView(chatID: "c-long")) }), ("a bot's chat", { AnyView(BotChatView(botID: "quill")) })]
                var wrong: [String] = []
                for (what, screen) in screens {
                    do { try await closes(what) { AnyView(screen().environment(AppRouter()).environment(ChromeState())) } } catch { wrong.append("\(error)") }
                }
                try expect(wrong.isEmpty, wrong.joined(separator: "; "))
                return "a chat and a bot's chat, each opened three times"
            }),
            ("turn.changes-with-all-but-words", {
                let chat = ChatStore.shared.modelChat("c-long"), store = ChatStore.shared
                defer { store.debugSetRun("c-long", nil) }
                var run = RunState(turnID: "check-turn", title: "Hours", text: "It")
                store.debugSetRun("c-long", run)
                let start = chat.turn
                run.text += " could open late"
                run.revision += 1
                store.debugSetRun("c-long", run)
                try expect(chat.turn == start && chat.run?.text == "It could open late", "a word changed the turn")
                let changes: [(String, (inout RunState) -> Void)] = [
                    ("title", { $0.title = "Sunday" }), ("steps", { $0.steps = [StepLine(id: "s1", text: "Read", done: false)] }),
                    ("a step done", { $0.steps[0].done = true }), ("stopping", { $0.stopping = true }), ("detail", { $0.providerDetail = "Looking" }),
                    ("provider", { $0.provider = "Sonnet" }), ("first narration", { $0.notes = "Let me check" }), ("error", { $0.error = "The line dropped." }),
                    ("status", { $0.status = .failed }), ("the turn", { $0.turnID = "check-turn-2" })]
                for (what, change) in changes {
                    let before = chat.turn
                    change(&run)
                    store.debugSetRun("c-long", run)
                    try expect(chat.turn != before, "\(what) did not change the turn")
                }
                try expect(!chat.isBusy, "still busy after the end")
                return "\(changes.count) changes seen, words not"
            }),
            ("chat.read-beside-the-screen", {
                let client = APIClient(base: try require(URL(string: "https://desk.example.com"), "no address"), token: nil, protocols: [LongChatDesk.self])
                let before = ChatReading.reads.withLock { $0 }
                let read = try await client.chatSession("long")
                let entries = try await TranscriptParsing.readEntries(read.messages ?? [], modelName: "Sonnet")
                let beside = ChatReading.reads.withLock { $0 } - before
                try expect(beside == 2, "\(beside) of 2 readings were beside the main thread")
                try expect(entries == TranscriptParsing.entries(read.messages ?? [], modelName: "Sonnet"), "read differently")
                try expect(entries.count == 400 && entries.last?.files.first?.name == "plan.pdf" && entries.last?.index == 399, "\(entries.count) messages")
                do {
                    _ = try await client.chatSession("broken")
                    throw CheckFailed("a broken answer was read")
                } catch let error as APIError {
                    guard case .unreadable = error else { throw CheckFailed("\(error)") }
                }
                return "400 messages; a broken answer still says so"
            }),
            ("chat.opens-without-a-voice", {
                // The footer under each reply asks whether that reply is being read aloud. Only reading aloud makes a voice.
                try expect(ReadAloud.shared.speaking == nil && !ReadAloud.shared.hasVoice, "a voice was made with nothing read")
                return "no voice after a long chat was drawn"
            }),
        ])
    }

    private static func require<T>(_ value: T?, _ why: String) throws -> T {
        guard let value else { throw CheckFailed(why) }
        return value
    }
}

/// A made-up desktop with one long chat.
nonisolated private final class LongChatDesk: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else { return }
        let messages = (0..<400).map { n -> [String: Any] in
            n % 2 == 0 ? ["role": "user", "content": "What is step \(n)?"]
                : ["role": "assistant", "content": "Step \(n) is **short**.\n\n[plan.pdf](/generated-files/plan.pdf)"]
        }
        let chat = try? JSONSerialization.data(withJSONObject: ["id": "long", "title": "A long chat", "messages": messages] as [String: Any])
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: url.lastPathComponent == "broken" ? Data("{".utf8) : chat ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
