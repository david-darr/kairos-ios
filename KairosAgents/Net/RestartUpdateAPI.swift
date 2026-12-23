import Foundation

// "Restart to update": the desktop restarts into an update it has already downloaded. Every request it makes is in this
// file. The paired phone's token opens the question only (GET and POST /api/phone/update, for an admin's phone); the
// restart itself takes the account's own password each time, with the code when the account has two-step sign-in.

enum RestartUpdateRoute {
    /// The host feature (`server.features` in the session). Never `remote_update`: that one is the desktop's own page.
    static let feature = "phone_update_restart"
    static let path = "/api/phone/update"

    static func offered(by server: PhoneServerDTO?) -> Bool { server?.features?.on.contains(feature) ?? false }
}

/// GET /api/phone/update.
nonisolated struct UpdateStatusDTO: Decodable, Hashable, Sendable {
    /// The version that is running.
    var current: String?
    /// The version that is downloaded and verified, if there is one.
    var ready: String?
    /// The version a restart was already asked for. The desktop forgets it as it starts to restart, or after two minutes.
    var requested: String?
    /// What a restart would cut off, one line for each kind of work.
    var busy: [String]?
    /// The account has two-step sign-in: a code goes with the password.
    var twoStep: Bool?
}

/// Why a request did not go through, in words for the person.
nonisolated enum UpdateProblem: Error, Equatable, Sendable {
    /// No answer. `maybeSent`: the request may have reached the desktop all the same.
    case noAnswer(String, maybeSent: Bool)
    /// The desktop said no, with its own reason. `wait`: the seconds it wants before the next try.
    case refused(status: Int, words: String, wait: Int?)

    var words: String {
        switch self {
        case .noAnswer(let words, _): return words
        case .refused(_, let words, _): return words
        }
    }

    static let cannotCheck = "This \(Device.noun) cannot check yet that this is your desktop, so your password was not sent. Update Kairos on your computer."
}

/// Answers no redirect: a password goes to the address it was meant for, or nowhere.
nonisolated final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The two requests, to the address the phone is connected to.
struct UpdateRequests {
    let client: APIClient
    /// Asked right before a password goes out: is this address still the desktop this phone paired with? nil: the phone
    /// has nothing to check it against.
    let identity: () async -> AddressProbe.Verdict?
    /// The desktop no longer takes this phone's pairing.
    var unpaired: () -> Void = {}

    func status() async throws -> UpdateStatusDTO {
        let data = try await ask(try client.urlRequest("GET", RestartUpdateRoute.path))
        do {
            return try KJSON.decode(UpdateStatusDTO.self, from: data)
        } catch {
            throw UpdateProblem.refused(status: 200, words: APIError.unreadable("").plain, wait: nil)
        }
    }

    /// Ask for the restart. `version` is the one the desktop named. The password goes into this one request's body and is
    /// kept nowhere.
    func restart(into version: String, password: String, code: String) async throws {
        guard client.base.scheme?.lowercased() == "https" else { throw UpdateProblem.noAnswer(APIError.badAddress.plain, maybeSent: false) }
        switch await identity() {
        case .same?: break
        case .different?: throw UpdateProblem.noAnswer(Connection.notThisDesktop, maybeSent: false)
        case .unreachable?: throw UpdateProblem.noAnswer(APIError.noAnswer, maybeSent: false)
        case nil: throw UpdateProblem.noAnswer(UpdateProblem.cannotCheck, maybeSent: false)
        }
        var body = ["version": version, "password": password]
        if !code.isEmpty { body["totp_code"] = code }
        var request = try client.urlRequest("POST", RestartUpdateRoute.path)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try await ask(request)
    }

    private func ask(_ made: URLRequest) async throws -> Data {
        var request = made
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await client.answer(request, delegate: NoRedirects())
        } catch let error as URLError {
            // Only these can have lost the answer to a request that did arrive.
            let lost: [URLError.Code] = [.timedOut, .networkConnectionLost, .badServerResponse, .cancelled]
            throw UpdateProblem.noAnswer(APIError.from(error).plain, maybeSent: lost.contains(error.code))
        } catch {
            throw UpdateProblem.noAnswer(APIError.noAnswer, maybeSent: true)
        }
        guard !(200..<300).contains(http.statusCode) else { return data }
        let failure = APIClient.failure(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"),
                                        body: data, method: request.httpMethod)
        switch failure {
        case .offline(let words):
            // Cloudflare's answers for a desktop it did not reach at all.
            throw UpdateProblem.noAnswer(words, maybeSent: ![521, 523, 525, 526, 530].contains(http.statusCode))
        case .unauthorized:
            unpaired()
            throw UpdateProblem.refused(status: 401, words: failure.plain, wait: nil)
        default:
            let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init).map { min(max($0, 0), 3_600) }
            throw UpdateProblem.refused(status: http.statusCode, words: failure.plain, wait: wait)
        }
    }
}
