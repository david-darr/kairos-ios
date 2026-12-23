#if DEBUG
import Foundation

/// "Restart to update" against a made-up desktop in the network's place (`-kDebugView chat.update-checks`): what is sent
/// where, what is kept, and what each answer turns into.
@MainActor
enum RestartUpdateChecks {
    private typealias Desk = UpdateStandIn.Desk
    private static let pass = "made-up-pass"
    private static let get = "GET /api/phone/update"
    private static let post = "POST /api/phone/update"

    static func run() async -> [CheckOutcome] {
        let shared = HTTPCookieStorage.shared.cookies?.count ?? 0
        return await runChecks([
            ("whole.way", {
                let update = begin(Desk())
                await update.ask()
                try expect(try offered(update) == RestartUpdate.Offer(version: "2.5.0", running: "2.4.0"), "offers \(String(describing: update.question))")
                try expect(lines() == [get], "sent before the password: \(lines())")
                await update.send(password: pass, code: "")
                try expect(update.card == .restarting("2.5.0") && update.question == nil, "after the button: \(update.card)")
                try await ends(update, .back("2.5.0"))
                try expect(lines() == [get, post], "sent \(lines())")
                return "look, one question, restart, back on 2.5.0"
            }),
            ("request.own", {
                let calls = UpdateStandIn.desk.calls
                try expect(calls.count == 2 && calls[1].body == ["version": "2.5.0", "password": pass], "restart sent \(calls.last?.body.keys.sorted() ?? [])")
                try expect(calls.allSatisfy { $0.headers["Authorization"] == "Bearer " + UpdateStandIn.token }, "not signed with the pairing")
                try expect(calls.allSatisfy { $0.headers["Cookie"] == nil && $0.headers["Origin"] == nil }, "it acts like a browser")
                try expect(calls[0].body.isEmpty && calls.allSatisfy { !$0.url.contains(pass) && !$0.headers.values.contains { $0.contains(pass) } }, "the password is outside the body")
                try expect((HTTPCookieStorage.shared.cookies?.count ?? 0) == shared, "a cookie reached the shared store")
                return "the password in one request's body, nowhere else"
            }),
            ("password.wrong", {
                let update = begin(Desk())
                await update.ask()
                await update.send(password: "guess", code: "")
                try expect(update.problem == UpdateStandIn.wrongPassword && update.question != nil && update.card == .idle, "\(update.problem ?? "nothing")")
                await update.send(password: pass, code: "")
                try expect(update.card == .restarting("2.5.0") && update.problem == nil, "\(update.card), \(update.problem ?? "")")
                return "the desktop's words, asked again, then through"
            }),
            ("two.step", {
                var desk = Desk()
                desk.twoStep = true
                desk.codes = ["111111"]
                let update = begin(desk)
                await update.ask()
                try expect(try offered(update).twoStep, "the code is not asked for")
                await update.send(password: pass, code: "999999")
                try expect(update.problem == UpdateStandIn.wrongEither && update.question?.twoStep == true, "wrong code: \(update.problem ?? "nothing")")
                await update.send(password: pass, code: "111111")
                try expect(update.card == .restarting("2.5.0"), "\(update.card), \(update.problem ?? "")")
                try expect(UpdateStandIn.desk.calls.last?.body == ["version": "2.5.0", "password": pass, "totp_code": "111111"], "sent something else")
                return "one password, one code"
            }),
            ("locked.out", {
                var desk = Desk()
                desk.retryAfter = 2
                let update = begin(desk)
                await update.ask()
                for _ in 0..<5 { await update.send(password: "guess", code: "") }
                await update.send(password: pass, code: "")
                try expect(update.problem == UpdateStandIn.locked && update.locked && update.question != nil, "\(update.problem ?? "nothing")")
                let sent = lines().count
                await update.send(password: pass, code: "")
                try expect(lines().count == sent, "sent again inside the pause")
                update.cancel()
                await update.ask()
                try expect(update.problem == UpdateStandIn.locked, "opened again, the pause is not said")
                UpdateStandIn.change { $0.wrongTries = 0 }
                try expect(await waitUntil(6) { !update.locked }, "the pause never ended")
                try expect(update.problem == nil, "the pause is over and still said")
                await update.send(password: pass, code: "")
                try expect(update.card == .restarting("2.5.0"), "\(update.card)")
                return "nothing sent for the seconds the desktop asked for"
            }),
            ("busy", {
                var desk = Desk()
                desk.busy = ["1 task is running"]
                let update = begin(desk)
                await update.ask()
                try expect(try offered(update).busy == ["1 task is running"], "not said before the button")
                UpdateStandIn.change { $0.busy = ["2 tasks are running", "1 call is on"] }
                await update.send(password: pass, code: "")
                try expect(try offered(update).busy.count == 2 && update.problem == nil && update.card == .idle, "\(String(describing: update.question))")
                try expect(lines() == [get, post, get], "sent \(lines())")
                UpdateStandIn.change { $0.busy = [] }
                await update.send(password: pass, code: "")
                try expect(update.card == .restarting("2.5.0"), "\(update.card)")
                return "named, looked at again, then through"
            }),
            ("newer.download", {
                var desk = Desk()
                desk.newer = "2.5.1"
                let update = begin(desk)
                await update.ask()
                await update.send(password: pass, code: "")
                try expect(try offered(update).version == "2.5.1" && update.problem?.contains("now 2.5.1") == true, "\(update.problem ?? "nothing")")
                await update.send(password: pass, code: "")
                try expect(update.card == .restarting("2.5.1"), "\(update.card)")
                return "2.5.0 refused, 2.5.1 offered by name"
            }),
            ("no.update", {
                var desk = Desk()
                desk.ready = nil
                let update = begin(desk)
                await update.ask()
                try expect(update.card == .nothing(running: "2.4.0") && update.question == nil, "\(update.card)")
                // Gone between the look and the button.
                let late = begin(Desk())
                await late.ask()
                UpdateStandIn.change { $0.ready = nil }
                await late.send(password: pass, code: "")
                try expect(late.card == .nothing(running: "2.4.0") && late.question == nil && late.problem == nil, "\(late.card)")
                return "said, and no password asked"
            }),
            ("not.admin", {
                var desk = Desk()
                desk.isAdmin = false
                let update = begin(desk)
                await update.ask()
                try expect(update.card == .unread(UpdateStandIn.notAdmin) && update.question == nil, "\(update.card)")
                return "the desktop's words, no password asked"
            }),
            ("switched.off", {
                var gone = 0
                var desk = Desk()
                desk.enabled = false
                let update = begin(desk, .standIn(switchedOff: { gone += 1 }))
                await update.ask()
                try expect(gone == 1 && update.card == .idle && update.question == nil, "\(update.card), told \(gone)")
                let late = begin(Desk(), .standIn(switchedOff: { gone += 1 }))
                await late.ask()
                UpdateStandIn.change { $0.enabled = false }
                await late.send(password: pass, code: "")
                try expect(gone == 2 && late.card == .idle && late.question == nil && late.problem == nil, "\(late.card), told \(gone)")
                return "404: nothing of it is left"
            }),
            ("asked.already", {
                var desk = Desk()
                desk.requested = "2.5.0"
                let update = begin(desk)
                await update.ask()
                try expect(update.card == .restarting("2.5.0") && update.question == nil, "\(update.card)")
                try expect(lines() == [get], "sent \(lines())")
                return "only the wait is left"
            }),
            ("cancel", {
                let update = begin(Desk())
                await update.ask()
                update.cancel()
                await update.send(password: pass, code: "")
                try expect(update.question == nil && update.card == .idle && lines() == [get], "\(update.card), \(lines())")
                return "nothing restarted"
            }),
            ("answer.lost", {
                // Never arrived: the old version keeps answering.
                var desk = Desk()
                desk.silent = true
                let update = begin(desk, .standIn(unsure: 0.1))
                await update.ask()
                await update.send(password: pass, code: "")
                try expect(update.card == .restarting("2.5.0"), "\(update.card)")
                try await ends(update, .stayed(running: "2.4.0", wanted: "2.5.0"))
                try expect(lines() == [get, post], "asked twice: \(lines())")
                // Taken all the same.
                desk.takesSilently = true
                let taken = begin(desk)
                await taken.ask()
                await taken.send(password: pass, code: "")
                try await ends(taken, .back("2.5.0"))
                try expect(lines() == [get, post], "asked twice: \(lines())")
                return "only the version tells; never asked twice"
            }),
            ("not.reached", {
                var desk = Desk()
                desk.instead = (530, "")
                let update = begin(desk)
                await update.ask()
                await update.send(password: pass, code: "")
                try expect(update.problem == APIError.noAnswer && update.question != nil && update.card == .idle, "\(update.card), \(update.problem ?? "nothing")")
                desk.instead = (524, "")
                let slow = begin(desk)
                await slow.ask()
                await slow.send(password: pass, code: "")
                try expect(slow.card == .restarting("2.5.0"), "a slow answer counts as a no: \(slow.card)")
                return "said when it never left; watched when it may have arrived"
            }),
            ("redirect", {
                var desk = Desk()
                desk.redirect = "https://elsewhere.example.com/api/phone/update"
                let update = begin(desk)
                await update.ask()
                await update.send(password: pass, code: "")
                try expect(UpdateStandIn.desk.calls.allSatisfy { !$0.url.contains("elsewhere") } && lines() == [get, post], "the password was sent on: \(UpdateStandIn.desk.calls.map(\.url))")
                try expect(update.question != nil && update.problem != nil, "\(update.card)")
                return "the password is not sent on to another address"
            }),
            ("identity", {
                for (verdict, words) in [(AddressProbe.Verdict.different, Connection.notThisDesktop), (.unreachable, APIError.noAnswer), (nil, UpdateProblem.cannotCheck)] as [(AddressProbe.Verdict?, String)] {
                    let update = begin(Desk(), .standIn(identity: verdict))
                    await update.ask()
                    await update.send(password: pass, code: "")
                    try expect(update.problem == words && update.question != nil, "\(String(describing: verdict)): \(update.problem ?? "nothing")")
                    try expect(lines() == [get], "the password went out for \(String(describing: verdict))")
                }
                let plain = begin(Desk(), .standIn(scheme: "http"))
                await plain.ask()
                await plain.send(password: pass, code: "")
                try expect(!lines().contains(post) && plain.problem != nil, "a password over http")
                return "no password before the address proves itself"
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
                try expect(lines() == [get, post], "asked twice")
                return "not back yet, then found by Check again"
            }),
            ("wait.old-version", {
                var desk = Desk()
                desk.staysOld = true
                let update = begin(desk, .standIn(forgotten: 0.1))
                try await restart(update)
                try await ends(update, .stayed(running: "2.4.0", wanted: "2.5.0"))
                update.heard("2.5.0")
                try expect(update.card == .back("2.5.0"), "it came after all: \(update.card)")
                return "says the old version is still running"
            }),
            ("away.waiting", {
                var desk = Desk()
                desk.silentPolls = nil
                let update = begin(desk, .standIn(every: .milliseconds(120), giveUp: 0.3))
                try await restart(update)
                try await Task.sleep(for: .milliseconds(200))
                update.cameBack()
                try await Task.sleep(for: .milliseconds(180))
                try expect(update.card == .restarting("2.5.0"), "gave up as the app came back: \(update.card)")
                UpdateStandIn.change { $0.silentPolls = 0 }
                try await ends(update, .back("2.5.0"))
                return "the wait goes on after the app was closed"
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
                let off = Connection(preview: .connected, offersRemoteUpdate: true)
                off.updateSwitchedOff()
                try expect(!update.shown(off), "still there after a 404")
                func server(_ features: String) throws -> PhoneServerDTO? {
                    try KJSON.decode(PhoneSessionDTO.self, from: #"{"server": {"version": "2.4.0""# + features + "}}").server
                }
                try expect(RestartUpdateRoute.offered(by: try server(#", "features": {"phone_update_restart": true, "remote_update": true}"#)), "not offered")
                for other in ["", #", "features": {"remote_update": true}"#, #", "features": {"phone_update_restart": false}"#,
                              #", "features": {"phone_update_restart": "yes"}"#, #", "features": []"#] {
                    try expect(!RestartUpdateRoute.offered(by: try server(other)), "offered by \(other)")
                }
                return "an admin, on a desktop that says phone_update_restart"
            }),
        ])
    }

    // MARK: Pieces

    private static func begin(_ desk: Desk, _ host: RestartUpdate.Host = .standIn()) -> RestartUpdate {
        UpdateStandIn.desk = desk
        return RestartUpdate(host: host)
    }

    private static func lines() -> [String] { UpdateStandIn.desk.calls.map(\.line) }

    private static func offered(_ update: RestartUpdate) throws -> RestartUpdate.Offer {
        guard let offer = update.question else { throw CheckFailed("no offer: \(update.problem ?? "\(update.card)")") }
        return offer
    }

    private static func restart(_ update: RestartUpdate) async throws {
        await update.ask()
        await update.send(password: pass, code: "")
        try expect(update.card == .restarting("2.5.0"), "\(update.card), \(update.problem ?? "")")
    }

    private static func ends(_ update: RestartUpdate, _ card: RestartUpdate.Card) async throws {
        try expect(await waitUntil { update.card == card }, "ended as \(update.card)")
    }
}
#endif
