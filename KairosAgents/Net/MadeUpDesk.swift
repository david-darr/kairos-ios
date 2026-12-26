#if DEBUG
import UIKit

/// A made-up desktop inside the app, for pictures and tap checks of screens that show only what a paired desktop has
/// (`-kMadeUpDesk YES`). It answers from the samples in the Net files, keeps what is changed until the app closes, and says
/// 404 to everything else. No request leaves the phone, and nothing is saved.
nonisolated final class MadeUpDesk: URLProtocol, @unchecked Sendable {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "kMadeUpDesk") }

    /// Puts this desktop in front of a session, when it is on.
    static func join(_ configuration: URLSessionConfiguration) {
        if isOn { configuration.protocolClasses = [MadeUpDesk.self] }
    }

    /// Every request made of it, "GET /api/designs", newest last (for checks).
    static var log: [String] { state.withLock { $0.log } }

    private struct State {
        var log: [String] = []
        /// Designs made or changed since the app opened, as JSON.
        var designs: [String: Data] = [:]
        var made = 0
        var room = MadeUpRoom()
    }

    /// Reads or changes its room (MadeUpRoom.swift), for checks and pictures.
    static func room<Answer>(_ work: (inout MadeUpRoom) -> Answer) -> Answer { state.withLock { work(&$0.room) } }

    private static let state = LockedState(State())

    private final class LockedState<Value>: @unchecked Sendable {
        private var value: Value
        private let lock = NSLock()
        init(_ value: Value) { self.value = value }
        func withLock<Answer>(_ work: (inout Value) -> Answer) -> Answer {
            lock.lock()
            defer { lock.unlock() }
            return work(&value)
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? "GET"
        Self.state.withLock { $0.log.append(method + " " + url.path) }
        let sent = Self.sent(request)
        let answer = Self.room { $0.answer(method, url.path, sent: sent) }
            ?? AppResultSamples.answer(method, url)
            ?? Self.answer(method, url.path, body: (try? JSONSerialization.jsonObject(with: sent) as? [String: Any]) ?? [:])
        guard let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": answer.type]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func sent(_ request: URLRequest) -> Data {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 16_384)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        }
        return data
    }

    typealias Answer = (status: Int, type: String, data: Data)

    private static func json(_ text: String) -> Answer { (200, "application/json", Data(text.utf8)) }
    private static func json(_ object: Any) -> Answer { (200, "application/json", (try? JSONSerialization.data(withJSONObject: object)) ?? Data()) }
    private static func object(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }

    private static func answer(_ method: String, _ path: String, body: [String: Any]) -> Answer {
        let parts = path.split(separator: "/").map(String.init)
        switch (method, path) {
        case ("GET", "/api/front-desk/make"): return json(MakeHomeSamples.list)
        case ("GET", "/api/videos"): return json(MakeHomeSamples.videos)
        case ("GET", "/api/phone/session") where UserDefaults.standard.bool(forKey: "kChatVideos"): return json(#"{"server": {"features": {"studio_chat_videos": true}}}"#)
        // The first answers have no length and no picture yet.
        case ("GET", "/api/videos/finished") where UserDefaults.standard.bool(forKey: "kChatVideos"):
            return json(MakeFinishedSamples.list(pending: log.count { $0 == "GET /api/videos/finished" } < 2))
        case ("GET", "/api/videos/finished/0123456789abcdef01234567/picture"): return (200, "image/png", picture())
        case ("GET", "/generated-files/1a2b3c4d5e6f_garden tour #1.mp4"): return (200, "video/mp4", Data(base64Encoded: clip) ?? Data())
        case ("GET", "/api/sessions/s-7a8b9c"):
            return json(ChatSamples.session.replacingOccurrences(of: "9f0c1a2b3c4d4e5f8a7b6c5d4e3f2a1b", with: "s-7a8b9c"))
        case ("GET", "/api/designs"): return json(MakeDesignSamples.list)
        case ("POST", "/api/designs"): return json(newDesign(body["title"] as? String ?? "Untitled design"))
        default: break
        }
        if parts.count >= 3, parts[0] == "api", parts[1] == "designs", let design = design(parts[2]) {
            return designAnswer(method, Array(parts.dropFirst(3)), design, body: body)
        }
        return (404, "application/json", Data(#"{"detail": "The made-up desktop does not have that."}"#.utf8))
    }

    // MARK: Designs

    private static func design(_ id: String) -> [String: Any]? {
        if let kept = state.withLock({ $0.designs[id] }) { return try? JSONSerialization.jsonObject(with: kept) as? [String: Any] }
        var sample = object(MakeDesignSamples.design)
        if sample["id"] as? String == id { return sample }
        guard ["8e41b0c2a9f7", "c07d5e3a1b62"].contains(id) else { return nil }
        sample["id"] = id
        sample["title"] = "Repair class"
        return sample
    }

    private static func keep(_ design: [String: Any]) {
        guard let id = design["id"] as? String, let data = try? JSONSerialization.data(withJSONObject: design) else { return }
        state.withLock { $0.designs[id] = data }
    }

    private static func newDesign(_ title: String) -> [String: Any] {
        let number = state.withLock { $0.made += 1; return $0.made }
        var made = object(MakeDesignSamples.design)
        made["id"] = "00000000000" + String(number % 10)
        made["title"] = title
        made["version"] = 1
        made["boards"] = ["screen-1": ["title": "Screen 1", "w": 390, "h": 844, "order": 1, "format": "app", "format_label": "App · Phone", "section": "app:phone"]]
        made["order"] = ["screen-1"]
        made["comments"] = [Any]()
        made["chats"] = [Any]()
        keep(made)
        return made
    }

    private static func designAnswer(_ method: String, _ rest: [String], _ design: [String: Any], body: [String: Any]) -> Answer {
        let board = rest.count > 1 ? rest[1] : ""
        let title = ((design["boards"] as? [String: Any])?[board] as? [String: Any])?["title"] as? String ?? "Board"
        switch (method, rest.first, rest.last) {
        case ("GET", nil, _): return json(design)
        case ("GET", "versions", "versions"): return json(MakeDesignSamples.versions)
        case ("GET", "versions", _): return json(MakeDesignSamples.version)
        case ("GET", "boards", "render"): return (200, "text/html", Data(page(title, blank: (design["version"] as? Int) == 1).utf8))
        case ("GET", "boards", "thumb"): return (200, "image/png", picture())
        case ("POST", "comments", _):
            var changed = design
            let comment: [String: Any] = ["id": "c0" + String(format: "%06d", (design["comments"] as? [Any])?.count ?? 0), "board": body["board"] ?? "",
                                          "element_ids": body["element_ids"] ?? [Any](), "point": body["point"] ?? NSNull(), "text": body["text"] ?? "",
                                          "status": "open", "made_on_version": design["version"] ?? 1]
            changed["comments"] = (design["comments"] as? [Any] ?? []) + [comment]
            keep(changed)
            return json(comment)
        default: return (404, "application/json", Data(#"{"detail": "The made-up desktop does not have that."}"#.utf8))
        }
    }

    private static func page(_ title: String, blank: Bool) -> String {
        let inside = blank ? "" : """
        <header><b>Ride Lab</b><span>Repairs</span><span>Classes</span></header>
        <main><h1>Your bike, ready by Friday</h1><p>Book a tune-up in a minute. We text you when it is done.</p><a>Book a time</a>
        <section><i></i><i></i><i></i></section></main>
        """
        return """
        <!doctype html><html><head><meta name="viewport" content="width=device-width"><title>\(title)</title><style>
        body{margin:0;background:#F3EADB;color:#2b2520;font:16px -apple-system,sans-serif}header{display:flex;gap:18px;padding:20px 24px;border-bottom:1px solid #0002}
        header b{flex:1}main{padding:44px 24px}h1{font:600 40px Georgia,serif;margin:0 0 14px}p{font-size:18px;opacity:.75}
        a{display:inline-block;margin:14px 0 34px;padding:14px 22px;border-radius:12px;background:#2f6f5e;color:#fff}section{display:grid;gap:14px;grid-template-columns:1fr 1fr 1fr}
        i{height:120px;border-radius:12px;background:#2f6f5e26}</style></head><body>\(inside)</body></html>
        """
    }

    /// Four seconds of a square that moves.
    private static let clip = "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"

    static var film: Data { Data(base64Encoded: clip) ?? Data() }

    static func picture() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 480, height: 300)).pngData { context in
            func fill(_ hex: Int, _ box: CGRect) {
                UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1).setFill()
                context.fill(box)
            }
            fill(0xF3EADB, CGRect(x: 0, y: 0, width: 480, height: 300))
            fill(0x2B2520, CGRect(x: 32, y: 60, width: 260, height: 22))
            fill(0x2B2520, CGRect(x: 32, y: 92, width: 190, height: 22))
            fill(0x2F6F5E, CGRect(x: 32, y: 140, width: 110, height: 34))
            for column in 0..<3 { fill(0xD3DACB, CGRect(x: 32 + column * 142, y: 206, width: 130, height: 94)) }
        }
    }
}
#endif
