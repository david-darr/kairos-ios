#if DEBUG
import Foundation

/// The model a chat's row names, and the title the live-work pill names (`-kDebugView chat.row-model-checks`).
@MainActor
enum ChatRowModelChecks {
    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("model.version", {
                let row = try named(of("ep_claude", "claude-opus"))
                try expect(row.name == "Claude Opus" && row.logo == "claude", "\(row)")
                return "\(row.name), with the Claude logo"
            }),
            ("model.not-said", {
                let row = try named(of("ep_claude", nil))
                try expect(row.name == "Claude subscription" && row.logo == "claude", "\(row)")
                let empty = try named(of("ep_claude", ""))
                try expect(empty == row, "an empty version is not the connection's own")
                return "the connection's name, never a guessed version"
            }),
            ("model.names-not-read", {
                let row = try named(ChatRowModel.of(endpointID: "ep_claude", version: "claude-opus", choices: choices, catalogs: [:], fallback: ChatSettings()))
                try expect(row.name == "Claude subscription", row.name)
                return "no raw id while the names are on their way"
            }),
            ("model.not-listed", {
                let row = try named(of("ep_claude", "claude-next"))
                try expect(row.name == "claude-next", row.name)
                return "a model the list lacks shows as the desktop wrote it"
            }),
            ("model.removed", {
                try expect(of("ep_gone", "claude-opus") == nil, "a removed connection still has a name")
                return "no name, and the star"
            }),
            ("model.none-chosen", {
                try expect(of(nil, nil) == nil, "a name with no default set")
                var saved = ChatSettings()
                saved.modelID = "ep_codex"
                saved.modelName = "Codex"
                saved.versionName = "GPT-6.1 Sol"
                saved.source = "Codex"
                let row = try named(of(nil, nil, saved))
                try expect(row.name == "GPT-6.1 Sol" && row.logo == "openai", "\(row)")
                saved.modelID = "ep_gone"
                try expect(of(nil, nil, saved) == nil, "a default that was removed still shows")
                return "this phone's default, while the desktop still has it"
            }),
            ("list.version", {
                let rows = try KJSON.decode([ChatSessionRowDTO].self, from: """
                [ { "id": "a", "model_endpoint_id": "ep_claude" }, { "id": "b", "model_override": null },
                  { "id": "c", "model_override": "claude-opus" }, { "id": "d", "model_override": "" } ]
                """)
                try expect(rows.map(\.modelOverride) == [.missing, .sent(nil), .sent("claude-opus"), .sent("")], "\(rows.map(\.modelOverride))")
                return "left out, null and named are told apart"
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
                let changed = await waitUntil { row()?.name == "Opus 5.5" && row()?.logo == "claude" }
                chat.apply { $0 = before }
                try expect(changed, "the row still says \(row()?.name ?? "nothing")")
                return "Qwen local, then Opus 5.5"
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
        ])
    }

    private static let choices = (try? KJSON.decode([ModelChoiceDTO].self, from: ChatSamples.modelChoices)) ?? []
    private static let catalogs = ["ep_claude": (try? KJSON.decode([ModelCatalogEntryDTO].self, from: ChatSamples.modelCatalog)) ?? []]

    private static func of(_ endpointID: String?, _ version: String?, _ fallback: ChatSettings = ChatSettings()) -> ChatRowModel? {
        ChatRowModel.of(endpointID: endpointID, version: version, choices: choices, catalogs: catalogs, fallback: fallback)
    }

    private static func named(_ row: ChatRowModel?) throws -> ChatRowModel {
        guard let row else { throw SampleMismatch("no model") }
        return row
    }
}
#endif
