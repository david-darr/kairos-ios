import Foundation

// Making a bot from the phone. Shapes were read from routes/agent_routes.py (configured, defaults, presets, draft),
// services/bot_record.py (create_configured, defaults_view, clean_preset), services/bot_make_draft.py and
// routes/bot_lifecycle_routes.py (templates, which carries the ready-made bots).

/// A starting routine (bot_record.py: clean_routines).
nonisolated struct BotMakeRoutineDTO: Decodable, Hashable, Sendable {
    var name: String?
    var prompt: String?
    /// "daily" or "interval".
    var scheduleKind: String?
    /// "HH:MM".
    var runTime: String?
    var intervalSeconds: Double?
    /// "always" or "notable".
    var reportWhen: String?
    var timeZone: String?
    /// 0 is Monday.
    var weekdays: [Int]?
}

nonisolated struct BotMakeNoteDTO: Decodable, Hashable, Sendable {
    var section: String?
    var text: String?
}

nonisolated struct BotMakeLookDTO: Decodable, Hashable, Sendable {
    var color: String?
    var shape: String?
    var acc: String?
}

/// Something a bot can start from: a saved preset (it has `avatar`), a ready-made bot (it has `look`), or the
/// profile of a draft made from a sentence.
nonisolated struct BotMakeStartDTO: Decodable, Sendable {
    var id: String?
    var name: String?
    var role: String?
    var blurb: String?
    var soul: String?
    var color: String?
    var avatar: JSONValue?
    var look: BotMakeLookDTO?
    var routines: [BotSetLossy<BotMakeRoutineDTO>]?
    var memorySeed: [BotSetLossy<BotMakeNoteDTO>]?
    var category: String?
    var tryAsking: String?
    /// The approval it names for itself. Most name none.
    var approvalMode: String?
}

nonisolated struct BotMakeCategoryDTO: Decodable, Hashable, Sendable {
    var id: String
    var label: String?
}

nonisolated struct BotMakeReadyDTO: Decodable, Sendable {
    var categories: [BotSetLossy<BotMakeCategoryDTO>]?
    var bots: [BotSetLossy<BotMakeStartDTO>]?
}

/// GET /api/bot-lifecycle/templates.
nonisolated struct BotMakeTemplatesDTO: Decodable, Sendable {
    var ready: BotMakeReadyDTO?
}

/// The saved values every new bot starts with. A name, a model and access are never among them.
nonisolated struct BotMakeDefaultsDTO: Decodable, Sendable {
    var role: String?
    var blurb: String?
    var soul: String?
    var color: String?
    var section: String?
    var memoryUpkeep: Bool?
    var keepSignedIn: Bool?
    var memorySeed: [BotSetLossy<BotMakeNoteDTO>]?
    var routines: [BotSetLossy<BotMakeRoutineDTO>]?
    var approvalMode: String?
}

nonisolated struct BotMakeDefaultsViewDTO: Decodable, Sendable {
    var defaults: BotMakeDefaultsDTO?
}

/// POST /api/agents/draft.
nonisolated struct BotMakeSentenceDTO: Decodable, Sendable {
    nonisolated struct Draft: Decodable, Sendable {
        var profile: BotMakeStartDTO?
        var routines: [BotSetLossy<BotMakeRoutineDTO>]?
        var memorySeed: [BotSetLossy<BotMakeNoteDTO>]?
        var approvalMode: String?
    }
    /// "bot" or "team".
    var kind: String?
    var draft: Draft?
}

/// POST /api/agents/configured.
nonisolated struct BotMakeAnswerDTO: Decodable, Sendable {
    var agent: AgentDTO
    var warnings: [BotSetLossy<String>]?
}

/// A connected tool server a bot can be given.
nonisolated struct BotMakeServer: Hashable, Sendable, Identifiable {
    let id: String
    let name: String
}

extension APIClient {
    func botMakeDefaults() async throws -> BotMakeDefaultsViewDTO { try await get("/api/agents/defaults") }

    func botMakePresets() async throws -> [BotSetLossy<BotMakeStartDTO>] { try await get("/api/agents/presets") }

    func botMakeDeletePreset(_ id: String) async throws { try await call("DELETE", "/api/agents/presets/\(id)") }

    func botMakeTemplates() async throws -> BotMakeTemplatesDTO { try await get("/api/bot-lifecycle/templates") }

    func botMakeServers() async throws -> [BotMakeServer] {
        let list: YouSettingsList<YouSettingsIntegrationDTO> = try await get("/api/integrations")
        return BotMakeWire.servers(list.items)
    }

    /// Whether this desktop drafts a bot from a sentence. An empty description is refused before any model is
    /// asked, so this costs nothing: 422 means the feature is on, 404 (or an older desktop's 405) that it is not.
    func botMakeCanDescribe() async -> Bool {
        do {
            try await call("POST", "/api/agents/draft", json: ["description": ""])
            return false
        } catch {
            return BotMakeWire.describes(error)
        }
    }

    /// One model call on the person's own connection. Nothing is made.
    func botMakeSentence(_ description: String) async throws -> BotMakeSentenceDTO {
        try await request("POST", "/api/agents/draft", json: ["description": description], timeout: 170)
    }

    /// One call makes the bot, its notes and its routines, or nothing.
    func botMake(_ body: [String: Any]) async throws -> BotMakeAnswerDTO {
        try await request("POST", "/api/agents/configured", json: body, timeout: 60)
    }
}
