import Foundation

// Desktop reads the Chats redesign adds. All are existing desktop routes a phone token may use (core/route_access.py
// _ACCOUNT on kairos-2-4-0); none is new. Routes the screens need that do not exist yet are listed in
// `ChatsGaps` below and drawn in their unavailable state.
//
// - GET /api/mcp-connectors/accounts (routes/connectors_page_routes.py, core/connector_accounts.groups): every connector
//   with its accounts, and the built-in products with the owner's accounts. Names and states only.
// - GET /api/sessions/{id}/workspace/tree?path= (routes/chat_workspace_routes.py, services/chat_workspace.tree):
//   {root, path, entries: [{name, path, directory, size, changed}], truncated}.
// - GET /api/sessions/{id}/workspace/changes (services/chat_workspace.changes): {root, turns, files, totals, running,
//   truncated}; a row in a turn may carry `patch` (a unified diff).
// Not usable from the phone: GET /api/sessions/{id}/workspace/roots (the folder path and its count) is desktop only.

nonisolated struct ConnectorGroupsDTO: Decodable, Sendable {
    var connectors: [ConnectorGroupDTO]?
    var builtin: [BuiltinProductDTO]?
}

nonisolated struct ConnectorGroupDTO: Decodable, Sendable {
    var key: String
    var product: String
    var mark: String?
    var color: String?
    var accounts: [ConnectorAccountDTO]?
}

nonisolated struct ConnectorAccountDTO: Decodable, Sendable {
    var id: String
    var label: String?
    var enabled: Bool?
    var state: String?
    /// REA: on in a chat only where chosen.
    var rea: Bool?
    /// An added second account: on only in chats that choose it (core/connector_accounts.py).
    var optIn: Bool?
}

nonisolated struct BuiltinProductDTO: Decodable, Sendable {
    var id: String
    var name: String
    var mark: String?
    var color: String?
    var accounts: [BuiltinAccountDTO]?
}

nonisolated struct BuiltinAccountDTO: Decodable, Sendable {
    var id: String
    var label: String?
}

nonisolated struct WorkspaceTreeDTO: Decodable, Sendable {
    var path: String?
    var entries: [WorkspaceEntryDTO]
    var truncated: Bool?
}

nonisolated struct WorkspaceEntryDTO: Decodable, Sendable, Hashable {
    var name: String
    var path: String
    var directory: Bool
    var size: Int?
    var changed: String?
}

nonisolated struct WorkspaceChangesDTO: Decodable, Sendable {
    var files: [WorkspaceChangeDTO]?
    var turns: [WorkspaceTurnDTO]?
    var totals: WorkspaceTotalsDTO?
    var running: Bool?
}

nonisolated struct WorkspaceTurnDTO: Decodable, Sendable {
    var files: [WorkspaceChangeDTO]?
}

nonisolated struct WorkspaceChangeDTO: Decodable, Sendable, Hashable {
    var path: String
    var status: String?
    var added: Int?
    var removed: Int?
    var binary: Bool?
    var patch: String?
}

nonisolated struct WorkspaceTotalsDTO: Decodable, Sendable {
    var files: Int?
    var added: Int?
    var removed: Int?
}

extension APIClient {
    func connectorGroups() async throws -> ConnectorGroupsDTO {
        try await get("/api/mcp-connectors/accounts")
    }

    func workspaceTree(sessionID: String, path: String) async throws -> WorkspaceTreeDTO {
        try await get("/api/sessions/\(sessionID)/workspace/tree", query: ["path": path])
    }

    func workspaceChanges(sessionID: String) async throws -> WorkspaceChangesDTO {
        try await get("/api/sessions/\(sessionID)/workspace/changes")
    }
}

/// One connector as the Connectors drawer shows it.
nonisolated struct ChatConnector: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    /// The Simple Icons slug (`mark`), for the logo once the app carries the icon files.
    var mark: String?
    /// The brand colour, "#RRGGBB".
    var color: String?
    var line: String
    var needsSignIn: Bool
    /// The connector's accounts that are turned on in Settings: what this chat can switch on or off.
    /// Empty for a built-in (it is not a connector a chat chooses).
    var accountIDs: [String] = []
    /// Of those, the ones a chat that uses "every connector" (no list) has on: not REA, not an added account.
    var everyChatIDs: [String] = []
    /// Whether it is on in this chat, once the chat's list is known.
    var onHere: Bool?
    /// The account that needs signing in again (POST /api/mcp-connectors/{id}/reconnect).
    var reconnectID: String?

    var toggles: Bool { !accountIDs.isEmpty }

    static func list(_ dto: ConnectorGroupsDTO, chatIDs: [String]?? = nil) -> [ChatConnector] {
        var out: [ChatConnector] = []
        for group in dto.connectors ?? [] {
            let accounts = group.accounts ?? []
            let signedOut = accounts.contains { $0.state == "signed_out" || $0.state == "error" }
            let on = accounts.filter { $0.enabled != false }
            var item = ChatConnector(id: "c-" + group.key, name: group.product, mark: group.mark, color: group.color,
                                     line: "", needsSignIn: signedOut)
            item.accountIDs = on.map(\.id)
            item.everyChatIDs = on.filter { $0.rea != true && $0.optIn != true }.map(\.id)
            item.reconnectID = accounts.first { $0.state == "signed_out" || $0.state == "error" }?.id
            if let chatIDs {
                let here = chatIDs.map { Set($0) } ?? Set(item.everyChatIDs)
                item.onHere = item.accountIDs.contains { here.contains($0) }
            }
            if signedOut {
                item.line = "Needs you to sign in again"
            } else if on.isEmpty {
                item.line = "Off in Settings"
            } else if item.onHere == false {
                item.line = "Off in this chat"
            } else {
                item.line = on.count > 1 ? "Connected · \(on.count) accounts" : "Connected"
            }
            out.append(item)
        }
        for product in dto.builtin ?? [] {
            let count = product.accounts?.count ?? 0
            out.append(ChatConnector(id: "b-" + product.id, name: product.name, mark: product.mark, color: product.color,
                                     line: count > 1 ? "Connected · \(count) accounts" : "Connected", needsSignIn: false))
        }
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// The chat's new connector list after turning `item` on or off. `chatIDs` nil means every ordinary connector.
    static func turning(_ item: ChatConnector, on: Bool, chatIDs: [String]?, all: [ChatConnector]) -> [String] {
        var here = chatIDs.map { Set($0) } ?? Set(all.flatMap(\.everyChatIDs))
        if on {
            let pick = item.everyChatIDs.isEmpty ? item.accountIDs : item.everyChatIDs
            here.formUnion(pick)
        } else {
            here.subtract(item.accountIDs)
        }
        return here.sorted()
    }
}

/// Lines of a unified diff, as the Workspace's Changes view draws them.
nonisolated struct ChatDiffLine: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: Hashable, Sendable { case context, added, removed, hunk }
    var id: Int
    var kind: Kind
    var number: Int?
    var text: String

    static func parse(_ patch: String) -> [ChatDiffLine] {
        var out: [ChatDiffLine] = []
        var newLine: Int?
        var oldLine: Int?
        for raw in patch.components(separatedBy: "\n") {
            if raw.hasPrefix("+++") || raw.hasPrefix("---") || raw.hasPrefix("diff ") || raw.hasPrefix("index ") { continue }
            if raw.hasPrefix("@@") {
                // @@ -a,b +c,d @@
                let parts = raw.split(separator: " ")
                if parts.count > 2 {
                    oldLine = Int(parts[1].dropFirst().split(separator: ",").first ?? "")
                    newLine = Int(parts[2].dropFirst().split(separator: ",").first ?? "")
                }
                out.append(ChatDiffLine(id: out.count, kind: .hunk, number: nil, text: raw))
            } else if raw.hasPrefix("+") {
                out.append(ChatDiffLine(id: out.count, kind: .added, number: newLine, text: String(raw.dropFirst())))
                newLine = newLine.map { $0 + 1 }
            } else if raw.hasPrefix("-") {
                out.append(ChatDiffLine(id: out.count, kind: .removed, number: oldLine, text: String(raw.dropFirst())))
                oldLine = oldLine.map { $0 + 1 }
            } else if !raw.hasPrefix("\\") {
                out.append(ChatDiffLine(id: out.count, kind: .context, number: newLine, text: raw.hasPrefix(" ") ? String(raw.dropFirst()) : raw))
                newLine = newLine.map { $0 + 1 }
                oldLine = oldLine.map { $0 + 1 }
            }
        }
        return out
    }
}

/// What the screens need from the desktop that it does not offer the phone yet. Each screen shows its unavailable
/// state where one of these applies. The same list is in the hand-over notes for the backend session.
nonisolated enum ChatsGaps {
    /// Workspace › Website: the running site's address is not readable from the phone, and start/stop are desktop only.
    static let website = "The running website opens on your desktop for now."
    /// Workspace header: GET /workspace/roots (the folder path, "n files changed") is desktop only.
    static let folderPath = "This chat's folder"
    /// Connectors › Reconnect: signing a connector in again is a desktop-only write.
    static let reconnect = "Sign in again on your desktop, in Settings › Connectors."
}

// MARK: - Live words while dictating

/// POST /api/speech/partial (routes/speech_routes.py: transcribe_partial): the words so far, while the person is still
/// talking. Disposable: the desktop answers `busy` at once rather than queue behind a real transcription.
nonisolated struct SpeechPartialDTO: Decodable, Sendable {
    var text: String?
    var busy: Bool?
}

extension APIClient {
    func speechPartial(wav: Data, model: String) async throws -> SpeechPartialDTO {
        var request = try urlRequest("POST", "/api/speech/partial")
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let form = CallMultipart.body(file: wav, fileName: "partial.wav", fields: [("model", model), ("backend", "auto")])
        request.setValue("multipart/form-data; boundary=\(form.boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.data
        let data = try await send(request)
        return try KJSON.decode(SpeechPartialDTO.self, from: data)
    }
}

/// The recording so far as a WAV the desktop can read. AVAudioRecorder fills in its header's sizes only when it
/// stops, so the samples are found after the file's "data" chunk and given a fresh 44-byte header.
nonisolated enum PartialWAV {
    /// At most this many seconds from the end are sent, so a long dictation stays a small request.
    static let windowSeconds = 20

    static func make(from file: Data, rate: Int = 16_000) -> (wav: Data, trimmed: Bool)? {
        guard let start = samplesStart(file) else { return nil }
        var samples = file.subdata(in: start..<file.count)
        if samples.count % 2 == 1 { samples.removeLast() }
        let limit = windowSeconds * rate * 2
        let trimmed = samples.count > limit
        if trimmed { samples = samples.suffix(limit) }
        // Under half a second of audio has nothing worth writing yet.
        guard samples.count >= rate else { return nil }
        return (header(bytes: samples.count, rate: rate) + samples, trimmed)
    }

    private static func samplesStart(_ file: Data) -> Int? {
        let marker = Data("data".utf8)
        let searched = file.prefix(8192)
        guard let found = searched.range(of: marker) else { return nil }
        let start = found.upperBound + 4
        return start <= file.count ? start : nil
    }

    private static func header(bytes: Int, rate: Int) -> Data {
        var out = Data()
        func text(_ value: String) { out.append(contentsOf: Array(value.utf8)) }
        func u32(_ value: Int) { var v = UInt32(value).littleEndian; withUnsafeBytes(of: &v) { out.append(contentsOf: $0) } }
        func u16(_ value: Int) { var v = UInt16(value).littleEndian; withUnsafeBytes(of: &v) { out.append(contentsOf: $0) } }
        text("RIFF"); u32(36 + bytes); text("WAVE")
        text("fmt "); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        text("data"); u32(bytes)
        return out
    }
}

// MARK: - Phone Chats routes (specs/phone-api.md "Phone Chats", routes/phone_chats_routes.py)
//
// Each answers 404 while its feature is off on the desktop (or the desktop is older): then these calls give nil and
// the screen keeps its plain line, so an older desktop still works.

/// GET /api/sessions/{id}/workspace/summary: the folder's display name (never its path) and how many files changed.
nonisolated struct WorkspaceSummaryDTO: Decodable, Sendable {
    var folder: String?
    var kind: String?
    var branch: String?
    var filesChanged: Int?
    var folders: Int?
}

/// GET /api/sessions/{id}/workspace/website: the running site, and `preview` (a path) while the phone may open it.
nonisolated struct WorkspaceWebsiteDTO: Decodable, Sendable {
    var running: Bool?
    var ready: Bool?
    /// A desktop app, not a website: nothing to preview.
    var desktop: Bool?
    var appName: String?
    var startedAt: Double?
    var exitCode: Int?
    var preview: String?
}

/// POST /api/mcp-connectors/{id}/reconnect.
nonisolated struct ConnectorReconnectDTO: Decodable, Sendable {
    nonisolated struct Connector: Decodable, Sendable {
        var id: String?
        var name: String?
        var accountLabel: String?
    }
    var connector: Connector?
    var signedIn: Bool?
    var signInUrl: String?
}

/// GET /api/chat/suggestions: at most three starts from the person's own work.
nonisolated struct ChatSuggestionsDTO: Decodable, Sendable {
    var suggestions: [ChatSuggestionDTO]?
}

nonisolated struct ChatSuggestionDTO: Decodable, Hashable, Sendable, Identifiable {
    /// "calendar" or "chat".
    var kind: String?
    var text: String
    var at: Double?
    var sessionId: String?
    var eventId: String?
    var id: String { (sessionId ?? eventId ?? "") + "|" + text }
}

/// GET /api/sessions/{id}/context/compact-estimate.
nonisolated struct CompactEstimateDTO: Decodable, Sendable {
    var available: Bool?
    var estimated: Bool?
    var percentNow: Double?
    var percentAfter: Double?
    var usedTokens: Int?
    var tokensAfter: Int?
    var capacityTokens: Int?
    var canCompact: Bool?
}

/// GET /api/sessions/{id}/limit: whether the chat's model is used up, when it starts again, and what to switch to.
nonisolated struct ChatLimitDTO: Decodable, Sendable {
    nonisolated struct Switch: Decodable, Hashable, Sendable, Identifiable {
        var endpointId: String
        var name: String?
        var kind: String?
        var model: String?
        /// Another sign-in of the same kind (another account).
        var sameKind: Bool?
        var nearLimit: Bool?
        var shared: Bool?
        var id: String { endpointId }
    }
    var limited: Bool?
    var endpointId: String?
    var name: String?
    var resetsAt: Double?
    var switchTo: [Switch]?
}

/// GET /api/home/words: the new chat's headings and placeholders, shared with the desktop.
nonisolated struct HomeWordsDTO: Codable, Sendable {
    nonisolated struct Greeting: Codable, Sendable {
        var fromHour: Int
        var text: String
    }
    var headings: [String]?
    var placeholders: [String]?
    var greetings: [Greeting]?
}

extension APIClient {
    /// nil when the desktop answers 404 (the feature is off, or the desktop is older).
    static func unlessMissing<T>(_ work: () async throws -> T) async throws -> T? {
        do {
            return try await work()
        } catch APIError.server(let status, _) where status == 404 {
            return nil
        }
    }

    func workspaceSummary(sessionID: String) async throws -> WorkspaceSummaryDTO? {
        try await APIClient.unlessMissing { try await get("/api/sessions/\(sessionID)/workspace/summary") }
    }

    func workspaceWebsite(sessionID: String) async throws -> WorkspaceWebsiteDTO? {
        try await APIClient.unlessMissing { try await get("/api/sessions/\(sessionID)/workspace/website") }
    }

    func connectorReconnect(accountID: String) async throws -> ConnectorReconnectDTO? {
        let path = "/api/mcp-connectors/\(accountID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? accountID)/reconnect"
        return try await APIClient.unlessMissing { try await request("POST", path, json: [:]) }
    }

    func chatSuggestions() async throws -> [ChatSuggestionDTO]? {
        let answer: ChatSuggestionsDTO? = try await APIClient.unlessMissing { try await get("/api/chat/suggestions") }
        return answer.map { Array(($0.suggestions ?? []).prefix(3)) }
    }

    func compactEstimate(sessionID: String) async throws -> CompactEstimateDTO? {
        try await APIClient.unlessMissing { try await get("/api/sessions/\(sessionID)/context/compact-estimate") }
    }

    func chatLimit(sessionID: String) async throws -> ChatLimitDTO? {
        try await APIClient.unlessMissing { try await get("/api/sessions/\(sessionID)/limit") }
    }

    func homeWords() async throws -> HomeWordsDTO? {
        try await APIClient.unlessMissing { try await get("/api/home/words") }
    }
}

// MARK: - A file of the workspace, read only (phone_workspace_read)

/// GET /api/sessions/{id}/workspace/phone/file: one file and the chat's change to it. When it cannot be shown on a
/// phone `available` is false and `reason` says why in words (missing, outside what the chat may read, binary, too large).
nonisolated struct PhoneFileDTO: Decodable, Sendable {
    var available: Bool
    var reason: String?
    var reasonCode: String?
    var path: String?
    var name: String?
    var size: Int?
    var language: String?
    var content: String?
    var truncated: Bool?
    var lines: Int?
    var addedLines: [Int]?
    var removedLines: [Int]?
    var diff: PhoneFileDiffDTO?
}

nonisolated struct PhoneFileDiffDTO: Decodable, Sendable {
    var status: String?
    var added: Int?
    var removed: Int?
    var patch: String?
    var truncated: Bool?
    var binary: Bool?
    var tooLarge: Bool?
}

extension APIClient {
    /// nil on a desktop without `phone_workspace_read` (404): the phone then keeps the Changes tab for changed files.
    func workspacePhoneFile(sessionID: String, path: String) async throws -> PhoneFileDTO? {
        try await APIClient.unlessMissing { try await get("/api/sessions/\(sessionID)/workspace/phone/file", query: ["path": path]) }
    }
}
