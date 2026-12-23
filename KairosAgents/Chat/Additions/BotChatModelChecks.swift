#if DEBUG
import Foundation

// Checks for the models of a bot that answers in a chat: its own list, a message that waits for one, and "Run again
// with". The whole path against the made-up desktop.
enum BotChatModelChecks {
    private static var desk: ChatsStandIn { .shared }
    private static var store: ChatStore { .shared }
    private static let limit = "Your last message is still waiting for a model. Cancel it to send another."

    /// Quill's chat on a made-up desktop in this state, read afresh.
    private static func garden(_ arrange: String = "") async throws -> ModelChatState {
        desk.reset()
        desk.on = ["chat_archive", "chat_archive_from_chat", "chat_bot", "bot_model_choice"]
        desk.delay = 0
        desk.arrange(arrange)
        ActionNotices.shared.clear()
        await DeskFeatures.shared.refresh(force: true)
        let chat = store.modelChat("c-garden")
        try expect(await waitUntil(25) { !chat.isBusy }, "an earlier reply never ended")
        chat.notice = nil
        chat.fill("")
        await chat.load()
        return chat
    }

    /// Send, and wait for the reply.
    private static func ask(_ chat: ModelChatState, _ words: String) async throws -> TranscriptEntry {
        let before = chat.entries.last?.id
        chat.send(words)
        try expect(await waitUntil(25) { !chat.isBusy && chat.entries.last?.isAssistant == true && chat.entries.last?.id != before }, "no reply came")
        guard let reply = chat.entries.last else { throw CheckFailed("no reply") }
        return reply
    }

    /// Send a message that finds no model free.
    private static func waiting() async throws -> ModelChatState {
        let chat = try await garden("chat-waits-next")
        chat.send("Write the watering plan.")
        try expect(await waitUntil(6) { chat.answerer.hold?.state == "waiting" && !chat.isBusy }, "no waiting card")
        return chat
    }

    static func run() async -> [CheckOutcome] {
        let before = (desk.on, desk.delay)
        let outcomes = await runChecks([
            ("read.names-its-type", {
                let client = APIClient(base: URL(string: "https://desk.example.com")!, token: nil)
                let read = try client.jsonRequest("GET", "/api/chat-bot/chats/x"), write = try client.jsonRequest("POST", "/api/x", json: [:])
                try expect(read.value(forHTTPHeaderField: "Content-Type") == "application/json" && read.httpBody == nil, "a read goes without its type: 403")
                try expect(write.value(forHTTPHeaderField: "Content-Type") == "application/json" && write.httpBody != nil, "a write changed")
                return "application/json on a read"
            }),
            ("off.nothing-shows", {
                let chat = try await garden("models-gone")
                try expect(chat.answerer.bot?.id == "quill" && chat.answerer.choice == nil && chat.answerer.hold == nil, "the bot's list shows")
                let reply = try await ask(chat, "Which herbs like shade?")
                try expect(reply.pick == nil && chat.questionToRunAgain(reply) == nil, "a model line or Run again shows")
                chat.apply { ModelPickerList.pick(SampleBackend.options[1], nil, into: &$0) }
                try expect(await waitUntil { chat.settings.modelID == "ep-codex" }, "the usual picker no longer works")
                try? await Task.sleep(for: .milliseconds(100))
                try expect(chat.settings.modelID == "ep-codex" && chat.notice == nil, chat.notice ?? "it went back")
                return "as before"
            }),
            ("list.only-its-own", {
                let chat = try await garden()
                await BotModels.of("quill").load(fresh: true)
                let keys = chat.answerer.choice?.models?.map(\.key) ?? []
                try expect(keys.count == 4 && keys == BotModels.of("quill").models.map(\.key), "\(keys)")
                guard let opus = chat.answerer.choice?.models?[1] else { throw CheckFailed("no models") }
                try expect(await chat.answerer.pick(opus), "not taken")
                try expect(desk.lastBody["model_endpoint_id"] as? String == "ep-claude" && desk.lastBody["model_override"] as? String == "claude-opus-5-6", "sent \(desk.lastBody)")
                try expect(chat.answerer.choice?.pinnedModel?.shownName == "Opus 5.6", "no tick on Opus")
                try expect(await chat.answerer.pick(nil), "not taken back")
                try expect(desk.lastBody["model_endpoint_id"] is NSNull && chat.answerer.choice?.pinned == nil, "the bot does not pick again")
                return "Opus 5.6, then its own pick"
            }),
            ("list.a-local-one", {
                let chat = try await garden()
                guard let local = chat.answerer.choice?.models?.first(where: { $0.kind == "local" }) else { throw CheckFailed("no local model") }
                try expect(await chat.answerer.pick(local), ActionNotices.shared.now?.text ?? "not taken")
                try expect(desk.lastBody["model_endpoint_id"] as? String == "ep-qwen" && desk.lastBody["model_override"] == nil, "sent \(desk.lastBody)")
                try expect(chat.answerer.choice?.pinned == local.key, "no tick on it")
                return "taken, without a version"
            }),
            ("own-chat.set-and-back", {
                _ = try await garden()
                let chat = store.botChat("quill")
                await chat.load()
                await chat.loadModel()
                try expect(chat.choice?.on == true && chat.choice?.pinned == nil, "Quill does not pick to begin with")
                chat.applyModel { $0.modelID = "ep-codex"; $0.versionID = "gpt-6.1-sol-mini" }
                try expect(await waitUntil { chat.choice?.pinned == "ep-codex|gpt-6.1-sol-mini" }, chat.notice ?? "the tick did not move")
                chat.applyModel { $0 = ChatSettings(approvals: [], followsBot: true) }
                try expect(await waitUntil { chat.choice?.pinned == nil }, chat.notice ?? "it does not pick again")
                return "always one, then a model for each job"
            }),
            ("list.another-is-refused", {
                let chat = try await garden()
                let words = "That model is not on Quill's list. Add it in Access first."
                guard let sol = try KJSON.decode([BotListModelDTO].self, from: Data(#"[{"key":"x","endpoint_id":"ep-codex","model":"gpt-6.1-sol"}]"#.utf8)).first else { throw CheckFailed("no model") }
                try expect(!(await chat.answerer.pick(sol)), "it was taken")
                try expect(ActionNotices.shared.now?.text == words, ActionNotices.shared.now?.text ?? "nothing said why")
                let was = chat.settings
                chat.apply { ModelPickerList.pick(SampleBackend.options[1], SampleBackend.catalogs["ep-codex"]?.first, into: &$0) }
                try expect(chat.settings != was, "nothing was picked")
                try expect(await waitUntil { chat.notice == words }, chat.notice ?? "the usual way says nothing")
                try expect(chat.settings == was, "it kept the refused model")
                return words
            }),
            ("waits.card-and-refusal", {
                let chat = try await waiting()
                try expect(chat.entries.last?.text == "Write the watering plan.", "the message is gone")
                try expect(chat.transcript.last?.isUser == true, "a failed reply is drawn under it")
                try expect(chat.answerer.bar == nil && !chat.answerer.blocks, "a bar shows too, or Send is closed")
                let count = chat.entries.count
                chat.typed("And the pots?")
                chat.sendComposer()
                try expect(await waitUntil { chat.notice == limit }, chat.notice ?? "no sentence")
                try expect(chat.composer.text == "And the pots?", "the words are gone: \(chat.composer.text)")
                try expect(chat.entries.count == count, "it was added anyway")
                chat.fill("")
                let again = ModelChatState(store: store, id: "c-garden")
                await again.load()
                try expect(again.answerer.hold?.state == "waiting", "gone after opening the chat again")
                return limit
            }),
            ("waits.cancel", {
                let chat = try await waiting()
                await chat.answerer.actOnHold("cancel")
                try expect(desk.calls.contains("POST /api/bot-model-holds/hold-1/cancel"), "nothing was sent")
                try expect(chat.answerer.hold == nil, "the card stayed")
                try expect(await waitUntil { chat.entries.last?.text == "You cancelled this." && chat.entries.last?.role == .note }, "no line says so")
                _ = try await ask(chat, "Then the pots.")
                return "gone, and the next message goes"
            }),
            ("waits.ask-kairos", {
                let chat = try await waiting()
                await chat.answerer.actOnHold("ask-kairos")
                try expect(desk.calls.contains("POST /api/chat-bot/chats/c-garden/ask-kairos"), "nothing was sent")
                try expect(chat.answerer.hold == nil, "the card stayed")
                try expect(await waitUntil(25) { !chat.isBusy && chat.entries.last?.isAssistant == true }, "no reply")
                try expect(chat.entries.last?.answeredBy == nil && chat.answerer.bot?.id == "quill", "Kairos did not answer, or Quill left")
                return "Kairos answers this one, Quill stays"
            }),
            ("waits.then-runs", {
                let chat = try await waiting()
                await chat.answerer.actOnHold("use", ["endpoint_id": "ep-codex", "model": "gpt-6.1-sol"])
                try expect(chat.answerer.hold?.title == "Starting with GPT-6.1 Sol", chat.answerer.hold?.title ?? "it does not say it starts")
                try expect(await waitUntil(25) { !chat.isBusy && chat.entries.last?.pick?.name == "GPT-6.1 Sol" }, "no reply by that model")
                try expect(await waitUntil(8) { chat.answerer.hold == nil }, "the card stayed after the job ran")
                return "starts, answers, and the card goes"
            }),
            ("waits.not-mine-any-more", {
                let chat = try await waiting()
                desk.arrange("chat-hold-elsewhere")
                await chat.answerer.actOnHold("retry")
                try expect(ActionNotices.shared.now?.text == "This job is no longer waiting.", ActionNotices.shared.now?.text ?? "nothing said")
                desk.cut("c-garden")
                await chat.answerer.refresh()
                try expect(chat.answerer.hold == nil, "the card stayed")
                return "404 says so"
            }),
            ("waits.guest-sees-no-card", {
                let chat = try await waiting()
                desk.arrange("bot-guest")
                await chat.answerer.refresh()
                try expect(chat.answerer.hold == nil, "someone who may not act on it has the card")
                return "no card"
            }),
            ("again.this-model", {
                let chat = try await garden()
                _ = try await ask(chat, "Which herbs like sun?")
                guard let reply = chat.entries.last else { throw CheckFailed("no reply") }
                try expect(reply.pick != nil && chat.questionToRunAgain(reply)?.text == "Which herbs like sun?", "Run again is not offered")
                try expect(chat.entries.dropLast().allSatisfy { chat.questionToRunAgain($0) == nil }, "offered under an older reply")
                let count = chat.entries.count
                await chat.runAgain(reply, with: "ep-claude|claude-opus-5-6")
                try expect(await waitUntil(25) { !chat.isBusy && chat.entries.last?.pick?.name == "Opus 5.6" }, "no new reply by Opus")
                try expect(SampleBackend.lastModelSend?.modelKey == "ep-claude|claude-opus-5-6" && SampleBackend.lastModelSend?.text == "Which herbs like sun?", "sent \(String(describing: SampleBackend.lastModelSend))")
                try expect(chat.entries.count == count, "\(chat.entries.count) messages, were \(count)")
                _ = try await ask(chat, "And one more?")
                try expect(SampleBackend.lastModelSend?.modelKey == nil, "the next message kept that model")
                return "model_key for that one answer"
            }),
            ("again.refused-keeps-the-reply", {
                let chat = try await garden()
                let reply = try await ask(chat, "How deep is the bed?")
                let models = BotModels.of("quill")
                await models.load(fresh: true)
                try expect(await models.remove(models.models[1]), "not removed")
                let was = chat.entries
                await chat.runAgain(reply, with: "ep-claude|claude-opus-5-6")
                try expect(chat.notice == "That model is not on Quill’s list.", chat.notice ?? "nothing said")
                try expect(chat.entries == was && !chat.isBusy, "the reply is gone")
                desk.arrange("models-lost")
                chat.notice = nil
                await chat.runAgain(reply, with: "ep-qwen|qwen")
                try expect(chat.notice == "Qwen local: Not running." && chat.entries == was, chat.notice ?? "nothing said")
                return "nothing is cut"
            }),
        ])
        desk.reset()
        (desk.on, desk.delay) = before
        ActionNotices.shared.clear()
        await DeskFeatures.shared.refresh(force: true)
        return outcomes
    }
}
#endif
