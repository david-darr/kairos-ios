import Foundation

// The desktop routes behind the rest of You > Settings while paired, as the phone reads them. Read from the
// desktop's own code (Kairos dev, routes/ and core/):
//
// - GET /api/integrations (core/integrations.py: _masked): id, kind, name, enabled, the MCP status and sign-in flag,
//   and only the host of an address. The local command, its args, user names and header names are never read.
//   POST /api/integrations/{id}/sync {"ok", "count"}, DELETE /api/integrations/{id} {"ok"}.
// - GET /api/integrations/catalog (core/integrations.py: mcp_catalog): name, description, transport, auth, added.
// - GET /api/google/status (core/google_workspace.py: status, _public): the accounts. DELETE
//   /api/google/accounts/{id} answers the whole status again.
// - GET, PUT and DELETE /api/image-provider, POST /api/image-provider/test (routes/image_routes.py, admin). The key is
//   never returned; PUT with only {"daily_limit"} changes the limit and keeps the key.
// - GET /api/settings: only vault_dir, and only its last folder is kept. POST /api/vault/sync
//   (core/vault_sync.py: imported, updated, removed).
// - GET and PUT /api/phone (core/phone_connection.py: public): PUT is a patch of the fields sent. GET
//   /api/phone/outbound {"calls", "blocked"}, POST /api/phone/blocked {"number", "blocked"}.
// - GET /api/system/diagnostics, /api/system/logs/files and /api/system/logs (admin; core/logs.py).
// - GET /api/runs (routes/run_routes.py).
// - GET /api/sandbox/changes and /{id}, POST /{id}/apply, DELETE /{id} (admin; core/sandbox_changes.py).
// - GET /api/file-checkpoints and /{id}, POST /{id}/restore {"files": [{"root", "path"}]} (core/file_checkpoints.py).
// - GET /api/hooks {"hooks", "paused", "events"}, PATCH /api/hooks/{id} {"enabled"}, POST /{id}/test, DELETE /{id},
//   POST /api/hooks/pause {"paused"} (services/hook_service.py). A hook's config (its address, command or note) is
//   never read.
// - GET /api/skills, /api/addons, /api/system/tabs, /api/store/catalog?cache_only=true. POST
//   /api/system/custom-tabs/{slug}/enabled {"enabled": false} and POST /api/addons/{id} {"action": "disable"} (admin).
//
// Refused to a phone token by the desktop (core/phone_devices.py DESKTOP_ONLY), so never asked: /api/auth/* (users,
// passwords, two-step), /api/remote*, /api/system/backup* and /api/system/wipe*.
//
// Lists are decoded item by item: one item of an unexpected shape is left out and counted, never the list.

/// A change stopped before anything was sent to the desktop.
nonisolated struct YouSettingsNotSent: Error, Sendable {
    let plain: String
}

/// A coding key made from any name. Names are the camelCase form, since the decoder converts snake_case.
nonisolated struct YouSettingsKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ name: String) { stringValue = name }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

nonisolated enum YouSettingsDecode {
    /// A list under `name`, read item by item.
    static func list<Item: Decodable>(_ keyed: KeyedDecodingContainer<YouSettingsKey>, _ name: String,
                                      as type: Item.Type) -> (items: [Item], skipped: Int) {
        let key = YouSettingsKey(name)
        guard keyed.contains(key), (try? keyed.decodeNil(forKey: key)) == false,
              var list = try? keyed.nestedUnkeyedContainer(forKey: key) else { return ([], 0) }
        return items(&list, as: type)
    }

    static func items<Item: Decodable>(_ list: inout UnkeyedDecodingContainer, as type: Item.Type) -> (items: [Item], skipped: Int) {
        var items: [Item] = []
        var skipped = 0
        while !list.isAtEnd {
            if let item = try? list.decode(Item.self) {
                items.append(item)
            } else if (try? list.decode(JSONValue.self)) != nil {
                skipped += 1
            } else {
                break
            }
        }
        return (items, skipped)
    }

    static func value(_ keyed: KeyedDecodingContainer<YouSettingsKey>, _ name: String) -> JSONValue? {
        try? keyed.decodeIfPresent(JSONValue.self, forKey: YouSettingsKey(name))
    }
}

/// A top-level JSON list, read item by item.
nonisolated struct YouSettingsList<Item: Decodable & Sendable>: Decodable, Sendable {
    var items: [Item] = []
    var skipped = 0

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        let read = YouSettingsDecode.items(&list, as: Item.self)
        items = read.items
        skipped = read.skipped
    }
}

// MARK: - Integrations

/// One integration (core/integrations.py: _masked). The command, args, user name and saved key are never read.
nonisolated struct YouSettingsIntegrationDTO: Decodable, Sendable {
    var id: String
    var kind: JSONValue?
    var name: JSONValue?
    var enabled: JSONValue?
    var mcpType: JSONValue?
    /// An address as the desktop keeps it. Only its host is ever kept on the phone.
    var url: JSONValue?
    var baseUrl: JSONValue?
    var lastSyncedCount: JSONValue?
    /// {"state": "ok" | "error" | "signed_out" | ..., "tools": n}.
    var status: JSONValue?
    var auth: JSONValue?
    var signedIn: JSONValue?
    var reaManaged: JSONValue?
}

/// One known tool server in the catalog.
nonisolated struct YouSettingsCatalogDTO: Decodable, Sendable {
    var id: String
    var name: JSONValue?
    var description: JSONValue?
    var transport: JSONValue?
    var auth: JSONValue?
    var added: JSONValue?
}

nonisolated struct YouSettingsSyncedDTO: Decodable, Sendable {
    var ok: JSONValue?
    var count: JSONValue?
}

nonisolated struct YouSettingsOkDTO: Decodable, Sendable {
    var ok: JSONValue?
}

// MARK: - Google

nonisolated struct YouSettingsGoogleAccountDTO: Decodable, Sendable {
    var id: String
    var email: JSONValue?
    var `default`: JSONValue?
    var error: JSONValue?
    var calendarConnected: JSONValue?
    var canReadEmail: JSONValue?
    var canSendEmail: JSONValue?
}

/// GET /api/google/status, the accounts read one by one.
nonisolated struct YouSettingsGoogleDTO: Decodable, Sendable {
    var configured: JSONValue?
    var connected: JSONValue?
    var accounts: [YouSettingsGoogleAccountDTO] = []
    var skipped = 0

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: YouSettingsKey.self)
        configured = YouSettingsDecode.value(keyed, "configured")
        connected = YouSettingsDecode.value(keyed, "connected")
        let read = YouSettingsDecode.list(keyed, "accounts", as: YouSettingsGoogleAccountDTO.self)
        accounts = read.items
        skipped = read.skipped
    }
}

// MARK: - Images

/// GET /api/image-provider: the key is never in it.
nonisolated struct YouSettingsImagesDTO: Decodable, Sendable {
    var configured: JSONValue?
    var kind: JSONValue?
    var baseUrl: JSONValue?
    var model: JSONValue?
    var dailyLimit: JSONValue?
    var usedToday: JSONValue?
}

nonisolated struct YouSettingsTestedDTO: Decodable, Sendable {
    var ok: JSONValue?
    var error: JSONValue?
}

// MARK: - Vault

/// GET /api/settings: only the vault folder. The other settings belong to other screens.
nonisolated struct YouSettingsVaultDTO: Decodable, Sendable {
    var vaultDir: JSONValue?
}

nonisolated struct YouSettingsVaultSyncedDTO: Decodable, Sendable {
    var imported: JSONValue?
    var updated: JSONValue?
    var removed: JSONValue?
}

// MARK: - Phone line

/// The phone connection (core/phone_connection.py: public). Keys, the PIN and the account id are never read.
nonisolated struct YouSettingsPhoneConnectionDTO: Decodable, Sendable {
    var configured: JSONValue?
    var provider: JSONValue?
    var number: JSONValue?
    var userNumber: JSONValue?
    var publicUrl: JSONValue?
    var botId: JSONValue?
    var enabled: JSONValue?
    var requirePin: JSONValue?
    var pinSet: JSONValue?
    var othersEnabled: JSONValue?
    var callsReady: JSONValue?
}

nonisolated struct YouSettingsPhoneDTO: Decodable, Sendable {
    var connection: YouSettingsPhoneConnectionDTO?
}

/// One call a bot made to someone (services/outbound_calls.py: view). The transcript is not read.
nonisolated struct YouSettingsCallDTO: Decodable, Sendable {
    var id: String
    var botName: JSONValue?
    var to: JSONValue?
    var who: JSONValue?
    var topic: JSONValue?
    var status: JSONValue?
    var createdAt: JSONValue?
    var summary: JSONValue?
}

nonisolated struct YouSettingsCallsDTO: Decodable, Sendable {
    var calls: [YouSettingsCallDTO] = []
    var blocked: [String] = []
    var skipped = 0

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: YouSettingsKey.self)
        let read = YouSettingsDecode.list(keyed, "calls", as: YouSettingsCallDTO.self)
        calls = read.items
        skipped = read.skipped
        blocked = YouSettingsDecode.list(keyed, "blocked", as: String.self).items
    }
}

nonisolated struct YouSettingsBlockedDTO: Decodable, Sendable {
    var blocked: [String] = []

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: YouSettingsKey.self)
        blocked = YouSettingsDecode.list(keyed, "blocked", as: String.self).items
    }
}

// MARK: - Administration

nonisolated struct YouSettingsDiagnosticsDTO: Decodable, Sendable {
    var vaultExists: JSONValue?
    var sessionsCount: JSONValue?
    var notesCount: JSONValue?
    var tasksCount: JSONValue?
    var skillsCount: JSONValue?
    var modelEndpointsCount: JSONValue?
    var dataDirBytes: JSONValue?
    var discordConfigured: JSONValue?
}

nonisolated struct YouSettingsLogFileDTO: Decodable, Sendable {
    var name: String
    var size: JSONValue?
}

nonisolated struct YouSettingsLogEntryDTO: Decodable, Sendable {
    var ts: JSONValue?
    var level: JSONValue?
    var text: JSONValue?
}

nonisolated struct YouSettingsLogsDTO: Decodable, Sendable {
    var entries: [YouSettingsLogEntryDTO] = []
    var exists: JSONValue?

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: YouSettingsKey.self)
        entries = YouSettingsDecode.list(keyed, "entries", as: YouSettingsLogEntryDTO.self).items
        exists = YouSettingsDecode.value(keyed, "exists")
    }
}

nonisolated struct YouSettingsRunDTO: Decodable, Sendable {
    var id: String
    var surface: JSONValue?
    var label: JSONValue?
    var outcome: JSONValue?
    var startedAt: JSONValue?
    var endedAt: JSONValue?
    var model: JSONValue?
    var totalTokens: JSONValue?
    var toolCalls: JSONValue?
}

nonisolated struct YouSettingsFileChangeDTO: Decodable, Sendable {
    var path: String
    var status: JSONValue?
    var restoredAt: JSONValue?
    /// The file's object before the turn: null when the turn added the file.
    var before: JSONValue?
    /// Detail only: restored, available, at_before or changed_since.
    var restoreState: JSONValue?
}

nonisolated struct YouSettingsSandboxDTO: Decodable, Sendable {
    var id: String
    var created: JSONValue?
    var applicable: JSONValue?
    var changes: [YouSettingsFileChangeDTO] = []

    private enum Keys: String, CodingKey { case id, created, applicable }

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: Keys.self)
        id = try keyed.decode(String.self, forKey: .id)
        created = try? keyed.decodeIfPresent(JSONValue.self, forKey: .created)
        applicable = try? keyed.decodeIfPresent(JSONValue.self, forKey: .applicable)
        let any = try decoder.container(keyedBy: YouSettingsKey.self)
        changes = YouSettingsDecode.list(any, "changes", as: YouSettingsFileChangeDTO.self).items
    }
}

nonisolated struct YouSettingsDiffDTO: Decodable, Sendable {
    var diff: JSONValue?
}

nonisolated struct YouSettingsRootDTO: Decodable, Sendable {
    /// The folder as the desktop keeps it: sent back as it is to restore, never shown whole.
    var path: String
    var changes: [YouSettingsFileChangeDTO] = []

    private enum Keys: String, CodingKey { case path }

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: Keys.self)
        path = try keyed.decode(String.self, forKey: .path)
        let any = try decoder.container(keyedBy: YouSettingsKey.self)
        changes = YouSettingsDecode.list(any, "changes", as: YouSettingsFileChangeDTO.self).items
    }
}

nonisolated struct YouSettingsCheckpointDTO: Decodable, Sendable {
    var id: String
    var source: JSONValue?
    var created: JSONValue?
    var status: JSONValue?
    var overlap: JSONValue?
    var roots: [YouSettingsRootDTO] = []

    private enum Keys: String, CodingKey { case id, source, created, status, overlap }

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: Keys.self)
        id = try keyed.decode(String.self, forKey: .id)
        source = try? keyed.decodeIfPresent(JSONValue.self, forKey: .source)
        created = try? keyed.decodeIfPresent(JSONValue.self, forKey: .created)
        status = try? keyed.decodeIfPresent(JSONValue.self, forKey: .status)
        overlap = try? keyed.decodeIfPresent(JSONValue.self, forKey: .overlap)
        let any = try decoder.container(keyedBy: YouSettingsKey.self)
        roots = YouSettingsDecode.list(any, "roots", as: YouSettingsRootDTO.self).items
    }
}

nonisolated struct YouSettingsHookRunDTO: Decodable, Sendable {
    var at: JSONValue?
    var event: JSONValue?
    var outcome: JSONValue?
    var detail: JSONValue?
}

/// One hook (services/hook_service.py: public). Its config is never decoded.
nonisolated struct YouSettingsHookDTO: Decodable, Sendable {
    var id: String
    var name: JSONValue?
    var enabled: JSONValue?
    var event: JSONValue?
    var action: JSONValue?
    var source: JSONValue?
    var agentId: JSONValue?
    var toolPattern: JSONValue?
    var lastRunAt: JSONValue?
    var log: [YouSettingsHookRunDTO] = []

    private enum Keys: String, CodingKey { case id, name, enabled, event, action, source, agentId, toolPattern, lastRunAt }

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: Keys.self)
        id = try keyed.decode(String.self, forKey: .id)
        name = try? keyed.decodeIfPresent(JSONValue.self, forKey: .name)
        enabled = try? keyed.decodeIfPresent(JSONValue.self, forKey: .enabled)
        event = try? keyed.decodeIfPresent(JSONValue.self, forKey: .event)
        action = try? keyed.decodeIfPresent(JSONValue.self, forKey: .action)
        source = try? keyed.decodeIfPresent(JSONValue.self, forKey: .source)
        agentId = try? keyed.decodeIfPresent(JSONValue.self, forKey: .agentId)
        toolPattern = try? keyed.decodeIfPresent(JSONValue.self, forKey: .toolPattern)
        lastRunAt = try? keyed.decodeIfPresent(JSONValue.self, forKey: .lastRunAt)
        let any = try decoder.container(keyedBy: YouSettingsKey.self)
        log = YouSettingsDecode.list(any, "log", as: YouSettingsHookRunDTO.self).items
    }
}

nonisolated struct YouSettingsHooksDTO: Decodable, Sendable {
    var hooks: [YouSettingsHookDTO] = []
    var skipped = 0
    var paused: JSONValue?
    /// Event id to its plain name, as the desktop words it.
    var events: [String: String] = [:]

    init(from decoder: Decoder) throws {
        let any = try decoder.container(keyedBy: YouSettingsKey.self)
        let read = YouSettingsDecode.list(any, "hooks", as: YouSettingsHookDTO.self)
        hooks = read.items
        skipped = read.skipped
        paused = YouSettingsDecode.value(any, "paused")
        // Event ids hold dots ("tool.before"), which the key strategy leaves alone.
        if let table = YouSettingsDecode.value(any, "events")?.object {
            for (key, value) in table { if let text = value.string { events[key] = text } }
        }
    }
}

nonisolated struct YouSettingsHookTestedDTO: Decodable, Sendable {
    var outcome: JSONValue?
    var detail: JSONValue?
    var blocked: JSONValue?
}

nonisolated struct YouSettingsPausedDTO: Decodable, Sendable {
    var paused: JSONValue?
}

// MARK: - Tool Store

nonisolated struct YouSettingsSkillDTO: Decodable, Sendable {
    var slug: String
    var description: JSONValue?
    var version: JSONValue?
    var error: JSONValue?
}

nonisolated struct YouSettingsAddonDTO: Decodable, Sendable {
    var id: String
    var name: JSONValue?
    var description: JSONValue?
    var installed: JSONValue?
    var enabled: JSONValue?
}

nonisolated struct YouSettingsTabDTO: Decodable, Sendable {
    var slug: String
    var name: JSONValue?
    var kind: JSONValue?
    var status: JSONValue?
    var reason: JSONValue?
    var blurb: JSONValue?
    var description: JSONValue?
}

nonisolated struct YouSettingsCommunityItemDTO: Decodable, Sendable {
    var slug: String
    var kind: JSONValue?
    var name: JSONValue?
    var description: JSONValue?
    var author: JSONValue?
    var installed: JSONValue?
    var updateAvailable: JSONValue?
    var turnedOff: JSONValue?
    var installBlocked: JSONValue?
}

nonisolated struct YouSettingsCommunityDTO: Decodable, Sendable {
    var items: [YouSettingsCommunityItemDTO] = []
    var stale: JSONValue?
    /// false (with "items": null) when no catalog has ever been saved on the desktop.
    var cached: JSONValue?

    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: YouSettingsKey.self)
        items = YouSettingsDecode.list(keyed, "items", as: YouSettingsCommunityItemDTO.self).items
        stale = YouSettingsDecode.value(keyed, "stale")
        cached = YouSettingsDecode.value(keyed, "cached")
    }
}

// MARK: - Requests

/// One request, built apart from sending so the checks can read exactly what would be sent.
nonisolated struct YouSettingsRequest {
    var method: String
    var path: String
    var query: [String: String?] = [:]
    var json: [String: Any]?

    /// The body with sorted keys, for the checks.
    var bodyText: String {
        guard let json, JSONSerialization.isValidJSONObject(json),
              let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

nonisolated enum YouSettingsWire {
    /// An id or slug goes into a path as it is; anything that could leave the path is refused before sending.
    static func segment(_ id: String) throws -> String {
        guard !id.isEmpty, id.count <= 120, id != ".", id != "..",
              id.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == "." }) else {
            throw YouSettingsNotSent(plain: "This item's id could not be read, so nothing was sent.")
        }
        return id
    }

    /// Only the host of an address, so a path, user or key in it is never shown.
    static func host(_ value: JSONValue?) -> String? {
        guard let text = value?.string, !text.isEmpty else { return nil }
        if let host = URLComponents(string: text)?.host, !host.isEmpty { return host }
        return nil
    }

    /// A phone number with all but its last four digits hidden.
    static func maskedNumber(_ value: String?) -> String? {
        guard let value else { return nil }
        let digits = value.filter(\.isNumber)
        guard digits.count >= 4 else { return digits.isEmpty ? nil : "••••" }
        return "•••• " + String(digits.suffix(4))
    }

    /// A number the person typed, as the desktop accepts it: a plus and 7 to 15 digits.
    static func phoneNumber(_ typed: String) throws -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.filter(\.isNumber)
        let allowed = trimmed.allSatisfy { $0.isNumber || $0 == "+" || $0 == " " || $0 == "-" || $0 == "(" || $0 == ")" }
        guard allowed, (7...15).contains(digits.count) else {
            throw YouSettingsNotSent(plain: "Enter the number with its country code, such as +15551234567.")
        }
        return "+" + digits
    }

    static func count(_ value: JSONValue?) -> Int? {
        guard let number = value?.double, number >= 0, number < 1e12 else { return nil }
        return Int(number)
    }
}

extension APIClient {
    /// Send one built request and hand back the answer's bytes.
    func youSettingsData(_ built: YouSettingsRequest) async throws -> Data {
        var request = try urlRequest(built.method, built.path, query: built.query)
        if let json = built.json {
            guard JSONSerialization.isValidJSONObject(json) else { throw APIError.unreadable("request") }
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return try await send(request)
    }
}

// MARK: - Samples

/// A sample answer for every route above, shaped like the desktop's own (made-up content).
nonisolated enum YouSettingsSamples {

    static let integrations = #"""
    [
      {"id": "a1b2c3d4", "kind": "caldav_calendar", "name": "Shop calendar", "enabled": true,
       "url": "https://dav.example.com/calendars/shop/", "username": "shop", "last_synced_count": 42},
      {"id": "e5f6a7b8", "kind": "mcp_server", "name": "Parts search", "enabled": true, "mcp_type": "http",
       "url": "https://mcp.example.com/parts", "auth": "oauth", "signed_in": true, "status": {"state": "ok", "tools": 6}},
      {"id": "c9d0e1f2", "kind": "mcp_server", "name": "Local files", "enabled": true, "mcp_type": "stdio",
       "command": "npx", "args": ["files-server"], "status": {"state": "error", "tools": null}},
      {"id": "f3a4b5c6", "kind": "ical_feed", "name": "Holidays", "url": "https://example.com/holidays.ics", "last_synced_count": null},
      {"kind": "api_service", "name": "No id"}
    ]
    """#

    static let catalog = #"""
    [
      {"id": "linear", "name": "Linear", "description": "Issues and projects.", "transport": "http", "auth": "oauth",
       "url": "https://mcp.example.com/linear", "docs": "https://example.com/docs", "added": false},
      {"id": "parts", "name": "Parts search", "description": "Find bike parts.", "transport": "http", "auth": "none", "added": true},
      {"name": "No id"}
    ]
    """#

    static let google = #"""
    {"configured": true, "connected": true, "email": "shop@example.com", "client_id": "made-up.apps.googleusercontent.com",
     "accounts": [
       {"id": "g1", "email": "shop@example.com", "default": true, "error": null, "can_send_email": true,
        "calendar_connected": true, "can_read_email": true, "can_write_email": false},
       {"id": "g2", "email": "orders@example.com", "default": false, "error": "Sign in again.", "calendar_connected": false},
       {"email": "no-id@example.com"}
     ], "default_account": "g1"}
    """#

    static let googleAfterDisconnect = #"""
    {"configured": true, "connected": true, "accounts": [
       {"id": "g1", "email": "shop@example.com", "default": true, "calendar_connected": true}]}
    """#

    static let images = #"""
    {"daily_limit": 20, "used_today": 3, "configured": true, "kind": "openai", "base_url": "https://api.example.com/v1",
     "model": "image-model-1"}
    """#

    static let imagesLimitSaved = #"""
    {"daily_limit": 5, "used_today": 3, "configured": true, "kind": "openai", "base_url": "https://api.example.com/v1",
     "model": "image-model-1"}
    """#

    static let settings = #"""
    {"onboarding_complete": true, "vault_dir": "C:\\Users\\example\\Documents\\Shop Vault", "disabled_tools": [],
     "auto_compact": true, "computer_use": {"enabled": false}, "helper_endpoint_id": null}
    """#

    static let vaultSynced = #"{"imported": 2, "updated": 1, "removed": 0, "unsynced": 0, "files": 14, "vault_dir": "/home/example/vault"}"#

    static let phone = #"""
    {"connection": {"configured": true, "provider": "twilio", "account_sid": "ACmadeup", "number": "+15551230000",
     "user_number": "+15557654321", "public_url": "https://desk.example.com", "bot_id": "scout", "enabled": true,
     "require_pin": true, "pin_set": true, "others_enabled": false, "caller_name": "Sam",
     "secrets_set": {"auth_token": true, "api_key": false}, "calls_ready": true,
     "webhook_paths": {"voice": "/api/phone/twilio/voice"}},
     "fields": {"twilio": ["account_sid", "auth_token"]}}
    """#

    static let phoneOff = #"""
    {"connection": {"configured": true, "provider": "twilio", "number": "+15551230000", "user_number": "+15557654321",
     "enabled": false, "require_pin": true, "pin_set": true, "others_enabled": false, "calls_ready": false}}
    """#

    static let calls = #"""
    {"calls": [
      {"id": "c1", "bot_id": "scout", "bot_name": "Scout", "to": "+15550001111", "who": "Bike parts supplier",
       "topic": "Ask when the order ships", "goal": "", "status": "ended", "created_at": 1793000000,
       "summary": "It ships Friday.", "transcript": [{"who": "bot", "text": "Hello"}]},
      {"bot_name": "No id"}
    ], "blocked": ["+15559998888"]}
    """#

    static let diagnostics = #"""
    {"vault_dir": "/home/example/vault", "vault_exists": true, "sessions_count": 128, "notes_count": 40, "tasks_count": 6,
     "skills_count": 12, "model_endpoints_count": 3, "data_dir_bytes": 5242880, "discord_configured": false}
    """#

    static let logFiles = #"[{"name": "backend", "size": 20480}, {"name": "errors", "size": 0}, {"size": 3}]"#

    static let logs = #"""
    {"entries": [
      {"ts": "2026-11-12 08:10:00,000", "logger": "chat", "level": "INFO", "tag": null, "text": "2026-11-12 08:10:00 INFO chat: Reply finished"},
      {"ts": "2026-11-12 08:11:00,000", "logger": "remote", "level": "ERROR", "tag": "s1",
       "text": "2026-11-12 08:11:00 ERROR remote: retry with token=madeupvalue failed"}
    ], "end": 2048, "exists": true}
    """#

    static let runs = #"""
    [
      {"id": "r1", "surface": "chat", "label": "Parts order", "outcome": "finished", "started_at": 1793000000,
       "ended_at": 1793000042, "model": "claude-model", "total_tokens": 5120, "tool_calls": 3},
      {"id": "r2", "surface": "task", "label": "Morning brief", "outcome": "failed", "started_at": 1793001000,
       "ended_at": null, "model": "local-model", "total_tokens": null, "tool_calls": 0},
      {"surface": "chat"}
    ]
    """#

    static let sandbox = #"""
    [
      {"id": "sb1", "created": 1793000000, "session_id": "s1", "applicable": true,
       "changes": [{"status": "modified", "path": "static/js/app.js"}, {"status": "added", "path": "docs/notes.md"}]},
      {"id": "sb2", "created": 1793001000, "applicable": false, "changes": [{"status": "modified", "path": "core/big.py"}]}
    ]
    """#

    static let sandboxDiff = #"""
    {"id": "sb1", "diff": "--- a/static/js/app.js\n+++ b/static/js/app.js\n@@ -1 +1 @@\n-old\n+new\n--- a/config.yml\n+++ b/config.yml\n@@ -1 +1,2 @@\n name: shop\n+api_key: madeupvalue\n+SECRET=notreal"}
    """#

    static let checkpoints = #"""
    [
      {"id": "cp1", "created": 1793000000, "finished": 1793000060, "source": "Chat: Parts order", "status": "changed",
       "overlap": false, "roots": [{"path": "C:\\Users\\example\\Projects\\shop-site", "skipped": [],
         "changes": [{"path": "index.html", "before": "aa", "after": "bb"}, {"path": "shop.css", "before": "cc", "after": "dd", "restored_at": 1793000500},
                     {"path": "about.html", "before": "ee", "after": "ff"}, {"path": "notes.txt", "before": null, "after": "gg"}]}]},
      {"id": "cp2", "created": 1793001000, "source": "Task: Tidy", "status": "unchanged", "roots": []}
    ]
    """#

    static let checkpointDetail = #"""
    {"id": "cp1", "created": 1793000000, "source": "Chat: Parts order", "status": "changed",
     "roots": [{"path": "C:\\Users\\example\\Projects\\shop-site",
       "changes": [{"path": "index.html", "before": "aa", "restore_state": "available", "diff": "-a\n+b"},
                   {"path": "shop.css", "before": "cc", "restore_state": "restored", "restored_at": 1793000500},
                   {"path": "about.html", "before": "ee", "restore_state": "changed_since"},
                   {"path": "notes.txt", "before": null, "restore_state": "available"}]}]}
    """#

    static let hooks = #"""
    {"hooks": [
      {"id": "h1", "name": "Post reports", "enabled": true, "event": "agent.inbox", "action": "webhook",
       "config": {"url": "https://hooks.example.com/in", "secret": true}, "last_run_at": 1793000000,
       "log": [{"at": 1793000000, "event": "agent.inbox", "outcome": "ok", "detail": "200"}]},
      {"id": "h2", "name": "Block deletes", "enabled": true, "event": "tool.before", "action": "command",
       "tool_pattern": "Bash", "config": {"command": "made-up-check", "timeout": 30}, "log": []},
      {"id": "h3", "name": "Log results", "enabled": false, "event": "card.review", "action": "vault_note", "source": "agent", "log": []},
      {"name": "No id"}
    ], "paused": false,
     "events": {"tool.before": "Before a tool runs", "agent.inbox": "An agent sent a report or a question",
                "card.review": "A card's result is ready for review"}}
    """#

    /// The same hooks after "Block deletes" (a command hook guarding Bash) was turned off.
    static let hooksGuardOff = hooks.replacingOccurrences(of: #""name": "Block deletes", "enabled": true"#,
                                                          with: #""name": "Block deletes", "enabled": false"#)

    static let hookOff = #"""
    {"id": "h1", "name": "Post reports", "enabled": false, "event": "agent.inbox", "action": "webhook", "log": []}
    """#

    static let hookTested = #"{"outcome": "ok", "detail": "200", "blocked": null}"#

    static let skills = #"""
    [{"slug": "invoice-check", "description": "Check an invoice against the order.", "version": "1.2", "curation": null},
     {"slug": "broken-skill", "description": "", "error": "Can't be read: no front matter."},
     {"description": "No slug"}]
    """#

    static let addons = #"""
    [{"id": "blender", "name": "Blender", "description": "Create and export assets.", "version": "1.0.0", "installed": true, "enabled": true},
     {"id": "roblox", "name": "Roblox", "description": "Build games.", "installed": false, "enabled": false}]
    """#

    static let tabs = #"""
    [{"slug": "crm", "name": "Customers", "kind": "user", "format": "folder", "status": "on", "blurb": "Your customer list."},
     {"slug": "board", "name": "Board", "kind": "user", "status": "pending", "reason": "Waiting for approval"},
     {"slug": "weather", "name": "Weather", "kind": "prebuilt", "status": "off"},
     {"name": "No slug"}]
    """#

    static let community = #"""
    {"items": [
      {"kind": "skill", "slug": "ride-planner", "name": "Ride planner", "description": "Plan a group ride.", "author": "example",
       "version": "1.0.0", "installed": true, "update_available": true},
      {"kind": "tab", "slug": "stock", "name": "Stock board", "description": "Track parts.", "author": "example", "installed": false,
       "install_blocked": true}
    ], "stale": false}
    """#

    static let ok = #"{"ok": true}"#

    static let checks: [DecodeCheck] = YouSettingsChecks.all
}
