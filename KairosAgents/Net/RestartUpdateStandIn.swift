#if DEBUG
import SwiftUI

/// A made-up desktop for "Restart to update", in the network's place: it answers the same routes with the same statuses
/// and words as the desktop's routes/auth_routes.py and routes/remote_update_routes.py. It serves the checks, the
/// pictures and the tap tests. Nothing here is real and nothing leaves the phone.
nonisolated final class UpdateStandIn: URLProtocol, @unchecked Sendable {
    struct Call: Sendable {
        var method: String
        var path: String
        var cookie: String?
        var bearer: String?
        var origin: String?
        var proof: String?
        var body: [String: String]
        var line: String { method + " " + path }
    }

    struct Desk: Sendable {
        /// Each one answers at its own address, so a sign-out still on its way to an earlier one never reaches it.
        let host = "desk-\(UInt32.random(in: 0...UInt32.max)).example.com"
        var password = "made-up-pass"
        var twoStep = false
        /// Each code works once.
        var codes: Set<String> = ["111111", "222222"]
        var isAdmin = true
        var enabled = true
        var running = "2.4.0"
        var ready: String? = "2.5.0"
        /// A newer download that arrives with the first try to restart.
        var newer: String?
        var requested: String?
        var busy: [String] = []
        var wrongTries = 0
        /// Paths that get no answer.
        var silent: Set<String> = []
        /// A whole answer in place of a path's own: status and detail.
        var instead: [String: (Int, String)] = [:]
        /// Answers of nothing after the restart, then the new version. nil: it never comes back.
        var silentPolls: Int? = 2
        /// The restart never happens: the old version keeps answering.
        var staysOld = false
        var calls: [Call] = []
        var signedIn = false
        fileprivate var proof: String?
        fileprivate var restarting: String?
        fileprivate var made = 0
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
        var call = Call(method: request.httpMethod ?? "GET", path: url.path, cookie: request.value(forHTTPHeaderField: "Cookie"),
                        bearer: request.value(forHTTPHeaderField: "Authorization"), origin: request.value(forHTTPHeaderField: "Origin"),
                        proof: request.value(forHTTPHeaderField: "X-Kairos-Reauth"), body: [:])
        let sent = (try? JSONSerialization.jsonObject(with: UpdateStandIn.body(of: request))) as? [String: Any] ?? [:]
        call.body = sent.compactMapValues { $0 as? String }
        guard let answer = UpdateStandIn.lock.withLock({ url.host == UpdateStandIn.held.host ? UpdateStandIn.answer(call, &UpdateStandIn.held) : UpdateStandIn.gone }),
              let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                             headerFields: answer.headers.merging(["Content-Type": "application/json"]) { mine, _ in mine }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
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

    /// An earlier desktop's answer.
    private static var gone: Answer? { (200, [:], ["ok": true]) }

    private static func no(_ status: Int, _ detail: String) -> Answer { (status, [:], ["detail": detail]) }

    static let locked = "Too many wrong sign-in tries. Wait a few minutes and try again."
    static let pagesOnly = "This request must come from the Kairos app."

    private static func answer(_ call: Call, _ desk: inout Desk) -> Answer? {
        desk.calls.append(call)
        if desk.silent.contains(call.path) { return nil }
        if let instead = desk.instead[call.path] { return no(instead.0, instead.1) }
        let known = call.cookie?.contains("jarvis_session=s\(desk.made)") == true && desk.signedIn
        switch call.line {
        case "POST /api/auth/login":
            guard desk.wrongTries < 5 else { return no(429, locked) }
            guard call.body["password"] == desk.password, call.body["username"] == "alex" else {
                desk.wrongTries += 1
                return no(401, "invalid username or password")
            }
            if desk.twoStep {
                guard let code = call.body["totp_code"], desk.codes.remove(code) != nil else {
                    if call.body["totp_code"] != nil { desk.wrongTries += 1 }
                    return no(401, "invalid or missing 2FA code")
                }
            }
            desk.made += 1
            desk.signedIn = true
            return (200, ["Set-Cookie": "jarvis_session=s\(desk.made); HttpOnly; Max-Age=2592000; Path=/; SameSite=lax, kairos_device=d1; expires=Wed, 01 Jan 2098 00:00:00 GMT; HttpOnly; Path=/; SameSite=lax"],
                    ["username": "alex", "is_admin": desk.isAdmin])
        case "GET /api/auth/status":
            return (200, [:], ["auth_enabled": true, "is_admin": known && desk.isAdmin, "totp_enabled": known && desk.twoStep])
        case "POST /api/auth/logout":
            if known {
                desk.signedIn = false
                desk.proof = nil
            }
            return (200, ["Set-Cookie": "jarvis_session=\"\"; expires=Thu, 01 Jan 1998 00:00:00 GMT; Max-Age=0; Path=/; SameSite=lax"], ["ok": true, "remaining": [String]()])
        default: break
        }
        guard known else { return no(401, "authentication required") }
        switch call.line {
        case "POST /api/auth/reauth":
            guard desk.wrongTries < 5 else { return no(429, locked) }
            let codeGood = !desk.twoStep || desk.codes.contains(call.body["totp_code"] ?? "")
            guard call.body["password"] == desk.password, codeGood else {
                desk.wrongTries += 1
                return no(403, desk.twoStep ? "Check your password and authenticator code. A code you've already used needs to refresh." : "Check your password.")
            }
            if desk.twoStep { desk.codes.remove(call.body["totp_code"] ?? "") }
            desk.proof = "proof-\(desk.calls.count)"
            return (200, [:], ["proof": desk.proof ?? ""])
        case "GET /api/update/status":
            guard desk.isAdmin else { return no(403, "admin privileges required") }
            guard desk.enabled else { return (200, [:], ["enabled": false]) }
            return (200, [:], ["enabled": true, "current": desk.running, "ready": desk.ready ?? NSNull() as Any,
                               "requested": desk.requested ?? NSNull() as Any, "busy": desk.busy])
        case "POST /api/update/restart":
            guard desk.enabled else { return no(404, "Not found.") }
            if let newer = desk.newer { desk.ready = newer; desk.newer = nil }
            guard let ready = desk.ready else { return no(409, "No update is downloaded on that computer.") }
            guard call.body["version"] == ready else { return no(409, "The downloaded update is now \(ready). Look again before restarting.") }
            guard desk.busy.isEmpty else { return no(409, "Not restarting yet: \(desk.busy.joined(separator: ", ")). Try again when that is done.") }
            guard let proof = desk.proof, call.proof == proof else { return no(403, "Confirm your password and authenticator code, if enabled, to continue.") }
            desk.proof = nil
            desk.requested = ready
            desk.restarting = ready
            return (200, [:], ["ok": true, "version": ready])
        default:
            return no(404, "Not Found")
        }
    }
}

extension RestartUpdate.Host {
    /// The made-up desktop. Its waits are short, so a check or a tap test sees the end.
    static func standIn(every: Duration = .milliseconds(15), giveUp: TimeInterval = 5, forgotten: TimeInterval = 3,
                        awayFor: Duration = .milliseconds(60)) -> RestartUpdate.Host {
        RestartUpdate.Host(
            username: { "alex" },
            open: {
                guard let made = PersonSession(base: URL(string: "https://\(UpdateStandIn.desk.host):8422")!, proven: { true }, protocols: [UpdateStandIn.self]) else {
                    throw UpdateProblem.publicAddress
                }
                return made
            },
            running: { UpdateStandIn.poll() },
            every: every, giveUp: giveUp, forgotten: forgotten, awayFor: awayFor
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
        default: .standIn(every: .seconds(1), giveUp: 60, forgotten: 50, awayFor: .seconds(22))
        }
        var desktop = PairedDesktop.sample
        desktop.serverVersion = state == "back" ? "2.5.0" : "2.4.0"
        _connection = State(initialValue: Connection(preview: .connected, desktop: desktop, offersRemoteUpdate: state != "off"))
        _update = State(initialValue: RestartUpdate(host: host))
    }

    /// The made-up desktop this state starts from. Set once, as the page opens: SwiftUI makes this view again whenever it
    /// likes, and a desktop set up there would forget its sign-ins halfway.
    private static func desk(_ state: String) -> UpdateStandIn.Desk {
        var desk = UpdateStandIn.Desk()
        switch state {
        case "again", "code": desk.twoStep = true
        case "live-code": desk.twoStep = true; desk.silentPolls = 6
        case "locked": desk.wrongTries = 5
        case "busy": desk.busy = Self.busy
        case "live-busy": desk.busy = ["1 task is running"]
        case "moved": desk.newer = "2.5.1"
        case "none": desk.ready = nil
        case "restarting", "lost": desk.silentPolls = nil
        case "stayed": desk.staysOld = true
        case "tailscale": desk.instead = ["/api/auth/login": (403, UpdateStandIn.pagesOnly)]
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
        update.ask()
        try? await Task.sleep(for: .milliseconds(900))
        switch state {
        case "ask": return
        case "wrong": await update.send(password: "not it", code: "")
        case "code": await update.send(password: "made-up-pass", code: "")
        default: await update.send(password: "made-up-pass", code: "111111")
        }
        if ["busy", "moved", "restarting", "back", "lost", "stayed"].contains(state) { await update.send(password: "", code: "") }
    }
}
#endif
