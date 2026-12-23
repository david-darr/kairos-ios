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

    static func isMissing(_ error: Error) -> Bool {
        if let error = error as? APIError, case .server(let status, _) = error { return status == 404 }
        return false
    }
}

nonisolated struct DeskFeaturesDTO: Decodable, Sendable {
    var on: [String]?
}

/// An answer whose body does not matter.
nonisolated struct AnyAnswer: Decodable, Sendable {
    init(from decoder: Decoder) throws {}
}

/// Which of the additions this desktop has switched on. A read that fails, or a desktop without the route, is none.
@Observable
final class DeskFeatures {
    static let shared = DeskFeatures()

    enum Feature: String { case archive = "chat_archive", archiveFromChat = "chat_archive_from_chat", chatBot = "chat_bot", modelChoice = "bot_model_choice" }

    private(set) var on: Set<String> = []
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var owner = ""
    @ObservationIgnored private var readAt = Date.distantPast

    func has(_ feature: Feature) -> Bool { on.contains(feature.rawValue) }

    /// Read again on each load of Home and each reconnect. Another desktop's answer is dropped at once.
    func refresh(force: Bool = false) async {
        let account = SearchLiveModel.accountKey
        if account != owner {
            owner = account
            on = []
            readAt = .distantPast
        }
        guard force || Date().timeIntervalSince(readAt) > 45 else { return }
        readAt = Date()
        asked += 1
        let mine = asked
        do {
            let read: DeskFeaturesDTO = try await ChatsWire.ask("GET", "/api/field/features")
            guard mine == asked, owner == SearchLiveModel.accountKey else { return }
            if on != Set(read.on ?? []) { on = Set(read.on ?? []) }
        } catch {
            guard mine == asked else { return }
            readAt = .distantPast
            if ChatsWire.isMissing(error) || (error as? APIError)?.isOffline != true { on = [] }
        }
    }
}
