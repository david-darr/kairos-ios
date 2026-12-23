import Foundation
import Observation
import UIKit

/// The desktop this phone is paired with. Nothing secret: the token is in the Keychain.
nonisolated struct PairedDesktop: Codable, Hashable, Sendable {
    /// The address the phone was paired at. It names this pairing (screens tell one desktop's data from another's by it),
    /// so it never changes; where the phone connects is `addresses`.
    var address: String
    var username: String
    var isAdmin: Bool
    var color: String
    var serverName: String
    var serverVersion: String
    var deviceId: String
    /// Every way to reach the desktop the phone knows, best first (Cloudflare plan U8). A pairing saved before the list
    /// existed holds only its own address here.
    var addresses: [DesktopAddress]
    /// The desktop's install fingerprint (SHA-256 of its identity key, hex), kept from pairing or from the first signed-in
    /// `session`. nil until learned; while nil, only `address` is ever used.
    var identity: String?

    /// The address without its scheme, for showing.
    var host: String {
        address.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }

    init(address: String, username: String, isAdmin: Bool, color: String, serverName: String, serverVersion: String,
         deviceId: String, addresses: [DesktopAddress]? = nil, identity: String? = nil) {
        self.address = address
        self.username = username
        self.isAdmin = isAdmin
        self.color = color
        self.serverName = serverName
        self.serverVersion = serverVersion
        self.deviceId = deviceId
        self.addresses = addresses ?? AddressBook.migrated(from: address)
        self.identity = identity
    }

    private enum CodingKeys: String, CodingKey {
        case address, username, isAdmin, color, serverName, serverVersion, deviceId, addresses, identity
    }

    /// Reads a pairing saved by any version of the app: the older ones have no `addresses` or `identity`, and get the one
    /// address they had (so an existing pairing keeps working with no new pairing).
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        address = try values.decode(String.self, forKey: .address)
        username = try values.decode(String.self, forKey: .username)
        isAdmin = try values.decode(Bool.self, forKey: .isAdmin)
        color = try values.decode(String.self, forKey: .color)
        serverName = try values.decode(String.self, forKey: .serverName)
        serverVersion = try values.decode(String.self, forKey: .serverVersion)
        deviceId = try values.decode(String.self, forKey: .deviceId)
        let saved = try values.decodeIfPresent([DesktopAddress].self, forKey: .addresses) ?? []
        addresses = saved.isEmpty ? AddressBook.migrated(from: address) : saved
        identity = try values.decodeIfPresent(String.self, forKey: .identity)
    }

    static let sample = PairedDesktop(
        address: "https://desk.example.com", username: "alex", isAdmin: true, color: "teal",
        serverName: "Kairos", serverVersion: "2.3.0", deviceId: "d_sample"
    )
}

/// The connection to the person's desktop, for the whole app to read.
/// `Connection.shared.state` says which of five things is true right now.
@Observable
final class Connection {
    static let shared = Connection()

    nonisolated enum State: Hashable, Sendable {
        /// Never paired: the app shows made-up sample data.
        case sample
        /// Paired, asking the desktop whether the token is still good.
        case connecting
        /// Paired and the desktop is answering.
        case connected
        /// Paired, but the desktop is not answering. The text says why, in plain words.
        case offline(String)
        /// The desktop refused this phone's token. Pair again.
        case signedOut
    }

    private(set) var state: State = .sample
    private(set) var desktop: PairedDesktop?
    private(set) var client: APIClient?
    /// When the desktop last answered anything.
    private(set) var lastContact: Date?
    /// The desktop lets a paired phone restart it into a downloaded update (its last `session` answer said so).
    private(set) var offersRemoteUpdate = false

    /// Called on every state change, for the data store.
    @ObservationIgnored var onChange: (() -> Void)?
    /// One live event's JSON, for the data store.
    @ObservationIgnored var onPacket: ((Data) -> Void)?
    /// The live stream opened again after a gap: anything shown may be stale.
    @ObservationIgnored var onStreamOpen: (() -> Void)?

    private let stream = LiveEventStream()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var checking = false
    /// The live stream is being stopped on purpose, to move to another address: not a drop.
    @ObservationIgnored private var switching = false
    @ObservationIgnored private var lastRecovery = Date.distantPast
    @ObservationIgnored private var pushTokens: (apns: String, voip: String?)?
    @ObservationIgnored private var activityTokens: [String: (kind: String, token: String)] = [:]
    private let isPreview: Bool

    private static let desktopKey = "pairedDesktop"
    private static let tokenAccount = "desktop-token"

    private init() {
        isPreview = false
        stream.onPacket = { [weak self] data in
            self?.lastContact = Date()
            self?.onPacket?(data)
        }
        stream.onState = { [weak self] open in self?.streamChanged(open) }
        stream.onUnauthorized = { [weak self] in self?.tokenRefused() }
        wirePushBridge()
    }

    /// A stand-in for pictures and debug views. It never touches the network or the Keychain.
    init(preview state: State, desktop: PairedDesktop? = .sample, offersRemoteUpdate: Bool = false) {
        isPreview = true
        self.offersRemoteUpdate = offersRemoteUpdate
        self.state = state
        self.desktop = state == .sample ? nil : desktop
    }

    // MARK: Reading

    /// A desktop is paired (whether or not it is answering right now).
    var isPaired: Bool { desktop != nil && state != .sample }

    /// The app should show sample data.
    var usesSampleData: Bool { state == .sample }

    var isConnected: Bool { state == .connected }

    /// One short line for a status row.
    var statusLine: String {
        switch state {
        case .sample: return "Not paired. Showing sample data."
        case .connecting: return "Connecting to your desktop"
        case .connected: return "Connected"
        case .offline(let reason): return reason
        case .signedOut: return "This \(Device.noun) is no longer paired."
        }
    }

    // MARK: Launch

    /// Call when the app opens. Reads the saved pairing and asks the desktop whether it still stands.
    ///
    /// A ring can launch the app before the first unlock after a restart, when neither the saved pairing nor
    /// the token can be read. Then nothing is decided: the state stays as it is, nothing is cleared, and this
    /// runs again once the phone is unlocked (or the app comes to the front, or a ring's answer asks).
    func start() {
        guard !isPreview, !started else { return }
        let token = Keychain.lookup(account: Connection.tokenAccount)
        let locked = !UIApplication.shared.isProtectedDataAvailable
        guard token != .unreadable else { waitForUnlock(); return }
        guard let data = UserDefaults.standard.data(forKey: Connection.desktopKey),
              let saved = try? JSONDecoder().decode(PairedDesktop.self, from: data) else {
            // Not paired, or the saved pairing cannot be read yet.
            if locked { waitForUnlock(); return }
            markStarted()
            return
        }
        guard case .found(let value) = token, let base = APIClient.baseURL(from: saved.address) else {
            if locked, token == .missing { waitForUnlock(); return }
            markStarted()
            desktop = saved
            set(.signedOut)
            return
        }
        markStarted()
        desktop = saved
        client = makeClient(base: base, token: value)
        set(.connecting)
        Task { await checkSession() }
    }

    #if DEBUG
    /// Paired with the made-up desktop inside the app (MadeUpDesk.swift). Nothing is saved, and no saved pairing is read.
    func startMadeUp() {
        guard !isPreview, !started, let base = APIClient.baseURL(from: PairedDesktop.sample.address) else { return }
        markStarted()
        desktop = .sample
        client = makeClient(base: base, token: "made-up")
        set(.connected)
    }

    /// The made-up desktop, paired as someone else (checks).
    func debugMadeUp(as name: String) {
        guard MadeUpDesk.isOn else { return }
        desktop?.username = name
    }
    #endif

    /// The saved pairing could not be read yet (before the first unlock after a restart).
    @ObservationIgnored private(set) var waitingForUnlock = false
    @ObservationIgnored private var unlockWatch: NSObjectProtocol?

    private func waitForUnlock() {
        waitingForUnlock = true
        guard unlockWatch == nil else { return }
        unlockWatch = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in Connection.shared.start() }
        }
    }

    private func markStarted() {
        started = true
        waitingForUnlock = false
        if let unlockWatch {
            NotificationCenter.default.removeObserver(unlockWatch)
            self.unlockWatch = nil
        }
    }

    /// A debug launch that opens one view on its own (`-kDebugView`) stays off the network.
    static var isDebugViewLaunch: Bool {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "kDebugView") != nil
        #else
        return false
        #endif
    }

    /// Call when the app comes back to the front.
    func wake() {
        if waitingForUnlock { start() }
        guard !isPreview, let client, state != .signedOut, state != .sample else { return }
        if !stream.isRunning { stream.start(client: client) }
        Task { await checkSession() }
    }

    // MARK: Pairing

    /// Pair with the address and the six digit code the desktop shows. Throws an `APIError` in plain words.
    func pair(address: String, code: String) async throws {
        guard let base = APIClient.baseURL(from: address) else { throw APIError.badAddress }
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else {
            throw APIError.server(status: 400, detail: "The code has 6 digits. Check it on your desktop.")
        }
        let open = APIClient(base: base, token: nil)
        let claim: PhonePairClaimDTO
        do {
            claim = try await open.phonePairClaim(code: digits)
        } catch APIError.server(let status, let detail) where status == 404 {
            _ = detail
            throw APIError.server(status: 404, detail: "That address answered, but it has no phone pairing. Update Kairos on your desktop, then try again.")
        } catch APIError.unauthorized {
            throw APIError.server(status: 401, detail: "That code is not right or has expired.")
        }
        guard !claim.token.isEmpty else { throw APIError.unreadable("token") }
        guard Keychain.save(claim.token, account: Connection.tokenAccount) else {
            throw APIError.server(status: 0, detail: "The pairing could not be saved on this \(Device.noun). Try again.")
        }
        // The addresses the desktop announced (an unsigned answer: a Tailscale entry only for the address the code was
        // claimed at), and its identity, kept only once that address has signed a fresh question with that very key.
        let known = AddressBook.migrated(from: base.absoluteString)
        let accepted = AddressBook.accept(claim.addresses ?? [], known: known, fromSession: false, claimedAt: base.absoluteString)
        var identity: String?
        if let install = claim.identity?.install?.lowercased(), DesktopIdentity.isFingerprint(install),
           await AddressProbe.identity(of: base, pinned: install) == .same {
            identity = install
        }
        let paired = PairedDesktop(
            address: base.absoluteString,
            username: claim.account?.username ?? "you",
            isAdmin: claim.account?.isAdmin ?? false,
            color: claim.account?.color ?? "",
            serverName: claim.server?.name ?? "Kairos",
            serverVersion: claim.server?.version ?? "",
            deviceId: claim.deviceId ?? "",
            addresses: AddressBook.merge(accepted: accepted, saved: known),
            identity: identity
        )
        save(paired)
        client = makeClient(base: base, token: claim.token)
        lastContact = Date()
        markStarted()
        offersRemoteUpdate = RestartUpdateRoute.offered(by: claim.server)
        let wasConnected = state == .connected
        set(.connected)
        // Paired again while connected: the state did not change, but the account may have.
        if wasConnected { onChange?() }
        becameReady()
        ConnectionSeam.paired()
    }

    /// Unpair this phone: tell the desktop, forget the token, go back to sample data.
    func unpair() async {
        guard !isPreview else {
            desktop = nil
            set(.sample)
            return
        }
        if let client, let id = desktop?.deviceId, !id.isEmpty {
            try? await client.phonePushUnregister()
            try? await client.phoneUnpair(deviceId: id)
        }
        forget()
        set(.sample)
    }

    /// Forget a pairing the desktop already refused, and go back to sample data.
    func forgetPairing() {
        forget()
        set(.sample)
    }

    func devices() async throws -> [PhoneDeviceDTO] {
        guard let client else { throw APIError.notPaired }
        return try await client.phoneDevices().devices ?? []
    }

    // MARK: Health

    /// `GET /api/phone/session`: is the token still good, and who is this. Also where the address list is read, on every
    /// connect: the address in use is asked first when it is the best one; otherwise (or when it does not answer) the
    /// saved addresses are tried in order, and the first that answers becomes the one every request, the live stream and a
    /// call use (`client`). An address the phone has not used before gets the token only after it proves it is the desktop
    /// this phone paired with (`AddressProbe.identity`).
    func checkSession() async {
        #if DEBUG
        if MadeUpDesk.isOn { return }
        #endif
        guard !isPreview, let client, !checking else { return }
        checking = true
        defer { checking = false }
        let order = candidates()
        let inUseIsBest = order.first.map { AddressBook.sameOrigin($0.url, client.base.absoluteString) } ?? true
        var lastError: Error?
        if inUseIsBest || order.count < 2 {
            do {
                answered(try await client.phoneSession())
                // The list or identity just learned may have put a better address first: look at it once.
                if let best = candidates().first, !AddressBook.sameOrigin(best.url, client.base.absoluteString) {
                    Task { await checkSession() }
                }
                return
            } catch APIError.unauthorized {
                tokenRefused()
                return
            } catch {
                lastError = error
                if order.count < 2 { reportOffline(error); return }
            }
        }
        guard case .found(let token) = Keychain.lookup(account: Connection.tokenAccount) else {
            reportOffline(lastError ?? APIError.offline(APIError.noAnswer))
            return
        }
        let pinned = desktop?.identity
        var walker = AddressWalker(order)
        while let address = walker.next() {
            guard let base = APIClient.baseURL(from: address.url) else { walker.skip("not an address"); continue }
            if inUseIsBest, AddressBook.sameOrigin(address.url, client.base.absoluteString) { walker.skip("did not answer"); continue }
            if let pinned {
                switch await AddressProbe.identity(of: base, pinned: pinned) {
                case .same: break
                case .different: walker.skip("another desktop"); continue
                case .unreachable: walker.skip("did not answer"); continue
                }
            }
            let trial = base == client.base ? client : makeClient(base: base, token: token)
            do {
                let session = try await trial.phoneSession()
                use(trial)
                answered(session)
                return
            } catch APIError.unauthorized {
                tokenRefused()
                return
            } catch {
                lastError = error
                walker.skip("did not answer")
            }
        }
        if !walker.skipped.isEmpty, walker.skipped.allSatisfy({ $0.reason == "another desktop" }) {
            reportOffline(APIError.offline(Connection.notThisDesktop))
        } else {
            reportOffline(lastError ?? APIError.offline(APIError.noAnswer))
        }
    }

    /// Said when every saved address answered as some other Kairos: nothing was sent to any of them.
    static let notThisDesktop = "That address now answers as a different Kairos, so nothing was sent to it. Pair this \(Device.noun) again from your desktop."

    /// The addresses to try for this pairing, in order (`AddressBook.candidates`).
    private func candidates() -> [DesktopAddress] {
        guard let desktop else { return [] }
        return AddressBook.candidates(desktop.addresses, paired: desktop.address, pinned: desktop.identity != nil)
    }

    /// The desktop answered `session` with a good token: keep what it says about the account, take in its address list and
    /// identity, and go on.
    private func answered(_ session: PhoneSessionDTO) {
        lastContact = Date()
        offersRemoteUpdate = RestartUpdateRoute.offered(by: session.server)
        if var current = desktop {
            current.username = session.account?.username ?? current.username
            current.isAdmin = session.account?.isAdmin ?? current.isAdmin
            current.color = session.account?.color ?? current.color
            current.serverName = session.server?.name ?? current.serverName
            current.serverVersion = session.server?.version ?? current.serverVersion
            if let id = session.deviceId, !id.isEmpty { current.deviceId = id }
            // The list the desktop reads out now (from its signed-in session) replaces the saved one's order; what it no
            // longer mentions stays at the end as a fall-back.
            let accepted = AddressBook.accept(session.addresses ?? [], known: current.addresses, fromSession: true)
            current.addresses = AddressBook.merge(accepted: accepted, saved: current.addresses)
            // The identity is learned once, over an address that already held this phone's token; after that it is only compared.
            if current.identity == nil, let install = session.identity?.install?.lowercased(), DesktopIdentity.isFingerprint(install) {
                current.identity = install
            }
            if current != desktop { save(current) }
        }
        let wasConnected = state == .connected
        set(.connected)
        if !wasConnected || !stream.isRunning { becameReady() }
    }

    /// Every request, the live stream and a call read `client`: the one place the address in use changes.
    private func use(_ new: APIClient) {
        guard new.base != client?.base else { return }
        switching = true
        stream.stop()
        switching = false
        client = new
    }

    private func reportOffline(_ error: Error) {
        if let error = error as? APIError {
            set(.offline(error.isOffline ? error.plain : "Your desktop answered, but not as expected. " + error.plain))
        } else {
            set(.offline("Your desktop could not be reached. Trying again."))
        }
        // Keep knocking: the stream retries with a growing wait and flips the state when it opens.
        if let client, !stream.isRunning { stream.start(client: client) }
    }

    /// The address in use stopped answering: look at the other saved addresses, soon but not in a tight loop.
    private func recover() {
        guard !isPreview, !checking, state != .signedOut, state != .sample,
              Date().timeIntervalSince(lastRecovery) > 10 else { return }
        lastRecovery = Date()
        Task { await checkSession() }
    }

    /// A request elsewhere in the app failed; let the state follow.
    func note(_ error: Error) {
        guard !isPreview, let error = error as? APIError else { return }
        switch error {
        case .unauthorized:
            tokenRefused()
        case .offline(let reason):
            // A write whose answer timed out on the way (Cloudflare's 524) reached the desktop: it is not offline.
            if state == .connected, !error.isUnconfirmed { set(.offline(reason)); recover() }
        default:
            break
        }
    }

    // MARK: Private

    private func makeClient(base: URL, token: String) -> APIClient {
        APIClient(base: base, token: token)
    }

    private func set(_ new: State) {
        guard state != new else { return }
        state = new
        onChange?()
    }

    private func save(_ paired: PairedDesktop) {
        desktop = paired
        if let data = try? JSONEncoder().encode(paired) {
            UserDefaults.standard.set(data, forKey: Connection.desktopKey)
        }
    }

    private func forget() {
        stream.stop()
        TabsStore.shared.forget()
        RestartUpdate.shared.forget()
        UnsentText.shared.erase()
        WaitingText.shared.erase()
        client = nil
        desktop = nil
        offersRemoteUpdate = false
        Keychain.delete(account: Connection.tokenAccount)
        UserDefaults.standard.removeObject(forKey: Connection.desktopKey)
    }

    /// Restart to update answered 404: hidden until the desktop's next session says it is there.
    func updateSwitchedOff() { offersRemoteUpdate = false }

    private func tokenRefused() {
        // An answer that arrives after this phone was unpaired says nothing about the sample state it is in now.
        guard state != .sample else { return }
        stream.stop()
        TabsStore.shared.forget()
        client = nil
        Keychain.delete(account: Connection.tokenAccount)
        set(.signedOut)
    }

    private func streamChanged(_ open: Bool) {
        if open {
            lastContact = Date()
            if state != .connected, state != .signedOut, state != .sample {
                set(.connected)
                Task {
                    await checkSession()
                    if isConnected { await TabsStore.shared.refresh() }
                }
            }
            onStreamOpen?()
        } else if state == .connected, !switching {
            set(.offline("Your desktop stopped answering. Trying again."))
            recover()
        }
    }

    /// The desktop is answering with a good token: open the live stream and hand over what was waiting.
    private func becameReady() {
        guard let client else { return }
        Task { await TabsStore.shared.refresh() }
        if !stream.isRunning { stream.start(client: client) }
        if let tokens = pushTokens {
            Task { await self.sendPushTokens(apns: tokens.apns, voip: tokens.voip) }
        }
        for (id, entry) in activityTokens {
            Task { try? await client.phonePushActivity(activityId: id, kind: entry.kind, pushToken: entry.token) }
        }
    }

    // MARK: The push seam

    /// Fill in `Native/PushBridge.swift`. Tokens that arrive before a desktop is paired are kept
    /// and sent the moment one is.
    private func wirePushBridge() {
        PushBridge.registerTokens = { apns, voip in
            await Connection.shared.rememberPushTokens(apns: apns, voip: voip)
        }
        PushBridge.detailChanged = {
            await Connection.shared.resendPushTokens()
        }
        PushBridge.registerActivity = { activityID, kind, token in
            await Connection.shared.rememberActivity(id: activityID, kind: kind, token: token)
        }
        PushBridge.answer = { requestID, choice, text in
            await Connection.shared.answerFromNotification(requestID: requestID, choice: choice, text: text)
        }
        PushBridge.ring = { ringID, answer, deadline in
            await Connection.shared.answerRing(ringID, answer: answer, until: deadline)
        }
        PushBridge.ringState = { ringID in
            await Connection.shared.ringStatus(ringID)
        }
        PushBridge.isPaired = {
            Connection.shared.isPaired && Connection.shared.client != nil
        }
        PushBridge.awaitingUnlock = {
            Connection.shared.waitingForUnlock
        }
        PushBridge.liveBot = { botID in
            let store = ChatStore.shared
            return store.isSample ? nil : store.bots.first(where: { $0.id == botID })
        }
        // A call's voice (Native/CallSession.swift). Not paired, it does nothing and the call stays the pretend one.
        CallAudioBridge.start = { call in await CallSession.shared.start(call) }
        CallAudioBridge.stop = { CallSession.shared.stop() }
        CallAudioBridge.paused = { CallSession.shared.audioPaused() }
        CallAudioBridge.muted = { muted in CallSession.shared.setMuted(muted) }
        // The same test CallSession.start makes: paired and not a debug picture, the call gets a real voice.
        CallAudioBridge.hasVoice = { !Connection.isDebugViewLaunch && Connection.shared.isPaired }
    }

    private func rememberPushTokens(apns: String, voip: String?) async {
        pushTokens = (apns, voip)
        await sendPushTokens(apns: apns, voip: voip)
    }

    private func resendPushTokens() async {
        guard let tokens = pushTokens else { return }
        await sendPushTokens(apns: tokens.apns, voip: tokens.voip)
    }

    private func sendPushTokens(apns: String, voip: String?) async {
        guard let client, state == .connected else { return }
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        let locale = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        do {
            try await client.phonePushRegister(apns: apns, voip: voip, environment: environment, locale: locale,
                                               detail: NativeSettings.detail.rawValue)
        } catch {
            note(error)
        }
    }

    private func rememberActivity(id: String, kind: String, token: String) async {
        activityTokens[id] = (kind, token)
        guard let client, state == .connected else { return }
        do {
            try await client.phonePushActivity(activityId: id, kind: kind, pushToken: token)
        } catch {
            note(error)
        }
    }

    /// An approval or a question answered from a notification. With no text it is a choice on a live
    /// request; with text it is a reply to a bot's inbox row.
    private func answerFromNotification(requestID: String, choice: String, text: String?) async {
        guard let client else { return }
        do {
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let rows = try await client.botNeedsYou().rows ?? []
                if let row = rows.first(where: { $0.id == requestID || $0.sourceId == requestID || $0.id.hasSuffix(":" + requestID) }) {
                    let action = (row.actions ?? []).contains("reply") ? "reply" : choice
                    if let question = row.questions?.first?.question, (row.actions ?? []).contains("respond") {
                        _ = try await client.botInboxRespond(row.id, action: "respond", expectedRevision: row.revision ?? "", answers: [question: text])
                    } else {
                        _ = try await client.botInboxRespond(row.id, action: action, expectedRevision: row.revision ?? "", text: text)
                    }
                    return
                }
            }
            _ = try await client.permissionAnswer(requestID, choice: choice)
        } catch {
            note(error)
        }
    }

    /// Answer or decline a ring. A ring can wake a closed app before the connection is up, so this starts it
    /// when needed and keeps trying every two seconds until `deadline`. A later try that finds the ring already
    /// answered (or declined) checks whether an earlier try got there first, so one answer never counts twice
    /// and is never mistaken for an answer somewhere else.
    private func answerRing(_ ringID: String, answer: Bool, until deadline: Date) async -> RingReply {
        guard !isPreview, !Connection.isDebugViewLaunch else { return .sample }
        if client == nil { start() }
        // Before the first unlock the pairing cannot be read: wait for it, within the ring's life. Never
        // take that for "not paired" (that would show a pretend call the desktop never hears of).
        while waitingForUnlock {
            guard !Task.isCancelled, Date().addingTimeInterval(1) < deadline else { return .failed }
            try? await Task.sleep(for: .seconds(1))
            start()
        }
        guard state != .sample else { return .sample }
        var tried = false
        while !Task.isCancelled {
            guard let client else { return .failed }
            do {
                if answer {
                    let reply = try await client.ringAnswer(ringID, viaLink: true)
                    return .sent(botID: reply.agentId, botName: reply.botName, chatID: reply.target?.sessionId)
                }
                try await client.ringDecline(ringID)
                return .sent(botID: nil, botName: nil, chatID: nil)
            } catch APIError.unreadable {
                // The desktop said yes (a 2xx) in a shape this phone cannot read: it counted.
                return .sent(botID: nil, botName: nil, chatID: nil)
            } catch APIError.server(let code, _) where code == 404 || code == 409 {
                // The ring is over on the desktop.
                let now = try? await client.phoneRingState(ringID)
                let outcome = now?.status ?? "expired"
                if tried, outcome == (answer ? "answered" : "declined") {
                    return .sent(botID: now?.agentId, botName: now?.botName, chatID: nil)
                }
                return .ended(outcome)
            } catch APIError.unauthorized {
                tokenRefused()
                return .failed
            } catch APIError.server(let code, _) where code < 500 {
                // The desktop refused this try outright: it did not count. Try again until the deadline.
            } catch {
                // Not reached, the reply was lost, or the desktop failed partway: an earlier try may have counted.
                tried = true
                note(error)
            }
            guard !Task.isCancelled, Date().addingTimeInterval(2) < deadline else { return .failed }
            try? await Task.sleep(for: .seconds(2))
        }
        return .failed
    }

    /// `GET /api/rings/{id}`: where a ring stands. nil when there is no client or it could not be read.
    private func ringStatus(_ ringID: String) async -> String? {
        guard let client else { return nil }
        do {
            return try await client.phoneRingState(ringID).status
        } catch {
            note(error)
            return nil
        }
    }
}
