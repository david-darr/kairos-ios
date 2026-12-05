import SwiftUI

/// Log lines and sandbox diffs as shown: `youAccessMasked`, plus the `name: value` form of a config file
/// ("password": "x", api_key: x), so a key in a changed config or .env file is never drawn. Display only.
nonisolated func youSettingsMasked(_ text: String) -> String {
    var out = youAccessMasked(text)
    let pattern = #"((?:token|key|secret|password|passwd)["']?\s*:\s*)(?:"[^"\n]*"?|'[^'\n]*'?|[^\s,}\n]+)"#
    if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
        out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1••••")
    }
    return out
}

/// Where one desktop read stands, for one plain sentence on screen.
nonisolated enum YouSettingsLoad: Equatable, Sendable {
    case idle, loading, loaded
    /// The desktop answered 403 on an admin page: the member line shows.
    case adminOnly
    case failed(String)
}

/// The parts of You > Settings read from the paired desktop by this store, each on its own.
nonisolated enum YouSettingsPart: String, Hashable, Sendable, CaseIterable {
    case integrations, catalog, google, images, vault, phoneLine, phoneCalls
    case diagnostics, logFiles, logs, runs, sandbox, checkpoints, hooks
    case skills, addons, tabs, community
}

/// A status word's colour, kept apart from the view type so plain data can hold it.
nonisolated enum YouSettingsTone: Hashable, Sendable { case ok, warn, bad, muted, working }

nonisolated struct YouSettingsIntegration: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var kind: String
    var kindWord: String
    var host: String?
    var status: String
    var tone: YouSettingsTone
    var canSync: Bool
    var localCommand: Bool
}

nonisolated struct YouSettingsCatalogItem: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var about: String
    var how: String
    var added: Bool
}

nonisolated struct YouSettingsGoogleAccount: Identifiable, Hashable, Sendable {
    let id: String
    var email: String
    var isDefault: Bool
    var problem: String?
    var uses: String
}

nonisolated struct YouSettingsImages: Hashable, Sendable {
    var configured: Bool
    var provider: String
    var host: String?
    var model: String?
    var limit: Int
    var used: Int
}

nonisolated struct YouSettingsPhoneLine: Hashable, Sendable {
    var configured: Bool
    var provider: String
    var number: String?
    var mobile: String?
    var host: String?
    var botID: String?
    var enabled: Bool
    var requirePin: Bool
    var pinSet: Bool
    var others: Bool
    var callsReady: Bool
}

nonisolated struct YouSettingsCall: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var detail: String
    var summary: String?
}

nonisolated struct YouSettingsFact: Identifiable, Hashable, Sendable {
    var title: String
    var value: String
    var id: String { title }
}

nonisolated struct YouSettingsLogFile: Identifiable, Hashable, Sendable {
    let name: String
    var size: String
    var id: String { name }
}

nonisolated struct YouSettingsLogLine: Identifiable, Hashable, Sendable {
    let id: Int
    var level: String
    var text: String
}

/// What the Logs page asks for. Empty values mean "every".
nonisolated struct YouSettingsLogFilter: Hashable, Sendable {
    var file = "backend"
    var level = ""
    var since = ""
    var text = ""
}

nonisolated struct YouSettingsRun: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var outcome: String
    var tone: YouSettingsTone
    var detail: String
}

nonisolated struct YouSettingsSandboxChange: Identifiable, Hashable, Sendable {
    let id: String
    var when: String
    var applicable: Bool
    var files: [String]
}

nonisolated struct YouSettingsCheckpoint: Identifiable, Hashable, Sendable {
    let id: String
    var source: String
    var detail: String
    var overlap: Bool
}

/// One file of a checkpoint, as its detail reads. The root is sent back exactly as the desktop gave it.
nonisolated struct YouSettingsCheckpointFile: Identifiable, Hashable, Sendable {
    var root: String
    var folder: String
    var path: String
    /// restored, available, at_before or changed_since.
    var state: String
    /// The turn made this file: restoring it deletes it.
    var added = false
    var id: String { root + "|" + path }
}

nonisolated struct YouSettingsRestoreFile: Hashable, Sendable {
    var root: String
    var path: String
}

nonisolated struct YouSettingsHookRun: Identifiable, Hashable, Sendable {
    let id: Int
    var title: String
    var detail: String
    var word: String
    var tone: YouSettingsTone
}

nonisolated struct YouSettingsHook: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var enabled: Bool
    var event: String
    var does: String
    /// A hook that runs a program on the desktop: turned on, tested and edited only there.
    var isCommand: Bool
    var lastRun: String
    var runs: [YouSettingsHookRun]
    /// The event's id ("tool.before"), its action, and which tools it watches ("" for every tool).
    var eventID = ""
    var action = ""
    var toolPattern = ""
    /// Which agent and source it listens to, kept only so a hook changed on the desktop is noticed.
    var scope = ""

    /// A command hook on "Before a tool runs" can stop a tool call: it is a guard, and turning it off lets those
    /// calls go ahead unchecked.
    var isGuard: Bool { isCommand && eventID == "tool.before" }

    /// What the hook is, apart from its name and on/off switch. A hook the phone turned off may be turned back on
    /// from the phone only while this is unchanged; one changed on the desktop since is turned on there.
    var fingerprint: String { [eventID, action, toolPattern, scope].joined(separator: "|") }
}

/// What this phone switched off itself, so it can always switch it back on: the command hooks it turned off (id to
/// fingerprint) and whether it paused every hook. Kept per desktop account. Nothing here is a secret.
nonisolated struct YouSettingsHookUndo: Codable, Hashable, Sendable {
    var turnedOff: [String: String] = [:]
    var paused = false
    var isEmpty: Bool { turnedOff.isEmpty && !paused }
}

nonisolated struct YouSettingsSkill: Identifiable, Hashable, Sendable {
    let id: String
    var about: String
    var problem: String?
}

nonisolated struct YouSettingsAddon: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var about: String
    var installed: Bool
    var enabled: Bool
}

nonisolated struct YouSettingsTab: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var about: String
    var userTab: Bool
    var status: String
    var tone: YouSettingsTone
    var on: Bool
}

nonisolated struct YouSettingsCommunityItem: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var about: String
    var status: String
    var tone: YouSettingsTone
}

// MARK: - Changes

/// Every change the phone sends from these pages. Each one is narrowing, or small and easy to undo on the desktop;
/// nothing here sends a key, password, address or command, or turns on anything that runs a program.
nonisolated enum YouSettingsChange: Hashable, Sendable {
    case syncIntegration(id: String, name: String)
    case removeIntegration(id: String, name: String)
    case disconnectGoogle(id: String, email: String)
    case imageLimit(Int)
    case imageTest
    case imageRemove
    case vaultSync
    case phoneOff
    case phonePinOn
    case phoneOthersOff
    case phoneBlock(String)
    case sandboxDiscard(String)
    case checkpointRestore(id: String, files: [YouSettingsRestoreFile])
    case hookEnabled(id: String, name: String, on: Bool)
    case hookTest(id: String, name: String)
    case hookDelete(id: String, name: String)
    case hooksPaused(Bool)
    case tabOff(slug: String, name: String)
    case addonOff(id: String, name: String)

    /// The part read again once the change settles.
    var part: YouSettingsPart {
        switch self {
        case .syncIntegration, .removeIntegration: .integrations
        case .disconnectGoogle: .google
        case .imageLimit, .imageTest, .imageRemove: .images
        case .vaultSync: .vault
        case .phoneOff, .phonePinOn, .phoneOthersOff: .phoneLine
        case .phoneBlock: .phoneCalls
        case .sandboxDiscard: .sandbox
        case .checkpointRestore: .checkpoints
        case .hookEnabled, .hookTest, .hookDelete, .hooksPaused: .hooks
        case .tabOff: .tabs
        case .addonOff: .addons
        }
    }

    /// What is busy while it is on its way: one per item, so a second tap sends nothing.
    var key: String {
        switch self {
        case .syncIntegration(let id, _): "integration:sync:" + id
        case .removeIntegration(let id, _): "integration:" + id
        case .disconnectGoogle(let id, _): "google:" + id
        case .imageLimit: "images:limit"
        case .imageTest: "images:test"
        case .imageRemove: "images:remove"
        case .vaultSync: "vault:sync"
        case .phoneOff: "phone:enabled"
        case .phonePinOn: "phone:pin"
        case .phoneOthersOff: "phone:others"
        case .phoneBlock: "phone:block"
        case .sandboxDiscard(let id): "sandbox:" + id
        case .checkpointRestore(let id, _): "checkpoint:" + id
        case .hookEnabled(let id, _, _): "hook:switch:" + id
        case .hookTest(let id, _): "hook:test:" + id
        case .hookDelete(let id, _): "hook:" + id
        case .hooksPaused: "hooks:pause"
        case .tabOff(let slug, _): "tab:" + slug
        case .addonOff(let id, _): "addon:" + id
        }
    }

    /// The request, built without sending, so the checks read exactly what goes out.
    func request() throws -> YouSettingsRequest {
        switch self {
        case .syncIntegration(let id, _):
            let safe = try YouSettingsWire.segment(id)
            return YouSettingsRequest(method: "POST", path: "/api/integrations/" + safe + "/sync")
        case .removeIntegration(let id, _):
            let safe = try YouSettingsWire.segment(id)
            return YouSettingsRequest(method: "DELETE", path: "/api/integrations/" + safe)
        case .disconnectGoogle(let id, _):
            let safe = try YouSettingsWire.segment(id)
            return YouSettingsRequest(method: "DELETE", path: "/api/google/accounts/" + safe)
        case .imageLimit(let limit):
            guard (0...500).contains(limit) else { throw YouSettingsNotSent(plain: "The daily limit is 0 to 500 images.") }
            return YouSettingsRequest(method: "PUT", path: "/api/image-provider", json: ["daily_limit": limit])
        case .imageTest:
            return YouSettingsRequest(method: "POST", path: "/api/image-provider/test")
        case .imageRemove:
            return YouSettingsRequest(method: "DELETE", path: "/api/image-provider")
        case .vaultSync:
            return YouSettingsRequest(method: "POST", path: "/api/vault/sync")
        case .phoneOff:
            return YouSettingsRequest(method: "PUT", path: "/api/phone", json: ["enabled": false])
        case .phonePinOn:
            return YouSettingsRequest(method: "PUT", path: "/api/phone", json: ["require_pin": true])
        case .phoneOthersOff:
            return YouSettingsRequest(method: "PUT", path: "/api/phone", json: ["others_enabled": false])
        case .phoneBlock(let typed):
            let number = try YouSettingsWire.phoneNumber(typed)
            return YouSettingsRequest(method: "POST", path: "/api/phone/blocked", json: ["number": number, "blocked": true])
        case .sandboxDiscard(let id):
            let safe = try YouSettingsWire.segment(id)
            return YouSettingsRequest(method: "DELETE", path: "/api/sandbox/changes/" + safe)
        case .checkpointRestore(let id, let files):
            let safe = try YouSettingsWire.segment(id)
            guard !files.isEmpty else { throw YouSettingsNotSent(plain: "No file can be restored, so nothing was sent.") }
            let list: [[String: Any]] = files.map { ["root": $0.root, "path": $0.path] }
            return YouSettingsRequest(method: "POST", path: "/api/file-checkpoints/" + safe + "/restore", json: ["files": list])
        case .hookEnabled(let id, _, let on):
            let safe = try YouSettingsWire.segment(id)
            return YouSettingsRequest(method: "PATCH", path: "/api/hooks/" + safe, json: ["enabled": on])
        case .hookTest(let id, _):
            let safe = try YouSettingsWire.segment(id)
            return YouSettingsRequest(method: "POST", path: "/api/hooks/" + safe + "/test")
        case .hookDelete(let id, _):
            let safe = try YouSettingsWire.segment(id)
            return YouSettingsRequest(method: "DELETE", path: "/api/hooks/" + safe)
        case .hooksPaused(let paused):
            return YouSettingsRequest(method: "POST", path: "/api/hooks/pause", json: ["paused": paused])
        case .tabOff(let slug, _):
            let safe = try YouSettingsWire.segment(slug)
            return YouSettingsRequest(method: "POST", path: "/api/system/custom-tabs/" + safe + "/enabled", json: ["enabled": false])
        case .addonOff(let id, _):
            let safe = try YouSettingsWire.segment(id)
            return YouSettingsRequest(method: "POST", path: "/api/addons/" + safe, json: ["action": "disable"])
        }
    }

    /// What a change that did not go through says first.
    var failedWords: String {
        switch self {
        case .syncIntegration(_, let name): "\(name) did not sync."
        case .removeIntegration(_, let name): "\(name) was not removed."
        case .disconnectGoogle(_, let email): "\(email) was not disconnected."
        case .imageLimit: "The daily limit was not changed."
        case .imageTest: "The image connection was not tested."
        case .imageRemove: "The image connection was not removed."
        case .vaultSync: "The vault did not sync."
        case .phoneOff: "The phone line was not turned off."
        case .phonePinOn: "The PIN was not turned on."
        case .phoneOthersOff: "Calls to other people were not turned off."
        case .phoneBlock: "The number was not blocked."
        case .sandboxDiscard: "The changes were not discarded."
        case .checkpointRestore: "Nothing was restored."
        case .hookEnabled(_, let name, let on): "\(name) was not turned \(on ? "on" : "off")."
        case .hookTest(_, let name): "\(name) was not tested."
        case .hookDelete(_, let name): "\(name) was not deleted."
        case .hooksPaused(let paused): paused ? "Hooks were not paused." : "Hooks were not resumed."
        case .tabOff(_, let name): "\(name) was not turned off."
        case .addonOff(_, let name): "\(name) was not turned off."
        }
    }

    /// What a lost answer says: the desktop is read again and what it has is shown.
    var lostWords: String {
        switch self {
        case .imageTest, .hookTest: "No answer came, so it is not known whether the test ran."
        case .vaultSync: "No answer came. The vault may have synced; look at Notes on your desktop."
        default: "Your desktop did not confirm this. It was read again, and what it has now is shown."
        }
    }

    /// A 404 means what was asked is already true.
    var missingIsDone: Bool {
        switch self {
        case .removeIntegration, .disconnectGoogle, .sandboxDiscard, .hookDelete: true
        default: false
        }
    }

    /// One of every change the phone can send, for the checks. Applying sandbox changes is not among them: it
    /// writes code into Kairos itself, so it is done only on the desktop.
    static let examples: [YouSettingsChange] = [
        .syncIntegration(id: "a1", name: "A"), .removeIntegration(id: "a1", name: "A"), .disconnectGoogle(id: "g1", email: "a@example.com"),
        .imageLimit(5), .imageTest, .imageRemove, .vaultSync, .phoneOff, .phonePinOn, .phoneOthersOff, .phoneBlock("+15551234567"),
        .sandboxDiscard("sb1"), .checkpointRestore(id: "cp1", files: [YouSettingsRestoreFile(root: "r", path: "p")]),
        .hookEnabled(id: "h1", name: "H", on: false), .hookEnabled(id: "h1", name: "H", on: true), .hookTest(id: "h1", name: "H"),
        .hookDelete(id: "h1", name: "H"), .hooksPaused(true), .hooksPaused(false), .tabOff(slug: "t", name: "T"), .addonOff(id: "a", name: "A"),
    ]
}

// MARK: - The store

/// The paired desktop behind You > Integrations, Google, Image generation, Vault, Phone lines, the Administration pages,
/// the Tool Store and your tabs. Unpaired, nothing here runs and every screen shows its sample data. Paired, only what the
/// desktop sends is shown, and only the changes in `YouSettingsChange` are sent.
@Observable
final class YouSettingsLive {
    static let shared = YouSettingsLive(quiet: false)

    private(set) var loads: [YouSettingsPart: YouSettingsLoad] = [:]
    /// One plain sentence per part after a change that did not go through.
    var notice: [YouSettingsPart: String] = [:]
    /// Changes on their way (YouSettingsChange.key).
    private(set) var busy: Set<String> = []
    /// The last sentence a finished change said (also shown as the toast).
    private(set) var lastSaid: String?

    private(set) var integrations: [YouSettingsIntegration] = []
    private(set) var skippedIntegrations = 0
    private(set) var catalog: [YouSettingsCatalogItem] = []
    private(set) var googleConfigured: Bool?
    private(set) var googleAccounts: [YouSettingsGoogleAccount] = []
    private(set) var images: YouSettingsImages?
    private(set) var imageTestResult: String?
    private(set) var vaultFolder: String?
    private(set) var vaultResult: String?
    private(set) var phoneLine: YouSettingsPhoneLine?
    private(set) var calls: [YouSettingsCall] = []
    private(set) var blocked: [String] = []
    private(set) var facts: [YouSettingsFact] = []
    private(set) var logFiles: [YouSettingsLogFile] = []
    var logFilter = YouSettingsLogFilter()
    private(set) var logLines: [YouSettingsLogLine] = []
    private(set) var logExists = true
    /// "", "finished", "failed" or "stopped".
    var runOutcome = ""
    private(set) var runs: [YouSettingsRun] = []
    private(set) var sandbox: [YouSettingsSandboxChange] = []
    private(set) var sandboxDiffs: [String: String] = [:]
    private(set) var checkpoints: [YouSettingsCheckpoint] = []
    private(set) var checkpointFiles: [String: [YouSettingsCheckpointFile]] = [:]
    private(set) var detailLoads: [String: YouSettingsLoad] = [:]
    private(set) var hooks: [YouSettingsHook] = []
    private(set) var hooksPaused: Bool?
    private(set) var hookResult: [String: String] = [:]
    private(set) var skills: [YouSettingsSkill] = []
    private(set) var addons: [YouSettingsAddon] = []
    private(set) var tabs: [YouSettingsTab] = []
    private(set) var community: [YouSettingsCommunityItem] = []
    private(set) var communityStale = false
    /// False when the desktop has no saved community catalog at all (it was never opened there).
    private(set) var communitySaved = true
    /// What this phone switched off itself and may switch back on (see YouSettingsHookUndo).
    private(set) var hookUndo = YouSettingsHookUndo()

    @ObservationIgnored private var liveAccount = "sample"
    @ObservationIgnored private var reads: [YouSettingsPart: Int] = [:]
    /// A store made by the checks: no toast, no haptics, nothing kept on the phone.
    @ObservationIgnored private let quiet: Bool

    /// The parts only an admin may read (require_admin on the desktop).
    static let adminParts: Set<YouSettingsPart> = [.images, .diagnostics, .logFiles, .logs, .sandbox]

    /// Made directly only by the checks (quiet); the app uses `shared`.
    init(quiet: Bool = true) { self.quiet = quiet }

    // MARK: The connection

    static var isPaired: Bool { YouAccessLive.isPaired }
    static var isAdmin: Bool { YouAccessLive.isAdmin || (debugAdmin && !YouAccessLive.isPaired) }
    static var connectionKey: String { YouAccessLive.connectionKey }
    /// Debug pictures only: draw the admin-only buttons while unpaired. It never counts while paired.
    static var debugAdmin = false

    /// Restoring files needs this computer's permission on the desktop (admins always have it).
    static var canRestore: Bool { restoreAllowed(admin: isAdmin, machineAccess: YouAccessLive.shared.flags?.machineAccess) }

    nonisolated static func restoreAllowed(admin: Bool, machineAccess: Bool?) -> Bool { admin || machineAccess == true }

    private func stillLive(_ account: String) -> Bool {
        Self.isPaired && liveAccount == account && YouAccessLive.accountKey == account
    }

    /// Drop everything read from another desktop or account.
    func followConnection() {
        let key = YouAccessLive.accountKey
        guard key != liveAccount else { return }
        reset()
        liveAccount = key
        loadUndo()
    }

    // MARK: Undo kept on the phone

    private var undoKey: String? { quiet || liveAccount == "sample" ? nil : "you.settings.hookUndo." + liveAccount }

    private func loadUndo() {
        hookUndo = YouSettingsHookUndo()
        guard let key = undoKey, let data = UserDefaults.standard.data(forKey: key),
              let kept = try? JSONDecoder().decode(YouSettingsHookUndo.self, from: data) else { return }
        hookUndo = kept
    }

    private func setUndo(_ undo: YouSettingsHookUndo) {
        guard undo != hookUndo else { return }
        hookUndo = undo
        guard let key = undoKey else { return }
        if undo.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(undo) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Whether a change switches hooks off, so the hooks are read again just before it is sent.
    nonisolated static func switchesHooksOff(_ change: YouSettingsChange) -> Bool {
        switch change {
        case .hookEnabled(_, _, false), .hooksPaused(true): true
        default: false
        }
    }

    /// Run on a fresh read, just before a switch-off is sent. If the desktop shows it is already off (or paused), it was
    /// not this phone's doing: nothing is sent or noted, and the sentence to show comes back. Otherwise it is noted
    /// before the request goes out, so a lost answer never leaves it one-way; a read that shows it did not happen drops
    /// the note again (`pruneUndo`). So the phone only ever turns on what it turned off itself.
    @discardableResult
    func willSend(_ change: YouSettingsChange) -> String? {
        var undo = hookUndo
        switch change {
        case .hookEnabled(let id, let name, false):
            guard let hook = hooks.first(where: { $0.id == id }) else { return "\(name) is no longer on your desktop, so nothing was sent." }
            guard hook.enabled else { return "\(name) is already off on your desktop, so nothing was sent." }
            guard hook.isCommand else { return nil }
            undo.turnedOff[id] = hook.fingerprint
        case .hooksPaused(true):
            guard hooksPaused == false else { return "Hooks are already paused on your desktop, so nothing was sent." }
            undo.paused = true
        default:
            return nil
        }
        setUndo(undo)
        return nil
    }

    /// Keep only what is still switched off as this phone left it.
    private func pruneUndo() {
        var undo = hookUndo
        if hooksPaused != true { undo.paused = false }
        undo.turnedOff = undo.turnedOff.filter { id, mark in
            hooks.first(where: { $0.id == id }).map { !$0.enabled && $0.fingerprint == mark } ?? false
        }
        setUndo(undo)
    }

    private func reset() {
        loads = [:]; notice = [:]; busy = []; lastSaid = nil
        integrations = []; skippedIntegrations = 0; catalog = []
        googleConfigured = nil; googleAccounts = []
        images = nil; imageTestResult = nil
        vaultFolder = nil; vaultResult = nil
        phoneLine = nil; calls = []; blocked = []
        facts = []; logFiles = []; logFilter = YouSettingsLogFilter(); logLines = []; logExists = true
        runOutcome = ""; runs = []
        sandbox = []; sandboxDiffs = [:]; checkpoints = []; checkpointFiles = [:]; detailLoads = [:]
        hooks = []; hooksPaused = nil; hookResult = [:]
        skills = []; addons = []; tabs = []; community = []; communityStale = false; communitySaved = true
        hookUndo = YouSettingsHookUndo()
        reads = [:]
    }

    private func liveClient() throws -> APIClient {
        guard let client = Connection.shared.client else { throw APIError.notPaired }
        return client
    }

    func load(_ part: YouSettingsPart) -> YouSettingsLoad? { loads[part] }

    /// Read and shown: the part's content can be drawn (an empty list is a real answer).
    func ready(_ part: YouSettingsPart) -> Bool { loads[part] == .loaded }

    // MARK: Reading

    /// The GET for one part.
    func readRequest(_ part: YouSettingsPart) -> YouSettingsRequest {
        switch part {
        case .integrations: return YouSettingsRequest(method: "GET", path: "/api/integrations")
        case .catalog: return YouSettingsRequest(method: "GET", path: "/api/integrations/catalog")
        case .google: return YouSettingsRequest(method: "GET", path: "/api/google/status")
        case .images: return YouSettingsRequest(method: "GET", path: "/api/image-provider")
        case .vault: return YouSettingsRequest(method: "GET", path: "/api/settings")
        case .phoneLine: return YouSettingsRequest(method: "GET", path: "/api/phone")
        case .phoneCalls: return YouSettingsRequest(method: "GET", path: "/api/phone/outbound")
        case .diagnostics: return YouSettingsRequest(method: "GET", path: "/api/system/diagnostics")
        case .logFiles: return YouSettingsRequest(method: "GET", path: "/api/system/logs/files")
        case .logs:
            let filter = logFilter
            let text = filter.text.trimmingCharacters(in: .whitespaces)
            return YouSettingsRequest(method: "GET", path: "/api/system/logs", query: [
                "name": filter.file, "limit": "300",
                "level": filter.level.isEmpty ? nil : filter.level,
                "since": filter.since.isEmpty ? nil : filter.since,
                "text": text.isEmpty ? nil : String(text.prefix(200)),
            ])
        case .runs:
            return YouSettingsRequest(method: "GET", path: "/api/runs",
                                      query: ["limit": "100", "outcome": runOutcome.isEmpty ? nil : runOutcome])
        case .sandbox: return YouSettingsRequest(method: "GET", path: "/api/sandbox/changes")
        case .checkpoints: return YouSettingsRequest(method: "GET", path: "/api/file-checkpoints")
        case .hooks: return YouSettingsRequest(method: "GET", path: "/api/hooks")
        case .skills: return YouSettingsRequest(method: "GET", path: "/api/skills")
        case .addons: return YouSettingsRequest(method: "GET", path: "/api/addons")
        case .tabs: return YouSettingsRequest(method: "GET", path: "/api/system/tabs")
        case .community: return YouSettingsRequest(method: "GET", path: "/api/store/catalog", query: ["cache_only": "true"])
        }
    }

    /// Read one part. An older read never replaces a newer one, and a cancelled read changes nothing. `fresh` (a new
    /// filter) hides the old rows while the new ones are read, so they never sit under the new filter's label.
    func read(_ part: YouSettingsPart, fresh: Bool = false) async {
        followConnection()
        guard Self.isPaired else { return }
        let account = liveAccount
        let mine = (reads[part] ?? 0) + 1
        reads[part] = mine
        if fresh || loads[part] != .loaded { loads[part] = .loading }
        let request = readRequest(part)
        do {
            let data = try await liveClient().youSettingsData(request)
            guard stillLive(account), mine == reads[part] else { return }
            apply(part, .success(data))
        } catch {
            if error is CancellationError || Task.isCancelled { return }
            // An answer for a pairing that has ended never changes the connection.
            guard stillLive(account) else { return }
            Connection.shared.note(error)
            guard mine == reads[part] else { return }
            apply(part, .failure(error))
        }
    }

    /// Show one read's answer, or what went wrong. Also run by the checks with stubbed answers.
    func apply(_ part: YouSettingsPart, _ answer: Result<Data, Error>) {
        switch answer {
        case .failure(let error):
            if Self.adminParts.contains(part), case .server(status: 403, _)? = error as? APIError {
                loads[part] = .adminOnly
                // Nothing read for an admin is kept for a member.
                if part == .images { images = nil; imageTestResult = nil }
                return
            }
            loads[part] = .failed(Self.failure(part) + " " + error.plainWords)
        case .success(let data):
            do {
                try show(part, data)
                loads[part] = .loaded
            } catch {
                loads[part] = .failed(Self.failure(part) + " " + APIError.unreadable("").plain)
            }
        }
    }

    nonisolated static func failure(_ part: YouSettingsPart) -> String {
        switch part {
        case .integrations: "Your integrations could not be read."
        case .catalog: "The tool server catalog could not be read."
        case .google: "Your Google accounts could not be read."
        case .images: "The image connection could not be read."
        case .vault: "The vault settings could not be read."
        case .phoneLine: "The phone line could not be read."
        case .phoneCalls: "The calls and blocked numbers could not be read."
        case .diagnostics: "The diagnostics could not be read."
        case .logFiles: "The log files could not be read."
        case .logs: "The log could not be read."
        case .runs: "The runs could not be read."
        case .sandbox: "The sandbox changes could not be read."
        case .checkpoints: "The file checkpoints could not be read."
        case .hooks: "Your hooks could not be read."
        case .skills: "Your skills could not be read."
        case .addons: "The add-ons could not be read."
        case .tabs: "Your tabs could not be read."
        case .community: "The community catalog could not be read."
        }
    }

    private func show(_ part: YouSettingsPart, _ data: Data) throws {
        switch part {
        case .integrations:
            let read = try KJSON.decode(YouSettingsList<YouSettingsIntegrationDTO>.self, from: data)
            integrations = read.items.map(Self.integration)
            skippedIntegrations = read.skipped
        case .catalog:
            catalog = try KJSON.decode(YouSettingsList<YouSettingsCatalogDTO>.self, from: data).items.map(Self.catalogItem)
        case .google:
            showGoogle(try KJSON.decode(YouSettingsGoogleDTO.self, from: data))
        case .images:
            images = Self.images(try KJSON.decode(YouSettingsImagesDTO.self, from: data))
        case .vault:
            let read = try KJSON.decode(YouSettingsVaultDTO.self, from: data)
            vaultFolder = read.vaultDir?.string.flatMap(YouAccessWire.lastFolder)
        case .phoneLine:
            showPhone(try KJSON.decode(YouSettingsPhoneDTO.self, from: data))
        case .phoneCalls:
            let read = try KJSON.decode(YouSettingsCallsDTO.self, from: data)
            calls = read.calls.map(Self.call)
            blocked = read.blocked
        case .diagnostics:
            facts = Self.facts(try KJSON.decode(YouSettingsDiagnosticsDTO.self, from: data))
        case .logFiles:
            let read = try KJSON.decode(YouSettingsList<YouSettingsLogFileDTO>.self, from: data)
            logFiles = read.items.map { YouSettingsLogFile(name: $0.name, size: Self.size($0.size)) }
            if !logFiles.isEmpty, !logFiles.contains(where: { $0.name == logFilter.file }) { logFilter.file = logFiles[0].name }
        case .logs:
            let read = try KJSON.decode(YouSettingsLogsDTO.self, from: data)
            logExists = read.exists?.bool ?? true
            logLines = Self.lines(read)
        case .runs:
            runs = try KJSON.decode(YouSettingsList<YouSettingsRunDTO>.self, from: data).items.map(Self.run)
        case .sandbox:
            sandbox = try KJSON.decode(YouSettingsList<YouSettingsSandboxDTO>.self, from: data).items.map(Self.sandboxChange)
        case .checkpoints:
            checkpoints = try KJSON.decode(YouSettingsList<YouSettingsCheckpointDTO>.self, from: data).items
                .filter { $0.status?.string == "changed" }.map(Self.checkpoint)
        case .hooks:
            let read = try KJSON.decode(YouSettingsHooksDTO.self, from: data)
            hooks = read.hooks.map { Self.hook($0, events: read.events) }
            hooksPaused = read.paused?.bool
            pruneUndo()
        case .skills:
            skills = try KJSON.decode(YouSettingsList<YouSettingsSkillDTO>.self, from: data).items.map {
                YouSettingsSkill(id: $0.slug, about: $0.description?.string ?? "", problem: $0.error?.string)
            }
        case .addons:
            addons = try KJSON.decode(YouSettingsList<YouSettingsAddonDTO>.self, from: data).items
                .filter { !$0.id.hasPrefix("_") }
                .map { YouSettingsAddon(id: $0.id, name: $0.name?.string ?? $0.id, about: $0.description?.string ?? "",
                                        installed: $0.installed?.bool ?? false, enabled: $0.enabled?.bool ?? false) }
        case .tabs:
            tabs = try KJSON.decode(YouSettingsList<YouSettingsTabDTO>.self, from: data).items.map(Self.tab)
        case .community:
            let read = try KJSON.decode(YouSettingsCommunityDTO.self, from: data)
            community = read.items.map(Self.communityItem)
            communityStale = read.stale?.bool ?? false
            communitySaved = read.cached?.bool != false
        }
    }

    private func showGoogle(_ dto: YouSettingsGoogleDTO) {
        googleConfigured = dto.configured?.bool
        googleAccounts = dto.accounts.map { account in
            var uses: [String] = []
            if account.calendarConnected?.bool == true { uses.append("Calendar") }
            if account.canReadEmail?.bool == true { uses.append("reads mail") }
            if account.canSendEmail?.bool == true { uses.append("sends mail") }
            return YouSettingsGoogleAccount(id: account.id, email: account.email?.string ?? "A Google account",
                                            isDefault: account.`default`?.bool ?? false,
                                            problem: account.error?.string.flatMap { $0.isEmpty ? nil : $0 },
                                            uses: uses.isEmpty ? "Drive" : "Drive, " + uses.joined(separator: ", "))
        }
    }

    private func showPhone(_ dto: YouSettingsPhoneDTO) {
        guard let line = dto.connection, line.configured?.bool == true else {
            phoneLine = YouSettingsPhoneLine(configured: false, provider: "", number: nil, mobile: nil, host: nil, botID: nil,
                                             enabled: false, requirePin: true, pinSet: false, others: false, callsReady: false)
            return
        }
        let provider = line.provider?.string ?? ""
        phoneLine = YouSettingsPhoneLine(configured: true,
                                         provider: provider == "telnyx" ? "Telnyx" : provider == "twilio" ? "Twilio" : "A provider",
                                         number: YouSettingsWire.maskedNumber(line.number?.string),
                                         mobile: YouSettingsWire.maskedNumber(line.userNumber?.string),
                                         host: YouSettingsWire.host(line.publicUrl),
                                         botID: line.botId?.string,
                                         enabled: line.enabled?.bool ?? false,
                                         requirePin: line.requirePin?.bool ?? true,
                                         pinSet: line.pinSet?.bool ?? false,
                                         others: line.othersEnabled?.bool ?? false,
                                         callsReady: line.callsReady?.bool ?? false)
    }

    // MARK: Shaping (also run by the checks)

    nonisolated static func integration(_ dto: YouSettingsIntegrationDTO) -> YouSettingsIntegration {
        let kind = dto.kind?.string ?? ""
        let local = dto.mcpType?.string == "stdio" || dto.reaManaged?.bool == true
        var kindWord: String
        switch kind {
        case "caldav_calendar": kindWord = "Calendar (CalDAV)"
        case "carddav_contacts": kindWord = "Contacts (CardDAV)"
        case "ical_feed": kindWord = "Calendar feed (iCal)"
        case "api_service": kindWord = "API service"
        case "mcp_server": kindWord = local ? "Tool server, runs on your desktop" : "Tool server"
        default: kindWord = "Connection"
        }
        let host = YouSettingsWire.host(dto.url) ?? YouSettingsWire.host(dto.baseUrl)
        var status = "Added"
        var tone = YouSettingsTone.muted
        if dto.enabled?.bool == false {
            status = "Off"
        } else if kind == "mcp_server" {
            let state = dto.status?["state"]?.string
            if dto.auth?.string == "oauth", dto.signedIn?.bool == false || state == "signed_out" {
                status = "Needs sign-in"; tone = .warn
            } else if state == "ok" {
                let tools = YouSettingsWire.count(dto.status?["tools"])
                status = tools.map { $0 == 1 ? "1 tool" : "\($0) tools" } ?? "Working"; tone = .ok
            } else if state == "error" {
                status = "Not working"; tone = .bad
            } else {
                status = "Not checked"
            }
        } else if ["caldav_calendar", "carddav_contacts", "ical_feed"].contains(kind) {
            if let count = YouSettingsWire.count(dto.lastSyncedCount) {
                status = "\(count) synced"; tone = .ok
            } else {
                status = "Not synced yet"
            }
        } else {
            status = "Connected"; tone = .ok
        }
        return YouSettingsIntegration(id: dto.id, name: dto.name?.string ?? "A connection", kind: kind, kindWord: kindWord,
                                      host: host, status: status, tone: tone,
                                      canSync: ["caldav_calendar", "carddav_contacts", "ical_feed"].contains(kind),
                                      localCommand: local)
    }

    nonisolated static func catalogItem(_ dto: YouSettingsCatalogDTO) -> YouSettingsCatalogItem {
        let how: String
        if dto.transport?.string == "stdio" {
            how = "Runs on your desktop"
        } else if dto.auth?.string == "oauth" {
            how = "Web address with a sign-in"
        } else {
            how = "Web address"
        }
        return YouSettingsCatalogItem(id: dto.id, name: dto.name?.string ?? dto.id, about: dto.description?.string ?? "",
                                      how: how, added: dto.added?.bool ?? false)
    }

    nonisolated static func images(_ dto: YouSettingsImagesDTO) -> YouSettingsImages {
        let provider: String
        switch dto.kind?.string {
        case "openai": provider = "OpenAI"
        case "xai": provider = "xAI"
        case "compatible": provider = "A compatible server"
        default: provider = "Not set"
        }
        return YouSettingsImages(configured: dto.configured?.bool ?? false, provider: provider,
                                 host: YouSettingsWire.host(dto.baseUrl), model: dto.model?.string,
                                 limit: YouSettingsWire.count(dto.dailyLimit) ?? 0, used: YouSettingsWire.count(dto.usedToday) ?? 0)
    }

    nonisolated static func call(_ dto: YouSettingsCallDTO) -> YouSettingsCall {
        let who = dto.who?.string.flatMap { $0.isEmpty ? nil : $0 } ?? YouSettingsWire.maskedNumber(dto.to?.string) ?? "Someone"
        var detail: [String] = []
        if let bot = dto.botName?.string, !bot.isEmpty { detail.append(bot) }
        if let status = dto.status?.string, !status.isEmpty { detail.append(status.replacingOccurrences(of: "_", with: " ")) }
        if let at = YouAccessWire.time(dto.createdAt) { detail.append(YouAccessLive.day(at)) }
        let topic = dto.topic?.string ?? ""
        return YouSettingsCall(id: dto.id, title: topic.isEmpty ? who : "\(who): \(topic)", detail: detail.joined(separator: " · "),
                               summary: dto.summary?.string.flatMap { $0.isEmpty ? nil : $0 })
    }

    nonisolated static func size(_ value: JSONValue?) -> String {
        guard let bytes = YouSettingsWire.count(value) else { return "size not known" }
        if bytes == 0 { return "empty" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    nonisolated static func facts(_ dto: YouSettingsDiagnosticsDTO) -> [YouSettingsFact] {
        func number(_ value: JSONValue?) -> String { YouSettingsWire.count(value).map(String.init) ?? "Not known" }
        return [
            YouSettingsFact(title: "Vault", value: dto.vaultExists?.bool == true ? "Found" : dto.vaultExists?.bool == false ? "Missing" : "Not known"),
            YouSettingsFact(title: "Chats", value: number(dto.sessionsCount)),
            YouSettingsFact(title: "Notes", value: number(dto.notesCount)),
            YouSettingsFact(title: "Automations", value: number(dto.tasksCount)),
            YouSettingsFact(title: "Skills", value: number(dto.skillsCount)),
            YouSettingsFact(title: "Model connections", value: number(dto.modelEndpointsCount)),
            YouSettingsFact(title: "Data on disk", value: size(dto.dataDirBytes)),
            YouSettingsFact(title: "Discord", value: dto.discordConfigured?.bool == true ? "Set up" : "Not set up"),
        ]
    }

    /// Log lines, newest last, with what looks secret masked. Long lines are cut.
    nonisolated static func lines(_ dto: YouSettingsLogsDTO) -> [YouSettingsLogLine] {
        dto.entries.enumerated().map { index, entry in
            let text = youSettingsMasked(entry.text?.string ?? "")
            return YouSettingsLogLine(id: index, level: entry.level?.string ?? "INFO",
                                      text: text.count > 600 ? String(text.prefix(600)) + "…" : text)
        }
    }

    nonisolated static func run(_ dto: YouSettingsRunDTO) -> YouSettingsRun {
        let surfaces = ["chat": "Chat", "task": "Task", "card": "Card", "goal": "Goal", "helper": "Helper", "swarm": "Swarm", "detached": "Background"]
        let surface = surfaces[dto.surface?.string ?? ""] ?? "Run"
        let label = dto.label?.string ?? ""
        let outcome = dto.outcome?.string ?? ""
        let tone: YouSettingsTone = outcome == "finished" ? .ok : outcome == "failed" ? .bad : outcome == "stopped" ? .warn : .working
        var detail: [String] = []
        if let start = YouAccessWire.time(dto.startedAt) {
            detail.append(YouAccessLive.day(start))
            if let end = YouAccessWire.time(dto.endedAt), end >= start { detail.append("\(Int(end.timeIntervalSince(start).rounded()))s") }
        }
        if let model = dto.model?.string, !model.isEmpty { detail.append(model) }
        detail.append(YouSettingsWire.count(dto.totalTokens).map { "\($0) tokens" } ?? "tokens not reported")
        if let tools = YouSettingsWire.count(dto.toolCalls), tools > 0 { detail.append(tools == 1 ? "1 tool" : "\(tools) tools") }
        let word = outcome.isEmpty ? "Running" : String(outcome.prefix(1)).uppercased() + String(outcome.dropFirst())
        return YouSettingsRun(id: dto.id, title: label.isEmpty ? surface : "\(surface): \(label)", outcome: word, tone: tone,
                              detail: detail.joined(separator: " · "))
    }

    nonisolated static func sandboxChange(_ dto: YouSettingsSandboxDTO) -> YouSettingsSandboxChange {
        YouSettingsSandboxChange(id: dto.id, when: YouAccessLive.day(YouAccessWire.time(dto.created)),
                                 applicable: dto.applicable?.bool ?? false,
                                 files: dto.changes.map { "\($0.status?.string ?? "changed"): \($0.path)" })
    }

    nonisolated static func checkpoint(_ dto: YouSettingsCheckpointDTO) -> YouSettingsCheckpoint {
        let count = dto.roots.reduce(0) { $0 + $1.changes.count }
        let restored = dto.roots.reduce(0) { sum, root in sum + root.changes.filter { $0.restoredAt != nil && $0.restoredAt?.isNull == false }.count }
        var detail = [YouAccessLive.day(YouAccessWire.time(dto.created)), count == 1 ? "1 file" : "\(count) files"]
        if restored > 0 { detail.append("\(restored) restored") }
        let folders = dto.roots.compactMap { YouAccessWire.lastFolder($0.path) }
        if !folders.isEmpty { detail.append("in " + folders.joined(separator: ", ")) }
        return YouSettingsCheckpoint(id: dto.id, source: dto.source?.string ?? "A model turn", detail: detail.joined(separator: " · "),
                                     overlap: dto.overlap?.bool ?? false)
    }

    nonisolated static func checkpointFiles(_ dto: YouSettingsCheckpointDTO) -> [YouSettingsCheckpointFile] {
        dto.roots.flatMap { root in
            root.changes.map { change in
                YouSettingsCheckpointFile(root: root.path, folder: YouAccessWire.lastFolder(root.path) ?? "A folder", path: change.path,
                                          state: change.restoreState?.string ?? (change.restoredAt?.isNull == false && change.restoredAt != nil ? "restored" : "changed_since"),
                                          added: change.before == nil || change.before?.isNull == true || change.before?.string == "")
            }
        }
    }

    nonisolated static func hook(_ dto: YouSettingsHookDTO, events: [String: String]) -> YouSettingsHook {
        let action = dto.action?.string ?? ""
        let does: String
        switch action {
        case "webhook": does = "Posts to a web address"
        case "vault_note": does = "Adds a line to a vault note"
        case "channel": does = "Sends to a channel"
        case "command": does = "Runs a command on your desktop"
        default: does = "Does a step of your own"
        }
        let eventID = dto.event?.string ?? ""
        let runs = dto.log.prefix(10).enumerated().map { index, entry in
            let word = outcomeWord(entry.outcome?.string)
            var detail: [String] = []
            if let at = YouAccessWire.time(entry.at) { detail.append(YouAccessLive.day(at)) }
            if let text = entry.detail?.string, !text.isEmpty { detail.append(youAccessMasked(String(text.prefix(200)))) }
            return YouSettingsHookRun(id: index, title: events[entry.event?.string ?? ""] ?? eventID, detail: detail.joined(separator: " · "),
                                      word: word.0, tone: word.1)
        }
        let last = YouAccessWire.time(dto.lastRunAt).map { "last ran " + YouAccessLive.day($0) } ?? "not run yet"
        let scope = (dto.agentId?.string ?? "") + "/" + (dto.source?.string ?? "")
        return YouSettingsHook(id: dto.id, name: dto.name?.string ?? "A hook", enabled: dto.enabled?.bool ?? false,
                               event: events[eventID] ?? (eventID.isEmpty ? "An event" : eventID), does: does,
                               isCommand: action == "command" || action.isEmpty, lastRun: last, runs: Array(runs),
                               eventID: eventID, action: action, toolPattern: dto.toolPattern?.string ?? "", scope: scope)
    }

    nonisolated static func outcomeWord(_ outcome: String?) -> (String, YouSettingsTone) {
        switch outcome {
        case "ok": ("OK", .ok)
        case "blocked": ("Blocked", .warn)
        case "failed": ("Failed", .bad)
        case "timeout": ("Timed out", .bad)
        case "skipped": ("Skipped", .muted)
        case nil, "": ("Done", .muted)
        default: (outcome ?? "", .muted)
        }
    }

    nonisolated static func tab(_ dto: YouSettingsTabDTO) -> YouSettingsTab {
        let status = dto.status?.string ?? ""
        let word: String
        let tone: YouSettingsTone
        switch status {
        case "on": word = "On"; tone = .ok
        case "off": word = "Off"; tone = .muted
        case "pending": word = "Waiting for approval"; tone = .warn
        default: word = status.isEmpty ? "Not known" : status.capitalized; tone = .muted
        }
        var about = dto.blurb?.string ?? dto.description?.string ?? ""
        if let reason = dto.reason?.string, !reason.isEmpty, reason.lowercased() != word.lowercased() { about = about.isEmpty ? reason : about + " " + reason }
        return YouSettingsTab(id: dto.slug, name: dto.name?.string ?? dto.slug, about: about,
                              userTab: dto.kind?.string == "user", status: word, tone: tone, on: status == "on")
    }

    nonisolated static func communityItem(_ dto: YouSettingsCommunityItemDTO) -> YouSettingsCommunityItem {
        let word: String
        let tone: YouSettingsTone
        if dto.turnedOff?.bool == true {
            word = "Turned off"; tone = .bad
        } else if dto.updateAvailable?.bool == true {
            word = "Update available"; tone = .warn
        } else if dto.installed?.bool == true {
            word = "Installed"; tone = .ok
        } else if dto.installBlocked?.bool == true {
            word = "Revoked"; tone = .bad
        } else {
            word = "Community"; tone = .muted
        }
        var about = dto.description?.string ?? ""
        let kind = dto.kind?.string ?? ""
        if !kind.isEmpty { about = about.isEmpty ? kind.capitalized : kind.capitalized + " · " + about }
        return YouSettingsCommunityItem(id: (dto.kind?.string ?? "") + ":" + dto.slug, name: dto.name?.string ?? dto.slug,
                                        about: about, status: word, tone: tone)
    }

    // MARK: Details

    func readSandboxDiff(_ id: String) async {
        followConnection()
        guard Self.isPaired, sandboxDiffs[id] == nil else { return }
        let account = liveAccount
        detailLoads["sandbox:" + id] = .loading
        do {
            let safe = try YouSettingsWire.segment(id)
            let data = try await liveClient().youSettingsData(YouSettingsRequest(method: "GET", path: "/api/sandbox/changes/" + safe))
            guard stillLive(account) else { return }
            applySandboxDiff(id, .success(data))
        } catch {
            if error is CancellationError { return }
            guard stillLive(account) else { return }
            applySandboxDiff(id, .failure(error))
        }
    }

    func applySandboxDiff(_ id: String, _ answer: Result<Data, Error>) {
        switch answer {
        case .success(let data):
            guard let read = try? KJSON.decode(YouSettingsDiffDTO.self, from: data) else {
                detailLoads["sandbox:" + id] = .failed("The changes could not be read. " + APIError.unreadable("").plain)
                return
            }
            let text = read.diff?.string ?? ""
            // A change to a config or .env file can hold a key: masked like log lines.
            sandboxDiffs[id] = text.isEmpty ? "No text changes (binary files only)." : youSettingsMasked(String(text.prefix(20_000)))
            detailLoads["sandbox:" + id] = .loaded
        case .failure(let error):
            detailLoads["sandbox:" + id] = .failed("The changes could not be read. " + error.plainWords)
        }
    }

    func readCheckpoint(_ id: String) async {
        followConnection()
        guard Self.isPaired else { return }
        let account = liveAccount
        if checkpointFiles[id] == nil { detailLoads["checkpoint:" + id] = .loading }
        do {
            let safe = try YouSettingsWire.segment(id)
            let data = try await liveClient().youSettingsData(YouSettingsRequest(method: "GET", path: "/api/file-checkpoints/" + safe))
            guard stillLive(account) else { return }
            applyCheckpoint(id, .success(data))
        } catch {
            if error is CancellationError { return }
            guard stillLive(account) else { return }
            applyCheckpoint(id, .failure(error))
        }
    }

    func applyCheckpoint(_ id: String, _ answer: Result<Data, Error>) {
        switch answer {
        case .success(let data):
            guard let read = try? KJSON.decode(YouSettingsCheckpointDTO.self, from: data) else {
                detailLoads["checkpoint:" + id] = .failed("The files could not be read. " + APIError.unreadable("").plain)
                return
            }
            checkpointFiles[id] = Self.checkpointFiles(read)
            detailLoads["checkpoint:" + id] = .loaded
        case .failure(let error):
            detailLoads["checkpoint:" + id] = .failed("The files could not be read. " + error.plainWords)
        }
    }

    // MARK: Changes

    /// Send one change, once. Nothing is put back blind: the part is read again afterwards and what the desktop has is
    /// shown. A second tap while it is on its way sends nothing.
    func perform(_ change: YouSettingsChange) async {
        followConnection()
        guard Self.isPaired, allowed(change) else { return }
        let key = change.key
        guard !busy.contains(key) else { return }
        let account = liveAccount
        busy.insert(key)
        notice[change.part] = nil
        if Self.switchesHooksOff(change) {
            // Read the hooks again first, so a list that went stale never makes the phone note a hook (or a pause) as
            // its own when the desktop had already switched it off.
            await read(.hooks)
            guard stillLive(account) else { busy.remove(key); return }
            guard loads[.hooks] == .loaded else {
                busy.remove(key)
                notice[.hooks] = "Your hooks could not be read again, so nothing was sent."
                return
            }
            if let refused = willSend(change) {
                busy.remove(key)
                notice[.hooks] = refused
                return
            }
        }
        let answer: Result<Data, Error>
        do {
            answer = .success(try await liveClient().youSettingsData(try change.request()))
        } catch {
            answer = .failure(error)
        }
        // Freed first, so a pairing that ended (and came back as the same account) never leaves the button stuck.
        busy.remove(key)
        guard stillLive(account) else { return }
        if case .failure(let error) = answer, !(error is YouSettingsNotSent) { Connection.shared.note(error) }
        guard stillLive(account) else { return }
        applyChange(change, answer)
        await read(change.part)
        if case .checkpointRestore(let id, _) = change { await readCheckpoint(id) }
    }

    /// The phone's own limits, checked again here so no screen can send past them.
    func allowed(_ change: YouSettingsChange) -> Bool {
        switch change {
        case .hookEnabled(let id, _, let on):
            // A command hook runs a program on the desktop: the phone turns one on only if it turned it off itself.
            guard on else { return true }
            guard let hook = hooks.first(where: { $0.id == id }) else { return false }
            return !hook.isCommand || canTurnBackOn(hook)
        case .hookTest(let id, _):
            return hooks.first(where: { $0.id == id }).map { !$0.isCommand } ?? false
        case .hooksPaused(let paused):
            return paused || canResumeHooks
        case .phonePinOn:
            return phoneLine?.pinSet == true
        case .checkpointRestore:
            return quiet || Self.canRestore
        default:
            return true
        }
    }

    /// Resuming starts command hooks again: only when none is on, or when this phone made the pause itself.
    var canResumeHooks: Bool { hookUndo.paused || !hooks.contains { $0.enabled && $0.isCommand } }

    /// A command hook this phone turned off, unchanged since: the phone may turn it back on.
    func canTurnBackOn(_ hook: YouSettingsHook) -> Bool {
        !hook.enabled && hook.isCommand && hookUndo.turnedOff[hook.id] == hook.fingerprint
    }

    /// What Pause all stops guarding, for its confirm.
    func pauseWords() -> String {
        let guards = hooks.filter { $0.enabled && $0.isGuard }.map(\.name)
        let undo = "You can resume them from this \(Device.noun)."
        guard let last = guards.last else { return "Every hook stops until they are resumed. " + undo }
        let names = guards.count == 1 ? last : guards.dropLast().joined(separator: ", ") + " and " + last
        return "\(names) \(guards.count == 1 ? "stops" : "stop") checking tool calls before they run, so those calls go ahead unchecked. "
            + "Every other hook stops too. " + undo
    }

    /// What turning one hook off stops, for its confirm.
    nonisolated static func offWords(_ hook: YouSettingsHook) -> String {
        let undo = "You can turn it back on from this \(Device.noun)."
        if hook.isGuard {
            let what = hook.toolPattern.isEmpty ? "every tool call" : "\(hook.toolPattern) tool calls"
            return "It stops checking \(what) before they run, so they go ahead unchecked. " + undo
        }
        return "It stops running until it is turned on again. " + undo
    }

    /// What Restore does, for its confirm: files the turn added are deleted.
    nonisolated static func restoreWords(_ files: [YouSettingsCheckpointFile]) -> String {
        let added = files.filter(\.added).count
        let back = files.count - added
        var words: [String] = []
        if back > 0 {
            words.append(back == 1 ? "1 file on your desktop goes back to how it was before this turn."
                         : "\(back) files on your desktop go back to how they were before this turn.")
        }
        if added > 0 {
            words.append(added == 1 ? "1 file this turn added is deleted." : "\(added) files this turn added are deleted.")
        }
        return words.joined(separator: " ")
    }

    /// Show what a change's answer says. Also run by the checks with stubbed answers.
    func applyChange(_ change: YouSettingsChange, _ answer: Result<Data, Error>) {
        let part = change.part
        switch answer {
        case .success(let data):
            do {
                let words = try showChange(change, data)
                say(words)
            } catch {
                notice[part] = "Your desktop answered, but the answer could not be read. It was read again, and what it has now is shown."
            }
        case .failure(let error):
            if change.missingIsDone, case .server(status: 404, _)? = error as? APIError {
                settleGone(change)
                say(doneWords(change))
                return
            }
            if Self.wasRefused(error) {
                notice[part] = change.failedWords + " " + Self.words(error)
            } else {
                notice[part] = change.lostWords + " " + error.plainWords
            }
        }
    }

    private func say(_ text: String) {
        lastSaid = text
        guard !quiet else { return }
        Haptics.success()
        YouStore.shared.say(text)
    }

    /// The desktop refused (or it was never sent), so it certainly did not happen.
    nonisolated static func wasRefused(_ error: Error) -> Bool {
        if error is YouSettingsNotSent { return true }
        guard let api = error as? APIError else { return false }
        switch api {
        case .notPaired, .badAddress, .unauthorized: return true
        case .server(let status, _): return (400..<500).contains(status)
        case .offline, .unreadable: return false
        }
    }

    nonisolated static func words(_ error: Error) -> String {
        (error as? YouSettingsNotSent)?.plain ?? error.plainWords
    }

    private func settleGone(_ change: YouSettingsChange) {
        switch change {
        case .removeIntegration(let id, _): integrations.removeAll { $0.id == id }
        case .disconnectGoogle(let id, _): googleAccounts.removeAll { $0.id == id }
        case .sandboxDiscard(let id): sandbox.removeAll { $0.id == id }
        case .hookDelete(let id, _): hooks.removeAll { $0.id == id }
        default: break
        }
    }

    private func doneWords(_ change: YouSettingsChange) -> String {
        switch change {
        case .syncIntegration(_, let name): "\(name) synced."
        case .removeIntegration(_, let name): "\(name) is removed."
        case .disconnectGoogle(_, let email): "\(email) is disconnected."
        case .imageLimit(let limit): "The daily limit is \(limit) images."
        case .imageTest: imageTestResult ?? "Tested."
        case .imageRemove: "The image connection is removed."
        case .vaultSync: vaultResult ?? "Synced."
        case .phoneOff: "The phone line is off."
        case .phonePinOn: "Incoming calls ask for the PIN."
        case .phoneOthersOff: "Bots no longer call other people."
        case .phoneBlock: "Bots will not call that number."
        case .sandboxDiscard: "The changes are discarded."
        case .checkpointRestore(_, let files): files.count == 1 ? "1 file is restored." : "\(files.count) files are restored."
        case .hookEnabled(_, let name, let on): "\(name) is \(on ? "on" : "off")."
        case .hookTest(let id, _): hookResult[id] ?? "Tested."
        case .hookDelete(_, let name): "\(name) is deleted."
        case .hooksPaused(let paused): paused ? "All hooks are paused." : "Hooks are running again."
        case .tabOff(_, let name): "\(name) is off."
        case .addonOff(_, let name): "\(name) is off."
        }
    }

    private func showChange(_ change: YouSettingsChange, _ data: Data) throws -> String {
        switch change {
        case .syncIntegration(_, let name):
            let read = try KJSON.decode(YouSettingsSyncedDTO.self, from: data)
            if let count = YouSettingsWire.count(read.count) { return "\(name) synced: \(count == 1 ? "1 item" : "\(count) items")." }
        case .removeIntegration, .disconnectGoogle, .sandboxDiscard, .hookDelete:
            settleGone(change)
            if case .disconnectGoogle = change, let read = try? KJSON.decode(YouSettingsGoogleDTO.self, from: data) { showGoogle(read) }
        case .imageLimit, .imageRemove:
            images = Self.images(try KJSON.decode(YouSettingsImagesDTO.self, from: data))
        case .imageTest:
            let read = try KJSON.decode(YouSettingsTestedDTO.self, from: data)
            imageTestResult = read.ok?.bool == true
                ? "The image connection works."
                : "The image connection did not work. " + (read.error?.string ?? "")
        case .vaultSync:
            let read = try KJSON.decode(YouSettingsVaultSyncedDTO.self, from: data)
            var parts: [String] = []
            if let n = YouSettingsWire.count(read.imported), n > 0 { parts.append("\(n) added") }
            if let n = YouSettingsWire.count(read.updated), n > 0 { parts.append("\(n) updated") }
            if let n = YouSettingsWire.count(read.removed), n > 0 { parts.append("\(n) removed") }
            vaultResult = parts.isEmpty ? "Notes already match your vault." : "Synced: " + parts.joined(separator: ", ") + "."
        case .phoneOff, .phonePinOn, .phoneOthersOff:
            showPhone(try KJSON.decode(YouSettingsPhoneDTO.self, from: data))
        case .phoneBlock:
            blocked = try KJSON.decode(YouSettingsBlockedDTO.self, from: data).blocked
        case .checkpointRestore(let id, _):
            checkpointFiles[id] = nil
        case .hookEnabled(let id, _, _):
            let read = try KJSON.decode(YouSettingsHookDTO.self, from: data)
            if let index = hooks.firstIndex(where: { $0.id == id }) { hooks[index].enabled = read.enabled?.bool ?? hooks[index].enabled }
        case .hookTest(let id, _):
            let read = try KJSON.decode(YouSettingsHookTestedDTO.self, from: data)
            if let reason = read.blocked?.string, !reason.isEmpty {
                hookResult[id] = "It would block: " + youAccessMasked(reason)
            } else {
                let word = Self.outcomeWord(read.outcome?.string).0
                let detail = read.detail?.string.flatMap { $0.isEmpty ? nil : youAccessMasked(String($0.prefix(200))) }
                hookResult[id] = "Test: " + word + (detail.map { ", " + $0 } ?? "") + "."
            }
        case .hooksPaused:
            hooksPaused = try KJSON.decode(YouSettingsPausedDTO.self, from: data).paused?.bool
        case .tabOff(let slug, _):
            if let index = tabs.firstIndex(where: { $0.id == slug }) { tabs[index].on = false; tabs[index].status = "Off"; tabs[index].tone = .muted }
        case .addonOff(let id, _):
            if let index = addons.firstIndex(where: { $0.id == id }) { addons[index].enabled = false }
        }
        return doneWords(change)
    }

    // MARK: Pictures

    /// Debug pictures only: fill every part from the bundled samples, as if a desktop had answered. Never while paired.
    func debugFill(failing: Set<YouSettingsPart> = []) {
        guard !Self.isPaired else { return }
        let samples: [YouSettingsPart: String] = [
            .integrations: YouSettingsSamples.integrations, .catalog: YouSettingsSamples.catalog,
            .google: YouSettingsSamples.google, .images: YouSettingsSamples.images, .vault: YouSettingsSamples.settings,
            .phoneLine: YouSettingsSamples.phone, .phoneCalls: YouSettingsSamples.calls,
            .diagnostics: YouSettingsSamples.diagnostics, .logFiles: YouSettingsSamples.logFiles, .logs: YouSettingsSamples.logs,
            .runs: YouSettingsSamples.runs, .sandbox: YouSettingsSamples.sandbox, .checkpoints: YouSettingsSamples.checkpoints,
            .hooks: YouSettingsSamples.hooks, .skills: YouSettingsSamples.skills, .addons: YouSettingsSamples.addons,
            .tabs: YouSettingsSamples.tabs, .community: YouSettingsSamples.community,
        ]
        for (part, text) in samples {
            if failing.contains(part) {
                apply(part, .failure(APIError.offline("Your desktop did not answer. Check that Kairos is open and remote access is on.")))
            } else {
                apply(part, .success(Data(text.utf8)))
            }
        }
        applyCheckpoint("cp1", .success(Data(YouSettingsSamples.checkpointDetail.utf8)))
        applySandboxDiff("sb1", .success(Data(YouSettingsSamples.sandboxDiff.utf8)))
    }

    /// Debug pictures only: show what this phone switched off itself, as if it had paused hooks and turned some off.
    func debugUndo(off ids: [String], paused: Bool) {
        guard !Self.isPaired else { return }
        if paused { hooksPaused = true }
        for id in ids { if let index = hooks.firstIndex(where: { $0.id == id }) { hooks[index].enabled = false } }
        var undo = YouSettingsHookUndo()
        undo.paused = paused
        for id in ids { if let hook = hooks.first(where: { $0.id == id }) { undo.turnedOff[id] = hook.fingerprint } }
        hookUndo = undo
    }
}

// MARK: - Lines

/// The loading note, the failure with Try again, or the member line for one part; nothing once it is read.
struct YouSettingsLoadLine: View {
    let part: YouSettingsPart
    let loading: String
    private let live = YouSettingsLive.shared

    var body: some View {
        switch live.load(part) {
        case .failed(let text)?:
            YouAccessLine(text: text, action: "Try again") {
                Task { await live.read(part) }
            }
        case .adminOnly?:
            YouAccessLine(text: "Only an admin account can see this. Ask an admin to look on the desktop.")
        case .loaded?:
            EmptyView()
        default:
            YouAccessLine(text: loading)
        }
    }
}

/// What a change that did not go through left behind, as one sentence.
struct YouSettingsNoticeLine: View {
    let part: YouSettingsPart
    private let live = YouSettingsLive.shared

    var body: some View {
        if let text = live.notice[part] {
            NoteText(text: text, symbol: "exclamationmark.triangle")
        }
    }
}

/// A read-only row that says where a setting is changed and why.
struct YouSettingsDesktopRow: View {
    let title: String
    let reason: String
    var symbol = "desktopcomputer"

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.inkFaint)
                .frame(width: 26)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KFont.ui(16)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(reason).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

/// A small text button for a change that may be on its way.
struct YouSettingsChangeButton: View {
    let change: YouSettingsChange
    let title: String
    var working = "Sending..."
    var danger = false
    var prominent = false
    let action: () -> Void
    private let live = YouSettingsLive.shared

    var body: some View {
        let busy = live.busy.contains(change.key)
        YouPillButton(title: busy ? working : title, prominent: prominent && !busy, danger: danger && !busy) {
            if !busy { action() }
        }
        .opacity(busy ? 0.6 : 1)
        .accessibilityHint(busy ? "Waiting for your desktop" : "")
    }
}

extension YouSettingsTone {
    var pill: StatusPill.Tone {
        switch self {
        case .ok: .ok
        case .warn: .warn
        case .bad: .bad
        case .muted: .muted
        case .working: .working
        }
    }
}
