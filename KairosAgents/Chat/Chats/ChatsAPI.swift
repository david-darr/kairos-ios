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

    static func list(_ dto: ConnectorGroupsDTO) -> [ChatConnector] {
        var out: [ChatConnector] = []
        for group in dto.connectors ?? [] {
            let accounts = group.accounts ?? []
            let signedOut = accounts.contains { $0.state == "signed_out" || $0.state == "error" }
            let on = accounts.filter { $0.enabled != false }
            let line: String
            if signedOut {
                line = "Needs you to sign in again"
            } else if on.isEmpty {
                line = "Off in this chat"
            } else {
                line = on.count > 1 ? "Connected · \(on.count) accounts" : "Connected"
            }
            out.append(ChatConnector(id: "c-" + group.key, name: group.product, mark: group.mark, color: group.color,
                                     line: line, needsSignIn: signedOut))
        }
        for product in dto.builtin ?? [] {
            let count = product.accounts?.count ?? 0
            out.append(ChatConnector(id: "b-" + product.id, name: product.name, mark: product.mark, color: product.color,
                                     line: count > 1 ? "Connected · \(count) accounts" : "Connected", needsSignIn: false))
        }
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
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
    /// Set as default (model card): no phone route sets the account's default chat model.
    static let setDefault = "Setting a default model from the phone is not available yet. Set it on your desktop."
    /// Workspace › Website: the running site's address is not readable from the phone, and start/stop are desktop only.
    static let website = "The running website opens on your desktop for now."
    /// Workspace header: GET /workspace/roots (the folder path, "n files changed") is desktop only.
    static let folderPath = "This chat's folder"
    /// Connectors › Reconnect: signing a connector in again is a desktop-only write.
    static let reconnect = "Sign in again on your desktop, in Settings › Connectors."
    /// Retry and Branch from here in the message menu work; Edit (redo the replies after a message) has no phone route.
    static let editMessage = "Editing a sent message is not available on the phone yet."
    /// Limit card: the account's reset time and a switch to another account need a usage-by-account read per chat.
    static let limitSwitch = "Switching accounts from here is not available yet. Pick another model instead."
}
