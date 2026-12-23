#if DEBUG
import Foundation

/// The made-up desktop's room, for files in a room: whatever id is asked for is this one. `-kRoomFiles YES` switches the
/// feature on, `NO` off; with neither the desktop is an older one that has no such route.
nonisolated struct MadeUpRoom {
    /// GET /api/bot-pulse/features, or nil for a 404.
    var features: String? = switch UserDefaults.standard.string(forKey: "kRoomFiles") {
    case "YES": MadeUpRoom.on
    case "NO": MadeUpRoom.off
    default: nil
    }
    static let on = #"{"bots_redesign": true, "bot_room_files": true}"#
    static let off = #"{"bots_redesign": true, "bot_room_files": false}"#

    /// Every message sent to it, as it arrived.
    var sends: [[String: Any]] = []
    /// What the next sends get instead of being stored: a status and the desktop's words.
    var refusals: [(status: Int, words: String)] = []
    var working = false
    var queue: [[String: Any]] = []
    var pinned: String?
    /// Whether it fails when asked about one file.
    var deafToAsking = false

    private var files: [String: (name: String, data: Data)] = [
        "f0000001": ("Sale poster.png", MadeUpDesk.picture()),
        "f0000002": ("Price list.txt", Data("Tune-up 45\nFull service 90\nPuncture 12\n".utf8)),
    ]
    private var messages: [[String: Any]] = []

    init() {}

    mutating func answer(_ method: String, _ path: String, sent: Data) -> MadeUpDesk.Answer? {
        let parts = path.split(separator: "/").map(String.init)
        if path == "/api/bot-pulse/features" { return features.map { (200, "application/json", Data($0.utf8)) } }
        if path == "/api/chat/attachments" { return staged(sent) }
        guard parts.count >= 3, parts[1] == "bot-rooms" else { return nil }
        let id = parts[2]
        if messages.isEmpty { seed(id) }
        switch (method, parts.dropFirst(3).first) {
        case ("GET", nil): return json(room(id))
        case ("GET", "messages"): return json(["thread_id": "t1", "has_more": false, "last_seq": messages.count, "messages": messages])
        case ("GET", "queue"): return json(["items": queue])
        case ("POST", "read"): return json(["unread": 0])
        case ("GET", "files"):
            guard let file = files[parts.last ?? ""] else { return nil }
            return (200, ChatFile.mimeType(forName: file.name), file.data)
        case ("POST", "messages"):
            let body = (try? JSONSerialization.jsonObject(with: sent) as? [String: Any]) ?? [:]
            sends.append(body)
            // As routes/bot_room_routes.py SendBody, then services/bot_room_turns.py submit: the send id's length, the files, the reply.
            if (body["send_id"] as? String ?? "").count < 8 { return json(["detail": [["msg": "String should have at least 8 characters"]]], status: 422) }
            let ids = body["attachment_ids"] as? [String] ?? []
            if deafToAsking, body["reply_to_id"] != nil { return json([:], status: 503) }
            if refusals.isEmpty, ids.contains(where: { files[$0] == nil }) {
                return json(["detail": "An attachment is no longer available; attach it again."], status: 422)
            }
            if body["reply_to_id"] != nil { return json(["detail": "The message you are replying to is gone"], status: 422) }
            if !refusals.isEmpty {
                let refusal = refusals.removeFirst()
                return json(["detail": refusal.words], status: refusal.status)
            }
            let message = add(id, "person", body["text"] as? String ?? "", files: ids, sendID: body["send_id"] as? String)
            return json(["message": message, "queued": false], status: 202)
        default: return nil
        }
    }

    private func json(_ object: Any, status: Int = 200) -> MadeUpDesk.Answer {
        (status, "application/json", (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }

    private func room(_ id: String) -> [String: Any] {
        ["id": id, "name": "Spring sale", "default_responder": ["kind": "member", "bot_id": "agent_quill"], "setup_state": "done", "revision": 1,
         "working": working, "unread": 0, "pinned_message_id": (pinned as Any?) ?? NSNull(), "last_seq": messages.count,
         "members": [["bot_id": "agent_quill", "name": "Quill", "working": working], ["bot_id": "agent_scout", "name": "Scout"]]]
    }

    private mutating func seed(_ id: String) {
        _ = add(id, "person", "Here is the poster and the prices. Does it say enough?", files: ["f0000001", "f0000002"])
        _ = add(id, "bot", "The poster reads well. Put the date under the button, and add the puncture price: people ask for it most.")
    }

    /// A file sent up is gone from the desktop.
    mutating func lose(_ file: String) { files[file] = nil }

    /// A message with only `count` of the room's files, pinned and waiting its turn. Answers its id.
    mutating func addFilesOnly(_ id: String, count: Int) -> String {
        if let pinned { return pinned }
        if messages.isEmpty { seed(id) }
        let message = add(id, "person", "", files: Array(["f0000001", "f0000002"].prefix(count)))["id"] as? String ?? ""
        pinned = message
        queue = [["id": "q1", "state": "pending", "thread_id": "t1", "text": "Files only", "message_id": message]]
        return message
    }

    @discardableResult
    private mutating func add(_ room: String, _ role: String, _ text: String, files ids: [String] = [], sendID: String? = nil) -> [String: Any] {
        var message: [String: Any] = ["id": "m-" + UUID().uuidString, "thread_id": "t1", "seq": messages.count + 1, "role": role, "text": text,
                                      "kind": "text", "created_at": 1_793_000_000 + messages.count * 60]
        if role == "bot" { message["bot_id"] = "agent_quill" }
        if let sendID { message["send_id"] = sendID }
        if !ids.isEmpty {
            message["attachments"] = ids.map { file -> [String: Any] in
                let name = files[file]?.name ?? "File"
                return ["id": file, "filename": name, "name": name, "size": files[file]?.data.count ?? 0, "url": "/api/bot-rooms/\(room)/files/\(file)"]
            }
        }
        messages.append(message)
        return message
    }

    /// One uploaded file, out of the form it came in.
    private mutating func staged(_ form: Data) -> MadeUpDesk.Answer {
        let id = "f" + UUID().uuidString.prefix(11).lowercased().replacingOccurrences(of: "-", with: "")
        var name = "File"
        var data = form
        if let start = form.range(of: Data("filename=\"".utf8)), let end = form.range(of: Data("\"".utf8), in: start.upperBound..<form.endIndex),
           let head = form.range(of: Data("\r\n\r\n".utf8)), let tail = form.range(of: Data("\r\n--".utf8), options: .backwards) {
            name = String(decoding: form[start.upperBound..<end.lowerBound], as: UTF8.self)
            data = Data(form[head.upperBound..<tail.lowerBound])
        }
        files[id] = (name, data)
        return json(["id": id, "filename": name, "size": data.count])
    }
}
#endif
