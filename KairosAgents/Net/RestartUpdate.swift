import Foundation
import Observation
import UIKit

/// "Restart to update" from start to end: what is downloaded, the question with the password, the restart, and the wait
/// until the desktop answers with the new version. One for the app, so the wait goes on while other screens are open.
@Observable
final class RestartUpdate {
    static let shared = RestartUpdate(host: .live)

    /// What the card on Your desktop shows.
    nonisolated enum Card: Hashable, Sendable {
        /// Nothing asked yet: the way in.
        case idle
        /// Asked, and that computer has no update downloaded.
        case nothing(running: String)
        /// The desktop could not say.
        case unread(String)
        case restarting(String)
        case back(String)
        /// The new version has not answered in time.
        case lost(String)
        /// It answers, still with the old version.
        case stayed(running: String, wanted: String)
    }

    /// What the sheet asks the password for.
    nonisolated struct Offer: Hashable, Sendable {
        var version: String
        var running: String
        /// What is still going, in the desktop's words. Not empty: it is not restarting yet.
        var busy: [String] = []
        /// A code goes with the password.
        var twoStep = false
    }

    /// The desktop asked and how the wait is timed. The checks and pictures bring a made-up desktop.
    struct Host {
        var username: () -> String
        var requests: () throws -> UpdateRequests
        /// The version the desktop says it runs, by the pairing; nil when it does not answer.
        var running: () async -> String?
        /// The desktop no longer offers this (404): the row goes.
        var switchedOff: () -> Void
        var every: Duration = .seconds(3)
        /// How long the desktop may take to come back, as on the desktop's own page.
        var giveUp: TimeInterval = 300
        /// The desktop forgets a restart it could not start after two minutes. The old version still answering after
        /// this long means that is what happened.
        var forgotten: TimeInterval = 150
        /// The same when the answer to the request was lost, so it may never have arrived.
        var unsure: TimeInterval = 30
    }

    private(set) var card: Card = .idle
    private(set) var question: Offer?
    /// One line under the question: why the last try did not go through.
    private(set) var problem: String?
    private(set) var working = false
    /// Too many wrong tries: the desktop wants a pause, and nothing is sent before it is over.
    private(set) var locked = false

    private let host: Host
    /// Goes up whenever the question closes: an answer to an older one changes nothing.
    @ObservationIgnored private var ticket = 0
    @ObservationIgnored private var limit = Date.distantPast
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var lockWords = ""
    @ObservationIgnored private var pause: Task<Void, Never>?

    init(host: Host) { self.host = host }

    var username: String { host.username() }

    // MARK: The question

    /// Looks first, with the pairing alone. The password is asked for only when there is an update to restart into.
    func ask() async {
        guard question == nil, !working else { return }
        if case .restarting = card { return }
        working = true
        let mine = ticket
        do {
            let found = try await host.requests().status()
            if mine == ticket { show(found) }
        } catch {
            if mine == ticket, !isOff(error) { card = .unread(RestartUpdate.words(error)) }
        }
        working = false
        if question != nil, locked { problem = lockWords }
    }

    func cancel() {
        ticket += 1
        question = nil
        problem = nil
    }

    /// The question's button. The caller empties its fields as it calls this; nothing here keeps what they held.
    func send(password: String, code: String) async {
        guard !working, !locked, let offer = question else { return }
        working = true
        problem = nil
        let mine = ticket
        let hold = BackgroundHold()
        hold.id = UIApplication.shared.beginBackgroundTask(withName: "Restart to update") { hold.end() }
        defer {
            working = false
            hold.end()
        }
        do {
            let requests = try host.requests()
            do {
                try await requests.restart(into: offer.version, password: password, code: code)
                // Accepted, even when the sheet was closed a moment ago.
                wait(for: offer.version, forgotten: host.forgotten)
            } catch UpdateProblem.noAnswer(_, true) {
                // The restart may have been taken. It is never asked for twice without looking, and the desktop forgets
                // the request as it starts, so only the version tells.
                wait(for: offer.version, forgotten: host.unsure)
            } catch UpdateProblem.refused(409, let words, _) {
                // The status is read again, so a newer download or what is going on is what the sheet names next.
                let now = try? await requests.status()
                guard mine == ticket else { return }
                problem = words
                if let now { show(now) }
                if question != nil, words.hasPrefix("Not restarting yet"), question?.busy.isEmpty == false { problem = nil }
                Haptics.warning()
            }
        } catch {
            guard mine == ticket, !isOff(error) else { return }
            problem = RestartUpdate.words(error)
            if case UpdateProblem.refused(429, let words, let wait) = error { lock(words, for: wait) }
            Haptics.warning()
        }
    }

    /// What the desktop has now, as the card or the question.
    private func show(_ found: UpdateStatusDTO) {
        let running = found.current ?? ""
        guard let version = found.ready, !version.isEmpty else {
            question = nil
            problem = nil
            card = .nothing(running: running)
            return
        }
        if found.requested == version {
            // Asked for already, from another screen: only the wait is left.
            wait(for: version, forgotten: host.forgotten)
            return
        }
        card = .idle
        question = Offer(version: version, running: running, busy: found.busy ?? [], twoStep: found.twoStep == true)
    }

    private static func words(_ error: Error) -> String { (error as? UpdateProblem)?.words ?? APIError.plain(error) }

    /// 404: switched off on the desktop. Nothing of it is left on the screen.
    private func isOff(_ error: Error) -> Bool {
        guard case UpdateProblem.refused(404, _, _) = error else { return false }
        cancel()
        card = .idle
        host.switchedOff()
        return true
    }

    private func lock(_ words: String, for seconds: Int?) {
        guard let seconds, seconds > 0 else { return }
        locked = true
        lockWords = words
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.locked = false
            if self.problem == self.lockWords { self.problem = nil }
        }
    }

    // MARK: The wait

    private func wait(for version: String, forgotten: TimeInterval) {
        ticket += 1
        question = nil
        problem = nil
        card = .restarting(version)
        limit = Date().addingTimeInterval(host.giveUp)
        let began = Date()
        watch?.cancel()
        watch = Task { [weak self, host] in
            while !Task.isCancelled {
                let asleep = ContinuousClock.now
                try? await Task.sleep(for: host.every)
                guard !Task.isCancelled else { return }
                // Much longer than asked: the app was closed meanwhile, also with this screen left.
                if ContinuousClock.now - asleep > host.every + .seconds(5) { self?.cameBack() }
                let running = await host.running()
                guard let self, !Task.isCancelled, case .restarting = self.card else { return }
                if running == version { self.settle(.back(version)); return }
                if let running, Date().timeIntervalSince(began) > forgotten {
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
        case .restarting(version), .lost(version), .stayed(_, version):
            watch?.cancel()
            settle(.back(version))
        default: break
        }
    }

    /// Nothing was asked while the app was closed, so the desktop gets one more half minute to answer.
    func cameBack() {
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
        pause?.cancel()
        locked = false
        cancel()
        card = .idle
    }
}

extension RestartUpdate.Host {
    /// The paired desktop.
    static var live: RestartUpdate.Host {
        RestartUpdate.Host(
            username: { Connection.shared.desktop?.username ?? "" },
            requests: {
                guard let client = Connection.shared.client else { throw APIError.notPaired }
                return UpdateRequests(client: client, identity: {
                    guard let pinned = Connection.shared.desktop?.identity else { return nil }
                    return await AddressProbe.identity(of: client.base, pinned: pinned)
                }, unpaired: { Connection.shared.note(APIError.unauthorized) })
            },
            running: {
                let asked = Date()
                await Connection.shared.checkSession()
                guard Connection.shared.isConnected, let last = Connection.shared.lastContact, last >= asked else { return nil }
                return Connection.shared.desktop?.serverVersion
            },
            switchedOff: { Connection.shared.updateSwitchedOff() }
        )
    }
}
