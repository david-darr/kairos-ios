#if DEBUG
import SwiftUI

// Debug only: the call screen in one state at a time, and the checks that stand in for unit tests of the call:
// what the screen shows at each step, the bot a ring names, and the call center's own start, mute, speaker, end
// and failure (the pretend call, which needs no desktop). Audio cannot be proven here; that needs a real phone.

/// The call screen drawn in one state, with its keys inert.
struct CallStatePage: View {
    let state: CallScreenState
    var level: Double? = nil

    var body: some View {
        CallScreen(bot: SampleData.kip, state: state, muted: false, speaker: true, level: level,
                   orb: level == nil ? .listening : .speaking, caption: level == nil ? nil : "Your report is due Friday. Want me to block two hours tomorrow?",
                   type: { _ in true },
                   minimize: {}, toggleSpeaker: {}, toggleMute: {}, hangUp: {}, tryAgain: {}, close: {})
    }
}

/// A camera that is only a drawing.
final class MadeUpEye: CallEye {
    var mayUse = true
    private(set) var running = false
    private(set) var front = false

    private(set) var asked = false

    func allowed() async -> Bool { asked = true; return mayUse }
    func start(front: Bool) async -> Bool { self.front = front; running = true; return true }
    func stop() { running = false }
    func still() async -> Data? {
        UIGraphicsImageRenderer(size: CGSize(width: 720, height: 1280)).image { context in
            UIColor.brown.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 720, height: 1280))
        }.jpegData(compressionQuality: CallShare.quality)
    }
    var picture: AnyView {
        AnyView(LinearGradient(colors: [Color(hex: 0x8FA8B8), Color(hex: 0x6B4A2E)], startPoint: .top, endPoint: .bottom)
            .overlay { Image(systemName: "bicycle").font(.system(size: 30)).foregroundStyle(.white.opacity(0.9)) })
    }
}

/// Live video as it stands on the call screen.
struct CallSharePage: View {
    @State private var share = CallShare(camera: MadeUpEye(), memory: CallSharePage.memory)
    /// Not the app's own: the notice comes up each time this page opens.
    private static var memory: UserDefaults {
        UserDefaults().removePersistentDomain(forName: "call-share-page")
        return UserDefaults(suiteName: "call-share-page") ?? .standard
    }

    var body: some View {
        VStack(spacing: 24) {
            if share.isOn { CallShareTile(share: share) { share.stop(tell: nil, client: nil) } }
            CallOrb(state: .listening)
            Text(CallOrbState.listening.word).font(KFont.ui(12, .medium)).tracking(1.9).foregroundStyle(Palette.inkFaint)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .kScreen(glowAt: UnitPoint(x: 0.8, y: -0.05))
        .callCameraNotice(share)
        .task {
            share.offered = true
            await share.begin()
            if UserDefaults.standard.string(forKey: "kCameraNotice") != "ask" { await share.agree() }
        }
    }
}

/// A room's call: its name on top, the bot answering in the sky.
struct CallRoomPage: View {
    let speaking: Bool

    var body: some View {
        let bots = Array(SampleData.allBots.filter { !$0.isKip }.prefix(3))
        let room = CallRoom(id: "launch", name: "Launch room", members: bots)
        CallScreen(bot: room?.standIn ?? bots[0], face: speaking ? bots[1] : nil, hint: room?.hint, state: CallChecks.listening, muted: false,
                   speaker: true, level: speaking ? 0.5 : nil, orb: speaking ? .speaking : .listening,
                   caption: speaking ? "The brief is ready. Shall I post it here?" : nil, type: { _ in true },
                   minimize: {}, toggleSpeaker: {}, toggleMute: {}, hangUp: {}, tryAgain: {}, close: {})
    }
}

enum CallChecks {
    /// Each picture is the real derivation from a moment of a real call.
    static var connecting: CallScreenState {
        CallScreenState.derive(hasSession: true, realCall: true, voiceLive: true, voiceEnding: false, onHold: false,
                               voiceStatus: "Connecting", voiceLine: nil, voiceOpenedAt: nil, connectedAt: Date(), failure: nil)
    }

    static var listening: CallScreenState {
        CallScreenState.derive(hasSession: true, realCall: true, voiceLive: true, voiceEnding: false, onHold: false,
                               voiceStatus: "Listening", voiceLine: nil, voiceOpenedAt: Date().addingTimeInterval(-83),
                               connectedAt: Date().addingTimeInterval(-90), failure: nil)
    }

    static var failed: CallScreenState {
        CallScreenState.derive(hasSession: false, realCall: true, voiceLive: false, voiceEnding: false, onHold: false,
                               voiceStatus: nil, voiceLine: nil, voiceOpenedAt: nil, connectedAt: nil,
                               failure: CallCenter.notTakenLine)
    }

    static func screen(hasSession: Bool = true, real: Bool = true, live: Bool = false, ending: Bool = false, hold: Bool = false,
                       status: String? = nil, line: String? = nil, opened: Date? = nil, connected: Date? = nil,
                       failure: String? = nil) -> CallScreenState {
        CallScreenState.derive(hasSession: hasSession, realCall: real, voiceLive: live, voiceEnding: ending, onHold: hold,
                               voiceStatus: status, voiceLine: line, voiceOpenedAt: opened, connectedAt: connected, failure: failure)
    }

    static func run() async -> [CheckOutcome] {
        let now = Date()
        return await runChecks([
            ("screen.pretend-calling", {
                let state = screen(real: false)
                try expect(state.stage == .calling && state.headline == "Calling…", "\(state)")
                return "Calling… until it connects"
            }),
            ("screen.pretend-connected", {
                let state = screen(real: false, connected: now)
                try expect(state.stage == .live && state.openedAt == now, "\(state)")
                return "the timer runs from the connect"
            }),
            ("screen.real-waits-for-voice", {
                let state = screen(connected: now)
                try expect(state.stage == .calling && state.openedAt == nil, "a real call showed connected before its voice: \(state)")
                return "dialed is not connected"
            }),
            ("screen.connecting", {
                let state = screen(live: true, status: "Connecting", connected: now)
                try expect(state.stage == .connecting && state.headline == "Connecting" && state.openedAt == nil, "\(state)")
                return "Connecting while the desktop gets ready"
            }),
            ("screen.listening", {
                let state = screen(live: true, status: "Listening", opened: now, connected: now)
                try expect(state.stage == .live && state.status == "Listening" && state.openedAt == now, "\(state)")
                return "live, the timer from the open microphone"
            }),
            ("screen.on-hold", {
                let state = screen(live: true, hold: true, status: "On hold", opened: now)
                try expect(state.stage == .onHold && state.status == "On hold", "\(state)")
                return "On hold keeps the timer"
            }),
            ("screen.voice-failed", {
                let state = screen(live: true, ending: true, line: "Lost the connection to your desktop.")
                try expect(state.stage == .failed && state.headline == "Call failed" && state.line == "Lost the connection to your desktop.", "\(state)")
                return state.line ?? ""
            }),
            ("screen.failed-after-end", {
                let state = screen(hasSession: false, failure: CallCenter.notTakenLine)
                try expect(state.stage == .failed && state.line == CallCenter.notTakenLine, "\(state)")
                return "the failure stays on screen"
            }),
            ("screen.ended", {
                let state = screen(hasSession: false)
                try expect(state.stage == .ended && state.line == nil, "\(state)")
                return "a call that ended well just closes"
            }),
            ("ring.link-bot-paired", {
                let real = Bot(id: "bot_7", name: "Juniper", role: "", colorHex: Palette.botGold, status: .online)
                let known = CallCenter.linkBot("bot_7", paired: true) { $0 == "bot_7" ? real : nil }
                try expect(known == real, "got \(known.name)")
                let unknown = CallCenter.linkBot("bot_9", paired: true) { _ in nil }
                try expect(unknown.id == "bot_9" && unknown.name == "A bot" && !unknown.isKip, "an unknown bot became \(unknown.name)")
                return "the desktop's bot, never a sample one"
            }),
            ("ring.link-bot-sample", {
                try expect(CallCenter.linkBot("kip", paired: false) { _ in nil }.isKip, "not Kip")
                return "not paired, the sample bot"
            }),
            ("ring.same-id", {
                try expect(CallCenter.uuid(for: "abc") == CallCenter.uuid(for: "abc") && CallCenter.uuid(for: "abc") != CallCenter.uuid(for: "abd"),
                           "ids drift")
                try expect(CallSession.isRingID(String(repeating: "a1", count: 16)) && !CallSession.isRingID(String(repeating: "A1", count: 16)), "ring id test")
                return "one ring, one call id"
            }),
            ("call.pretend-flow", {
                let calls = CallCenter.shared
                let wasVisible = calls.screenVisible
                calls.screenVisible = true
                defer { calls.screenVisible = wasVisible }
                calls.startCall(with: SampleData.kip, present: false, chatID: "thread-1")
                guard let session = calls.session else { throw CheckFailed("no call") }
                try expect(session.chatID == "thread-1", "the call lost its conversation")
                if !CallCenter.usesCallKit {
                    try expect(session.connectedAt != nil && session.opened, "the pretend call never connected")
                    calls.toggleMute()
                    try expect(calls.muted, "mute did nothing")
                    calls.toggleMute()
                    let speaker = calls.speaker
                    calls.toggleSpeaker()
                    try expect(calls.speaker != speaker, "speaker did nothing")
                    calls.toggleSpeaker()
                }
                calls.endCall()
                try expect(await waitUntil { calls.session == nil }, "the call never ended")
                try expect(calls.failure == nil && !calls.muted, "an ended call left state behind")
                return "start, mute, speaker, end"
            }),
            ("call.failure-stays", {
                let calls = CallCenter.shared
                let wasVisible = calls.screenVisible
                calls.screenVisible = true
                defer { calls.screenVisible = wasVisible }
                calls.startCall(with: SampleData.kip, present: false)
                calls.endFromCall(failure: CallCenter.notTakenLine)
                try expect(calls.session == nil, "the failed call is still running")
                try expect(calls.failure == CallCenter.Failure(bot: SampleData.kip, chatID: nil, message: CallCenter.notTakenLine), "no failure kept")
                calls.startCall(with: SampleData.kip, present: false)
                try expect(calls.failure == nil, "calling again kept the old failure")
                calls.endCall()
                _ = await waitUntil { calls.session == nil }
                calls.endFromCall(failure: nil)
                calls.clearFailure()
                calls.showingCall = false
                return "failed, said why, cleared by Try again"
            }),
            ("call.ended-by-desktop", {
                let calls = CallCenter.shared
                calls.startCall(with: SampleData.kip, present: false)
                calls.endFromCall(failure: nil)
                try expect(calls.session == nil && calls.failure == nil && !calls.showingCall, "the end left something behind")
                return "the other side ending closes cleanly"
            }),
            // A call in a Chats session (no bot): its own kind of session, never mixed up with a bot's.
            ("call.chats-session", {
                let calls = CallCenter.shared
                let wasVisible = calls.screenVisible
                calls.screenVisible = true
                defer { calls.screenVisible = wasVisible }
                calls.startChatCall(sessionID: "check-session", present: false)
                try expect(calls.session != nil, "no call started")
                guard let first = calls.session else { return "" }
                try expect(first.chatCall && first.chatID == "check-session" && first.bot.id.isEmpty && first.bot.name == "Kairos",
                           "not a Chats call for that session")
                calls.startChatCall(sessionID: "check-session", present: false)
                try expect(calls.session?.uuid == first.uuid, "calling the same session again started a second call")
                calls.endFromCall(failure: CallCenter.notTakenLine)
                try expect(calls.failure?.chatCall == true && calls.failure?.chatID == "check-session", "the failure forgot it was a Chats call")
                calls.startCall(with: SampleData.kip, present: false)
                try expect(calls.session?.chatCall == false && calls.session?.bot.id == SampleData.kip.id && calls.failure == nil,
                           "a bot call after it was not a plain bot call")
                calls.endCall()
                _ = await waitUntil { calls.session == nil }
                calls.endFromCall(failure: nil)
                calls.clearFailure()
                calls.showingCall = false
                return "a Chats call is its own; a bot call after it is as before"
            }),
            // A group call in a room: named by its room, answered by its bots.
            ("call.room", {
                let bots = Array(SampleData.allBots.filter { !$0.isKip }.prefix(3))
                guard let room = CallRoom(id: "launch", name: "Launch room", members: bots, chosen: bots[1].id) else { throw CheckFailed("no room") }
                try expect(room.opener == bots[1].id && CallRoom(id: "launch", name: "", members: bots, chosen: "gone")?.opener == bots[0].id, "opened by the wrong bot")
                try expect(CallRoom(id: "launch", name: "", members: []) == nil, "a room with nobody to answer can be called")
                let calls = CallCenter.shared
                let wasVisible = calls.screenVisible
                calls.screenVisible = true
                defer { calls.screenVisible = wasVisible }
                calls.startRoomCall(room, present: false)
                guard let first = calls.session else { throw CheckFailed("no call started") }
                try expect(first.bot.name == "Launch room" && first.room == room && !first.chatCall, "\(first)")
                calls.startRoomCall(room, present: false)
                try expect(calls.session?.uuid == first.uuid, "calling the room again started a second call")
                calls.endFromCall(failure: CallCenter.notTakenLine)
                try expect(calls.failure?.room == room, "Try again would not call the room")
                calls.startCall(with: bots[0], present: false)
                try expect(calls.session?.room == nil && calls.session?.bot.id == bots[0].id, "a bot's call after it was not its own")
                calls.endCall()
                _ = await waitUntil { calls.session == nil }
                calls.clearFailure()
                calls.showingCall = false
                return room.hint
            }),
            // Live video: off until asked for, one picture a turn, and gone with the call.
            ("call.live-video", {
                let eye = MadeUpEye()
                UserDefaults().removePersistentDomain(forName: "call-share-check")
                guard let memory = UserDefaults(suiteName: "call-share-check") else { throw CheckFailed("no memory") }
                let share = CallShare(camera: eye, memory: memory)
                await share.begin()
                try expect(!share.isOn && !eye.running && !share.asking, "came on with a desktop that does not take it")
                await share.agree()
                try expect(!share.isOn && !eye.running && !memory.bool(forKey: CallShare.agreedKey), "agreed to with a desktop that does not take it")
                share.offered = true
                // The first time, what leaves the phone is said before the camera is on; Not now leaves it off, and it asks again.
                await share.begin()
                try expect(share.asking && !share.isOn && !eye.running && !eye.asked, "the camera came on before the notice")
                share.asking = false
                await share.begin()
                try expect(share.asking && !eye.running, "Not now was taken as a yes")
                eye.mayUse = false
                await share.agree()
                try expect(!share.isOn && share.note != nil, "a refused camera says nothing")
                eye.mayUse = true
                await share.begin()
                try expect(!share.asking, "asked twice")
                try expect(share.isOn && eye.running && share.note == nil, "did not come on")
                await share.flip()
                try expect(share.front && eye.front, "did not turn round")
                share.stop(tell: nil, client: nil)
                try expect(!share.isOn && !eye.running && !share.front, "still on after Stop")
                try expect(CallShare.fitted(CGSize(width: 720, height: 1280)) == CGSize(width: 720, height: 1280)
                           && CallShare.fitted(CGSize(width: 4000, height: 3000)) == CGSize(width: 1280, height: 960), "the wrong size")
                guard let jpeg = await eye.still(), let frame = CallShare.body(jpeg)["frame"] as? String else { throw CheckFailed("no picture") }
                try expect(frame.hasPrefix("data:image/jpeg;base64,") && frame.count < 2_400_000 && CallShare.body(jpeg)["source"] as? String == "camera", "\(frame.count)")
                return "asked for, one picture a turn, off with Stop"
            }),
            // Call B (the Chats call screen): what it shows in each state, and where a minimised Chats call goes.
            ("callB.states-and-places", {
                func shows(_ phase: CallSession.Phase, muted: Bool = false, captions: Bool = true) -> CallBState {
                    CallBState.derive(phase: phase, muted: muted, live: true, captions: captions, caption: "Spoke & Co can take it.",
                                      captionIsYou: false, chatActivity: "Using the browser · step 3")
                }
                try expect(shows(.listening).orb == .listening && shows(.speaking).orb == .speaking && shows(.thinking).orb == .working,
                           "the eyes do not follow the call")
                try expect(shows(.speaking, muted: true).orb == .muted && shows(.speaking, muted: true).caption == "Kairos can’t hear you. Type, or unmute.",
                           "muted does not win over speaking")
                try expect(shows(.speaking).caption != nil && shows(.speaking, captions: false).caption == nil, "captions off still shows a caption")
                try expect(shows(.thinking).working == "Using the browser · step 3", "working does not say what the chat is doing")
                let calls = CallCenter.shared
                let wasVisible = calls.screenVisible, wasOnScreen = calls.chatOnScreen
                defer { calls.screenVisible = wasVisible; calls.chatOnScreen = wasOnScreen }
                calls.screenVisible = true
                calls.startChatCall(sessionID: "check-b", present: false)
                calls.screenVisible = false; calls.showingCall = false
                calls.chatOnScreen = "check-b"
                try expect(calls.minimizedPlace == .ownChatBar, "in its own chat the call is not the call bar")
                calls.chatOnScreen = "another-chat"
                try expect(calls.minimizedPlace == .capsule, "elsewhere the call is not the capsule")
                calls.endCall()
                _ = await waitUntil { calls.session == nil }
                calls.startCall(with: SampleData.kip, present: false)
                calls.screenVisible = false; calls.showingCall = false
                try expect(calls.minimizedPlace == .topPill, "a bot call no longer uses its pill")
                calls.endCall()
                _ = await waitUntil { calls.session == nil }
                calls.endFromCall(failure: nil); calls.clearFailure(); calls.showingCall = false
                return "Call B's faces, captions and minimised places"
            }),
            // Review fixes: each would have failed before them.
            ("M-2 call.unseen-failure-does-not-block", {
                let calls = CallCenter.shared
                let wait = CallCenter.failureScreenWait
                CallCenter.failureScreenWait = .milliseconds(150)
                defer { CallCenter.failureScreenWait = wait }
                calls.screenVisible = false
                calls.startCall(with: SampleData.kip, present: false)
                calls.endFromCall(failure: CallCenter.notTakenLine)
                try expect(calls.showingCall && calls.failure != nil, "no screen was asked for the failure")
                // No screen could come up (another full-screen view was showing).
                try expect(await waitUntil { !calls.showingCall }, "the request for a screen was left behind")
                try expect(calls.failure == nil, "the old failure was kept")
                let dials = calls.callScreenAppeared(for: SampleData.kip.id)
                calls.screenVisible = false
                try expect(dials, "the call button showed an old failure instead of calling")
                return "a failure no screen showed is dropped; the next call button calls"
            }),
            ("M-2 call.failure-screen-says-why", {
                let calls = CallCenter.shared
                calls.screenVisible = false
                calls.startCall(with: SampleData.kip, present: false)
                calls.endFromCall(failure: CallCenter.notTakenLine)
                let dials = calls.callScreenAppeared(for: SampleData.kip.id)
                let kept = calls.failure?.message
                calls.clearFailure()
                calls.showingCall = false
                calls.screenVisible = false
                try expect(!dials && kept == CallCenter.notTakenLine, "the screen brought up to say why dialed again")
                return "the screen asked for the failure shows it, and does not dial"
            }),
            ("M-3 call.speaker-resets", {
                let calls = CallCenter.shared
                if calls.speaker { calls.toggleSpeaker() }
                try expect(!calls.speaker, "could not set the earpiece")
                calls.startCall(with: SampleData.kip, present: false)
                let started = calls.speaker
                calls.endCall()
                _ = await waitUntil { calls.session == nil }
                try expect(started == CallCenter.speakerAtStart, "the next call started on the last call's route")
                return "every call starts on the speaker"
            }),
        ])
    }
}
#endif
