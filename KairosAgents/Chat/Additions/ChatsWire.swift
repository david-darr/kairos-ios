import Foundation

// Archived chats, a bot in a chat, and a bot that picks its model for each job. All three are off on a desktop until
// its owner turns them on, and an older desktop has none of them: each part of the app shows only what this list names.

/// The desktop's calls for the three additions. Paired, they go to the desktop; in the sample they are answered by a
/// made-up desktop on the phone (`ChatsStandIn`), as the same JSON through the same shapes.
enum ChatsWire {
    static var sample: Bool { Connection.shared.usesSampleData }

    static func ask<T: Decodable>(_ method: String = "GET", _ path: String, query: [String: String?] = [:],
                                  json: [String: Any]? = nil) async throws -> T {
        if sample {
            let data = try await ChatsStandIn.shared.answer(method, path, query: query, json: json)
            return try KJSON.decode(T.self, from: data)
        }
        guard let client = Connection.shared.client else { throw APIError.notPaired }
        return try await client.request(method, path, query: query, json: json)
    }

    /// An answer that lasts, which a real desktop takes only when it is sent twice (APIClient.confirmed).
    static func confirmed<T: Decodable>(_ path: String) async throws -> T {
        if sample { return try await ask("POST", path, json: [:]) }
        guard let client = Connection.shared.client else { throw APIError.notPaired }
        return try await client.confirmed(path)
    }

    /// One id inside a path. The desktop's ids are letters, digits and a few marks, never a slash.
    static func part(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.:"))) ?? id
    }

    /// The desktop's own sentence for a refusal (4xx), or nil when it did not answer.
    static func refusal(_ error: Error) -> String? {
        guard let error = error as? APIError, case .server(let status, let detail) = error, (400..<500).contains(status) else { return nil }
        guard !detail.isEmpty else { return nil }
        return detail.hasSuffix(".") || detail.hasSuffix("?") ? detail : detail + "."
    }

    /// What a desktop shows on its own screen only: it answers a paired phone 403 (core/phone_devices.py).
    enum DeskOnly: String { case access, chats }
    private static var kept: Set<String> = []

    /// This desktop has refused it, so it is not asked for again until the app starts again. A desktop that opens it later is
    /// then read as any other.
    static func keeps(_ what: DeskOnly) -> Bool { kept.contains("\(what.rawValue)|\(SearchLiveModel.accountKey)") }

    /// Reads it, or nil where the desktop keeps it to itself.
    static func askUnlessKept<T: Decodable>(_ what: DeskOnly, _ path: String, query: [String: String?] = [:]) async throws -> T? {
        guard !keeps(what) else { return nil }
        let account = SearchLiveModel.accountKey
        do {
            return try await ask("GET", path, query: query)
        } catch APIError.server(let status, _) where status == 403 {
            kept.insert("\(what.rawValue)|\(account)")
            return nil
        }
    }

    #if DEBUG
    static func forgetKept() { kept = [] }
    #endif

    static func isMissing(_ error: Error) -> Bool {
        if let error = error as? APIError, case .server(let status, _) = error { return status == 404 }
        return false
    }
}

/// GET /api/agent-calls/features. Kairos 2.3 has no such route.
nonisolated struct CallFeaturesDTO: Decodable, Sendable {
    var chatCalls: Bool?
    /// It takes a phone's camera in a call (Native/CallShare.swift).
    var callLiveVideo: Bool?
}

/// Whether this desktop takes a call in a Chats session (its chat_calls feature). Without it the desktop refuses the call,
/// so Call is not offered there. Calls to bots and Kip do not depend on it.
///
/// The last answer is kept for each desktop, so Call stands in its place as a chat opens and never drops in or out because
/// one read failed.
@Observable
final class ChatCalls {
    static let shared = ChatCalls()
    static let kept = "chatCallsByDesktop"

    /// The sample chats have no desktop to call through. With `-kChatCalls on|off|old` they stand for one that has, or has
    /// not, the feature, so the pictures and tap tests see the rule itself.
    static var madeUp: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "kChatCalls") != nil
        #else
        false
        #endif
    }

    private(set) var offered = false
    @ObservationIgnored private var owner: String?
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var readAt = Date.distantPast

    /// What this desktop said last time, before it has answered now.
    func recall() {
        let account = SearchLiveModel.accountKey
        guard account != owner else { return }
        owner = account
        readAt = .distantPast
        offered = (UserDefaults.standard.dictionary(forKey: Self.kept) as? [String: Bool])?[account] ?? false
    }

    func refresh(force: Bool = false) async {
        recall()
        guard force || Date().timeIntervalSince(readAt) > 45 else { return }
        readAt = Date()
        asked += 1
        let mine = asked, account = owner
        do {
            let read: CallFeaturesDTO = try await ChatsWire.ask("GET", "/api/agent-calls/features")
            guard mine == asked, account == SearchLiveModel.accountKey else { return }
            keep(read.chatCalls == true)
        } catch {
            guard mine == asked, account == SearchLiveModel.accountKey else { return }
            if ChatsWire.isMissing(error) { keep(false) } else { readAt = .distantPast }
        }
    }

    /// The desktop refused a call in a chat as if there were none.
    func refused() { keep(false) }

    private func keep(_ answer: Bool) {
        if offered != answer { offered = answer }
        guard let owner else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.kept) as? [String: Bool] ?? [:]
        all[owner] = answer
        UserDefaults.standard.set(all, forKey: Self.kept)
    }
}

/// An answer whose body does not matter.
nonisolated struct AnyAnswer: Decodable, Sendable {
    init(from decoder: Decoder) throws {}
}

/// Which of the additions this desktop has switched on. They are in the whole list of its features, `server.features` of
/// GET /api/phone/session: GET /api/field/features names only a few of the web app's screens, and none of these. A read
/// that fails, or a desktop without the list, is none.
@Observable
final class DeskFeatures {
    static let shared = DeskFeatures()

    enum Feature: String { case archive = "chat_archive", archiveFromChat = "chat_archive_from_chat", chatBot = "chat_bot", modelChoice = "bot_model_choice", chatVideos = "studio_chat_videos", connectorGrants = "connector_grants_on_phone", ink = "ink_look", inkScenes = "home_ink_scenes", quickTurns = "call_quick_turns", ownerNamed = "team_owner_named", kipKnight = "kip_knight" }

    private(set) var on: Set<String> = []
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var owner = ""
    @ObservationIgnored private var readAt = Date.distantPast

    func has(_ feature: Feature) -> Bool {
        #if DEBUG
        // Pictures of the look as a desktop would switch it on.
        if let said = UserDefaults.standard.string(forKey: "kDeskLook"), said.split(separator: ",").contains(Substring(feature.rawValue)) { return true }
        #endif
        return (feature == .ink || feature == .inkScenes ? look : on).contains(feature.rawValue)
    }

    /// The look follows the last real answer, kept on this phone for each desktop, so the first screen is drawn right and a read that
    /// fails changes nothing.
    static let keptLook = "lookByDesktop"
    private(set) var look: Set<String> = DeskFeatures.kept(SearchLiveModel.accountKey)

    static func kept(_ account: String) -> Set<String> {
        Set((UserDefaults.standard.dictionary(forKey: keptLook) as? [String: [String]])?[account] ?? [])
    }

    /// A real answer: what this desktop says of the look now, and nothing when it says nothing.
    func keepLook(_ answer: [String], account: String) {
        let now = Set(answer).intersection([Feature.ink.rawValue, Feature.inkScenes.rawValue])
        if look != now { look = now }
        var all = UserDefaults.standard.dictionary(forKey: Self.keptLook) as? [String: [String]] ?? [:]
        all[account] = now.sorted()
        UserDefaults.standard.set(all, forKey: Self.keptLook)
    }
    /// This desktop has said what it has.
    private(set) var isRead = false

    /// Read again on each load of Home and each reconnect. Another desktop's answer is dropped at once.
    func refresh(force: Bool = false) async {
        let account = SearchLiveModel.accountKey
        if account != owner {
            owner = account
            on = []
            look = Self.kept(account)
            isRead = false
            readAt = .distantPast
        }
        guard force || Date().timeIntervalSince(readAt) > 45 else { return }
        readAt = Date()
        asked += 1
        let mine = asked
        do {
            let read: PhoneSessionDTO = try await ChatsWire.ask("GET", "/api/phone/session")
            guard mine == asked, owner == SearchLiveModel.accountKey else { return }
            let now = read.server?.features?.on ?? []
            if on != now { on = now }
            keepLook(Array(now), account: account)
            isRead = true
        } catch {
            guard mine == asked else { return }
            readAt = .distantPast
            // A desktop without the list is a real answer.
            if ChatsWire.isMissing(error) { keepLook([], account: account) }
            if ChatsWire.isMissing(error) || (error as? APIError)?.isOffline != true { on = [] }
        }
    }
}
