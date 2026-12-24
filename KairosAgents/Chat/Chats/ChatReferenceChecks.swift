#if DEBUG
import Foundation

/// Checks for what a message was sent with. Everything here is made up.
enum ChatReferenceChecks {
    /// As the desktop saves them: a note; a change whose make was renamed since, with a comment on a file; a line the person
    /// typed that looks like one; and a chip alone.
    nonisolated static let messages: [ChatMessageDTO] = (try? KJSON.decode([ChatMessageDTO].self, from: Data(#"""
        [{"role": "user", "content": "Summarise this for the shop window.\n\n@note: Opening hours",
          "references": [{"kind": "note", "id": "Opening hours.md", "session_id": null, "label": "Opening hours"}]},
         {"role": "assistant", "content": "Open every day but Sunday, 9 to 5."},
         {"role": "user", "content": "Make the prices bigger.\n\n@make_change: Price list\n@artifact_comment: tyres.csv, line 3",
          "references": [{"kind": "make_change", "make_id": "0a1b2c", "version": 3, "scope": null, "label": "Price list for spring"},
                         {"kind": "artifact_comment", "url": "/chat-files/t1", "comment": "Too small", "picks": [], "label": "tyres.csv, line 3"}]},
         {"role": "assistant", "content": "The prices are bigger now."},
         {"role": "user", "content": "Tidy these up:\n\n@note: typed by me\n\n@chat: Weekend trip plan",
          "references": [{"kind": "chat", "id": "c-trip", "session_id": null, "label": "Weekend trip plan"}]},
         {"role": "assistant", "content": "Both are tidy."}]
        """#.utf8))) ?? []

    nonisolated static var entries: [TranscriptEntry] { TranscriptParsing.entries(messages, modelName: "") }

    nonisolated private static func reference(_ kind: String, _ label: String) -> JSONValue {
        .object(["kind": .string(kind), "id": .string("x"), "label": .string(label)])
    }

    private static func same(_ got: String, _ want: String) throws { try expect(got == want, "got \(got.debugDescription), want \(want.debugDescription)") }

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("chips.desktops-rule", {
                // The desktop's own cases (scripts/test_chat_reference_text.cjs).
                let note = reference("note", "Active Priorities"), change = reference("make_change", "Launch plan"), app = reference("make_message", "Counter")
                let comment = reference("artifact_comment", "plan.md · line 3"), long = reference("note", "two\nlines")
                func add(_ words: String, _ with: [JSONValue]) -> String { ChatReferenceText.adding(with, to: words) }
                func words(_ text: String, _ with: [JSONValue]) -> String { ChatReferenceText.words(text, with) }
                try same(add("Summarize", [note, change]), "Summarize\n\n@note: Active Priorities\n@make_change: Launch plan")
                try same(add("", [app]), "@make_message: Counter")
                try same(add("Hello", []), "Hello")
                for typed in ["Summarize", "Two\nlines", "A gap\n\nand more", "Mine:\n\n@note: typed by me", ""] {
                    for with in [[note], [note, change], [change, app, note]] { try same(words(add(typed, with), with), typed) }
                }
                try same(words("go on\n\n@make_message: App message", [app]), "go on")
                try same(words("go on\n\n@make_change: Launch plan", [reference("make_change", "Launch plan 2")]), "go on")
                try same(words(add("x", [long]), [long]), "x")
                for (text, with) in [("@note: typed by me", []), ("No lines at all", [note]), ("about\n@note: typed by me", [note]),
                                     ("x\n\n@file: other", [note]), ("@note: a", [note, change])] as [(String, [JSONValue])] {
                    try same(words(text, with), text)
                }
                try same(ChatReferenceText.words(add("fix", [comment, note]), [comment, note], drawn: true), "fix\n\n@artifact_comment: plan.md · line 3")
                try same(words(add("fix", [comment, note]), [comment, note]), "fix")
                return "15 round trips, and nothing of the person's own goes"
            }),
            ("chips.saved-messages", {
                let mine = entries.filter(\.isUser)
                try expect(mine.map(\.text) == ["Summarise this for the shop window.", "Make the prices bigger.\n\n@artifact_comment: tyres.csv, line 3",
                                                "Tidy these up:\n\n@note: typed by me"], "\(mine.map(\.text))")
                try expect(mine.map { ChatReferenceText.chips($0.references) } == [["Vault note · Opening hours"], ["Change · Price list for spring"], ["Chat · Weekend trip plan"]],
                           "\(mine.map { ChatReferenceText.chips($0.references) })")
                try same(mine[1].typed, "Make the prices bigger.")
                var alone = TranscriptEntry(id: "a", role: .user, text: "@skill: tune-up")
                alone.take([reference("skill", "tune-up")])
                try expect(alone.userWords == nil && alone.copied == "@skill: tune-up", "a chip alone: \(alone.text)")
                try same(TranscriptParsing.preview(messages[4]), "Tidy these up: @note: typed by me")
                return "three messages, their chips, and one of a chip alone"
            }),
            ("chips.sent-back-as-they-came", {
                let body = APIClient.chatStartBody(sessionId: "s", message: "m", references: messages[2].references ?? [], attachmentIds: [], requestId: "r", approvalId: nil, origin: "typed")
                let text = String(data: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]), encoding: .utf8) ?? ""
                try expect(text.contains(#"{"kind":"make_change","label":"Price list for spring","make_id":"0a1b2c","scope":null,"version":3}"#), text)
                try expect(text.contains(#""picks":[],"url":"/chat-files/t1""#), text)
                return "whole numbers, nothings and lists too"
            }),
            ("chips.one-message-while-it-runs", {
                let store = ChatStore.shared, chat = store.modelChat("c-chips")
                await chat.load()
                let prompt = messages[4].content ?? ""
                chat.debugDropLast()
                defer { store.debugSetRun("c-chips", nil) }
                store.debugSetRun("c-chips", RunState(turnID: "check-chips", prompt: prompt, text: "On it"))
                let shown = chat.transcript.filter(\.isUser)
                try expect(shown.count == 3, "\(shown.map(\.text))")
                return "the running message is the saved one"
            }),
            ("chips.edit-and-retry-keep-them", {
                let chat = ChatStore.shared.modelChat("c-chips")
                await chat.load()
                let last = chat.entries.last { $0.isUser }
                guard let last else { throw ChatFailure("no message") }
                chat.beginEdit(last.typed)
                try same(chat.composer.text, "Tidy these up:\n\n@note: typed by me")
                try expect(await chat.edit(last, to: "Tidy them"), chat.notice ?? "not edited")
                try expect(await waitUntil { SampleBackend.lastModelSend?.text == "Tidy them\n\n@chat: Weekend trip plan" }, SampleBackend.lastModelSend?.text ?? "nothing sent")
                try expect(SampleBackend.lastModelSend?.references == last.references, "the chip did not go along")
                try expect(chat.transcript.last { $0.isUser }?.text == "Tidy them", "the lines show")
                chat.stop()
                try expect(await waitUntil(6) { !chat.isBusy }, "still busy")
                SampleBackend.lastModelSend = nil
                chat.retryLast()
                try expect(await waitUntil { SampleBackend.lastModelSend != nil }, "Retry sent nothing")
                try same(SampleBackend.lastModelSend?.text ?? "", "Tidy them\n\n@chat: Weekend trip plan")
                try expect(SampleBackend.lastModelSend?.references == last.references, "Retry lost the chip")
                chat.stop()
                try expect(await waitUntil(6) { !chat.isBusy }, "still busy")
                return "the words in the box, the chip with the message"
            }),
            ("chips.asked-on-the-desktop", {
                let store = ChatStore.shared, chat = store.modelChat("c-chips")
                await chat.load()
                chat.screenChanged(open: true, visible: true)
                defer { chat.screenChanged(open: false, visible: false) }
                try await store.debugAskElsewhere("c-chips", "And this\n\n@file: hours.pdf", [reference("file", "hours.pdf")])
                try expect(await waitUntil(8) { chat.entries.last { $0.isUser }?.text == "And this" }, "\(chat.transcript.last { $0.isUser }?.text ?? "")")
                try expect(chat.transcript.filter { $0.wording == "And this\n\n@file: hours.pdf" }.count == 1, "it shows twice")
                chat.stop()
                return "its chip is there while the reply runs"
            }),
        ])
    }
}
#endif
