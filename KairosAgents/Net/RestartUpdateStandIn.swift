#if DEBUG
import SwiftUI

/// A made-up desktop for "Restart to update", in the network's place: it answers the same routes with the same statuses
/// and words as the desktop's routes/remote_update_routes.py (GET and POST /api/phone/update) and its password check in
/// routes/auth_routes.py. It serves the checks, the pictures and the tap tests. Nothing here is real and nothing leaves the phone.
nonisolated final class UpdateStandIn: URLProtocol, @unchecked Sendable {
    struct Call: Sendable {
        var method: String
        var url: String
        var headers: [String: String]
        var body: [String: String]
        var line: String { method + " " + (URL(string: url)?.path ?? "") }
    }

    struct Desk: Sendable {
        /// Each one answers at its own address, so a request still on its way to an earlier one never reaches it.
        let host = "desk-\(UInt32.random(in: 0...UInt32.max)).example.com"
        var password = "made-up-pass"
        var twoStep = false
        /// Each code works once.
        var codes: Set<String> = ["111111", "222222"]
        var isAdmin = true
        /// The host feature phone_update_restart.
        var enabled = true
        var running = "2.4.0"
        var ready: String? = "2.5.0"
        /// A newer download that arrives with the first try to restart.
        var newer: String?
        var requested: String?
        var busy: [String] = []
        var wrongTries = 0
        /// Seconds in the Retry-After of a locked answer.
        var retryAfter = 1
        /// The restart request gets no answer. `takesSilently`: it was taken all the same.
        var silent = false
        var takesSilently = false
        /// A whole answer in place of the restart's own: status and detail.
        var instead: (status: Int, detail: String)?
        /// Sends the restart request on to another address, keeping its body (307).
        var redirect: String?
        /// Answers of nothing after the restart, then the new version. nil: it never comes back.
        var silentPolls: Int? = 2
        /// The restart never happens: the old version keeps answering.
        var staysOld = false
        var calls: [Call] = []
        fileprivate var restarting: String?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var held = Desk()

    static var desk: Desk {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }

    static func change(_ work: (inout Desk) -> Void) { lock.withLock { work(&held) } }

    /// The version the pairing reads now, nil while the desktop is closed.
    static func poll() -> String? {
        lock.withLock {
            guard let version = held.restarting, !held.staysOld else { return held.running }
            guard let left = held.silentPolls else { return nil }
            guard left == 0 else { held.silentPolls = left - 1; return nil }
            held.running = version
            return version
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let sent = (try? JSONSerialization.jsonObject(with: UpdateStandIn.body(of: request))) as? [String: Any] ?? [:]
        let call = Call(method: request.httpMethod ?? "GET", url: url.absoluteString, headers: request.allHTTPHeaderFields ?? [:],
                        body: sent.compactMapValues { $0 as? String })
        guard let answer = UpdateStandIn.lock.withLock({ UpdateStandIn.answer(call, url, &UpdateStandIn.held) }),
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                             headerFields: answer.headers.merging(["Content-Type": "application/json"]) { mine, _ in mine }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        if let place = answer.headers["Location"].flatMap(URL.init(string:)) {
            var next = request
            next.url = place
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: answer.json)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            out.append(contentsOf: buffer.prefix(count))
        }
        return out
    }

    private typealias Answer = (status: Int, headers: [String: String], json: [String: Any])

    private static func no(_ status: Int, _ detail: String) -> Answer { (status, [:], ["detail": detail]) }

    static let token = "made-up-phone-token"
    static let locked = "Too many wrong sign-in tries. Wait a few minutes and try again."
    static let wrongPassword = "Check your password."
    static let wrongEither = "Check your password and authenticator code. A code you've already used needs to refresh."
    static let notAdmin = "admin privileges required"

    private static func answer(_ call: Call, _ url: URL, _ desk: inout Desk) -> Answer? {
        // Every request counts, wherever it went; only this desktop's own address answers.
        desk.calls.append(call)
        guard url.host == desk.host else { return no(404, "Not Found") }
        guard call.headers["Authorization"] == "Bearer " + token else { return no(401, "authentication required") }
        guard url.path == RestartUpdateRoute.path else { return no(404, "Not Found") }
        guard desk.isAdmin else { return no(403, notAdmin) }
        guard desk.enabled else { return no(404, "Not found.") }
        guard call.method == "POST" else {
            return (200, [:], ["enabled": true, "current": desk.running, "ready": desk.ready ?? NSNull() as Any,
                               "requested": desk.requested ?? NSNull() as Any, "busy": desk.busy, "two_step": desk.twoStep])
        }
        if let place = desk.redirect { return (307, ["Location": place], [:]) }
        if let instead = desk.instead { return no(instead.status, instead.detail) }
        if desk.silent {
            if desk.takesSilently { desk.restarting = desk.ready }
            return nil
        }
        // As the desktop's model: these fields and no other, and never an empty password.
        guard Set(call.body.keys).isSubset(of: ["version", "password", "totp_code"]), let password = call.body["password"], !password.isEmpty else {
            return no(422, "Field required")
        }
        if let newer = desk.newer { desk.ready = newer; desk.newer = nil }
        guard let ready = desk.ready else { return no(409, "No update is downloaded on that computer.") }
        guard call.body["version"] == ready else { return no(409, "The downloaded update is now \(ready). Look again before restarting.") }
        guard desk.busy.isEmpty else { return no(409, "Not restarting yet: \(desk.busy.joined(separator: ", ")). Try again when that is done.") }
        guard desk.wrongTries < 5 else { return (429, ["Retry-After": "\(desk.retryAfter)"], ["detail": locked]) }
        guard password == desk.password, !desk.twoStep || desk.codes.remove(call.body["totp_code"] ?? "") != nil else {
            desk.wrongTries += 1
            return no(403, desk.twoStep ? wrongEither : wrongPassword)
        }
        desk.restarting = ready
        return (200, [:], ["ok": true, "version": ready])
    }
}

extension RestartUpdate.Host {
    /// The made-up desktop. Its waits are short, so a check or a tap test sees the end.
    static func standIn(every: Duration = .milliseconds(15), giveUp: TimeInterval = 5, forgotten: TimeInterval = 3, unsure: TimeInterval = 2,
                        scheme: String = "https", identity: AddressProbe.Verdict? = .same, switchedOff: @escaping () -> Void = {}) -> RestartUpdate.Host {
        RestartUpdate.Host(
            username: { "alex" },
            requests: {
                UpdateRequests(client: APIClient(base: URL(string: "\(scheme)://\(UpdateStandIn.desk.host):8422")!, token: UpdateStandIn.token,
                                                 protocols: [UpdateStandIn.self]),
                               identity: { identity })
            },
            running: { UpdateStandIn.poll() }, switchedOff: switchedOff,
            every: every, giveUp: giveUp, forgotten: forgotten, unsure: unsure
        )
    }
}

/// Your desktop with the Update group in one state, reached by really going through the steps against the made-up
/// desktop (`-kDebugView chat.update-<state>`). `live` starts at the way in and answers taps.
struct RestartUpdatePicture: View {
    let state: String
    @State private var update: RestartUpdate
    @State private var connection: Connection
    @State private var started = false

    private static let busy = ["1 chat reply is being written", "2 tasks are running", "1 video is rendering", "1 call is on"]

    init(state: String) {
        self.state = state
        let host: RestartUpdate.Host = switch state {
        case "lost": .standIn(giveUp: 0.1)
        case "stayed": .standIn(forgotten: 0)
        case "restarting": .standIn(giveUp: 600)
        default: .standIn(every: .seconds(1), giveUp: 60, forgotten: 50)
        }
        var desktop = PairedDesktop.sample
        desktop.serverVersion = state == "back" ? "2.5.0" : "2.4.0"
        _connection = State(initialValue: Connection(preview: .connected, desktop: desktop, offersRemoteUpdate: state != "off"))
        _update = State(initialValue: RestartUpdate(host: host))
    }

    /// The made-up desktop this state starts from. Set once, as the page opens: SwiftUI makes this view again whenever it
    /// likes, and a desktop set up there would start over halfway.
    private static func desk(_ state: String) -> UpdateStandIn.Desk {
        var desk = UpdateStandIn.Desk()
        switch state {
        case "two-step", "code": desk.twoStep = true
        case "live-code": desk.twoStep = true; desk.silentPolls = 6
        case "locked": desk.wrongTries = 5; desk.retryAfter = 600
        case "busy": desk.busy = Self.busy
        case "live-busy": desk.busy = ["1 task is running"]
        case "moved": desk.newer = "2.5.1"
        case "none": desk.ready = nil
        case "restarting", "lost": desk.silentPolls = nil
        case "stayed": desk.staysOld = true
        case "unread": desk.isAdmin = false
        case "live": desk.silentPolls = 3
        default: break
        }
        return desk
    }

    var body: some View {
        ConnectionScreen(connection: connection, sampleDevices: ChatDebug.devices, update: update)
            .task { await play() }
    }

    private func play() async {
        guard !started else { return }
        started = true
        UpdateStandIn.desk = Self.desk(state)
        guard !state.hasPrefix("live"), state != "idle", state != "off" else { return }
        await update.ask()
        guard !["ready", "two-step", "none", "unread"].contains(state) else { return }
        try? await Task.sleep(for: .milliseconds(900))
        switch state {
        case "wrong": await update.send(password: "not it", code: "")
        case "code": await update.send(password: "made-up-pass", code: "999999")
        default: await update.send(password: "made-up-pass", code: "")
        }
    }
}
#endif
