#if DEBUG
import Foundation

/// "Restart to update" against a made-up desktop in the network's place (`-kDebugView chat.update-checks`): what is sent
/// where, what is kept, and what each answer turns into.
@MainActor
enum RestartUpdateChecks {
    private typealias Desk = UpdateStandIn.Desk
    private static let pass = "made-up-pass"

    static func run() async -> [CheckOutcome] {
        let shared = HTTPCookieStorage.shared.cookies?.count ?? 0
        return await runChecks([
            ("whole.way", {
                let update = begin(Desk())
                update.ask()
                await update.send(password: pass, code: "")
                let offer = try offered(update)
                try expect(offer.version == "2.5.0" && offer.running == "2.4.0" && !offer.asksPassword, "offers \(offer)")
                try expect(!lines().contains("POST /api/update/restart"), "restarted before the button")
                await update.send(password: "", code: "")
                try expect(update.card == .restarting("2.5.0") && update.question == nil, "after the button: \(update.card)")
                try await ends(update, .back("2.5.0"))
                try expect(lines() == ["POST /api/auth/login", "GET /api/auth/status", "GET /api/update/status", "POST /api/auth/reauth",
                                       "POST /api/update/restart", "POST /api/auth/logout"], "sent \(lines())")
                return "sign in, look, confirm, restart, sign out, back on 2.5.0"
            }),
            ("sign-in.own", {
                let calls = UpdateStandIn.desk.calls
                try expect(calls.count == 6, "\(calls.count) calls")
                try expect(calls.allSatisfy { $0.bearer == nil }, "the pairing token went along")
                try expect(calls.allSatisfy { $0.origin == nil }, "it says it is a page")
                try expect(calls.dropFirst().allSatisfy { $0.cookie == "jarvis_session=s1; kairos_device=d1" }, "cookies \(calls.map { $0.cookie ?? "none" })")
                try expect((HTTPCookieStorage.shared.cookies?.count ?? 0) == shared, "a cookie reached the shared store")
                try expect(calls.filter { $0.body["password"] != nil }.map(\.path) == ["/api/auth/login", "/api/auth/reauth"], "the password went elsewhere")
                try expect(calls[4].body == ["version": "2.5.0"] && calls[4].proof == "proof-4", "restart sent \(calls[4])")
                return "its own cookies, no token, no Origin; the password in two requests only"
            }),
            ("password.wrong", {
                let update = begin(Desk())
                update.ask()
                await update.send(password: "guess", code: "")
                try expect(update.problem == UpdateProblem.wrongPassword && update.question == .signIn && !update.isSignedIn, "\(update.problem ?? "nothing")")
                await update.send(password: pass, code: "")
                _ = try offered(update)
                try expect(update.problem == nil, "the old problem stayed")
                return "said, asked again, then in"
            }),
            ("code.wanted", {
                var desk = Desk()
                desk.twoStep = true
                let update = begin(desk)
                update.ask()
                await update.send(password: pass, code: "")
                try expect(update.problem == UpdateProblem.codeWanted.words, "no code: \(update.problem ?? "nothing")")
                await update.send(password: pass, code: "999999")
                try expect(update.problem == UpdateProblem.wrongCode, "wrong code: \(update.problem ?? "nothing")")
                await update.send(password: pass, code: "111111")
                let offer = try offered(update)
                try expect(offer.twoStep && offer.asksPassword, "the next code is not asked for")
                await update.send(password: pass, code: "111111")
                try expect(update.problem?.contains("already used") == true && update.card == .idle, "a used code: \(update.problem ?? "nothing")")
                await update.send(password: pass, code: "222222")
                try expect(update.card == .restarting("2.5.0"), "\(update.card), \(update.problem ?? "")")
                return "asked for, wrong, a used one refused, the next one restarts"
            }),
            ("locked.out", {
                let update = begin(Desk())
                update.ask()
                for _ in 0..<5 { await update.send(password: "guess", code: "") }
                await update.send(password: pass, code: "")
                try expect(update.problem == UpdateStandIn.locked && update.question == .signIn, "\(update.problem ?? "nothing")")
                return "the desktop's own words after five wrong tries"
            }),
            ("busy", {
                var desk = Desk()
                desk.busy = ["1 task is running"]
                let update = begin(desk)
                update.ask()
                await update.send(password: pass, code: "")
                try expect(try offered(update).busy == ["1 task is running"], "not said before the button")
                UpdateStandIn.change { $0.busy = ["2 tasks are running", "1 call is on"] }
                await update.send(password: "", code: "")
                let offer = try offered(update)
                try expect(offer.busy.count == 2 && !offer.asksPassword && update.problem == nil && update.card == .idle, "\(offer)")
                UpdateStandIn.change { $0.busy = [] }
                await update.send(password: "", code: "")
                try expect(update.card == .restarting("2.5.0"), "\(update.card)")
                return "named, nothing restarted, then through with the same password"
            }),
            ("newer.download", {
                var desk = Desk()
                desk.newer = "2.5.1"
                let update = begin(desk)
                update.ask()
                await update.send(password: pass, code: "")
                await update.send(password: "", code: "")
                try expect(try offered(update).version == "2.5.1" && update.problem?.contains("now 2.5.1") == true, "\(update.problem ?? "nothing")")
                await update.send(password: "", code: "")
                try expect(update.card == .restarting("2.5.1"), "\(update.card)")
                return "2.5.0 refused, 2.5.1 offered by name"
            }),
            ("no.update", {
                var desk = Desk()
                desk.ready = nil
                let update = begin(desk)
                update.ask()
                await update.send(password: pass, code: "")
                try expect(update.card == .nothing(running: "2.4.0") && update.question == nil, "\(update.card)")
                try await signedOut()
                try expect(!lines().contains("POST /api/auth/reauth"), "the password was sent again for nothing")
                desk.ready = "2.5.0"
                desk.enabled = false
                let off = begin(desk)
                off.ask()
                await off.send(password: pass, code: "")
                try expect(off.card == .nothing(running: ""), "switched off: \(off.card)")
                return "said, and signed out"
            }),
            ("not.admin", {
                var desk = Desk()
                desk.isAdmin = false
                let update = begin(desk)
                update.ask()
                await update.send(password: pass, code: "")
                try expect(update.problem == UpdateProblem.notAdmin && !update.isSignedIn, "\(update.problem ?? "nothing")")
                try await signedOut()
                return "refused and signed out"
            }),
            ("proof.ran-out", {
                let update = begin(Desk())
                update.ask()
                await update.send(password: pass, code: "")
                UpdateStandIn.change { $0.instead["/api/update/restart"] = (403, "Confirm your password and authenticator code, if enabled, to continue.") }
                await update.send(password: "", code: "")
                try expect(try offered(update).asksPassword && update.problem == UpdateProblem.notConfirmed, "\(update.problem ?? "nothing")")
                UpdateStandIn.change { $0.instead = [:] }
                await update.send(password: pass, code: "")
                try expect(update.card == .restarting("2.5.0"), "\(update.card)")
                return "after five minutes the password is asked again"
            }),
            ("cancel.signs-out", {
                let update = begin(Desk())
                update.ask()
                await update.send(password: pass, code: "")
                update.cancel()
                try expect(!update.isSignedIn && update.question == nil && update.card == .idle, "\(update.card)")
                try await signedOut()
                try expect(!lines().contains("POST /api/update/restart"), "restarted")
                return "nothing restarted, no sign-in left"
            }),
            ("answer.lost", {
                let update = begin(Desk())
                update.ask()
                await update.send(password: pass, code: "")
                UpdateStandIn.change { $0.silent = ["/api/update/restart"] }
                await update.send(password: "", code: "")
                try expect(update.problem?.contains("did not get that") == true && update.card == .idle, "\(update.problem ?? "nothing")")
                // The same, and the desktop had taken it.
                let taken = begin(Desk())
                taken.ask()
                await taken.send(password: pass, code: "")
                UpdateStandIn.change { $0.silent = ["/api/update/restart"]; $0.requested = "2.5.0" }
                await taken.send(password: "", code: "")
                try expect(taken.card == .restarting("2.5.0"), "\(taken.card)")
                try expect(lines().filter { $0 == "POST /api/update/restart" }.count == 1, "asked twice")
                return "looks before asking again"
            }),
            ("wait.no-answer", {
                var desk = Desk()
                desk.silentPolls = nil
                let update = begin(desk, .standIn(giveUp: 0.15))
                try await restart(update)
                try await ends(update, .lost("2.5.0"))
                await update.look()
                try expect(update.card == .lost("2.5.0"), "still closed: \(update.card)")
                UpdateStandIn.change { $0.silentPolls = 0 }
                await update.look()
                try expect(update.card == .back("2.5.0"), "\(update.card)")
                try expect(lines().filter { $0 == "POST /api/update/restart" }.count == 1, "asked twice")
                return "not back yet, then found by Check again"
            }),
            ("wait.old-version", {
                var desk = Desk()
                desk.staysOld = true
                let update = begin(desk, .standIn(forgotten: 0.1))
                try await restart(update)
                try await ends(update, .stayed(running: "2.4.0", wanted: "2.5.0"))
                return "says the old version is still running"
            }),
            ("away.waiting", {
                var desk = Desk()
                desk.silentPolls = nil
                let update = begin(desk, .standIn(every: .milliseconds(120), giveUp: 0.3))
                try await restart(update)
                update.wentAway()
                try await Task.sleep(for: .milliseconds(200))
                update.cameBack()
                try await Task.sleep(for: .milliseconds(180))
                try expect(update.card == .restarting("2.5.0"), "gave up as the app came back: \(update.card)")
                UpdateStandIn.change { $0.silentPolls = 0 }
                try await ends(update, .back("2.5.0"))
                return "the wait goes on after the app was closed"
            }),
            ("away.signed-in", {
                let update = begin(Desk())
                update.ask()
                await update.send(password: pass, code: "")
                update.wentAway()
                update.cameBack()
                try await Task.sleep(for: .milliseconds(120))
                try expect(update.isSignedIn, "a short look elsewhere ended it")
                update.wentAway()
                try expect(await waitUntil { !update.isSignedIn }, "the sign-in was kept")
                try await signedOut()
                try expect(update.question == .signIn && update.problem?.contains("away") == true, "\(update.problem ?? "nothing")")
                // Closed while the sign-in is on its way.
                let early = begin(Desk())
                early.ask()
                early.wentAway()
                await early.send(password: pass, code: "")
                try expect(await waitUntil { !early.isSignedIn && early.question == .signIn }, "a sign-in made while away was kept")
                try await signedOut()
                return "kept for a code from another app, ended when left"
            }),
            ("public.address", {
                var desk = Desk()
                desk.instead = ["/api/auth/login": (403, UpdateStandIn.pagesOnly)]
                let update = begin(desk)
                update.ask()
                await update.send(password: pass, code: "")
                try expect(update.problem == UpdateProblem.publicAddress.words, "\(update.problem ?? "nothing")")
                return "a refusal there is said, not worked round"
            }),
            ("door.addresses", {
                try expect(RestartUpdateDoor.addresses(desktop([ts, cf])).map(\.absoluteString) == [ts], "\(RestartUpdateDoor.addresses(desktop([ts, cf])))")
                try expect(RestartUpdateDoor.addresses(desktop([cf])).isEmpty, "the public name takes a password")
                try expect(RestartUpdateDoor.addresses(desktop([], paired: "http://desk.example.com")).isEmpty, "http takes a password")
                try expect(PersonSession(base: URL(string: "http://desk.example.com")!, proven: { true }) == nil, "a sign-in over http")
                return "Tailscale only: never the public name, never http"
            }),
            ("door.identity", {
                UpdateStandIn.desk = Desk()
                for (verdict, wanted) in [(AddressProbe.Verdict.different, Connection.notThisDesktop), (.unreachable, APIError.noAnswer)] {
                    do {
                        _ = try await RestartUpdateDoor.open(desktop([ts]), probe: { _, _ in verdict }, protocols: [UpdateStandIn.self])
                        throw CheckFailed("opened for \(verdict)")
                    } catch let problem as UpdateProblem {
                        try expect(problem.words == wanted, problem.words)
                    }
                }
                do {
                    _ = try await RestartUpdateDoor.open(desktop([ts], identity: nil), probe: { _, _ in .same }, protocols: [UpdateStandIn.self])
                    throw CheckFailed("opened with nothing to check against")
                } catch is UpdateProblem {}
                do {
                    _ = try await RestartUpdateDoor.open(desktop([ts, cf]), probe: { _, _ in .unreachable }, protocols: [UpdateStandIn.self])
                    throw CheckFailed("opened with Tailscale off")
                } catch let problem as UpdateProblem {
                    try expect(problem == .publicAddress, problem.words)
                }
                try expect(lines().isEmpty, "something was sent: \(lines())")
                let good = try await RestartUpdateDoor.open(desktop([ts]), probe: { _, _ in .same }, protocols: [UpdateStandIn.self])
                try expect(good.base.absoluteString == ts, "\(good.base)")
                await good.close()
                return "no password before the address proves itself"
            }),
            ("shown.to", {
                let update = RestartUpdate(host: .standIn())
                func shown(_ admin: Bool, _ offers: Bool, _ state: Connection.State = .connected) -> Bool {
                    var desk = PairedDesktop.sample
                    desk.isAdmin = admin
                    return update.shown(Connection(preview: state, desktop: desk, offersRemoteUpdate: offers))
                }
                try expect(shown(true, true), "an admin does not see it")
                try expect(!shown(false, true) && !shown(true, false) && !shown(true, true, .offline("")), "shown to someone else")
                func server(_ features: String) throws -> PhoneServerDTO? {
                    try KJSON.decode(PhoneSessionDTO.self, from: #"{"server": {"version": "2.4.0""# + features + "}}").server
                }
                let on = try server(#", "features": {"phone_route": true, "remote_update": true}"#)
                try expect(RestartUpdateRoute.offered(by: on, feature: "phone_route"), "read as \(String(describing: on))")
                for other in ["", #", "features": {"remote_update": true}"#, #", "features": {"phone_route": false}"#, #", "features": {"phone_route": "yes"}"#, #", "features": []"#] {
                    try expect(!RestartUpdateRoute.offered(by: try server(other), feature: "phone_route"), "offered by \(other)")
                }
                try expect(!RestartUpdateRoute.offered(by: on, feature: nil), "shown before the route is known")
                try expect(RestartUpdateRoute.feature != "remote_update", "the desktop page's own feature shows the row")
                return "an admin, on a desktop with the phone's own route; nobody until then"
            }),
        ])
    }

    // MARK: Pieces

    private static let ts = "https://desk.example.ts.net:8422"
    private static let cf = "https://example.kairos-agents.com"

    private static func desktop(_ urls: [String], paired: String? = nil, identity: String? = String(repeating: "ab", count: 32)) -> PairedDesktop {
        PairedDesktop(address: paired ?? urls.first ?? ts, username: "alex", isAdmin: true, color: "", serverName: "Kairos", serverVersion: "2.4.0", deviceId: "d_1",
                      addresses: urls.map { DesktopAddress(kind: AddressBook.kind(of: $0), url: $0) }, identity: identity)
    }

    private static func begin(_ desk: Desk, _ host: RestartUpdate.Host = .standIn()) -> RestartUpdate {
        UpdateStandIn.desk = desk
        return RestartUpdate(host: host)
    }

    private static func lines() -> [String] { UpdateStandIn.desk.calls.map(\.line) }

    private static func offered(_ update: RestartUpdate) throws -> RestartUpdate.Offer {
        guard case .restart(let offer) = update.question else { throw CheckFailed("no offer: \(update.problem ?? "\(update.card)")") }
        return offer
    }

    private static func restart(_ update: RestartUpdate) async throws {
        update.ask()
        await update.send(password: pass, code: "")
        _ = try offered(update)
        await update.send(password: "", code: "")
        try expect(update.card == .restarting("2.5.0"), "\(update.card)")
    }

    private static func ends(_ update: RestartUpdate, _ card: RestartUpdate.Card) async throws {
        try expect(await waitUntil { update.card == card }, "ended as \(update.card)")
        try await signedOut()
    }

    private static func signedOut() async throws {
        try expect(await waitUntil { UpdateStandIn.desk.calls.last?.line == "POST /api/auth/logout" && !UpdateStandIn.desk.signedIn }, "still signed in: \(lines())")
    }
}
#endif
