#if DEBUG
import Foundation

/// A made-up desktop for one check, in the network's place: it gives each request the answer the check wrote for it, with
/// the desktop's own status and JSON, and 404 to anything else. Nothing leaves the phone.
nonisolated final class DeskStub: URLProtocol, @unchecked Sendable {
    struct Answer: Sendable {
        var status = 200
        var json = "{}"
    }

    private static let lock = NSLock()
    /// By the made-up address, so a late request of one check never reaches another's desktop.
    nonisolated(unsafe) private static var desks: [String: [String: Answer]] = [:]
    nonisolated(unsafe) private static var asked: [String: [String]] = [:]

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

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let line = (request.httpMethod ?? "GET") + " " + url.path(percentEncoded: true)
        let answer = Self.lock.withLock {
            Self.asked[host, default: []].append(line)
            return Self.desks[host]?[line] ?? Answer(status: 404, json: #"{"detail":"Not Found"}"#)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
