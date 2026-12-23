import Foundation
import Observation
import UIKit

/// "Restart to update" from start to end: the question with the password, the restart, and the wait until the desktop
/// answers with the new version. One for the app, so the wait goes on while other screens are open.
@Observable
final class RestartUpdate {
    static let shared = RestartUpdate(host: .live)

    /// What the card on Your desktop shows.
    nonisolated enum Card: Hashable, Sendable {
        /// Nothing asked yet: the way in.
        case idle
        /// Asked, and that computer has no update downloaded.
        case nothing(running: String)
        case restarting(String)
        case back(String)
        /// The new version has not answered in time.
        case lost(String)
        /// It answers, still with the old version.
        case stayed(running: String, wanted: String)
    }

    /// What the sheet asks.
    nonisolated enum Question: Hashable, Sendable {
        case signIn
        case restart(Offer)
    }

    nonisolated struct Offer: Hashable, Sendable {
        var version: String
        var running: String
        /// What is still going, in the desktop's words. Not empty: it is not restarting yet.
        var busy: [String] = []
        /// The password is asked again: the desktop has no proof of it for this restart (each code works once, so an
        /// account with two-step sign-in always needs the next one).
        var asksPassword = false
        var twoStep = false
    }

    /// Where the sign-in goes and how the wait is timed. The checks and pictures bring a made-up desktop.
    struct Host {
        var username: () -> String
        var open: () async throws -> PersonSession
        /// The version the desktop says it runs, by the pairing; nil when it does not answer.
        var running: () async -> String?
        var every: Duration = .seconds(3)
        /// How long the desktop may take to come back, as on the desktop's own page.
        var giveUp: TimeInterval = 300
        /// The desktop forgets a restart it could not start after two minutes. The old version still answering after
        /// this long means that is what happened.
        var forgotten: TimeInterval = 150
        /// With the app closed, how long the sign-in is kept: long enough to fetch a code from another app, and inside
        /// the half minute iOS gives.
        var awayFor: Duration = .seconds(22)
    }

    private(set) var card: Card = .idle
    private(set) var question: Question?
    /// One line under the question: why the last try did not go through.
    private(set) var problem: String?
    private(set) var working = false

    private let host: Host
    @ObservationIgnored private var person: PersonSession?
    /// Goes up whenever the question closes: an answer to an older one changes nothing.
    @ObservationIgnored private var ticket = 0
    @ObservationIgnored private var limit = Date.distantPast
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var away: Task<Void, Never>?

    init(host: Host) { self.host = host }

    var username: String { host.username() }
    var isSignedIn: Bool { person != nil }

    // MARK: The question

    func ask() {
        guard question == nil else { return }
        if case .restarting = card { return }
        card = .idle
        problem = nil
        question = .signIn
    }

    /// The sheet closed without a restart: the sign-in ends at once.
    func cancel() {
        ticket += 1
        question = nil
        problem = nil
        endSignIn()
    }

    /// The question's button. The caller clears its fields as it calls this.
    func send(password: String, code: String) async {
        guard !working, let question else { return }
        working = true
        problem = nil
        let mine = ticket
        do {
            switch question {
            case .signIn: try await signIn(password, code, mine)
            case .restart(let offer): try await restart(offer, password, code, mine)
            }
        } catch {
            if mine == ticket { failed(error) }
        }
        working = false
    }

    private func signIn(_ password: String, _ code: String, _ mine: Int) async throws {
        let person = try await host.open()
        do {
            try await person.signIn(username: host.username(), password: password, code: code)
            let me = try await person.who()
            guard me.isAdmin == true else { throw UpdateProblem.refused(status: 403, words: UpdateProblem.notAdmin) }
            let found = try await person.status()
            guard mine == ticket else { end(person); return }
            let running = found.current ?? ""
            guard found.enabled == true, let version = found.ready, !version.isEmpty else {
                end(person)
                question = nil
                card = .nothing(running: running)
                return
            }
            if found.requested == version {
                // Asked for already, from another screen: only the wait is left.
                end(person)
                wait(for: version)
                return
            }
            let twoStep = me.totpEnabled == true
            // One password is enough without two-step sign-in: the desktop's proof is asked for with it now.
            if !twoStep { try? await person.confirm(password: password, code: "") }
            guard mine == ticket else { end(person); return }
            self.person = person
            question = .restart(Offer(version: version, running: running, busy: found.busy ?? [],
                                      asksPassword: !person.isConfirmed, twoStep: twoStep))
        } catch {
            end(person)
            throw error
        }
    }

    private func restart(_ offer: Offer, _ password: String, _ code: String, _ mine: Int) async throws {
        guard let person else { throw UpdateProblem.signInEnded }
        if !person.isConfirmed { try await person.confirm(password: password, code: code) }
        guard mine == ticket else { return }
        do {
            try await person.restart(into: offer.version)
        } catch UpdateProblem.refused(let status, let words) where status != 404 {
            // The card is kept and says why. The status is read again, so a newer download is what it names next.
            let now = try? await person.status()
            guard mine == ticket else { return }
            var next = offer
            if let version = now?.ready, !version.isEmpty { next.version = version }
            if let running = now?.current { next.running = running }
            next.busy = words.hasPrefix("Not restarting yet") ? now?.busy ?? [] : []
            next.asksPassword = !person.isConfirmed
            question = .restart(next)
            problem = status == 403 ? UpdateProblem.notConfirmed : next.busy.isEmpty ? words : nil
            return
        } catch UpdateProblem.noAnswer(let words, let maybeSent) {
            guard maybeSent else { throw UpdateProblem.noAnswer(words, maybeSent: false) }
            // The restart may have been taken. Never asked for twice without looking.
            let now = try? await person.status()
            guard mine == ticket else { return }
            if let now, now.requested != offer.version {
                var next = offer
                next.asksPassword = true
                question = .restart(next)
                problem = "Your desktop did not get that. Try again."
                return
            }
        }
        // Accepted, even when the sheet was closed a moment ago.
        endSignIn()
        wait(for: offer.version)
    }

    private func failed(_ error: Error) {
        let found = error as? UpdateProblem
        problem = found?.words ?? APIError.plain(error)
        switch found {
        case .signInEnded:
            endSignIn()
            question = .signIn
        case .refused(404, _):
            endSignIn()
            question = .signIn
            problem = "Your desktop does not offer this now."
        default:
            // A sign-in that got no further is over; a question about the restart keeps its own.
            if case .restart(var offer) = question, let person {
                offer.asksPassword = !person.isConfirmed
                question = .restart(offer)
            }
        }
        Haptics.warning()
    }

    // MARK: Signing out

    private func endSignIn() {
        away?.cancel()
        away = nil
        if let person { end(person) }
        person = nil
    }

    /// Sign out on the desktop too, even if the app is being closed.
    private func end(_ person: PersonSession) {
        let hold = RestartUpdate.hold()
        Task {
            await person.signOut()
            hold.end()
        }
    }

    /// A little more time from iOS to finish signing out after the app is closed.
    private static func hold() -> BackgroundHold {
        let hold = BackgroundHold()
        hold.id = UIApplication.shared.beginBackgroundTask(withName: "Sign out") { hold.end() }
        return hold
    }

    // MARK: The wait

    private func wait(for version: String) {
        ticket += 1
        question = nil
        problem = nil
        card = .restarting(version)
        limit = Date().addingTimeInterval(host.giveUp)
        let began = Date()
        watch?.cancel()
        watch = Task { [weak self, host] in
            while !Task.isCancelled {
                try? await Task.sleep(for: host.every)
                guard !Task.isCancelled else { return }
                let running = await host.running()
                guard let self, !Task.isCancelled, case .restarting = self.card else { return }
                if running == version { self.settle(.back(version)); return }
                if let running, Date().timeIntervalSince(began) > host.forgotten {
                    self.settle(.stayed(running: running, wanted: version))
                    return
                }
                if Date() > self.limit { self.settle(.lost(version)); return }
            }
        }
    }

    private func settle(_ new: Card) {
        card = new
        if case .back = new { Haptics.success() } else { Haptics.warning() }
    }

    /// "Check again" on the card: only looks, never asks for another restart.
    func look() async {
        guard !working, case .lost(let version) = card else { return }
        working = true
        let running = await host.running()
        working = false
        guard case .lost(version) = card, let running else { return }
        settle(running == version ? .back(version) : .stayed(running: running, wanted: version))
    }

    /// The app heard the desktop's version some other way (it reconnected by itself).
    func heard(_ version: String) {
        switch card {
        case .restarting(version), .lost(version):
            watch?.cancel()
            settle(.back(version))
        default: break
        }
    }

    // MARK: The app going away and coming back

    func wentAway() {
        guard person != nil, away == nil else { return }
        let hold = RestartUpdate.hold()
        away = Task { [weak self, host] in
            try? await Task.sleep(for: host.awayFor)
            while !Task.isCancelled, self?.working == true { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled, let self, let person = self.person {
                self.person = nil
                self.ticket += 1
                self.question = .signIn
                self.problem = "You were away, so that sign-in ended. Enter your password again."
                await person.signOut()
            }
            hold.end()
        }
    }

    func cameBack() {
        away?.cancel()
        away = nil
        // Nothing was asked while the app was closed, so the desktop gets one more half minute to answer.
        limit = max(limit, Date().addingTimeInterval(min(30, host.giveUp)))
    }

    /// The card's news was read and the screen left.
    func left() {
        switch card {
        case .restarting, .lost: break
        default: card = .idle
        }
    }

    /// Another desktop, or none: nothing here is about it.
    func forget() {
        watch?.cancel()
        cancel()
        card = .idle
    }
}

extension RestartUpdate.Host {
    /// The paired desktop.
    static var live: RestartUpdate.Host {
        RestartUpdate.Host(
            username: { Connection.shared.desktop?.username ?? "" },
            open: { try await RestartUpdateDoor.open(Connection.shared.desktop, probe: { await AddressProbe.identity(of: $0, pinned: $1) }) },
            running: {
                let asked = Date()
                await Connection.shared.checkSession()
                guard Connection.shared.isConnected, let last = Connection.shared.lastContact, last >= asked else { return nil }
                return Connection.shared.desktop?.serverVersion
            }
        )
    }
}
