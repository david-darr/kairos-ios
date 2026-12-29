import SwiftUI

// A call is a state of Kip's page (spec.md): the globe listens and speaks, the words are the call's, and its keys stand above the prompt
// bar. With a sheet open, or on another section, the call is a strip under the header. The call itself is `CallCenter`'s, as on
// every other screen; a call that fails still brings up the call screen, which says why.

/// The call of this page's bot, as the page shows it.
@MainActor
struct KipCall {
    let bot: Bot
    private var calls: CallCenter { .shared }
    private var voice: CallSession { .shared }

    init(bot: Bot) { self.bot = bot }

    var session: CallCenter.Session? {
        guard let session = calls.session, session.bot.id == bot.id, session.room == nil, !session.chatCall else { return nil }
        return session
    }
    var isOn: Bool { session != nil }
    var isLive: Bool { voice.isLive(session?.uuid) }
    /// An approval of this call, answered on its own panel with buttons or by voice.
    var approver: CallApprover? { isOn && voice.approver.request != nil ? voice.approver : nil }

    private var openedAt: Date? { isLive ? voice.openedAt : CallAudioBridge.hasVoice() ? nil : session?.connectedAt }

    func words(captions: Bool, now: Date = Date()) -> KipSaying {
        guard let openedAt else { return KipSaying(line: isLive ? "Connecting" : "Calling", words: "", mood: .listening) }
        let phase: Phase = calls.muted ? .muted : !isLive ? .listens : voice.phase == .paused ? .held : voice.phase == .thinking ? .works
            : voice.phase == .speaking || voice.phase == .opening ? .speaks : .listens
        return Self.words(phase, clock: CallScreen.timer(now, since: openedAt), caption: captions ? voice.caption : nil, isYou: voice.captionIsYou, notice: voice.line,
                          work: voice.work)
    }

    enum Phase { case listens, speaks, works, muted, held }

    nonisolated static func words(_ phase: Phase, clock: String, caption: String?, isYou: Bool, notice: String? = nil, work: CallWork = CallWork()) -> KipSaying {
        // The caption already comes in parts that fit here (CallCaption).
        let said = notice ?? caption ?? ""
        let busy = work.isRunning && notice == nil && (caption == nil || !isYou)
        return switch phase {
        case .muted: KipSaying(line: "You are muted · \(clock)", words: notice ?? "Unmute, and I hear you again.", mood: .muted)
        case .held: KipSaying(line: "On hold · \(clock)", words: said, mood: .muted)
        case .works where busy, .listens where busy:
            KipSaying(line: "Working · \(clock)", words: work.title ?? "One moment.", mood: phase == .works ? .working : .listening)
        case .works: KipSaying(line: "Thinking · \(clock)", words: said.isEmpty ? "One moment." : said, mood: .working)
        case .speaks: KipSaying(line: "Call · \(clock)", words: said, mood: .speaking)
        case .listens: KipSaying(line: "Call · \(clock)", words: said.isEmpty ? "I am listening." : said, mood: isYou && caption != nil ? .you : .listening)
        }
    }
}

/// Speaker, Mute, Captions and a wide End call.
struct KipCallKeys: View {
    @AppStorage(CallBPrefs.captionsKey) private var captions = true
    private var calls = CallCenter.shared

    init() {}

    var body: some View {
        HStack(spacing: 10) {
            key(calls.speaker ? "speaker.wave.2" : "speaker.slash", "Speaker", on: calls.speaker) { calls.toggleSpeaker() }
            key(calls.muted ? "mic.slash" : "mic", calls.muted ? "Unmute" : "Mute", on: calls.muted) { calls.toggleMute() }
            key("captions.bubble", "Captions", on: captions) { captions.toggle() }
            Button { Haptics.thud(); calls.endCall() } label: {
                Text("End call").font(KFont.ui(16, .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Palette.hangUp, in: Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.97))
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func key(_ symbol: String, _ name: String, on: Bool, _ press: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); withAnimation(Motion.snappy) { press() } } label: {
            Image(systemName: symbol).font(.system(size: 18)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(on ? Palette.ground : Palette.ink)
                .frame(width: 52, height: 52)
                .background { if on { Circle().fill(Palette.ink) } }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .kGlass(Circle(), interactive: true)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
