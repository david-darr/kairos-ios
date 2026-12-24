import Foundation

// Finished videos an answer handed over in a chat, as Make shows them beside the video projects:
//
// - GET /api/videos/finished (routes/video_routes.py: finished_list over services/finished_videos.py), host feature
//   studio_chat_videos: {videos: [{id, title, filename, type, url, seconds, bytes, created, picture, chat: {id, title,
//   agent_id, room_id, forge}}], pending}, newest first. pending: lengths and pictures are still being made.
// - `url` and `picture` are paths on the desktop, already percent-encoded.
// They are files, not projects: nothing here asks for /api/videos/{id}.

nonisolated struct MakeFinishedVideo: Decodable, Hashable, Identifiable, Sendable {
    nonisolated struct Chat: Decodable, Hashable, Sendable {
        var id: String
        var title: String?
        var agentId: String?
        var roomId: String?
        var forge: Bool?
    }

    /// The line on its card, as on the desktop.
    static let line = "From a chat"

    var id: String
    var title: String?
    var filename: String?
    var type: String?
    var url: String
    var seconds: Double?
    var bytes: Double?
    var created: Double?
    var picture: String?
    var chat: Chat

    var itemID: String { "finished:" + id }
    var name: String { title.flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled video" }
    var date: Date? { created.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil } }
    var length: String? { seconds.flatMap { $0 > 0 && $0 < 360_000 ? Self.clock($0) : nil } }
    private static func clock(_ seconds: Double) -> String {
        let whole = max(1, Int(seconds.rounded()))
        return "\(whole / 60):" + (whole % 60 < 10 ? "0" : "") + "\(whole % 60)"
    }
    /// Apple's player does not open WebM.
    var plays: Bool { type != "video/webm" }

    /// A name that is safe for a file on the phone, with the ending its type has.
    var fileName: String {
        let ending = ["video/webm": "webm", "video/quicktime": "mov"][type ?? ""] ?? "mp4"
        let banned = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        var stem = String((filename ?? "").unicodeScalars.map { banned.contains($0) ? " " : Character($0) })
        if stem.lowercased().hasSuffix("." + ending) { stem.removeLast(ending.count + 1) }
        stem = String(stem.trimmingCharacters(in: CharacterSet(charactersIn: " .")).prefix(80))
        return (stem.isEmpty ? "Video" : stem) + "." + ending
    }

    /// Where its chat opens. A Forge chat is a coding session, not one of Home's chats.
    var place: ChatPlace {
        let bot = chat.agentId ?? ""
        if let room = chat.roomId, !room.isEmpty { return .room(room, bot: bot) }
        return bot.isEmpty ? .chat : .bot(bot)
    }
    var isForge: Bool { chat.forge == true && place == .chat }
}

nonisolated struct MakeFinishedDTO: Decodable, Sendable {
    var videos: [MakeFinishedVideo] = []
    var pending = false
    var skipped = 0

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: Keys.self)
        pending = (try? keys.decodeIfPresent(Bool.self, forKey: .pending)) ?? false
        var list = try keys.nestedUnkeyedContainer(forKey: .videos)
        while !list.isAtEnd {
            guard let video = try? list.decode(MakeFinishedVideo.self) else {
                _ = try list.decode(JSONValue.self)
                skipped += 1
                continue
            }
            if MakeHomeWire.isHex(video.id, 24), !video.chat.id.isEmpty, MakeFinishedWire.path(video.url, under: "/generated-files/") != nil {
                videos.append(video)
            } else {
                skipped += 1
            }
        }
    }

    private enum Keys: String, CodingKey { case videos, pending }
}

nonisolated enum MakeFinishedWire {
    /// The path and query of an address the desktop gave, when it is encoded and stays under its folder.
    static func path(_ address: String, under folder: String) -> (path: String, query: String?)? {
        let parts = address.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts[0].hasPrefix(folder), parts[0].count > folder.count,
              parts[0].range(of: "^(?:[A-Za-z0-9_.~/-]|%[0-9A-Fa-f]{2})+$", options: .regularExpression) != nil,
              let plain = parts[0].removingPercentEncoding, !plain.contains("\\"),
              !plain.dropFirst().split(separator: "/", omittingEmptySubsequences: false).contains(where: { ["", ".", ".."].contains($0) })
        else { return nil }
        guard parts.count == 2 else { return (parts[0], nil) }
        guard parts[1].range(of: "^[A-Za-z0-9=_-]+$", options: .regularExpression) != nil else { return nil }
        return (parts[0], parts[1])
    }
}

extension APIClient {
    /// GET /api/videos/finished.
    func makeFinishedVideos() async throws -> MakeFinishedDTO {
        try await get("/api/videos/finished")
    }

    /// The signed request for a finished video, or for its picture. The address is not encoded again.
    func makeFinishedRequest(_ address: String, under folder: String) throws -> URLRequest {
        guard let asked = MakeFinishedWire.path(address, under: folder) else { throw APIError.unreadable("video") }
        var request = try urlRequest("GET", "/")
        guard let root = request.url, var parts = URLComponents(url: root, resolvingAgainstBaseURL: false) else { throw APIError.badAddress }
        parts.percentEncodedPath = String(parts.percentEncodedPath.dropLast()) + asked.path
        parts.percentEncodedQuery = asked.query
        guard let url = parts.url else { throw APIError.badAddress }
        request.url = url
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        return request
    }
}

// MARK: - Samples

nonisolated enum MakeFinishedSamples {
    /// Made-up answers: a chat's video with its picture, one from a bot, one from a room without a length, a WebM from Forge.
    static func list(pending: Bool) -> String {
        """
        {"videos": [
          {"id": "0123456789abcdef01234567", "title": "Garden tour", "filename": "garden tour.mp4", "type": "video/mp4",
           "url": "/generated-files/1a2b3c4d5e6f_garden%20tour%20%231.mp4", "seconds": \(pending ? "null" : "4.0"), "bytes": 2525, "created": 1793000300.5,
           "picture": \(pending ? "null" : "\"/api/videos/finished/0123456789abcdef01234567/picture?v=1793000300\""),
           "chat": {"id": "s-7a8b9c", "title": "A film of the garden", "agent_id": null, "room_id": null, "forge": false}},
          {"id": "1123456789abcdef01234567", "title": "Shop news", "filename": "news.mov", "type": "video/quicktime",
           "url": "/generated-files/films/news.mov", "seconds": 75, "bytes": 5000000, "created": 1792000000, "picture": null,
           "chat": {"id": "t-quill", "title": "News", "agent_id": "quill", "room_id": null, "forge": false}},
          {"id": "2123456789abcdef01234567", "title": "", "filename": "x.mp4", "type": "video/mp4", "url": "/generated-files/x.mp4",
           "seconds": null, "bytes": 10, "created": 1791000000, "picture": null,
           "chat": {"id": "seat-1", "title": "Launch", "agent_id": "scout", "room_id": "launch", "forge": false}},
          {"id": "3123456789abcdef01234567", "title": "Test run", "filename": "run.webm", "type": "video/webm", "url": "/generated-files/run.webm",
           "seconds": 12, "bytes": 900, "created": 1790000000, "picture": null,
           "chat": {"id": "f-1", "title": "Build", "agent_id": null, "room_id": null, "forge": true}},
          {"id": "4123456789abcdef01234567", "title": "Outside", "type": "video/mp4", "url": "/generated-files/%2e%2e/secret.mp4", "chat": {"id": "s-1"}},
          {"title": "No id"}
        ], "pending": \(pending)}
        """
    }
}
