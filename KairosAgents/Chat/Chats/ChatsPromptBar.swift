import AVFoundation
import Observation
import SwiftUI

/// Redraws by itself: what `content` reads redraws only this. The box stands in one, so a typed letter does not redraw
/// the whole conversation behind it.
struct Apart<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Where the app wants the box's caret, until the box has it there; nil leaves it to the box. Never where the box says it
/// is: it says so late, and handed back on a redraw that put the next letters before the last one ("Plat the beans toon").
/// Held in a class, so a moved caret redraws only what shows it.
@Observable
final class BoxSelection {
    var range: TextSelection?

    /// Behind the last letter: where somebody goes on writing.
    static func end(of text: String) -> TextSelection? { text.isEmpty ? nil : TextSelection(insertionPoint: text.endIndex) }
}

#if DEBUG
/// For the tap checks (`-kBusyBox <milliseconds>`): the app is kept busy and the box drawn again and again while somebody types.
@Observable
final class BusyBox {
    static let shared = BusyBox()
    private(set) var draws = 0

    private init() {
        let most = UserDefaults.standard.double(forKey: "kBusyBox")
        guard most > 0 else { return }
        let timer = Timer(timeInterval: 0.015, repeats: true) { _ in Thread.sleep(forTimeInterval: .random(in: 0...most) / 1000) }
        RunLoop.main.add(timer, forMode: .common)
        guard UserDefaults.standard.bool(forKey: "kBoxDraws") else { return }
        // Just before a key is handled: the box is then drawn while its letter goes in.
        let before = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeSources.rawValue | CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { BusyBox.shared.draws &+= 1 }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), before, .commonModes)
    }
}
#endif

/// Words the app puts in the box (Edit, a waiting message taken back, a send that failed, dictation) leave the caret behind
/// them. Left to itself the field kept it near the start, and what was typed next landed inside the first word (F142). It
/// reads the words in a view of its own, so a typed letter does not draw the bar again.
private struct CaretAfterWords: View {
    /// What the field itself wrote last: those words keep their own caret.
    final class Own { var words = "" }

    let text: Binding<String>
    let selection: Binding<TextSelection?>
    let own: Own

    var body: some View {
        // Also as the bar comes back: after dictation it is a new one, with the words already in it.
        Color.clear.onChange(of: text.wrappedValue, initial: true) { _, words in
            guard words != own.words else { return }
            own.words = words
            selection.wrappedValue = BoxSelection.end(of: words)
        }
    }
}

/// The Chats prompt bar (spec section 3, "Prompt bar", David's photos 2026-12-19).
/// - Not typing: one slim glass pill, 56 pt with round ends: + (40 pt circle), the box, the mic, and Call in the accent
///   where Send would be. No model pill.
/// - Typing (from the moment the box is tapped, or while something is attached): the pill grows into the card: the text on top;
///   under it +, the model pill (model and its effort in faint), then the mic, Call as a plain 40 pt circle, and Send in
///   the accent. It goes back when the keyboard goes and the box is empty, with `Motion.snappy`.
/// - While a reply runs, Call becomes Stop (an accent square) and the box says "Reply while it works".
/// The screen owns the words and decides what Send, Stop and Call do; this view only draws them.
struct ChatPromptBar<Tray: View>: View {
    let text: Binding<String>
    /// Where the app wants the caret (`BoxSelection`).
    let selection: Binding<TextSelection?>
    /// What the person selected.
    var onSelect: (TextSelection) -> Void = { _ in }
    var focus: FocusState<Bool>.Binding
    let placeholder: String
    /// Words or attachments: the bar is the card.
    let hasDraft: Bool
    /// A reply runs and nothing is typed: Call's place shows Stop.
    let showsStop: Bool
    /// Words held under a card keep Send, and Stop sits beside it.
    let stopBeside: Bool
    let stopping: Bool
    let sendDisabled: Bool
    let sendLabel: String
    let modelName: String
    let modelEffort: String?
    /// The provider logo before the model's name, or nil.
    var modelLogo: String? = nil
    /// nil hides Call (a sample chat, a chat not made yet).
    let canCall: Bool
    var callLabel = "Call Kairos in this chat"
    /// The chat's own call is running: Call shows its gold ring.
    let inCall: Bool
    /// The box's own name for the tap checks (a bot's and a room's box are found by it).
    var boxID = "kairos-composer"
    /// A room whose messages take no files has no +.
    var wordsOnly = false
    /// A room has no model of its own, and no connectors.
    var isRoom = false
    /// The bar is dimmed until a choice is made (the Limit card).
    var dimmed = false
    @ViewBuilder var tray: Tray
    let onPlus: () -> Void
    let onModel: () -> Void
    let onMic: () -> Void
    let onCall: () -> Void
    let onSend: () -> Void
    let onStop: () -> Void

    @State private var own = CaretAfterWords.Own()

    /// The card shows while the box has the keyboard or holds a draft; the pill only when neither.
    private var open: Bool { hasDraft || focus.wrappedValue }

    var body: some View {
        // One layout with one text field: the pill and the card differ only in what sits around the field. Two
        // fields (one per shape) would swap on the first character, and the keyboard would close with the old one.
        VStack(alignment: .leading, spacing: open ? 8 : 0) {
            if open { tray }
            HStack(spacing: 6) {
                if !open && !wordsOnly { plusButton }
                field(lines: open ? 1...6 : 1...1)
                    .padding(.leading, open || wordsOnly ? 8 : 0)
                    .padding(.top, open ? 4 : 0)
                if !open { pillTrailing }
            }
            if open { cardRow }
        }
        .buttonStyle(PressStyle(scale: 0.93))
        .padding(.horizontal, 8)
        .padding(.top, open ? 10 : 0)
        .padding(.bottom, open ? 6 : 0)
        .frame(minHeight: 56)
        .kGlass(RoundedRectangle(cornerRadius: open ? 26 : 28, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .opacity(dimmed ? 0.45 : 1)
        .allowsHitTesting(!dimmed)
        .animation(Motion.snappy, value: open)
        .animation(Motion.snappy, value: showsStop)
    }

    // MARK: Not typing

    /// The pill's end: the mic, then Call in the accent (Stop while a reply runs).
    @ViewBuilder
    private var pillTrailing: some View {
        micButton
        if showsStop {
            stopButton(square: true)
        } else if canCall {
            accentCircle(symbol: "phone.fill", label: inCall ? "Open the call" : callLabel, action: onCall)
                .overlay { if inCall { Circle().strokeBorder(Palette.gold, lineWidth: 1.5).padding(-3) } }
        }
    }

    // MARK: Typing

    /// The card's row under the words: +, the model pill, the mic, Call (or Stop beside), then Send.
    private var cardRow: some View {
        HStack(spacing: 6) {
            if !wordsOnly { plusButton }
            if !isRoom { Button(action: onModel) {
                HStack(spacing: 5) {
                    ModelLogoView(key: modelLogo).foregroundStyle(Palette.ink)
                    Text(modelName).foregroundStyle(Palette.ink)
                    if let modelEffort { Text(modelEffort).foregroundStyle(Palette.inkFaint) }
                }
                .font(KFont.ui(14, .medium, relativeTo: .footnote))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Palette.ink.opacity(0.08), in: Capsule())
                .chatPopupSource(.model)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Model: \(modelName)\(modelEffort.map { ", \($0)" } ?? "")") }
            Spacer(minLength: 0)
            micButton
            if stopBeside { stopButton(square: false).transition(.scale.combined(with: .opacity)) }
            if canCall && !stopBeside {
                plainCircle(symbol: "phone", label: inCall ? "Open the call" : callLabel, action: onCall)
            }
            accentCircle(symbol: showsStop ? "stop.fill" : "arrow.up", label: sendLabel, action: showsStop ? onStop : onSend)
                .disabled(sendDisabled)
                .keyboardShortcut(.return, modifiers: .command)
        }
    }

    // MARK: Pieces

    private func field(lines: ClosedRange<Int>) -> some View {
        #if DEBUG
        _ = BusyBox.shared.draws
        #endif
        let typed = Binding(get: { text.wrappedValue }, set: { new in
            if new != text.wrappedValue, !UserDefaults.standard.bool(forKey: "kOldCaret") { leaveCaret() }  // TRIAL
            own.words = new
            text.wrappedValue = new
        })
        let caret = Binding(get: { selection.wrappedValue }, set: { new in
            if UserDefaults.standard.bool(forKey: "kOldCaret") { selection.wrappedValue = new; return }  // TRIAL
            guard let new else { return }
            leaveCaret()
            onSelect(new)
        })
        return TextField(placeholder, text: typed, selection: caret, axis: .vertical)
            .font(KFont.ui(16.5))
            .foregroundStyle(Palette.ink)
            .lineLimit(lines)
            .focused(focus)
            .accessibilityIdentifier(boxID)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { CaretAfterWords(text: text, selection: selection, own: own) }
    }

    private func leaveCaret() {
        if selection.wrappedValue != nil { selection.wrappedValue = nil }
    }

    private var plusButton: some View {
        Button(action: onPlus) {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 40, height: 40)
                .background(Palette.ink.opacity(0.08), in: Circle())
                .chatPopupSource(.plus)
                // Else the sign is a button of its own inside +, and the test tool's taps in a bot chat miss from the second on.
                .accessibilityHidden(true)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        // One element of its own: the sign inside goes while the popup is open, and came back to VoiceOver as a bare "plus".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isRoom ? "Add a photo or file" : "Add a photo, file or connector")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onPlus() }
    }

    private var micButton: some View {
        Button(action: onMic) {
            Image(systemName: "mic")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Palette.inkDim)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Dictate")
    }

    private func accentCircle(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(ChatsAccent.ink)
                .frame(width: 40, height: 40)
                .background(ChatsAccent.fill, in: Circle())
                .opacity(stopping ? 0.5 : 1)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }

    private func plainCircle(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 40, height: 40)
                .background(Palette.ink.opacity(0.08), in: Circle())
                .overlay { if inCall { Circle().strokeBorder(Palette.gold, lineWidth: 1.5) } }
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }

    /// Stop: an accent square in Call's place, or a quiet circle beside Send.
    private func stopButton(square: Bool) -> some View {
        Button(action: onStop) {
            Group {
                if square {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(ChatsAccent.ink)
                        .frame(width: 13, height: 13)
                        .frame(width: 40, height: 40)
                        .background(ChatsAccent.fill, in: Circle())
                } else {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 36, height: 36)
                        .background(Palette.ink.opacity(0.12), in: Circle())
                }
            }
            .opacity(stopping ? 0.5 : 1)
            .frame(width: 44, height: 44)
        }
        .disabled(stopping)
        .accessibilityLabel("Stop the reply")
    }
}

// MARK: - Dictate

/// Dictation into the box (C-Dictate): records on the phone, then the desktop's speech model writes it
/// (POST /api/speech/transcribe, the same route a call uses). As a call does, it first picks a speech model the
/// desktop has downloaded (CallDefaults.speechModel) and loads it (POST /api/speech/prepare), while recording starts.
/// Live words while speaking come from /api/speech/partial; the final words arrive when Stop is tapped.
@Observable
final class ChatDictation {
    enum Phase: Equatable { case idle, recording, writing, failed(String) }

    private(set) var phase: Phase = .idle
    private(set) var level: Double = 0
    private(set) var started: Date?
    /// The words heard so far (POST /api/speech/partial), shown while talking. The final words come from the whole
    /// clip at Stop. `heardFromMiddle`: only the last part of a long dictation was read.
    private(set) var heard = ""
    private(set) var heardFromMiddle = false
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var partials: Task<Void, Never>?
    /// The speech model, chosen and loaded once per dictation (nil: the desktop has none set up).
    @ObservationIgnored private var ready: Task<String?, Never>?
    /// Why `ready` found no model, in words.
    @ObservationIgnored private var readyProblem: String?
    @ObservationIgnored private var file: URL?

    var isOn: Bool { phase == .recording || phase == .writing }

    func start() async {
        guard phase != .recording else { return }
        guard let client = Connection.shared.client, !Connection.shared.usesSampleData else {
            phase = .failed("Connect to your desktop to dictate.")
            return
        }
        // Choose and load the model while the phone records, as a call does before its first words.
        readyProblem = nil
        ready = Task { [weak self] in
            let status: SpeechStatusDTO
            do {
                status = try await client.speechStatus()
            } catch {
                self?.readyProblem = error.plainWords
                return nil
            }
            guard let model = CallDefaults.speechModel(status) else {
                self?.readyProblem = "Set up Speech in Kairos on your desktop to dictate."
                return nil
            }
            _ = try? await client.speechPrepare(model: model, backend: "auto")
            return model
        }
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard allowed else {
            phase = .failed("Kairos needs the microphone to dictate. Turn it on in Settings.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictate-\(UUID().uuidString).wav")
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            file = url
            started = Date()
            phase = .recording
            // The level line follows the voice ten times a second, only while recording.
            meter = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, let recorder = self.recorder, recorder.isRecording else { return }
                    recorder.updateMeters()
                    let power = recorder.averagePower(forChannel: 0)
                    self.level = Double(max(0, min(1, (power + 50) / 50)))
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            heard = ""
            heardFromMiddle = false
            startPartials(url)
        } catch {
            phase = .failed("Dictation could not start.")
        }
    }

    func cancel() {
        finish()
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        phase = .idle
    }

    /// Stops and writes the words. Returns them, or nil when nothing was heard or the desktop could not write them.
    func stop() async -> String? {
        guard phase == .recording, let file else { return nil }
        finish()
        phase = .writing
        defer { try? FileManager.default.removeItem(at: file); self.file = nil }
        do {
            guard let client = Connection.shared.client else { throw APIError.notPaired }
            let wav = try Data(contentsOf: file)
            guard let model = await ready?.value else {
                throw ChatFailure(readyProblem ?? "Set up Speech in Kairos on your desktop to dictate.")
            }
            let heard = try await client.speechTranscribe(wav: wav, model: model, backend: "auto")
            phase = .idle
            let words = heard.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return words.isEmpty ? nil : words
        } catch {
            phase = .failed(error.plainWords)
            return nil
        }
    }


    /// About every 1.5 s while recording, the recording so far goes to /api/speech/partial, one request at a time.
    /// Any failure only leaves the words as they were: Stop still writes the whole clip.
    private func startPartials(_ url: URL) {
        partials?.cancel()
        partials = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            while !Task.isCancelled {
                guard let self, self.phase == .recording, let client = Connection.shared.client else { return }
                let model = await self.ready?.value ?? nil
                if let model, let file = try? Data(contentsOf: url, options: .mappedIfSafe),
                   let window = PartialWAV.make(from: file),
                   let answer = try? await client.speechPartial(wav: window.wav, model: model),
                   answer.busy != true, !Task.isCancelled, self.phase == .recording {
                    let words = answer.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !words.isEmpty, words != self.heard {
                        self.heard = words
                        self.heardFromMiddle = window.trimmed
                    }
                }
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }

    private func finish() {
        partials?.cancel()
        partials = nil
        meter?.cancel()
        meter = nil
        recorder?.stop()
        recorder = nil
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// The bar while dictating: a gold level line and the time where the model pill was, then ✕ (cancel) and Stop.
struct DictationBar: View {
    let dictation: ChatDictation
    let cancel: () -> Void
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: cancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 40, height: 40)
                    .background(Palette.ink.opacity(0.08), in: Circle())
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Cancel dictation")
            if dictation.phase == .writing {
                ProgressView().tint(Palette.gold)
                Text("Writing it down").font(KFont.ui(15)).foregroundStyle(Palette.inkDim)
                Spacer(minLength: 0)
            } else if !dictation.heard.isEmpty {
                // The words so far, the newest at the end (the line keeps its tail).
                Text((dictation.heardFromMiddle ? "… " : "") + dictation.heard)
                    .font(KFont.ui(15))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Heard so far: \(dictation.heard)")
            } else {
                GeometryReader { box in
                    Capsule().fill(Palette.gold)
                        .frame(width: max(6, box.size.width * dictation.level), height: 3)
                        .frame(maxHeight: .infinity)
                        .animation(.linear(duration: 0.1), value: dictation.level)
                }
                .frame(height: 20)
                .accessibilityHidden(true)
                if let started = dictation.started {
                    Text(started, style: .timer)
                        .font(KFont.ui(14, .medium, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkDim)
                        .monospacedDigit()
                }
            }
            Button(action: stop) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(ChatsAccent.ink)
                    .frame(width: 13, height: 13)
                    .frame(width: 40, height: 40)
                    .background(ChatsAccent.fill, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .disabled(dictation.phase == .writing)
            .accessibilityLabel("Stop dictating")
        }
        .buttonStyle(PressStyle(scale: 0.93))
        .padding(.horizontal, 8)
        .frame(height: 56)
        .kGlass(Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
}
