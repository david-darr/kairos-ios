#if DEBUG
import Foundation

/// The model a chat's row names, and the title the live-work pill names (`-kDebugView chat.row-model-checks`).
@MainActor
enum ChatRowModelChecks {
    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("model.logo", {
                let row = try named(of("ep_claude"))
                try expect(row.logo == "claude" && row.name == "Claude subscription", "\(row)")
                let codex = try named(of("ep_codex"))
                try expect(codex.logo == "openai", "\(codex)")
                return "each connection's own logo, and its name for VoiceOver"
            }),
            ("model.no-logo", {
                let row = try named(of("ep_local"))
                try expect(row.logo == nil && row.name == "This PC", "\(row)")
                return "a model with no logo keeps the star"
            }),
            ("model.removed", {
                try expect(of("ep_gone") == nil, "a removed connection still has a name")
                return "the star, and nothing read out"
            }),
            ("model.none-chosen", {
                try expect(of(nil) == nil, "a logo with no default set")
                var saved = ChatSettings()
                saved.modelID = "ep_codex"
                saved.modelName = "Codex"
                saved.source = "Codex"
                try expect(try named(of(nil, saved)).logo == "openai", "the default's logo")
                saved.modelID = "ep_gone"
                try expect(of(nil, saved) == nil, "a default that was removed still shows")
                return "this phone's default, while the desktop still has it"
            }),
            ("row.follows-change", {
                let store = ChatStore.shared
                await store.refreshHome()
                func row() -> ChatRowModel? { store.conversations.first { $0.id == "c-trip" }?.model }
                try expect(row()?.name == "Qwen local" && row()?.logo == "qwen", "starts as \(String(describing: row()))")
                let chat = store.modelChat("c-trip")
                await chat.load()
                let before = chat.settings
                chat.apply { $0 = SampleBackend.settings }
                let changed = await waitUntil { row()?.name == "Claude" && row()?.logo == "claude" }
                chat.apply { $0 = before }
                try expect(changed, "the row still says \(row()?.name ?? "nothing")")
                return "Qwen, then Claude"
            }),
            ("pill.current-title", {
                let store = ChatStore.shared
                await store.refreshHome()
                let run = RunState(turnID: "check", title: "New Chat")
                try expect(store.currentTitle("c-trip", run) == "Weekend trip plan", store.currentTitle("c-trip", run))
                try expect(store.currentTitle("check-unlisted", run) == "New Chat", "a chat not listed yet")
                try expect(store.currentTitle("check-unlisted", RunState(turnID: "check")) == "A chat", "no title at all")
                return "the row's title, not the one the turn began under"
            }),
            ("pill.chat", {
                let store = ChatStore.shared
                await store.refreshHome()
                let old = Date().addingTimeInterval(-90)
                try store.debugWork(for: ["c-trip": RunState(turnID: "1", title: "New Chat", startedAt: old),
                                          "c-inbox": RunState(turnID: "2", title: "Inbox", startedAt: Date()),
                                          "c-zip": RunState(turnID: "3", title: "Done", status: .done, startedAt: .distantPast)]) { work in
                    guard let work else { throw SampleMismatch("no pill") }
                    try expect(work.chatID == "c-trip" && work.place == .chat, "opens \(work)")
                    try expect(work.text == "Working on Weekend trip plan", work.text)
                    try expect(work.botID == nil && work.model?.logo == "qwen", "shows \(work)")
                    try expect(work.others == 1, "\(work.others) others")
                }
                return "the longest running chat, its title and logo, and one more"
            }),
            ("pill.bot", {
                let store = ChatStore.shared
                try store.debugWork(for: ["t-second": RunState(turnID: "1", title: "Research", startedAt: Date())], owners: ["t-second": "scout"]) { work in
                    guard let work else { throw SampleMismatch("no pill") }
                    try expect(work.botID == "scout" && work.chatID == "t-second" && work.place == .bot("scout"), "\(work)")
                    try expect(work.text == "Scout is working" && work.others == 0, "\(work)")
                }
                store.botChat("scout").show(thread: "t-second")
                let asked = await waitUntil { SampleBackend.lastAskedThread == "t-second" }
                try expect(asked, "asked for \(SampleBackend.lastAskedThread ?? "no conversation")")
                return "the bot's face, and that very conversation"
            }),
            ("pill.places", {
                let store = ChatStore.shared
                await store.refreshHome()
                let listed = await store.place(of: "c-trip")
                try expect(listed == .chat, "a listed chat is \(listed)")
                let bot = await store.place(of: "t-atlas")
                try expect(bot == .bot("atlas"), "a bot's own is \(bot)")
                let never = await store.place(of: "c-never")
                try expect(never == .gone, "one the desktop does not have is \(never)")
                store.debugDeleted("check-deleted")
                let deleted = await store.place(of: "check-deleted")
                try expect(deleted == .gone, "a deleted one is \(deleted)")
                return "chat, bot, not there, deleted"
            }),
        ])
    }

    private static let choices = (try? KJSON.decode([ModelChoiceDTO].self, from: ChatSamples.modelChoices)) ?? []

    private static func of(_ endpointID: String?, _ fallback: ChatSettings = ChatSettings()) -> ChatRowModel? {
        ChatRowModel.of(endpointID: endpointID, choices: choices, fallback: fallback)
    }

    private static func named(_ row: ChatRowModel?) throws -> ChatRowModel {
        guard let row else { throw SampleMismatch("no model") }
        return row
    }
}
#endif
