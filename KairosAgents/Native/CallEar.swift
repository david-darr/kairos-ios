import AVFoundation
import Foundation
import Speech

// The recogniser that hears an answer to an approval read out on a call. The desktop's transcription gives words but
// not how sure it is of them, and an approval needs both, from the same recogniser. Apple's gives both, and it runs on
// this device only: nothing said here goes to Apple. It is told nothing about the phrase it might hear, so it cannot
// lean towards it.
//
// Nothing here is main-actor isolated: Speech calls back on its own queue (see CallAudio.swift).

/// What was heard, how sure the recogniser was, and whether the sound was noisy.
nonisolated struct CallHeard: Equatable, Sendable {
    var text: String
    /// 0 to 1, or nil when the recogniser gave none. Never filled in: the desktop reads a missing one as unclear.
    var confidence: Double?
    var noise: Bool

    init(text: String, confidence: Double?, noise: Bool) {
        self.text = text
        self.confidence = confidence
        self.noise = noise
    }

    /// As sure as its least sure word, so one guessed word is never hidden by the others. A recogniser that rates every
    /// word 0 has not rated them at all.
    init(text: String, words: [Float], noise: Bool) {
        let rated = words.contains { $0 > 0 }
        self.init(text: text, confidence: rated ? words.min().map { Double(min(1, max(0, $0))) } : nil, noise: noise)
    }

    /// The body of POST .../approval/hear.
    var body: [String: Any] {
        ["text": CallSession.clip(text, 300), "confidence": confidence.map { $0 as Any } ?? NSNull(), "noise": noise]
    }

    /// Whether the voice stands out from the room: its loud moments against its quietest ones, in 20 ms steps. An
    /// utterance always carries some of the room, before the first word and after the last.
    static func noisy(_ samples: [Float]) -> Bool {
        let step = SpeechSegmenter.rate / 50
        guard samples.count >= step * 10 else { return true }
        var levels: [Float] = []
        for start in stride(from: 0, to: samples.count - step + 1, by: step) {
            levels.append(SpeechSegmenter.rms(Array(samples[start..<(start + step)])))
        }
        levels.sort()
        let room = levels[levels.count / 10], voice = levels[levels.count * 9 / 10]
        return room > 0.03 || voice < room * 4
    }
}

nonisolated protocol CallListening: Sendable {
    /// Whether it can hear now. `ask`: the person may be asked for permission.
    func ready(ask: Bool) async -> Bool
    /// The words of one utterance (16 kHz WAV), or nil when it could not make any out.
    func hear(_ wav: Data) async -> CallHeard?
}

nonisolated final class CallEar: CallListening, @unchecked Sendable {
    /// The desktop's phrases are English words whatever language the phone is in.
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    init() {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        recognizer?.queue = queue
    }

    func ready(ask: Bool) async -> Bool {
        guard let recognizer, recognizer.supportsOnDeviceRecognition else { return false }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return recognizer.isAvailable
        case .notDetermined where ask:
            let allowed = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                SFSpeechRecognizer.requestAuthorization { @Sendable status in done.resume(returning: status == .authorized) }
            }
            return allowed && recognizer.isAvailable
        default:
            return false
        }
    }

    /// One recognition: its task is kept until it answers, and only the first answer counts.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done: CheckedContinuation<CallHeard?, Never>?
        private var task: SFSpeechRecognitionTask?

        init(_ done: CheckedContinuation<CallHeard?, Never>) { self.done = done }

        func hold(_ task: SFSpeechRecognitionTask) {
            lock.withLock { if done != nil { self.task = task } }
        }

        func finish(_ heard: CallHeard?) {
            let (waiting, running) = lock.withLock { () -> (CheckedContinuation<CallHeard?, Never>?, SFSpeechRecognitionTask?) in
                defer { done = nil; task = nil }
                return (done, task)
            }
            guard let waiting else { return }
            if heard == nil { running?.cancel() }
            waiting.resume(returning: heard)
        }
    }

    func hear(_ wav: Data) async -> CallHeard? {
        let samples = CallWAV.samples(wav)
        guard let recognizer, recognizer.isAvailable, !samples.isEmpty,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(SpeechSegmenter.rate), channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel[0].update(from: $0.baseAddress!, count: samples.count) }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.append(buffer)
        request.endAudio()
        let noise = CallHeard.noisy(samples)
        return await withCheckedContinuation { (done: CheckedContinuation<CallHeard?, Never>) in
            let once = Once(done)
            once.hold(recognizer.recognitionTask(with: request) { @Sendable result, error in
                if let result, result.isFinal {
                    let best = result.bestTranscription
                    once.finish(CallHeard(text: best.formattedString, words: best.segments.map(\.confidence), noise: noise))
                } else if error != nil {
                    once.finish(nil)
                }
            })
            // One that never answers must not hold the call up.
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { once.finish(nil) }
        }
    }
}
