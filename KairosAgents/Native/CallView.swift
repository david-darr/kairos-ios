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

    /// - Parameters:
    ///   - hasSession: a call with this bot is running on the phone.
    ///   - realCall: the call gets a real voice (a desktop is paired); false is the pretend call on sample data.
    ///   - voiceLive: the voice has started for this call.
    static func derive(hasSession: Bool, realCall: Bool, voiceLive: Bool, voiceEnding: Bool, onHold: Bool,
                       voiceStatus: String?, voiceLine: String?, voiceOpenedAt: Date?, connectedAt: Date?,
                       failure: String?) -> CallScreenState {
        guard hasSession else {
            if let failure { return CallScreenState(stage: .failed, headline: "Call failed", line: failure) }
            return CallScreenState(stage: .ended, headline: "Call ended")
        }
        if voiceLive {
            if voiceEnding {
                return CallScreenState(stage: .failed, headline: "Call failed", line: voiceLine ?? "The call could not go on.")
            }
            if let voiceOpenedAt {
                return CallScreenState(stage: onHold ? .onHold : .live, openedAt: voiceOpenedAt, headline: "", status: voiceStatus, line: voiceLine)
            }
            return CallScreenState(stage: .connecting, headline: voiceStatus ?? "Connecting", line: voiceLine)
        }
        // A real call is never shown as connected before its voice is: the desktop has not taken it yet.
        if !realCall, let connectedAt { return CallScreenState(stage: .live, openedAt: connectedAt, headline: "") }
        return CallScreenState(stage: .calling, headline: "Calling…")
    }
}

/// The call screen: a night ground in every look, the bot's face, three round keys.
/// The call itself lives in `CallCenter` (CallKit), so minimizing keeps it running under the pill.
struct CallView: View {
    let bot: Bot
    /// The bot's conversation this call was started from, so the call and its summary belong to it.
    var chatID: String?
    @Environment(\.dismiss) private var dismiss
    private var calls = CallCenter.shared
    private var voice = CallSession.shared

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
            voiceStatus: live ? voice.status(botName: shown.name, muted: calls.muted) : nil,
            voiceLine: live ? voice.line : nil, voiceOpenedAt: live ? voice.openedAt : nil,
            connectedAt: session?.connectedAt, failure: failure?.message)
    }

    /// The desktop may name the bot after a ring is answered: its own name and face.
    private var shown: Bot { session?.bot ?? failure?.bot ?? bot }

    var body: some View {
        CallScreen(
            bot: shown, state: state, muted: calls.muted, speaker: calls.speaker,
            level: live && !calls.muted ? voice.level : nil,
            minimize: minimize,
            toggleSpeaker: { calls.toggleSpeaker() },
            toggleMute: { calls.toggleMute() },
            hangUp: {
                calls.endCall()
                dismiss()
            },
            tryAgain: {
                let again = failure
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
                if calls.callScreenAppeared(for: bot.id) { calls.startCall(with: bot, present: false, chatID: chatID) }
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
    let state: CallScreenState
    let muted: Bool
    let speaker: Bool
    /// The real level (the microphone, or the bot while it speaks), 0 to 1, in a live call. nil keeps the bars still.
    let level: Double?
    let minimize: () -> Void
    let toggleSpeaker: () -> Void
    let toggleMute: () -> Void
    let hangUp: () -> Void
    let tryAgain: () -> Void
    let close: () -> Void

    private var failed: Bool { state.stage == .failed }

    /// The bars follow the real level in a live call.
    private var barScale: CGFloat {
        guard let level, state.stage == .live else { return 1 }
        return 0.45 + CGFloat(min(1, level)) * 1.1
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("KAIROS CALL").font(KFont.label).tracking(2.2)
                HStack {
                    if !failed {
                        Button(action: minimize) {
                            Image(systemName: "chevron.down").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Minimize the call")
                    }
                    Spacer()
                }
                .frame(height: 44)
            }
            .foregroundStyle(Palette.cream.opacity(0.8))
            .padding(.horizontal, 12)

            Spacer()

            ZStack {
                Circle().fill(Color(hex: 0x1F3A40))
                Circle().strokeBorder(Palette.cream.opacity(0.22), lineWidth: 3)
                BotFace(bot: bot, size: 156, blinks: !failed, stage: Color(hex: 0x1F3A40))
            }
            .frame(width: 196, height: 196)
            .saturation(failed ? 0.35 : 1)
            .opacity(failed ? 0.75 : 1)
            .shadow(color: .black.opacity(0.5), radius: 30, y: 18)

            Text(bot.name).font(KFont.display(44)).foregroundStyle(Palette.cream).padding(.top, 22)
            if !failed {
                LevelBars(color: Palette.cream.opacity(0.75), active: !muted && state.stage != .onHold)
                    .scaleEffect(x: 1, y: barScale)
                    .animation(Motion.snappy, value: barScale)
                    .padding(.top, 6)
            }
            Group {
                if let opened = state.openedAt {
                    TimelineView(.periodic(from: opened, by: 1)) { context in
                        Text(muted ? "Muted · " + CallScreen.timer(context.date, since: opened) : CallScreen.timer(context.date, since: opened))
                    }
                } else {
                    Label {
                        Text(state.headline)
                    } icon: {
                        if failed { Image(systemName: "phone.down.circle.fill").foregroundStyle(Palette.danger) }
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            .font(KFont.ui(failed ? 18 : 16, failed ? .semibold : .regular).monospacedDigit())
            .foregroundStyle(Palette.cream.opacity(failed ? 0.95 : 0.7))
            .padding(.top, 10)
            .contentTransition(.opacity)
            .animation(Motion.gentle, value: state.headline)

            VStack(spacing: 6) {
                if state.openedAt != nil, let status = state.status {
                    Text(status)
                        .font(KFont.ui(14, relativeTo: .subheadline))
                        .foregroundStyle(Palette.cream.opacity(0.6))
                        .contentTransition(.opacity)
                        .animation(Motion.gentle, value: status)
                }
                if let line = state.line {
                    Text(line)
                        .font(KFont.ui(failed ? 15.5 : 14, .medium, relativeTo: .subheadline))
                        .foregroundStyle(Palette.cream.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 32)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .padding(.top, 6)

            Spacer()
            Spacer()

            if failed {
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
                            .foregroundStyle(Palette.cream.opacity(0.75))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            } else {
                HStack(spacing: 34) {
                    callKey("speaker.wave.2.fill", "Speaker", on: speaker, action: toggleSpeaker)
                    callKey(muted ? "mic.slash.fill" : "mic.fill", muted ? "Unmute" : "Mute", on: muted, action: toggleMute)
                    VStack(spacing: 8) {
                        Button {
                            Haptics.thud()
                            hangUp()
                        } label: {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 72, height: 72)
                                .background(Palette.hangUp, in: Circle())
                        }
                        .buttonStyle(PressStyle(scale: 0.9))
                        Text("End").font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.cream.opacity(0.7))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("End call")
                }
                .padding(.bottom, 34)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [Palette.callTop, Palette.callBottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
        .animation(Motion.snappy, value: state.stage)
    }

    private func callKey(_ symbol: String, _ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Button {
                Haptics.tap()
                withAnimation(Motion.snappy) { action() }
            } label: {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(on ? Color(hex: 0x2B2119) : Palette.cream)
                    .frame(width: 72, height: 72)
                    .background(on ? Palette.cream : Color(hex: 0x3E322A), in: Circle())
            }
            .buttonStyle(PressStyle(scale: 0.9))
            Text(title).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.cream.opacity(0.7))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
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
