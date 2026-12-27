import Foundation
import UIKit

/// What can go wrong talking to the desktop, each with one plain sentence for the person.
nonisolated enum APIError: Error, Equatable, Sendable {
    case notPaired
    case badAddress
    case offline(String)
    case unauthorized
    case server(status: Int, detail: String)
    case unreadable(String)

    var plain: String {
        switch self {
        case .notPaired:
            return "This \(Device.noun) is not paired with a desktop yet."
        case .badAddress:
            return "That address does not look right. Use the one Kairos shows, like desk.example.com."
        case .offline(let reason):
            return reason
        case .unauthorized:
            return "This \(Device.noun) is no longer paired. Pair it again from your desktop."
        case .server(let status, let detail):
            return detail.isEmpty ? "Your desktop answered with an error (\(status))." : detail
        case .unreadable:
            return "Your desktop sent something this app could not read. Update Kairos, or update this app."
        }
    }

    /// The desktop was not reached at all (as opposed to reached and refusing).
    var isOffline: Bool {
        if case .offline = self { return true }
        return false
    }

    /// The desktop did not answer (it is off, asleep, or its address is not running).
    static let noAnswer = "Your desktop did not answer. Check that Kairos is open and remote access is on."
    /// A change was sent but its answer never came back in time (Cloudflare's 524 on a write): the desktop may have
    /// made it. Never shown as "failed"; the screen checks what the desktop has (Cloudflare plan U4, U11).
    static let unconfirmed = "Your desktop took too long to answer, so this \(Device.noun) could not confirm the change. Checking what your desktop has."

    /// A write that may have gone through: look before trying again.
    var isUnconfirmed: Bool { self == .offline(APIError.unconfirmed) }

    /// Any thrown error as one plain sentence.
    static func plain(_ error: Error) -> String {
        if let error = error as? APIError { return error.plain }
        if error is CancellationError { return "Stopped." }
        return "Something went wrong. Try again."
    }

    static func from(_ error: URLError) -> APIError {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
            return .offline("This \(Device.noun) is offline. Check Wi-Fi or mobile data.")
        case .timedOut:
            return .offline("Your desktop took too long to answer. Check that Kairos is open on it.")
        case .cannotFindHost, .dnsLookupFailed:
            return .offline("That address could not be found. Check it against the one Kairos shows.")
        case .cannotConnectToHost, .networkConnectionLost:
            return .offline("Your desktop did not answer. Check that Kairos is open and remote access is on.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected:
            return .offline("A secure connection could not be made to that address.")
        case .appTransportSecurityRequiresSecureConnection:
            return .offline("The address must be a secure one that starts with https.")
        case .badURL, .unsupportedURL:
            return .badAddress
        default:
            return .offline("Your desktop could not be reached. Try again in a moment.")
        }
    }
}

/// The desktop's `{"detail": ...}` error body. FastAPI sends text, or a list of `{msg}` for a bad request.
nonisolated struct APIErrorBody: Decodable, Sendable {
    var detail: JSONValue?
    /// Making a bot (POST /api/agents/configured): what the desktop could not undo after a failure.
    var cleanupErrors: JSONValue?

    var text: String {
        let left = (cleanupErrors?.array ?? []).compactMap(\.string)
        guard !left.isEmpty else { return reason }
        return "\(reason.isEmpty ? "The bot could not be created." : reason) Something was left behind: \(left.joined(separator: "; ")). Check your bots before trying again."
    }

    private var reason: String {
        guard let detail else { return "" }
        if let text = detail.string { return text }
        if let first = detail.array?.first, let message = first["msg"]?.string { return message }
        // Studio's refusals are an object with a message and what to do (studio_states).
        if let message = detail["message"]?.string { return message }
        return ""
    }
}

/// A file staged for upload or just read from the phone.
nonisolated struct OutgoingFile: Hashable, Sendable {
    var name: String
    var mimeType: String
    var data: Data
}

/// Tells how much of an upload has gone. URLSession calls it on its own queue; it only passes the fraction on.
nonisolated final class UploadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void

    init(_ report: @escaping @Sendable (Double) -> Void) {
        self.report = report
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }
}

/// Talks to one desktop: builds the address, signs every request with the phone's token,
/// sends and reads JSON, and turns every failure into an `APIError`.
final class APIClient {
    let base: URL
    private let token: String?
    private let session: URLSession
    private let streamSession: URLSession
    /// Files going to the desktop: a 25 MB video on a slow line can take several minutes.
    private let uploadSession: URLSession

    /// `protocols` is for the checks: a made-up desktop in the network's place.
    init(base: URL, token: String?, protocols: [AnyClass] = []) {
        self.base = base
        self.token = token
        let plain = URLSessionConfiguration.ephemeral
        plain.timeoutIntervalForRequest = 30
        plain.timeoutIntervalForResource = 180
        plain.waitsForConnectivity = false
        plain.httpCookieStorage = nil
        plain.httpShouldSetCookies = false
        #if DEBUG
        MadeUpDesk.join(plain)
        #endif
        if !protocols.isEmpty { plain.protocolClasses = protocols }
        session = URLSession(configuration: plain)
        // The live stream sends a keepalive every 15 seconds; 45 seconds of nothing means it is gone.
        let stream = URLSessionConfiguration.ephemeral
        stream.timeoutIntervalForRequest = 45
        stream.timeoutIntervalForResource = 60 * 60 * 24
        stream.httpCookieStorage = nil
        stream.httpShouldSetCookies = false
        #if DEBUG
        MadeUpDesk.join(stream)
        #endif
        streamSession = URLSession(configuration: stream)
        let uploads = URLSessionConfiguration.ephemeral
        uploads.timeoutIntervalForRequest = 60
        uploads.timeoutIntervalForResource = 15 * 60
        uploads.waitsForConnectivity = false
        uploads.httpCookieStorage = nil
        uploads.httpShouldSetCookies = false
        #if DEBUG
        MadeUpDesk.join(uploads)
        #endif
        uploadSession = URLSession(configuration: uploads)
    }

    /// Turn what the person typed ("desk.example.com", "https://desk.example.com/") into a base address.
    static func baseURL(from typed: String) -> URL? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            // Another kind of address (ftp://...) is not a Kairos desktop.
            guard !text.contains("://") else { return nil }
            text = "https://" + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              let url = components.url else { return nil }
        return url
    }

    // MARK: Building requests

    func url(_ path: String, query: [String: String?] = [:]) throws -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw APIError.badAddress }
        let prefix = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = prefix + (path.hasPrefix("/") ? path : "/" + path)
        let items = query.keys.sorted().compactMap { key -> URLQueryItem? in
            guard let value = query[key] ?? nil else { return nil }
            return URLQueryItem(name: key, value: value)
        }
        if !items.isEmpty {
            components.queryItems = items
            // A plus sign in a file name must not arrive as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw APIError.badAddress }
        return url
    }

    func urlRequest(_ method: String, _ path: String, query: [String: String?] = [:]) throws -> URLRequest {
        var request = URLRequest(url: try url(path, query: query))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    // MARK: Sending

    /// Send a request and hand back the answer's bytes, or throw an `APIError`.
    func send(_ request: URLRequest) async throws -> Data {
        try await exchange(method: request.httpMethod) { try await self.session.data(for: request) }
    }

    /// The whole answer, whatever its status, for a caller that reads a header or must not follow a redirect.
    func answer(_ request: URLRequest, delegate: URLSessionTaskDelegate) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    /// Run one exchange with the desktop and hand back the answer's bytes, every failure as an `APIError`.
    private func exchange(method: String? = nil, _ work: () async throws -> (Data, URLResponse)) async throws -> Data {
        let answer: (Data, URLResponse)
        do {
            answer = try await work()
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw APIError.from(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.offline("Your desktop could not be reached. Try again in a moment.")
        }
        try APIClient.check(answer.1, body: answer.0, method: method)
        return answer.0
    }

    /// `method` is the request's (a 524 on a write is "could not confirm", not "did not answer").
    nonisolated static func check(_ response: URLResponse, body: Data, method: String? = nil) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.offline("Your desktop could not be reached. Try again in a moment.")
        }
        guard !(200..<300).contains(http.statusCode) else { return }
        throw failure(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), body: body, method: method)
    }

    /// Cloudflare's own answers when it got none from the desktop (Cloudflare plan U11): 520 to 527 and 530 (a tunnel
    /// with nothing behind it), and its HTML error pages, which never carry the desktop's JSON. The desktop itself
    /// answers in JSON, so an HTML error page with a 5xx, or one that names Cloudflare, came from on the way.
    nonisolated static func cloudflareFailure(status: Int, contentType: String?, body: Data) -> Bool {
        if (520...527).contains(status) || status == 530 { return true }
        guard status >= 400, (contentType ?? "").lowercased().contains("text/html") else { return false }
        if status >= 500 { return true }
        return String(decoding: body.prefix(8_192), as: UTF8.self).lowercased().contains("cloudflare")
    }

    /// The error for one answer that was not a success.
    nonisolated static func failure(status: Int, contentType: String?, body: Data, method: String?) -> APIError {
        if cloudflareFailure(status: status, contentType: contentType, body: body) {
            let write = !["GET", "HEAD"].contains((method ?? "GET").uppercased())
            return .offline(status == 524 && write ? APIError.unconfirmed : APIError.noAnswer)
        }
        let detail = (try? KJSON.decode(APIErrorBody.self, from: body))?.text ?? ""
        if status == 401 {
            // Only the desktop's own sign-in check means this iPhone is no longer paired. The desktop also
            // answers 401 for other things (a Google sign-in that expired, for one): that is the feature's
            // error to show, and must never delete the pairing.
            let words = detail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if words.isEmpty || words == "authentication required" { return .unauthorized }
            return .server(status: 401, detail: detail)
        }
        if detail.isEmpty {
            switch status {
            case 403: return .server(status: 403, detail: "Your account on the desktop is not allowed to do that.")
            case 404: return .server(status: 404, detail: "Your desktop does not have that. It may need a newer Kairos.")
            case 413: return .server(status: 413, detail: "That file is too large to send.")
            case 429: return .server(status: 429, detail: "Too many tries. Wait a moment and try again.")
            case 502, 503, 504: return .offline(APIError.noAnswer)
            default: break
            }
        }
        return .server(status: status, detail: detail)
    }

    private func body(_ json: [String: Any]?) throws -> Data? {
        guard let json else { return nil }
        guard JSONSerialization.isValidJSONObject(json) else { throw APIError.unreadable("request") }
        return try JSONSerialization.data(withJSONObject: json)
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try KJSON.decode(T.self, from: data)
        } catch {
            throw APIError.unreadable(String(describing: error))
        }
    }

    /// Any method. A JSON body is sent when `json` is given, even an empty one.
    func request<T: Decodable>(_ method: String, _ path: String, query: [String: String?] = [:], json: [String: Any]? = nil,
                               timeout: TimeInterval? = nil) async throws -> T {
        var request = try jsonRequest(method, path, query: query, json: json)
        if let timeout { request.timeoutInterval = timeout }
        return try decode(try await send(request))
    }

    /// The type is named on a read too: without it the desktop's bot and archive routes answer 403.
    func jsonRequest(_ method: String, _ path: String, query: [String: String?] = [:], json: [String: Any]? = nil) throws -> URLRequest {
        var request = try urlRequest(method, path, query: query)
        request.httpBody = try body(json)
        if json != nil || method == "GET" { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return request
    }

    func get<T: Decodable>(_ path: String, query: [String: String?] = [:], timeout: TimeInterval? = nil) async throws -> T {
        try await request("GET", path, query: query, timeout: timeout)
    }

    func post<T: Decodable>(_ path: String, json: [String: Any] = [:]) async throws -> T {
        try await request("POST", path, json: json)
    }

    /// An answer that lasts beyond the one request (an "always", "in this chat", a connector for a bot). The desktop takes it
    /// from a phone only when it is sent twice: first it answers 428 with a one-time code, and the same answer with that code
    /// goes through (core/approval_confirm.py). A desktop that asks for no code has taken it the first time. A code that is
    /// not taken is not asked for again by itself.
    func confirmed<T: Decodable>(_ path: String, json: [String: Any] = [:]) async throws -> T {
        let first = try jsonRequest("POST", path, json: json)
        var code: String?
        do {
            return try decode(try await exchange(method: "POST") {
                let answer = try await self.session.data(for: first)
                code = APIClient.confirmCode(answer.1, body: answer.0)
                return answer
            })
        } catch let error as APIError {
            guard let code else { throw error }
            do {
                return try await post(path, json: json.merging(["confirm": code]) { $1 })
            } catch APIError.server(status: 428, _) {
                throw APIError.server(status: 428, detail: "Your desktop did not take that answer. Try again.")
            }
        }
    }

    nonisolated static func confirmCode(_ response: URLResponse, body: Data) -> String? {
        guard (response as? HTTPURLResponse)?.statusCode == 428, let answer = try? KJSON.decode(JSONValue.self, from: body),
              answer["code"]?.string == "confirm_required", let code = answer["confirm"]?.string, !code.isEmpty else { return nil }
        return code
    }

    /// Any method where the answer's body does not matter (a 202 or a 204 is fine).
    func call(_ method: String, _ path: String, query: [String: String?] = [:], json: [String: Any]? = nil) async throws {
        var request = try urlRequest(method, path, query: query)
        if let data = try body(json) {
            request.httpBody = data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        _ = try await send(request)
    }

    /// The raw bytes of a file on the desktop.
    func bytes(_ path: String, query: [String: String?] = [:]) async throws -> Data {
        var request = try urlRequest("GET", path, query: query)
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 120
        return try await send(request)
    }

    /// GET a file straight to disk at `destination` (replacing what is there), so a big file never sits in memory.
    func download(_ path: String, query: [String: String?] = [:], to destination: URL) async throws {
        var request = try urlRequest("GET", path, query: query)
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let sending = request
        let answer: (URL, URLResponse)
        do {
            answer = try await uploadSession.download(for: sending)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw APIError.from(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.offline("Your desktop could not be reached. Try again in a moment.")
        }
        let (file, response) = answer
        defer { try? FileManager.default.removeItem(at: file) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            // An error's body is a few words of JSON: read only the start of it.
            let body = (try? FileHandle(forReadingFrom: file)).flatMap { try? $0.read(upToCount: 64_000) } ?? Data()
            try APIClient.check(response, body: body)
        }
        try APIClient.check(response, body: Data())
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
    }

    /// Send one file as a form upload under the field name `file`. `progress` hears how much has gone, 0 to 1.
    func upload<T: Decodable>(_ path: String, file: OutgoingFile, progress: (@Sendable (Double) -> Void)? = nil) async throws -> T {
        var request = try urlRequest("POST", path)
        let boundary = "kairos-" + UUID().uuidString
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 60
        let safeName = file.name.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(file.mimeType)\r\n\r\n".utf8))
        body.append(file.data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let sending = request, form = body
        let watcher = progress.map { UploadProgress($0) }
        return try decode(try await exchange(method: "POST") { try await self.uploadSession.upload(for: sending, from: form, delegate: watcher) })
    }

    /// Open a server-sent event stream. The caller reads its lines until it ends or throws.
    func openStream(_ path: String) async throws -> URLSession.AsyncBytes {
        var request = try urlRequest("GET", path)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (bytes, response) = try await streamSession.bytes(for: request)
            try APIClient.check(response, body: Data())
            return bytes
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw APIError.from(error)
        }
    }

    // MARK: This phone

    /// The hardware name, like "iPhone17,1".
    static var deviceModel: String {
        var info = utsname()
        uname(&info)
        let mirror = Mirror(reflecting: info.machine)
        let text = mirror.children.reduce(into: "") { result, element in
            if let value = element.value as? Int8, value != 0 { result.append(Character(UnicodeScalar(UInt8(value)))) }
        }
        return text.isEmpty ? "iPhone" : text
    }

    static var deviceName: String { UIDevice.current.name }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }
}
