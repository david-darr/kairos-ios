import AVFoundation
import SwiftUI
import UIKit

// The rest of Chats (spec section 3, "The rest of Chats", boards C-*).

// MARK: - Working

/// How live work shows in a reply. David likes today's row; the card and the bar are for comparison and he has not
/// picked one (2026-12-19). The card is built; `.bar` falls back to today's row until it is chosen and built.
nonisolated enum ChatWorkStyle: String, Sendable {
    case today, card, bar

    /// Debug and review: `defaults write ... chats.workStyle card`. Today's row is the default.
    static var current: ChatWorkStyle {
        ChatWorkStyle(rawValue: UserDefaults.standard.string(forKey: "chats.workStyle") ?? "") ?? .today
    }
}

/// Work-card: a card at the top of the reply: "Working", "Step 5 · 0:42", the three newest steps (done ✓, the running
/// one with a spinner), then "All 5 steps" to open today's full list.
/// Step times are not in the transcript (StepLine has none), so the gold times on the board are not drawn; the clock
/// counts from when this card first appeared on this phone.
struct ChatWorkCard: View {
    let steps: [StepLine]
    let running: Bool
    let notes: String
    @State private var started = Date()
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(running ? "Working" : "Worked")
                    .font(KFont.ui(15.5, .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                HStack(spacing: 4) {
                    Text("Step \(steps.count)")
                    if running {
                        Text("·")
                        // From the first step's own start when the desktop gives step times.
                        Text(steps.first?.started ?? started, style: .timer).monospacedDigit()
                    } else if let total = ChatWorkCard.total(steps) {
                        Text("·")
                        Text(ChatWorkCard.clock(total)).monospacedDigit()
                    }
                }
                .font(KFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Palette.inkDim)
            }
            ForEach(steps.suffix(3)) { step in
                HStack(spacing: 10) {
                    Group {
                        if step.failed {
                            Image(systemName: "xmark").foregroundStyle(Palette.danger)
                        } else if step.done {
                            Image(systemName: "checkmark").foregroundStyle(Palette.success)
                        } else {
                            ProgressView().controlSize(.mini).tint(Palette.gold)
                        }
                    }
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 16)
                    Text(step.plainLabel(running: !step.done))
                        .font(KFont.ui(14.5, relativeTo: .subheadline))
                        .foregroundStyle(step.done ? Palette.inkDim : Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    // Step times (gold): a finished step's length; the running one counts up.
                    if let begun = step.started {
                        Group {
                            if step.done, let length = step.duration() {
                                Text(ChatWorkCard.clock(length))
                            } else if !step.done {
                                Text(begun, style: .timer)
                            }
                        }
                        .font(KFont.ui(12.5, .medium, relativeTo: .caption))
                        .foregroundStyle(Palette.goldText)
                        .monospacedDigit()
                    }
                }
            }
            if steps.count > 3 {
                Button { withAnimation(Motion.snappy) { showAll.toggle() } } label: {
                    Text(showAll ? "Fewer steps" : "All \(steps.count) steps")
                        .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                        .foregroundStyle(Palette.goldText)
                        .frame(minHeight: 32)
                }
                .buttonStyle(PressStyle())
            }
            if showAll {
                WorkStrip(steps: steps, notes: notes, running: running)
            }
        }
        .padding(14)
        .kCard(radius: Radius.card)
    }

    /// From the first step's start to the last step's end, when the desktop gives step times.
    static func total(_ steps: [StepLine]) -> TimeInterval? {
        guard let first = steps.compactMap(\.started).min(), let last = steps.compactMap(\.ended).max() else { return nil }
        return max(0, last.timeIntervalSince(first))
    }

    /// "0:42", "12:05", "1:02:10".
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded())
        let hours = whole / 3600, minutes = (whole % 3600) / 60, secs = whole % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }
}

// MARK: - Jump to latest

/// Jump to latest (as on the desktop, in iOS glass): a 44 pt glass circle with ↓, 12 pt above the prompt bar.
/// - Streaming: three gold dots while a reply arrives (faint while it works and nothing has arrived).
/// - New: "↓ 2 new" with a gold edge, landing on the first new reply.
/// - Holding it opens "While you read": the three newest steps, then Jump to latest. Letting go closes it; the place
///   never moves.
struct JumpToLatest: View {
    /// The place from the bottom (in points) after which it shows.
    static let showsAfter: CGFloat = 160

    let streaming: Bool
    let arrived: Bool
    let newCount: Int
    let steps: [StepLine]
    let jump: () -> Void
    @State private var peeking = false
    @State private var pressed = false
    /// This touch opened the peek, so letting go is not a tap.
    @State private var held = false

    var body: some View {
        VStack(spacing: 8) {
            if peeking { peek.transition(.scale(scale: 0.9, anchor: .bottom).combined(with: .opacity)) }
            // Not a Button: a press-and-hold beside a Button's own tap swallowed the tap, so nothing happened. Here one
            // touch is either a tap or a hold.
            Group {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down").font(.system(size: 15, weight: .semibold))
                    if newCount > 0 {
                        Text("\(newCount) new").font(KFont.ui(14.5, .semibold, relativeTo: .subheadline))
                    } else if streaming {
                        StreamingDots(bright: arrived)
                    }
                }
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, newCount > 0 || streaming ? 16 : 0)
                .frame(minWidth: 44, minHeight: 44)
                .kGlass(Capsule(), interactive: true)
                .overlay { if newCount > 0 { Capsule().strokeBorder(Palette.gold, lineWidth: 1.2) } }
            }
            .contentShape(Capsule())
            .scaleEffect(pressed ? 0.92 : 1)
            .opacity(pressed ? 0.85 : 1)
            .animation(Motion.snappy, value: pressed)
            .hoverEffect(.highlight)
            .onTapGesture { if !held { go() } }
            .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 30, perform: hold) { down in
                pressed = down
                if down { held = false }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(newCount == 0 ? "Jump to latest" : newCount == 1 ? "Jump to 1 new reply" : "Jump to \(newCount) new replies")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { go() }
            .onDisappear { peeking = false }
        }
        .animation(Motion.snappy, value: newCount)
    }

    private func go() {
        Haptics.tap()
        jump()
    }

    private func hold() {
        held = true
        // Nothing to peek at (no steps): a slow tap is still a tap.
        guard !steps.isEmpty else { go(); return }
        Haptics.select()
        withAnimation(Motion.snappy) { peeking = true }
    }

    private var peek: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("While you read").font(KFont.label).tracking(1.2).foregroundStyle(Palette.inkFaint)
            ForEach(steps.suffix(3)) { step in
                HStack(spacing: 8) {
                    Image(systemName: step.done ? "checkmark" : "circle.dotted")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(step.done ? Palette.success : Palette.goldText)
                    Text(step.text).font(KFont.ui(14)).foregroundStyle(Palette.ink).lineLimit(1)
                }
            }
            Button("Jump to latest") {
                withAnimation(Motion.snappy) { peeking = false }
                jump()
            }
            .font(KFont.ui(14.5, .semibold))
            .foregroundStyle(Palette.goldText)
            .frame(minHeight: 36)
        }
        .padding(14)
        .frame(width: 260, alignment: .leading)
        .kGlass(RoundedRectangle(cornerRadius: 20, style: .continuous), tint: Palette.glassTintStrong)
        .onTapGesture { withAnimation(Motion.snappy) { peeking = false } }
    }
}

/// Three gold dots that breathe while a reply arrives. Animated only while shown (it leaves with the jump button).
struct StreamingDots: View {
    let bright: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.4)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / 0.4) % 3
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Palette.gold.opacity(bright ? (index == step ? 1 : 0.45) : 0.3))
                        .frame(width: 5, height: 5)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Failed

/// Failed: the text so far stays; under it a card: "The reply stopped" with the reason, Retry (accent) and Try another
/// model.
struct FailedCard: View {
    let reason: String
    let canRetry: Bool
    let retry: () -> Void
    let otherModel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The reply stopped").font(KFont.ui(16, .semibold)).foregroundStyle(Palette.ink)
            Text(reason).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                .fixedSize(horizontal: false, vertical: true)
            if canRetry {
                HStack(spacing: 10) {
                    Button(action: retry) {
                        Text("Retry")
                            .font(KFont.ui(15, .semibold))
                            .foregroundStyle(ChatsAccent.ink)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 44)
                            .background(ChatsAccent.fill, in: Capsule())
                    }
                    Button(action: otherModel) {
                        Text("Try another model")
                            .font(KFont.ui(15, .medium))
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Palette.ink.opacity(0.08), in: Capsule())
                    }
                }
                .buttonStyle(PressStyle(scale: 0.96))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kCard(radius: Radius.card)
    }
}

// MARK: - Limit

/// What the limit card says: the used-up model, when it starts again, and what the desktop suggests instead
/// (GET /api/sessions/{id}/limit; from the usage rings, with no suggestions, on a desktop without it).
struct LimitShown {
    var name: String
    var resets: Date?
    var switches: [ChatLimitDTO.Switch]
}

/// Limit: a card over the bar: the full ring, "<model> is used up", when it resets, then "Use <suggested>" (accent,
/// the desktop's first suggestion, another account of the same kind first), Other (the model card) and Wait. With no
/// suggestion, the accent button is "Use another model". The bar is dimmed until a choice is made.
struct LimitCard: View {
    let shown: LimitShown
    let use: (ChatLimitDTO.Switch) -> Void
    let otherModel: () -> Void
    let wait: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ChatUsageRing(percent: 100, size: 40, showsNumber: false)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(shown.name) is used up").font(KFont.ui(16, .semibold)).foregroundStyle(Palette.ink)
                if let reset = shown.resets {
                    Text("It starts again \(reset.formatted(.relative(presentation: .named))).")
                        .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                }
                HStack(spacing: 10) {
                    if let first = shown.switches.first {
                        Button { use(first) } label: {
                            Text("Use \(first.name ?? first.model ?? "another")")
                                .font(KFont.ui(15, .semibold))
                                .foregroundStyle(ChatsAccent.ink)
                                .lineLimit(1)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(ChatsAccent.fill, in: Capsule())
                        }
                        .accessibilityHint(first.sameKind == true ? "Another account of the same kind" : "")
                        Button(action: otherModel) {
                            Text("Other").font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink)
                                .padding(.horizontal, 12).frame(minHeight: 44)
                        }
                    } else {
                        Button(action: otherModel) {
                            Text("Use another model")
                                .font(KFont.ui(15, .semibold))
                                .foregroundStyle(ChatsAccent.ink)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(ChatsAccent.fill, in: Capsule())
                        }
                    }
                    Button(action: wait) {
                        Text("Wait").font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                    }
                }
                .buttonStyle(PressStyle(scale: 0.96))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: Palette.glassTintStrong)
        .padding(.horizontal, 16)
    }
}

// MARK: - Under a reply

/// Copy and Read aloud under a finished reply.
struct ReplyFooter: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 4) {
            Button {
                UIPasteboard.general.string = text
                Haptics.success()
                withAnimation(Motion.snappy) { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.4))
                    withAnimation(Motion.snappy) { copied = false }
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(copied ? "Copied" : "Copy reply")
            Button { ReadAloud.shared.toggle(text) } label: {
                Image(systemName: ReadAloud.shared.speaking == text ? "stop.circle" : "speaker.wave.2")
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(ReadAloud.shared.speaking == text ? "Stop reading" : "Read aloud")
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(Palette.inkFaint)
        .buttonStyle(PressStyle(scale: 0.9))
    }
}

/// Reads a reply aloud with the phone's own voice. One at a time.
@Observable
final class ReadAloud: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = ReadAloud()
    private(set) var speaking: String?
    /// Made when something is read aloud, not when the first reply asks whether it is being read: that held up the first
    /// chat to open.
    @ObservationIgnored private lazy var synthesizer: AVSpeechSynthesizer = {
        let made = AVSpeechSynthesizer()
        made.delegate = self
        hasVoice = true
        return made
    }()
    /// For the checks.
    @ObservationIgnored private(set) var hasVoice = false

    func toggle(_ text: String) {
        if speaking == text {
            synthesizer.stopSpeaking(at: .immediate)
            speaking = nil
            return
        }
        synthesizer.stopSpeaking(at: .immediate)
        // Spoken as plain words: the Markdown marks are dropped, and formulas are put into words.
        let plain = String(MarkdownText.inline(MathSpeech.plain(text)).characters)
        synthesizer.speak(AVSpeechUtterance(string: plain))
        speaking = text
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speaking = nil }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {}
}

// MARK: - Editing a message

/// Above the box while you edit a message you sent: what you are changing, and Cancel. Sending redoes the chat from
/// that message: the replies after it are deleted and a new one is written.
struct EditingStrip: View {
    let words: String
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.goldText)
            VStack(alignment: .leading, spacing: 1) {
                Text("Editing your message").font(KFont.ui(13.5, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                Text("Sending redoes the replies after it.")
                    .font(KFont.ui(12.5, relativeTo: .caption)).foregroundStyle(Palette.inkFaint).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Cancel", action: cancel)
                .font(KFont.ui(14, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.goldText)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .kGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Editing your message: \(words)")
    }
}

// MARK: - New chat suggestions

/// One of a new chat's starts from your work: "Get ready for …" (your next event today) or "Pick up …" (a chat from
/// this week). A quiet glass row; no motion of its own.
struct SuggestionRow: View {
    let suggestion: ChatSuggestionDTO
    let pick: () -> Void

    private var symbol: String { suggestion.kind == "calendar" ? "calendar" : "bubble.left.and.bubble.right" }

    private var when: String? {
        guard let at = suggestion.at else { return nil }
        let date = Date(timeIntervalSince1970: at)
        return suggestion.kind == "calendar" ? date.formatted(date: .omitted, time: .shortened) : FilesDrawer.when(date)
    }

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.goldText)
                    .frame(width: 22)
                Text(suggestion.text)
                    .font(KFont.ui(15, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let when {
                    Text(when).font(KFont.ui(12.5, relativeTo: .caption)).foregroundStyle(Palette.inkFaint)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: 420, minHeight: 50)
            .kGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityHint(suggestion.kind == "chat" ? "Opens that chat" : "Puts it in the message box")
    }
}
