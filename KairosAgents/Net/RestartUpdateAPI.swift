import Foundation

// "Restart to update": the desktop restarts into an update it has already downloaded (its host feature `remote_update`).
//
// The pairing token may not see or start it (the desktop's core/phone_devices.py), and that is on purpose: a lost phone
// must not be able to restart the computer. So the person signs in for this one thing, with their own password, through
// the desktop's ordinary sign-in route, exactly as in a browser. That sign-in lives in `PersonSession`: its own network
// session, its own cookies in memory, no pairing token beside it, and it is signed out as soon as the restart is asked for.

/// GET /api/update/status, for an admin's own sign-in.
nonisolated struct UpdateStatusDTO: Decodable, Hashable, Sendable {
    var enabled: Bool?
    /// The version that is running.
    var current: String?
    /// The version that is downloaded and verified, if there is one.
    var ready: String?
    /// The version a restart was already asked for, for the two minutes that lasts.
    var requested: String?
    /// What a restart would cut off, one line for each kind of work.
    var busy: [String]?
}

/// GET /api/auth/status, the two things asked of it here.
nonisolated struct PersonStatusDTO: Decodable, Hashable, Sendable {
    var isAdmin: Bool?
    var totpEnabled: Bool?
}

/// The desktop's one-use proof that the password was given again (POST /api/auth/reauth).
nonisolated struct RecentAuthDTO: Decodable, Sendable {
    var proof: String
}

/// Why one step did not go through, in words for the person.
nonisolated enum UpdateProblem: Error, Equatable, Sendable {
    /// No answer. `maybeSent`: the request may have reached the desktop all the same.
    case noAnswer(String, maybeSent: Bool)
    /// The desktop said no, with its own reason.
    case refused(status: Int, words: String)
    /// The account has two-step sign-in and no code came with the password.
    case codeWanted
    /// The sign-in is no longer good.
    case signInEnded
    /// Only the public address was found, which takes this sign-in from its own pages only.
    case publicAddress

    var words: String {
        switch self {
        case .noAnswer(let words, _): return words
        case .refused(_, let words): return words
        case .codeWanted: return "This account uses two-step sign-in. Enter your password and the code from your authenticator app."
        case .signInEnded: return "That sign-in ended. Enter your password again."
        case .publicAddress:
            return "This works over Tailscale only for now, not over the Kairos address. Turn on Tailscale on this \(Device.noun) and on your computer, then try again."
        }
    }

    static let wrongPassword = "That password is not right."
    static let wrongCode = "That code is not right, or it was already used. Enter your password and the next code."
    static let notAdmin = "Only an admin account can restart that computer."
    static let notConfirmed = "Confirm your password to go on."
}

/// Answers no redirect: a password goes to the address it was meant for, or nowhere.
nonisolated final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// One short sign-in as the person. The password is only ever an argument here: it goes into one request and is not kept.
final class PersonSession {
    let base: URL
    /// Asked again before the password goes out a second time: is this address still the desktop this phone paired with?
    private let proven: () async -> Bool
    private let session: URLSession
    private var cookies: [String: String] = [:]
    private var proof: String?

    /// nil for an address that is not https. `protocols` is for the checks: a made-up desktop in the network's place.
    init?(base: URL, proven: @escaping () async -> Bool, protocols: [AnyClass] = []) {
        guard base.scheme?.lowercased() == "https" else { return nil }
        self.base = base
        self.proven = proven
        let plain = URLSessionConfiguration.ephemeral
        plain.timeoutIntervalForRequest = 20
        plain.timeoutIntervalForResource = 60
        plain.waitsForConnectivity = false
        // The cookies are read and sent by hand, so no store on this phone ever holds this sign-in.
        plain.httpCookieStorage = nil
        plain.httpShouldSetCookies = false
        plain.httpCookieAcceptPolicy = .never
        plain.urlCredentialStorage = nil
        plain.urlCache = nil
        if !protocols.isEmpty { plain.protocolClasses = protocols }
        session = URLSession(configuration: plain, delegate: NoRedirects(), delegateQueue: nil)
    }

    var isSignedIn: Bool { !cookies.isEmpty }
    /// The password was confirmed and the desktop's proof has not been used.
    var isConfirmed: Bool { proof != nil }

    // MARK: Routes

    /// POST /api/auth/login, as the sign-in page does it.
    func signIn(username: String, password: String, code: String) async throws {
        var body: [String: Any] = ["username": username, "password": password]
        if !code.isEmpty { body["totp_code"] = code }
        do {
            _ = try await ask("POST", "/api/auth/login", json: body)
        } catch UpdateProblem.refused(401, let words) {
            guard words.lowercased().contains("2fa") else { throw UpdateProblem.refused(status: 401, words: UpdateProblem.wrongPassword) }
            throw code.isEmpty ? UpdateProblem.codeWanted : .refused(status: 401, words: UpdateProblem.wrongCode)
        }
        guard isSignedIn else { throw UpdateProblem.refused(status: 200, words: "Your desktop did not sign this \(Device.noun) in. Try again.") }
    }

    /// GET /api/auth/status.
    func who() async throws -> PersonStatusDTO { try read(await ask("GET", "/api/auth/status")) }

    /// GET /api/update/status.
    func status() async throws -> UpdateStatusDTO { try read(await ask("GET", "/api/update/status")) }

    /// POST /api/auth/reauth: the password again (and a fresh code), for one restart in the next five minutes.
    func confirm(password: String, code: String) async throws {
        guard await proven() else { throw UpdateProblem.noAnswer(APIError.noAnswer, maybeSent: false) }
        let answer: RecentAuthDTO = try read(await ask("POST", "/api/auth/reauth", json: [
            "password": password, "totp_code": code.isEmpty ? NSNull() as Any : code as Any,
        ]))
        proof = answer.proof
    }

    /// POST /api/update/restart. The version is the one the desktop named, never one from here.
    func restart(into version: String) async throws {
        let used = proof ?? ""
        do {
            _ = try await ask("POST", "/api/update/restart", json: ["version": version], headers: ["X-Kairos-Reauth": used])
            proof = nil
        } catch UpdateProblem.refused(let status, let words) {
            // The desktop looks at the proof last: any other refusal leaves it good.
            if status == 403 { proof = nil }
            throw UpdateProblem.refused(status: status, words: words)
        } catch {
            proof = nil
            throw error
        }
    }

    /// POST /api/auth/logout, twice if the first try gets no answer. Nothing of the sign-in is left here either way.
    func signOut() async {
        if isSignedIn {
            for _ in 0..<2 {
                do {
                    _ = try await ask("POST", "/api/auth/logout")
                    break
                } catch UpdateProblem.noAnswer {
                    continue
                } catch {
                    break
                }
            }
        }
        cookies = [:]
        proof = nil
        session.finishTasksAndInvalidate()
    }

    // MARK: One request

    private func ask(_ method: String, _ path: String, json: [String: Any]? = nil, headers: [String: String] = [:]) async throws -> Data {
        guard let url = URL(string: path, relativeTo: base)?.absoluteURL else { throw UpdateProblem.noAnswer(APIError.badAddress.plain, maybeSent: false) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if !cookies.isEmpty {
            request.setValue(cookies.keys.sorted().map { "\($0)=\(cookies[$0] ?? "")" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        if let json {
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let answer: (Data, URLResponse)
        do {
            answer = try await session.data(for: request)
        } catch let error as URLError {
            // Only these can have lost the answer to a request that did arrive.
            let lost: [URLError.Code] = [.timedOut, .networkConnectionLost, .badServerResponse, .cancelled]
            throw UpdateProblem.noAnswer(APIError.from(error).plain, maybeSent: lost.contains(error.code))
        } catch {
            throw UpdateProblem.noAnswer(APIError.noAnswer, maybeSent: true)
        }
        guard let http = answer.1 as? HTTPURLResponse else { throw UpdateProblem.noAnswer(APIError.noAnswer, maybeSent: true) }
        keepCookies(http, from: url)
        guard !(200..<300).contains(http.statusCode) else { return answer.0 }
        switch APIClient.failure(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"), body: answer.0, method: method) {
        case .offline(let words): throw UpdateProblem.noAnswer(words, maybeSent: true)
        case .unauthorized: throw UpdateProblem.signInEnded
        case .server(_, let words) where words == PersonSession.pagesOnly: throw UpdateProblem.publicAddress
        case let other: throw UpdateProblem.refused(status: http.statusCode, words: other.plain)
        }
    }

    /// The public address's answer to a change that none of its own pages started (the desktop's core/remote_tunnel.py).
    /// This app is not such a page and does not say it is.
    private static let pagesOnly = "This request must come from the Kairos app."

    private func keepCookies(_ response: HTTPURLResponse, from url: URL) {
        var fields: [String: String] = [:]
        for (name, value) in response.allHeaderFields {
            if let name = name as? String, let value = value as? String { fields[name] = value }
        }
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url) {
            let over = cookie.expiresDate.map { $0 <= Date() } ?? false
            cookies[cookie.name] = over || cookie.value.isEmpty ? nil : cookie.value
        }
    }

    private func read<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try KJSON.decode(T.self, from: data)
        } catch {
            throw UpdateProblem.refused(status: 200, words: APIError.unreadable("").plain)
        }
    }
}

/// Which address the sign-in may go to.
enum RestartUpdateDoor {
    /// The pairing's own addresses that take it, best first: https, and not a Kairos-run public name, which answers a
    /// sign-in from its own pages only.
    static func addresses(_ desktop: PairedDesktop) -> [URL] {
        AddressBook.candidates(desktop.addresses, paired: desktop.address, pinned: desktop.identity != nil)
            .filter { $0.kind != DesktopAddress.Kind.cloudflare }
            .compactMap { AddressBook.origin($0.url).flatMap(URL.init(string:)) }
            .filter { !AddressBook.isKairosHost($0.host ?? "") }
    }

    /// The first of them that proves it is the desktop this phone paired with, before any password goes there. Always
    /// asked, the address in use included.
    static func open(_ desktop: PairedDesktop?, probe: @escaping (URL, String) async -> AddressProbe.Verdict,
                     protocols: [AnyClass] = []) async throws -> PersonSession {
        guard let desktop else { throw UpdateProblem.noAnswer(APIError.notPaired.plain, maybeSent: false) }
        guard let pinned = desktop.identity else {
            throw UpdateProblem.noAnswer("This \(Device.noun) cannot check yet that this is your desktop, so your password was not sent. Update Kairos on your computer.", maybeSent: false)
        }
        let doors = addresses(desktop)
        guard !doors.isEmpty else { throw UpdateProblem.publicAddress }
        var stranger = false
        for door in doors {
            switch await probe(door, pinned) {
            case .same:
                if let made = PersonSession(base: door, proven: { await probe(door, pinned) == .same }, protocols: protocols) { return made }
            case .different: stranger = true
            case .unreachable: break
            }
        }
        if stranger { throw UpdateProblem.noAnswer(Connection.notThisDesktop, maybeSent: false) }
        // Connected all the same, so by its public name: say what is missing.
        let hasPublic = desktop.addresses.contains { $0.kind == DesktopAddress.Kind.cloudflare }
        throw hasPublic ? UpdateProblem.publicAddress : .noAnswer(APIError.noAnswer, maybeSent: false)
    }
}
