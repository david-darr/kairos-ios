#if DEBUG
import Foundation

/// A made-up desktop for one check, in the network's place: it gives each request the answer the check wrote for it, with
/// the desktop's own status and JSON, and 404 to anything else. Nothing leaves the phone.
nonisolated final class DeskStub: URLProtocol, @unchecked Sendable {
    struct Answer: Sendable {
        var status = 200
        var json = "{}"
        /// The one-time code it wants before it gives this answer; without it, 428 with the code (core/approval_confirm.py).
        var confirm: String?
        /// Whether it takes that code when it comes.
        var takes = true
    }

    private static let lock = NSLock()
    /// By the made-up address, so a late request of one check never reaches another's desktop.
    nonisolated(unsafe) private static var desks: [String: [String: Answer]] = [:]
    nonisolated(unsafe) private static var asked: [String: [String]] = [:]
    nonisolated(unsafe) private static var bodies: [String: [String]] = [:]

    /// A client of a desktop with these answers, by "POST /api/path".
    @MainActor
    static func client(_ answers: [String: Answer]) throws -> (client: APIClient, host: String) {
        let host = "stub-\(UInt32.random(in: 0...UInt32.max)).example.com"
        lock.withLock { desks[host] = answers }
        guard let base = URL(string: "https://" + host) else { throw CheckFailed("no address") }
        return (APIClient(base: base, token: "made-up", protocols: [DeskStub.self]), host)
    }

    /// What was asked of it, oldest first.
    static func log(_ host: String) -> [String] { lock.withLock { asked[host] ?? [] } }

    /// What each request carried, oldest first, with its keys in order.
    static func sent(_ host: String) -> [String] { lock.withLock { bodies[host] ?? [] } }

    private static func body(_ request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let line = (request.httpMethod ?? "GET") + " " + url.path(percentEncoded: true)
        let body = Self.body(request)
        let words = (try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        var answer = Self.lock.withLock {
            Self.asked[host, default: []].append(line)
            Self.bodies[host, default: []].append(words)
            return Self.desks[host]?[line] ?? Answer(status: 404, json: #"{"detail":"Not Found"}"#)
        }
        if let code = answer.confirm, !answer.takes || body["confirm"] as? String != code {
            answer = Answer(status: 428, json: #"{"detail":"This approval lasts beyond this one request. Send the same answer again with the confirm code to make it.","code":"confirm_required","confirm":"\#(code)"}"#)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
