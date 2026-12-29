import SwiftUI

/// What the call screen shows, worked out from the call, its voice and the last failure. Kept apart from the
/// screen so each state can be checked and pictured on its own.
nonisolated struct CallScreenState: Equatable, Sendable {
    nonisolated enum Stage: Equatable, Sendable {
        /// Dialing, or a ring answered and on its way to the desktop.
        case calling
        /// The desktop has the call; the voice is getting ready (models loading, microphone opening).
        case connecting
        case live
        case onHold
        /// It could not connect or could not go on: `line` says why, with Try again and Close.
        case failed
        /// It ended; the screen is about to close.
        case ended
    }

    var stage: Stage
    /// The timer runs from here. nil shows `headline` instead.
    var openedAt: Date?
    var headline: String
    /// What the voice is doing ("Listening", "Kip is speaking").
    var status: String?
    /// One plain sentence: a notice about the call, or why it failed.
    var line: String?
    /// The model the call talks on, while the desktop wants it said ("Opus 5.6 · default").
    var model: String?

    /// - Parameters:
    ///   - hasSession: a call with this bot is running on the phone.
    ///   - realCall: the call gets a real voice (a desktop is paired); false is the pretend call on sample data.
    ///   - voiceLive: the voice has started for this call.
    static func derive(hasSession: Bool, realCall: Bool, voiceLive: Bool, voiceEnding: Bool, onHold: Bool,
                       voiceStatus: String?, voiceLine: String?, voiceOpenedAt: Date?, connectedAt: Date?,
                       failure: String?, model: String? = nil) -> CallScreenState {
        guard hasSession else {
            if let failure { return CallScreenState(stage: .failed, headline: "Call failed", line: failure) }
            return CallScreenState(stage: .ended, headline: "Call ended")
        }
        if voiceLive {
            if voiceEnding {
                return CallScreenState(stage: .failed, headline: "Call failed", line: voiceLine ?? "The call could not go on.")
            }
            if let voiceOpenedAt {
                return CallScreenState(stage: onHold ? .onHold : .live, openedAt: voiceOpenedAt, headline: "", status: voiceStatus, line: voiceLine, model: model)
            }
            return CallScreenState(stage: .connecting, headline: voiceStatus ?? "Connecting", line: voiceLine, model: model)
        }
        // A real call is never shown as connected before its voice is: the desktop has not taken it yet.
        if !realCall, let connectedAt { return CallScreenState(stage: .live, openedAt: connectedAt, headline: "") }
        return CallScreenState(stage: .calling, headline: "Calling…")
    }
}

/// A bot's or Kip's call (boards B-Call and K-Call): the sky orb of a chat's call with the bot standing in it.
/// The call itself lives in `CallCenter` (CallKit), so minimizing keeps it running under the pill.
struct CallView: View {
    let bot: Bot
    /// The bot's conversation this call was started from, so the call and its summary belong to it.
    var chatID: String?
    @Environment(\.dismiss) private var dismiss
    private var calls = CallCenter.shared
    private var voice = CallSession.shared

    @AppStorage(CallBPrefs.captionsKey) private var captions = true

    /// Typed words go into the call only while its voice is there.
    private var typeIn: ((String) async -> Bool)? {
        guard live else { return nil }
        return { text in await CallSession.shared.type(text) }
    }

    private var orb: CallOrbState {
        if calls.muted { return .muted }
        guard live else { return .listening }
        switch voice.phase {
        case .speaking, .opening: return .speaking
        case .thinking: return .working
        default: return .listening
        }
    }

    init(bot: Bot, chatID: String? = nil) {
        self.bot = bot
        self.chatID = chatID
    }

    private var session: CallCenter.Session? {
        calls.session?.bot.id == bot.id ? calls.session : nil
    }

    /// This bot's call failed and no other call has started since.
    private var failure: CallCenter.Failure? {
        guard calls.session == nil, let failure = calls.failure, failure.bot.id == bot.id else { return nil }
        return failure
    }

    /// Paired, the call has a real voice; its timer starts when the microphone is really listening.
    private var live: Bool { voice.isLive(session?.uuid) }

    private var state: CallScreenState {
        CallScreenState.derive(
            hasSession: session != nil, realCall: CallAudioBridge.hasVoice(), voiceLive: live,
            voiceEnding: live && voice.phase == .ending, onHold: live && voice.phase == .paused,
            voiceStatus: live ? voice.status(botName: voice.speaking?.name ?? shown.name, muted: calls.muted) : nil,
            voiceLine: live ? voice.line : nil, voiceOpenedAt: live ? voice.openedAt : nil,
            connectedAt: session?.connectedAt, failure: failure?.message, model: live ? voice.modelWords : nil)
    }

    private var room: CallRoom? { session?.room ?? failure?.room }

    /// The desktop may name the bot after a ring is answered: its own name and face.
    private var shown: Bot { session?.bot ?? failure?.bot ?? bot }

    var body: some View {
        CallScreen(
            bot: shown, face: live ? voice.speaking : nil, hint: live ? room?.hint : nil, state: state, muted: calls.muted, speaker: calls.speaker,
            level: live && !calls.muted ? voice.level : nil,
            orb: orb, caption: live && captions ? voice.caption : nil, captionIsYou: voice.captionIsYou,
            type: typeIn,
            approver: voice.approver,
            answer: { request, choice, failed in CallSession.answer(request, choice, session: calls.session, failed: failed) },
            minimize: minimize,
            toggleSpeaker: { calls.toggleSpeaker() },
            toggleMute: { calls.toggleMute() },
            hangUp: {
                calls.endCall()
                dismiss()
            },
            tryAgain: {
                let again = failure
                if let room = again?.room { return calls.startRoomCall(room, present: false) }
                calls.startCall(with: again?.bot ?? bot, present: false, chatID: again?.chatID ?? chatID)
            },
            close: {
                calls.clearFailure()
                calls.showingCall = false
                dismiss()
            })
            .onAppear {
                // The screen brought up for a failure says why and never dials by itself. Any other call screen
                // dials, even with an old failure for this bot that no screen showed.
                // A room's call was already begun when its screen comes up (startRoomCall).
                if calls.callScreenAppeared(for: bot.id), calls.session?.room == nil { calls.startCall(with: bot, present: false, chatID: chatID) }
            }
            .onDisappear { calls.screenVisible = false }
            .onChange(of: calls.session == nil) {
                // The call ended elsewhere (the Lock Screen, the island, the desktop): close the screen. A call that
                // failed stays, saying why.
                if calls.session == nil, failure == nil { dismiss() }
            }
    }

    private func minimize() {
        Haptics.tap()
        calls.showingCall = false
        dismiss()
    }
}

/// The call screen as drawn, for any state. `CallView` feeds it the real call; debug pictures feed it one state.
struct CallScreen: View {
    let bot: Bot
    /// In a room's call: the bot answering, whose face stands in the sky. nil shows `bot`'s.
    var face: Bot? = nil
    /// A quiet line while nobody has said anything yet (a room: who is here).
    var hint: String? = nil
    let state: CallScreenState
    let muted: Bool
    let speaker: Bool
    /// The real level (the microphone, or the bot while it speaks), 0 to 1, in a live call. nil keeps the glow still.
    let level: Double?
    var orb: CallOrbState = .listening
    /// The words being said, when private captions are on.
    var caption: String? = nil
    var captionIsYou = false
    /// Sends typed words into the call. nil hides the box: there is no live voice to send them to.
    var type: ((String) async -> Bool)? = nil
    /// An approval waiting in the bot's conversation, answered here with its buttons or by voice.
    var approver: CallApprover? = nil
    var answer: (PendingRequest, PendingRequest.Choice, @escaping (String) -> Void) -> Void = { _, _, _ in }
    let minimize: () -> Void
    let toggleSpeaker: () -> Void
    let toggleMute: () -> Void
    let hangUp: () -> Void
    let tryAgain: () -> Void
    let close: () -> Void
    @AppStorage(CallBPrefs.captionSizeKey) private var captionSize = "medium"
    @State private var typed = ""
    @State private var showSettings = false

    private var failed: Bool { state.stage == .failed }
    /// An approval's card is on screen: the orb and the captions make room for it.
    private var approving: Bool { !failed && approver?.request != nil }

    var body: some View {
        VStack(spacing: 0) {
            top
            middle
            if !failed, let approver { CallApprovalPanel(approver: approver, answer: answer) }
            if failed { failedButtons } else { keys }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kScreen(glowAt: UnitPoint(x: 0.8, y: -0.05))
        .sheet(isPresented: $showSettings) { CallBSettingsSheet().presentationDetents([.medium]) }
        .animation(Motion.snappy, value: state.stage)
    }

    // Back · the bot's name in the serif with the call's time · Speaker · Call settings.
    private var top: some View {
        ZStack {
            // In the middle; a long name takes the free room beside Back instead of being cut.
            ViewThatFits(in: .horizontal) {
                name.padding(.horizontal, 106)
                name.minimumScaleFactor(0.8).padding(.leading, failed ? 0 : 54).padding(.trailing, failed ? 0 : 106).frame(maxWidth: .infinity)
            }
            HStack(spacing: 8) {
                if !failed { GlassIconButton(symbol: "chevron.left", label: "Minimize the call. It keeps going.", action: minimize) }
                Spacer()
                if !failed {
                    GlassIconButton(symbol: speaker ? "speaker.wave.2.fill" : "speaker.slash", label: "Speaker") {
                        Haptics.tap()
                        withAnimation(Motion.snappy) { toggleSpeaker() }
                    }
                    .accessibilityAddTraits(speaker ? .isSelected : [])
                    GlassIconButton(symbol: "slider.horizontal.3", label: "Call settings") { showSettings = true }
                }
            }
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var name: some View {
        HStack(spacing: 10) {
            Text(bot.name).font(KFont.display(19)).foregroundStyle(Palette.ink).lineLimit(1)
            if let opened = state.openedAt {
                TimelineView(.periodic(from: opened, by: 1)) { context in
                    Text(CallScreen.timer(context.date, since: opened)).font(KFont.display(15).monospacedDigit()).foregroundStyle(Palette.inkFaint)
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 17)
        .frame(height: 44)
        .kGlass(Capsule())
    }

    /// "SPEAKING", or where the call stands before its voice is there.
    private var word: String {
        if failed { return "CALL FAILED" }
        if muted, state.openedAt != nil { return CallOrbState.muted.word }
        switch state.stage {
        case .live: return state.status == nil ? "ON A CALL" : orb.word
        case .onHold: return "ON HOLD"
        default: return state.headline.replacingOccurrences(of: "…", with: "").uppercased()
        }
    }

    /// Why it failed or a notice about the call goes before the words being said.
    private var line: (text: String, quiet: Bool)? {
        if let line = state.line { return (line, false) }
        if muted, state.openedAt != nil { return ("\(bot.name) can’t hear you. Type, or unmute.", true) }
        return caption.map { ($0, captionIsYou) } ?? hint.map { ($0, true) }
    }

    private var middle: some View {
        VStack(spacing: approving ? 14 : 44) {
            CallOrb(state: failed || muted && state.openedAt != nil ? .muted : orb, level: level ?? 0, size: approving ? CallOrb.beside : 220, bot: face ?? bot)
            VStack(spacing: 8) {
                Text(word)
                    .font(KFont.ui(12, .medium, relativeTo: .caption))
                    .tracking(1.9)
                    .foregroundStyle(failed ? Palette.danger : Palette.inkFaint)
                    .contentTransition(.opacity)
                    .animation(Motion.gentle, value: word)
                if let model = state.model {
                    Text(model)
                        .font(KFont.ui(12, relativeTo: .caption))
                        .foregroundStyle(Palette.inkFaint)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityLabel("Model: \(model)")
                }
                if let line {
                    Text(line.text)
                        .font(KFont.ui(caption == nil || line.quiet ? 16 : CallBPrefs.captionPoints(captionSize)))
                        .foregroundStyle(line.quiet ? Palette.inkFaint : Palette.ink)
                        .multilineTextAlignment(.center)
                        .lineLimit(approving ? 2 : 5)
                        .minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .frame(minHeight: approving ? 0 : 70, alignment: .top)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, approving ? 12 : 0)
        .frame(maxWidth: .infinity, maxHeight: approving ? nil : .infinity)
        .animation(Motion.gentle, value: approving)
    }

    // "Type to Scout", Mute, End.
    private var keys: some View {
        HStack(spacing: 10) {
            if type != nil {
                HStack(spacing: 8) {
                    TextField("Type to \(bot.name)", text: $typed)
                        .font(KFont.ui(16.5))
                        .foregroundStyle(Palette.ink)
                        .submitLabel(.send)
                        .onSubmit(sendTyped)
                    if !typed.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button(action: sendTyped) {
                            Image(systemName: "arrow.up").font(.system(size: 15, weight: .semibold)).foregroundStyle(ChatsAccent.ink)
                                .frame(width: 34, height: 34).background(ChatsAccent.fill, in: Circle())
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Send into the call")
                    }
                }
                .padding(.leading, 20)
                .padding(.trailing, 6)
                .frame(height: 56)
                .kGlass(Capsule(), interactive: true)
            } else {
                Spacer()
            }
            Button {
                Haptics.tap()
                withAnimation(Motion.snappy) { toggleMute() }
            } label: {
                Image(systemName: muted ? "mic.slash" : "mic")
                    .font(.system(size: 19, weight: .regular))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(muted ? Palette.night : Palette.ink)
                    .frame(width: 56, height: 56)
                    .background { if muted { Circle().fill(Palette.cream) } }
                    .contentShape(Circle())
            }
            .buttonStyle(PressStyle(scale: 0.92))
            .kGlass(Circle(), interactive: true)
            .accessibilityLabel(muted ? "Unmute" : "Mute")
            Button {
                Haptics.thud()
                hangUp()
            } label: {
                Image(systemName: "xmark").font(.system(size: 19, weight: .semibold)).foregroundStyle(ChatsAccent.ink)
                    .frame(width: 56, height: 56)
                    .background(ChatsAccent.fill, in: Circle())
            }
            .buttonStyle(PressStyle(scale: 0.92))
            .accessibilityLabel("End call")
            if type == nil { Spacer() }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var failedButtons: some View {
        VStack(spacing: 6) {
            GoldButton(title: "Try again") {
                Haptics.tap()
                tryAgain()
            }
            Button {
                Haptics.tap()
                close()
            } label: {
                Text("Close")
                    .font(KFont.ui(16, .medium))
                    .foregroundStyle(Palette.inkDim)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
    }

    private func sendTyped() {
        let text = typed
        guard let type, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        typed = ""
        Haptics.tap()
        Task { if await !type(text) { typed = text } }
    }

    static func timer(_ now: Date, since start: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// The minimized call: a glass pill at the top with the bot's face, the timer, mute and hang up.
struct CallPill: View {
    let session: CallCenter.Session
    let open: () -> Void
    private var calls = CallCenter.shared
    private var voice = CallSession.shared

    init(session: CallCenter.Session, open: @escaping () -> Void) {
        self.session = session
        self.open = open
    }

    /// The same clock as the call screen: a real call counts from when its voice opened.
    private var openedAt: Date? {
        if voice.isLive(session.uuid) { return voice.openedAt }
        return CallAudioBridge.hasVoice() ? nil : session.connectedAt
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    BotFace(bot: session.bot, size: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.bot.name).font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink)
                        Group {
                            if let openedAt {
                                Text(openedAt, style: .timer)
                            } else {
                                Text(voice.isLive(session.uuid) ? "Connecting" : "Calling…")
                            }
                        }
                        .font(KFont.ui(12.5).monospacedDigit())
                        .foregroundStyle(Palette.success)
                    }
                    LevelBars(color: Palette.success, active: !calls.muted).scaleEffect(0.8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Back to the call with \(session.bot.name)")

            Button {
                Haptics.tap()
                calls.toggleMute()
            } label: {
                Image(systemName: calls.muted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(calls.muted ? Palette.night : Palette.ink)
                    .frame(width: 36, height: 36)
                    .background(calls.muted ? Palette.cream : Palette.ink.opacity(0.12), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.9))
            .accessibilityLabel(calls.muted ? "Unmute" : "Mute")

            Button {
                Haptics.thud()
                calls.endCall()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Palette.hangUp, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.9))
            .accessibilityLabel("End call")
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .frame(height: 50)
        .kGlass(Capsule(), interactive: true)
    }
}
