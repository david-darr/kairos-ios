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
nonisolated struct DiffLine: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: Hashable, Sendable { case context, added, removed, hunk }
    var id: Int
    var kind: Kind
    var number: Int?
    var text: String

    static func parse(_ patch: String) -> [DiffLine] {
        var out: [DiffLine] = []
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
                out.append(DiffLine(id: out.count, kind: .hunk, number: nil, text: raw))
            } else if raw.hasPrefix("+") {
                out.append(DiffLine(id: out.count, kind: .added, number: newLine, text: String(raw.dropFirst())))
                newLine = newLine.map { $0 + 1 }
            } else if raw.hasPrefix("-") {
                out.append(DiffLine(id: out.count, kind: .removed, number: oldLine, text: String(raw.dropFirst())))
                oldLine = oldLine.map { $0 + 1 }
            } else if !raw.hasPrefix("\\") {
                out.append(DiffLine(id: out.count, kind: .context, number: newLine, text: raw.hasPrefix(" ") ? String(raw.dropFirst()) : raw))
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
    /// Limit card: the account's reset time and a switch to another account need a usage-by-account read per chat.
    static let limitSwitch = "Switching accounts from here is not available yet. Pick another model instead."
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
