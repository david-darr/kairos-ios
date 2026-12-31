import AVFoundation
import CallKit
import CryptoKit
import Foundation
import PushKit
import SwiftUI
import UIKit

/// What the native call layer asks of the call's voice (`CallSession`, wired by the connection once a desktop is
/// paired). The audio must not start before CallKit hands over the audio session.
enum CallAudioBridge {
    /// The audio session is live for this call: start its voice, or start it again after CallKit took the audio away.
    static var start: (_ call: CallAudioStart) async -> Void = { _ in }
    /// The call ended: stop the voice and release everything it holds.
    static var stop: () async -> Void = {}
    /// CallKit took the audio session away (didDeactivate) without ending the call.
    static var paused: () -> Void = {}
    /// The call was muted or unmuted (the call screen's key or CallKit's own).
    static var muted: (_ muted: Bool) -> Void = { _ in }
    /// A call started now gets a real voice (a desktop is paired). False: the pretend call on sample data.
    static var hasVoice: () -> Bool = { false }
}

/// Calls with bots: PushKit rings on a locked phone, CallKit's native screens, the audio session, mute and speaker.
@Observable
final class CallCenter {
    static let shared = CallCenter()

    struct Ring: Hashable {
        let id: String
        let bot: Bot
        let expiresAt: Date
    }

    struct Session: Hashable {
        let uuid: UUID
        /// A ring's push does not say which bot; the desktop's answer reply fills it in.
        var bot: Bot
        var ringID: String?
        var connectedAt: Date?
        /// The bot's conversation the desktop named when it took the answer (a ring's `target.sessionId`).
        var chatID: String?
        /// CallKit knows this call. A ring answered from a notification link is the app's alone.
        var viaCallKit = false
        /// The call is really open: CallKit was told it connected and its Live Activity began.
        var opened = false
        /// A call in a Chats session (the desktop's host feature chat_calls), not with a bot: `chatID` is that
        /// session and `bot` is only the stand-in that names it ("Kairos", CallCenter.chatCallBot). Set only by
        /// startChatCall, never inferred from an empty bot id (an answered ring has one until the desktop names it).
        var chatCall = false
        /// A group call in a room. `bot` is then only the stand-in that names the room.
        var room: CallRoom?
    }

    /// A call that could not connect or could not go on: the call screen stays up and says why, with Try again.
    struct Failure: Equatable {
        let bot: Bot
        let chatID: String?
        let message: String
        /// The failed call was a Chats session's (Session.chatCall).
        var chatCall = false
        /// The failed call was a room's (Session.room).
        var room: CallRoom?
    }

    static let cannotStartLine = "This \(Device.noun) could not start the call. End any other call, then try again."
    static let notTakenLine = "Your desktop did not take the call. Check that Kairos is open on it, then try again."
    static let tooLateLine = "The ring ran out before your desktop got the answer."

    /// An answer on its way to the desktop. Hanging up before it is confirmed sends a decline instead.
    private struct PendingAnswer {
        let token: UUID
        let task: Task<Void, Never>
        let ringID: String
        let deadline: Date
    }

    /// The call in progress, if any.
    private(set) var session: Session?
    /// Rings reported to CallKit and not yet answered, by call id.
    private(set) var rings: [UUID: Ring] = [:]
    private(set) var muted = false
    /// Every call starts on the speaker: the call screen is held away from the ear. Only this call's own route
    /// changes (headphones, the system's speaker key) move it, and the next call starts on the speaker again.
    static let speakerAtStart = true
    private(set) var speaker = CallCenter.speakerAtStart
    /// Asks the shell to show the call screen (from a ring, a link or the minimize pill).
    var showingCall = false
    /// A call screen is on screen, wherever it was opened from.
    var screenVisible = false
    private(set) var voipToken: String?
    /// The last call that failed, until the person closes its screen or calls again.
    private(set) var failure: Failure?
    /// How long a failure waits for a call screen to come up and say it. A screen cannot always come up (another
    /// full-screen view or sheet is showing); then the failure is dropped, so it never takes over a later call.
    static var failureScreenWait: Duration = .seconds(3)

    /// A call runs and no call screen shows: the minimize pill floats at the top.
    var minimized: Bool { session != nil && !screenVisible && !showingCall }
    /// The Chats session on screen now (ModelChatView sets it), so a minimised Chats call shows as the call bar in its
    /// own chat and as the floating capsule everywhere else (Call B).
    var chatOnScreen: String?
    /// The bot whose page is in front and shows its own call (Kip's page as the round table): no pill over it.
    var kipPage: String?

    /// Call B's + menu asked its chat to add a photo, a picture from the camera or a file: the call minimises to that
    /// chat, which opens the picker (ModelChatView) and clears this.
    enum Attach: Equatable { case camera, photos, files }
    struct AttachRequest: Equatable { let sessionID: String; let kind: Attach }
    var attachRequest: AttachRequest?

    /// Where a minimised call shows. A bot call keeps today's pill at the top.
    enum MinimizedPlace: Equatable { case none, topPill, ownChatBar, capsule, ownPage }
    var minimizedPlace: MinimizedPlace {
        guard minimized, let session else { return .none }
        guard session.chatCall else { return session.room == nil && session.bot.id == kipPage ? .ownPage : .topPill }
        return session.chatID != nil && session.chatID == chatOnScreen ? .ownChatBar : .capsule
    }

    @ObservationIgnored private var provider: CXProvider?
    @ObservationIgnored private let controller = CXCallController()
    @ObservationIgnored private let relay = CallKitRelay()
    @ObservationIgnored private var registry: PKPushRegistry?
    /// For each ring still ringing here: the loop asking the desktop whether it ended somewhere else.
    @ObservationIgnored private var watchers: [UUID: Task<Void, Never>] = [:]
    /// For each answered ring: the answer on its way to the desktop.
    @ObservationIgnored private var answering: [UUID: PendingAnswer] = [:]
    /// The call screen was asked to come up for `failure` (the call failed with none showing) and has not yet.
    @ObservationIgnored private var failureAwaitsScreen = false
    @ObservationIgnored private var failureWait: Task<Void, Never>?
    /// Rings already over on this phone, until they expire: a repeat push for one is ended at once.
    @ObservationIgnored private var finishedRings: [UUID: Date] = [:]

    private init() {
        // The route can change under a call (the system call screen's speaker key, headphones): the key follows it.
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated { CallCenter.shared.routeChanged(raw) }
        }
    }

    /// CallKit is not on the simulator; there the call screen still works, drawn by the app alone.
    static var usesCallKit: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }

    // MARK: Start-up

    /// Call from `application(_:didFinishLaunchingWithOptions:)`: a ring can wake a closed app,
    /// and iOS needs the call reported before the push handler returns.
    func start() {
        guard Self.usesCallKit, provider == nil else { return }
        let configuration = CXProviderConfiguration()
        configuration.supportsVideo = false
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.generic]
        configuration.includesCallsInRecents = true
        configuration.iconTemplateImageData = Self.templateIcon()
        let provider = CXProvider(configuration: configuration)
        provider.setDelegate(relay, queue: nil)
        self.provider = provider

        let registry = PKPushRegistry(queue: .main)
        registry.delegate = relay
        registry.desiredPushTypes = [.voIP]
        self.registry = registry
    }

    /// Kip's silhouette for the call screen's app button (CallKit tints it).
    private static func templateIcon() -> Data? {
        let renderer = ImageRenderer(content: Group {
            if KipFigure.shared.isKnight { KipMark(size: 40).foregroundStyle(.white) } else { Mascot(size: 40, stage: .clear) }
        }.environment(\.colorScheme, .dark))
        renderer.scale = 3
        return renderer.uiImage?.pngData()
    }

    func updateVoIPToken(_ token: String?) {
        voipToken = token
        NativeTokens.shared.voip = token
    }

    // MARK: Rings (VoIP push)

    /// Every VoIP push reports a call, always, or iOS stops delivering them. A ring that is already over
    /// is reported and ended at once.
    ///
    /// The relay's payload is `{kind: "ring", ring_id, expires_at, caller}`; `agent_id` and `bot_name` are read
    /// too, for a sender that adds them. A push without a usable ring id (or one already over) is reported
    /// and ended at once: nothing could answer it. Nothing here waits or returns before the report.
    func reportRing(_ payload: [AnyHashable: Any], completion: @escaping () -> Void) {
        let pushedID = (payload["ring_id"] as? String).flatMap { Self.isPlainID($0) ? $0 : nil }
        let ringID = pushedID ?? UUID().uuidString
        let pushedBotID = (payload["agent_id"] as? String).flatMap { Self.isPlainID($0) ? $0 : nil }
        let botName = Self.callerName(payload)
        let expires = (payload["expires_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date().addingTimeInterval(60)
        let uuid = Self.uuid(for: ringID)
        // A repeat push for a ring already declined, answered or ended on this phone must not ring again.
        let over = finishedRings[uuid].map { $0 > Date() } ?? false
        let ended = payload["kind"] as? String == "bot_call_end" || pushedID == nil || expires <= Date() || over

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: "kairos-bot-" + (pushedBotID ?? "ring-" + ringID))
        update.localizedCallerName = botName
        update.hasVideo = false
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        guard let provider else { completion(); return }
        provider.reportNewIncomingCall(with: uuid, update: update) { error in
            Task { @MainActor in
                let center = CallCenter.shared
                // A repeat push for the same ring reports the same id: iOS answers "already exists", which is fine.
                if ended {
                    center.dropRing(uuid)
                    // A late repeat of a ring answered here leaves that call alone.
                    if center.session?.uuid != uuid { provider.reportCall(with: uuid, endedAt: nil, reason: .unanswered) }
                } else if error != nil, (error as? CXErrorCodeIncomingCallError)?.code != .callUUIDAlreadyExists {
                    center.dropRing(uuid)
                } else if center.rings[uuid] != nil {
                    center.expireLater(uuid, at: expires)
                    center.watch(uuid, ringID: ringID, until: expires)
                }
                completion()
            }
        }
        // Reported; now who is calling. CallKit's answer and end actions arrive on the main queue after this.
        // A repeat push for a ring already answered here must not bring the ring back.
        if !ended, session?.uuid != uuid {
            let paired = PushBridge.isPaired() || PushBridge.awaitingUnlock()
            // The push does not carry the bot id. Paired, it comes from the desktop's answer reply; never guessed.
            let bot = Self.callerBot(id: pushedBotID ?? (paired ? "" : "kip"), name: botName, paired: paired)
            rings[uuid] = Ring(id: ringID, bot: bot, expiresAt: expires)
        }
    }

    /// The desktop says the ring ended elsewhere (answered on another device, declined, or missed).
    func ringEnded(_ ringID: String, outcome: String) {
        let uuid = Self.uuid(for: ringID)
        guard dropRing(uuid) != nil else { return }
        provider?.reportCall(with: uuid, endedAt: nil, reason: Self.endedReason(outcome))
    }

    private func expireLater(_ uuid: UUID, at date: Date) {
        Task {
            try? await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow)))
            guard dropRing(uuid) != nil else { return }
            provider?.reportCall(with: uuid, endedAt: nil, reason: .unanswered)
        }
    }

    /// While a ring rings here and nobody answered it on this phone, ask the desktop every 3 seconds whether it
    /// ended somewhere else. Answering or declining here removes the ring first (on the main actor) and cancels
    /// this, so a reply still on its way is dropped and never hangs up the phone's own call. Stops at expiry.
    private func watch(_ uuid: UUID, ringID: String, until expires: Date) {
        // Before the first unlock there is no client yet; the loop asks once the connection is up.
        guard watchers[uuid] == nil, PushBridge.isPaired() || PushBridge.awaitingUnlock() else { return }
        watchers[uuid] = Task {
            while !Task.isCancelled, Date() < expires {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, rings[uuid] != nil, Date() < expires else { return }
                let status = await PushBridge.ringState(ringID)
                // The person may have answered or declined here while the request was out.
                guard !Task.isCancelled, rings[uuid] != nil else { return }
                if let status, ["answered", "declined", "expired"].contains(status) {
                    ringEnded(ringID, outcome: status)
                    return
                }
            }
        }
    }

    /// Forget a ring (answered, declined, ended or expired) and stop asking about it.
    @discardableResult
    private func dropRing(_ uuid: UUID) -> Ring? {
        watchers.removeValue(forKey: uuid)?.cancel()
        let ring = rings.removeValue(forKey: uuid)
        let now = Date()
        finishedRings = finishedRings.filter { $0.value > now }
        if let ring, ring.expiresAt > now { finishedRings[uuid] = ring.expiresAt }
        return ring
    }

    private static func endedReason(_ outcome: String) -> CXCallEndedReason {
        switch outcome {
        case "answered": .answeredElsewhere
        case "declined": .declinedElsewhere
        default: .unanswered
        }
    }

    /// Ring and bot ids from a push: letters, digits, dashes and underscores, as the relay checks them.
    private static func isPlainID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 64 && value.unicodeScalars.allSatisfy {
            ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" || $0 == "_"
        }
    }

    /// `bot_name` when the push has it, else the relay's `caller`.
    private static func callerName(_ payload: [AnyHashable: Any]) -> String {
        for key in ["bot_name", "caller"] {
            let name = (payload[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return String(name.prefix(60)) }
        }
        return "A bot"
    }

    /// Paired: the desktop's own bot when the phone has it. Not paired: the sample bot, as before.
    private static func callerBot(id: String, name: String, paired: Bool) -> Bot {
        let known = paired ? (id.isEmpty ? nil : PushBridge.liveBot(id)) : SampleData.allBots.first(where: { $0.id == id })
        var bot = known ?? Bot(id: id, name: name, role: "", colorHex: Palette.botGold, status: .online)
        bot.name = name
        return bot
    }

    /// The same ring always maps to the same call id, so the desktop's repeat pushes never ring twice.
    static func uuid(for ringID: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(ringID.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    // MARK: Calling a bot (from a chat, the widget or Search)

    /// `present` asks the shell to show the call screen; a call screen that is already up passes false.
    /// `chatID` is the bot's conversation the call was started from: the call and its summary belong to it.
    func startCall(with bot: Bot, present: Bool = true, chatID: String? = nil) {
        if let session, !session.chatCall, session.bot.id == bot.id {
            if present { showingCall = true }
            return
        }
        begin(Session(uuid: UUID(), bot: bot, chatID: chatID, viaCallKit: Self.usesCallKit), present: present)
    }

    /// Who a Chats call is with: Kairos itself, as the desktop's call bar names it. Its empty id is what the desktop
    /// expects as `agent_id` for a Chats call (call_routes.py: Start.agent_id).
    static let chatCallBot = Bot(id: "", name: "Kairos", role: "", colorHex: Palette.botGold, status: .online)

    /// A call in a Chats session (`sessionID`, a chat with no bot), as the desktop's call bar starts one. The desktop
    /// answers it only while its host feature chat_calls is on; otherwise the call fails with the desktop's words.
    func startChatCall(sessionID: String, present: Bool = true) {
        guard !sessionID.isEmpty else { return }
        if let session, session.chatCall, session.chatID == sessionID {
            if present { showingCall = true }
            return
        }
        var made = Session(uuid: UUID(), bot: Self.chatCallBot, chatID: sessionID, viaCallKit: Self.usesCallKit)
        made.chatCall = true
        begin(made, present: present)
    }

    /// A group call in a room: its bots answer one at a time, and the desktop puts one summary back in the room.
    func startRoomCall(_ room: CallRoom, present: Bool = true) {
        guard !room.members.isEmpty else { return }
        if let session, session.room?.id == room.id {
            if present { showingCall = true }
            return
        }
        var made = Session(uuid: UUID(), bot: room.standIn, viaCallKit: Self.usesCallKit)
        made.room = room
        begin(made, present: present)
    }

    private func begin(_ made: Session, present: Bool) {
        if session != nil { endCall() }
        dropFailure()
        let uuid = made.uuid, bot = made.bot
        session = made
        muted = false
        speaker = Self.speakerAtStart
        if present { showingCall = true }
        // Asking without the usage string in Info.plist ends the app, so the app-only build skips it.
        if Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil {
            Task { _ = await AVAudioApplication.requestRecordPermission() }
        }
        if Self.usesCallKit {
            let handle = CXHandle(type: .generic, value: made.chatCall ? "kairos-chat-" + (made.chatID ?? "") : "kairos-bot-" + bot.id)
            let action = CXStartCallAction(call: uuid, handle: handle)
            action.contactIdentifier = bot.name
            controller.request(CXTransaction(action: action)) { error in
                guard error != nil else { return }
                Task { @MainActor in CallCenter.shared.finish(uuid, failure: CallCenter.cannotStartLine) }
            }
        } else {
            connected(uuid)
        }
    }

    /// The person closed a failed call's screen.
    func clearFailure() {
        dropFailure()
    }

    private func dropFailure() {
        failure = nil
        failureAwaitsScreen = false
        failureWait?.cancel()
        failureWait = nil
    }

    /// A call screen for `botID` came up. Answers whether it should dial: it should, unless it is the screen asked
    /// for this bot's failure just now, which says why instead. A failure nobody saw in time is old news and
    /// never stops a new call.
    func callScreenAppeared(for botID: String) -> Bool {
        screenVisible = true
        if session == nil, let failure, failure.bot.id == botID, failureAwaitsScreen {
            failureAwaitsScreen = false
            failureWait?.cancel()
            failureWait = nil
            return false
        }
        return true
    }

    /// Open the call for a ring the person answered from a notification instead of the call screen.
    func answerFromLink(ringID: String, botID: String) {
        let uuid = Self.uuid(for: ringID)
        // The same link opened again: show the call already answered, never answer it a second time.
        if session?.uuid == uuid {
            showingCall = true
            return
        }
        if rings[uuid] != nil, Self.usesCallKit {
            controller.request(CXTransaction(action: CXAnswerCallAction(call: uuid))) { _ in }
            return
        }
        if session != nil { endCall() }
        dropFailure()
        session = Session(uuid: uuid, bot: Self.linkBot(botID, paired: PushBridge.isPaired(), live: PushBridge.liveBot), ringID: ringID)
        muted = false
        speaker = Self.speakerAtStart
        showingCall = true
        sendAnswer(uuid, ringID: ringID, until: Date().addingTimeInterval(60)) { [weak self] in self?.connected(uuid) }
    }

    func endCall() {
        guard let session else { return }
        let id = session.uuid
        if session.viaCallKit, provider != nil {
            controller.request(CXTransaction(action: CXEndCallAction(call: id))) { error in
                guard error != nil else { return }
                Task { @MainActor in CallCenter.shared.finish(id) }
            }
        } else {
            finish(id)
        }
    }

    func toggleMute() {
        guard let session else { return }
        if session.viaCallKit, provider != nil {
            controller.request(CXTransaction(action: CXSetMutedCallAction(call: session.uuid, muted: !muted))) { _ in }
        } else {
            setMuted(!muted)
        }
    }

    /// The call's voice ends the call: the desktop ended it (`failure` nil), or it cannot go on (`failure` says why).
    func endFromCall(failure message: String?) {
        guard let session else { return }
        if session.viaCallKit {
            provider?.reportCall(with: session.uuid, endedAt: nil, reason: message == nil ? .remoteEnded : .failed)
        }
        finish(session.uuid, failure: message)
    }

    /// The call's voice is open (the desktop took the call, the microphone listens): now it is connected.
    func voiceOpened(_ uuid: UUID) {
        markOpened(uuid)
    }

    func toggleSpeaker() {
        speaker.toggle()
        applySpeakerRoute()
    }

    /// Put the call's sound where the speaker key says. Called again whenever the call's audio (re)starts, since
    /// starting the engine or a new route resets it.
    func applySpeakerRoute() {
        guard session != nil else { return }
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .speaker : .none)
    }

    /// The route changed under an open call (the system call screen's speaker key, headphones in or out): the
    /// speaker key shows where the sound really goes now.
    private func routeChanged(_ raw: UInt?) {
        guard session?.opened == true, let raw, let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              reason == .override || reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard !outputs.isEmpty else { return }
        speaker = outputs.contains { $0.portType == .builtInSpeaker }
    }

    // MARK: What CallKit tells us (on the main queue)

    /// Answered on this phone. The ring is dropped first, so the watch loop stops and ignores any reply in flight.
    /// The app's call screen reads "Calling…" until the desktop has the answer; if it cannot get it, the call
    /// ends as failed. The action is fulfilled at once, as CallKit requires (holding it past CallKit's action
    /// timeout would fail the call), so CallKit's own Lock Screen timer runs while the answer is retried.
    fileprivate func perform(_ action: CXAnswerCallAction) {
        let uuid = action.callUUID
        guard let ring = dropRing(uuid) else { action.fail(); return }
        configureAudio()
        // A new call: an earlier failure is over, and the speaker starts where every call starts.
        dropFailure()
        session = Session(uuid: uuid, bot: ring.bot, ringID: ring.id, viaCallKit: true)
        muted = false
        speaker = Self.speakerAtStart
        showingCall = true
        action.fulfill()
        sendAnswer(uuid, ringID: ring.id, until: ring.expiresAt) { [weak self] in
            guard let self, self.session?.uuid == uuid else { return }
            self.session?.connectedAt = .now
            self.markOpened(uuid)
        }
    }

    /// Send an answer once (the connection retries it until `deadline`), then fill in the bot the desktop named.
    /// A call hung up meanwhile cancels the send and ignores its reply.
    /// It holds a little background time, like the decline, so a locked phone can finish sending it.
    private func sendAnswer(_ uuid: UUID, ringID: String, until deadline: Date, onSent: @escaping @MainActor () -> Void) {
        answering.removeValue(forKey: uuid)?.task.cancel()
        let token = UUID()
        let hold = BackgroundHold()
        hold.id = UIApplication.shared.beginBackgroundTask(withName: "Answer a call") { hold.end() }
        let task = Task {
            let reply = await PushBridge.ring(ringID, true, deadline)
            hold.end()
            // Only the newest answer for this call clears its entry, so a replaced one never leaves it behind.
            if answering[uuid]?.token == token { answering[uuid] = nil }
            guard !Task.isCancelled, session?.uuid == uuid else { return }
            let viaCallKit = session?.viaCallKit ?? false
            switch reply {
            case .sample:
                onSent()
            case .sent(let botID, let botName, let chatID):
                if let chatID, !chatID.isEmpty { session?.chatID = chatID }
                // The desktop names the bot that rang: its own name and face, here and on CallKit's screens.
                if let botID, Self.isPlainID(botID) {
                    let name = botName.map { String($0.prefix(60)) }.flatMap { $0.isEmpty ? nil : $0 } ?? session?.bot.name ?? "A bot"
                    let bot = Self.callerBot(id: botID, name: name, paired: true)
                    if bot != session?.bot {
                        session?.bot = bot
                        if viaCallKit { provider?.reportCall(with: uuid, updated: Self.callUpdate(name: bot.name)) }
                    }
                }
                onSent()
            case .ended(let status):
                // "expired" here means the person answered but it reached the desktop too late: a failure.
                let late = status == "expired"
                let reason: CXCallEndedReason = late ? .failed : Self.endedReason(status)
                if viaCallKit { provider?.reportCall(with: uuid, endedAt: nil, reason: reason) }
                finish(uuid, failure: late ? Self.tooLateLine : nil)
            case .failed:
                if viaCallKit { provider?.reportCall(with: uuid, endedAt: nil, reason: .failed) }
                finish(uuid, failure: Self.notTakenLine)
            }
        }
        answering[uuid] = PendingAnswer(token: token, task: task, ringID: ringID, deadline: deadline)
    }

    /// Declined (on the incoming-call screen, or hung up before the answer was confirmed). The call is already
    /// gone on the phone; the decline keeps trying until the ring runs out, with a little background time so
    /// a locked phone can finish sending it. If the answer got there first, the desktop refuses the decline.
    private func sendDecline(_ ringID: String, until deadline: Date) {
        let hold = BackgroundHold()
        hold.id = UIApplication.shared.beginBackgroundTask(withName: "Decline a call") { hold.end() }
        Task {
            _ = await PushBridge.ring(ringID, false, deadline)
            hold.end()
        }
    }

    fileprivate func perform(_ action: CXStartCallAction) {
        configureAudio()
        provider?.reportOutgoingCall(with: action.callUUID, startedConnectingAt: .now)
        action.fulfill()
        // CallKit shows the handle until it is told a name: the system call screen and Recents say the bot's.
        if let session, session.uuid == action.callUUID {
            provider?.reportCall(with: action.callUUID, updated: Self.callUpdate(name: session.bot.name))
        }
        connected(action.callUUID)
    }

    fileprivate func perform(_ action: CXEndCallAction) {
        if let ring = dropRing(action.callUUID) {
            // Declined on the incoming-call screen.
            sendDecline(ring.id, until: ring.expiresAt)
        }
        finish(action.callUUID)
        action.fulfill()
    }

    fileprivate func perform(_ action: CXSetMutedCallAction) {
        setMuted(action.isMuted)
        action.fulfill()
    }

    fileprivate func audioActivated() {
        guard let session else { return }
        applySpeakerRoute()
        let call = CallAudioStart(callID: session.uuid, ringID: session.ringID, ownsAudioSession: false)
        Task { await CallAudioBridge.start(call) }
    }

    fileprivate func audioDeactivated() {
        guard session != nil else { return }
        CallAudioBridge.paused()
    }

    fileprivate func reset() {
        for uuid in Array(rings.keys) { dropRing(uuid) }
        if let session { finish(session.uuid) }
    }

    // MARK: Pieces

    /// The call may begin: dialed (a call from the phone), or the desktop has the answer (a ring from a link).
    /// A pretend call is open at once; a real one once its voice is (`voiceOpened`), so CallKit, Recents and the
    /// Live Activity never show a call as connected that the desktop never took.
    private func connected(_ uuid: UUID) {
        guard session?.uuid == uuid else { return }
        session?.connectedAt = .now
        if !CallAudioBridge.hasVoice() { markOpened(uuid) }
        // Without CallKit (the simulator, a ring answered from a link) no didActivate comes: the voice starts here
        // and looks after the audio session itself.
        if let session, !session.viaCallKit {
            let call = CallAudioStart(callID: session.uuid, ringID: session.ringID, ownsAudioSession: true)
            Task { await CallAudioBridge.start(call) }
        }
    }

    /// Tell CallKit an outgoing call connected and start its Live Activity, once.
    private func markOpened(_ uuid: UUID) {
        guard let session, session.uuid == uuid, !session.opened else { return }
        self.session?.opened = true
        if session.viaCallKit, session.ringID == nil { provider?.reportOutgoingCall(with: uuid, connectedAt: .now) }
        let title = session.chatCall ? session.chatID.flatMap { ChatStore.shared.knownModelChat($0)?.title } : nil
        LiveActivities.shared.startCall(bot: session.bot, ringID: session.ringID ?? uuid.uuidString, title: session.room?.name ?? title)
    }

    private static func callUpdate(name: String) -> CXCallUpdate {
        let update = CXCallUpdate()
        update.localizedCallerName = name
        update.hasVideo = false
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        return update
    }

    /// The bot a ring link names. Paired: the desktop's own bot (its name and face), never a sample one; one this
    /// phone does not know yet waits for the desktop's answer to name it. Not paired: the sample bot.
    static func linkBot(_ id: String, paired: Bool, live: (String) -> Bot?) -> Bot {
        guard paired else { return SampleData.bot(id) }
        return live(id) ?? Bot(id: id, name: "A bot", role: "", colorHex: Palette.botGold, status: .online)
    }

    private func setMuted(_ value: Bool) {
        muted = value
        CallAudioBridge.muted(value)
        LiveActivities.shared.updateCall(muted: value)
    }

    /// The call is over on this phone. With `failure` the call screen stays (or comes up) and says why.
    private func finish(_ uuid: UUID, failure message: String? = nil) {
        // Hung up before the desktop confirmed the answer: tell it no, so it records a decline, not a miss.
        if let pending = answering.removeValue(forKey: uuid) {
            pending.task.cancel()
            sendDecline(pending.ringID, until: pending.deadline)
        }
        guard let ended = session, ended.uuid == uuid else { return }
        session = nil
        muted = false
        if let message {
            dropFailure()
            failure = Failure(bot: ended.bot, chatID: ended.chatID, message: message, chatCall: ended.chatCall, room: ended.room)
            // No call screen up (the call was minimized): bring one up to say so. If none comes up in time (the
            // shell cannot present over another full-screen view), the failure is dropped, not left behind.
            if !screenVisible {
                failureAwaitsScreen = true
                showingCall = true
                let wait = Self.failureScreenWait
                failureWait = Task { [weak self] in
                    try? await Task.sleep(for: wait)
                    guard !Task.isCancelled, let self, self.failureAwaitsScreen, !self.screenVisible else { return }
                    self.dropFailure()
                    if self.session == nil { self.showingCall = false }
                }
            }
        } else {
            showingCall = false
        }
        Task { await CallAudioBridge.stop() }
        LiveActivities.shared.endCall(failed: message != nil)
    }

    private func configureAudio() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
    }
}

/// CallKit and PushKit call in on the main queue; this hands each call to `CallCenter` on the main actor.
nonisolated final class CallKitRelay: NSObject, CXProviderDelegate, PKPushRegistryDelegate {
    func providerDidReset(_ provider: CXProvider) {
        MainActor.assumeIsolated { CallCenter.shared.reset() }
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        MainActor.assumeIsolated { CallCenter.shared.perform(action) }
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        MainActor.assumeIsolated { CallCenter.shared.perform(action) }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        MainActor.assumeIsolated { CallCenter.shared.perform(action) }
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        MainActor.assumeIsolated { CallCenter.shared.perform(action) }
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated { CallCenter.shared.audioActivated() }
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated { CallCenter.shared.audioDeactivated() }
    }

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        MainActor.assumeIsolated { CallCenter.shared.updateVoIPToken(token) }
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        MainActor.assumeIsolated { CallCenter.shared.updateVoIPToken(nil) }
    }

    func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType, completion: @escaping () -> Void) {
        let dictionary = payload.dictionaryPayload
        MainActor.assumeIsolated { CallCenter.shared.reportRing(dictionary, completion: completion) }
    }
}

/// A little background time from iOS, given back once.
final class BackgroundHold {
    var id: UIBackgroundTaskIdentifier = .invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// The phone's push tokens. Sent to the desktop through `PushBridge.registerTokens` whenever one changes.
final class NativeTokens {
    static let shared = NativeTokens()

    var apns: String? { didSet { send() } }
    var voip: String? { didSet { send() } }

    private func send() {
        guard let apns else { return }
        let voip = voip
        Task { await PushBridge.registerTokens(apns, voip) }
    }
}
