import AVFoundation
import Foundation
import Observation
import UIKit

/// What a call needs when its audio may start. CallKit's didActivate sends it for a CallKit call; the call
/// center sends it itself where CallKit is not in use (the simulator, a ring answered from a link).
nonisolated struct CallAudioStart: Sendable, Equatable {
    let callID: UUID
    let ringID: String?
    /// No CallKit call holds the audio session, so the call activates and releases it itself.
    let ownsAudioSession: Bool
}

/// The voice of a call with a bot, in the desktop's local mode, as the web client does it (agentCall.js):
/// open the call record (with the ring id, so the bot opens with why it rang), then loop: listen, cut an
/// utterance at the end of speech, transcribe it on the desktop, send the words as the turn, speak each sentence of
/// the reply as it streams, keep the call alive, end it. Never the paid realtime socket.
///
/// One call at a time. Everything here runs on the main actor; the audio itself lives in `CallAudio` on its own
/// queue and talks back through its event stream. `epoch` changes whenever the call ends, so anything still on its
/// way from an older call is dropped.
@Observable
final class CallSession {
    static let shared = CallSession()

    enum Phase: Equatable {
        case idle
        case connecting
        /// The bot is about to say, or saying, why it rang.
        case opening
        case listening
        case thinking
        case speaking
        /// Another call or CallKit has the audio for now.
        case paused
        /// The call cannot go on; `line` says why, and it ends in a moment.
        case ending
    }

    private(set) var phase: Phase = .idle
    /// One plain sentence: what went wrong, or a notice about this call.
    private(set) var line: String?
    /// The model it talks on, as the desktop last said it. nil: the screen says nothing about it.
    private(set) var modelWords: String?
    /// The microphone's level while listening, the bot's voice while it speaks. 0 to 1.
    private(set) var level: Double = 0
    /// What the call has started and is not done with.
    private(set) var work = CallWork()
    /// When the call was really open (the microphone listening). The call screen's timer starts here.
    private(set) var openedAt: Date?
    /// The call this voice belongs to.
    private(set) var callID: UUID?
    /// The private captions line (Call B): the sentence Kairos is saying now, or the person's last words. Never saved.
    private(set) var caption: String?
    /// In a room's call: the bot answering now, or the last one that did (agent_calls.py: the "speaker" line of a turn).
    private(set) var speaking: Bot?
    /// Who `caption` is: true while it is the person's own words.
    private(set) var captionIsYou = false

    /// This call has a real voice (paired). Not paired, the call stays the pretend call on sample data.
    func isLive(_ id: UUID?) -> Bool { id != nil && callID == id }

    /// The call screen's status line.
    func status(botName: String, muted: Bool) -> String? {
        switch phase {
        case .idle, .ending: return nil
        case .connecting: return "Connecting"
        case .opening: return "\(botName) is saying why it called"
        case .listening: return muted ? "Muted" : "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "\(botName) is speaking"
        case .paused: return "On hold"
        }
    }

    static let noChatCallsLine = "Your desktop can't take a call in a chat yet. Update Kairos on it, or call a bot."
    static let setUpSpeechLine = "Set up Speech in Kairos on your desktop to talk on a call."

    // MARK: State

    /// The web client's states (agentCall.js setState).
    private enum Mode { case preparing, listening, transcribing, thinking, speaking, paused }

    private struct Utterance {
        let wav: Data
        let revision: Int
        let during: Bool
        let asked: Bool
        /// An approval was being answered by voice when it ended.
        var approval: CallApprover.Spoken? = nil
        /// Said over the bot's voice, which waits for these words.
        var over: Int? = nil
        /// Too short to hold the voice back for, which goes on: "mm-hm", but also "no" and "stop". Its words decide.
        var short = false
        /// What the bot was saying then.
        var said: [String] = []
        var times = CallTimes.Turn()
        /// Its words, asked for already at its last pause.
        var early: Task<String?, Never>? = nil
        /// Which sound it was, and when it began.
        var sound = 0
        var began: Date? = nil
    }

    /// A reply kept until the person has finished: its words, or its pieces when the desktop phrased it.
    private struct KeptReply {
        let text: String
        let pieces: [CallPiece]
        /// What had been heard of it before the person began again.
        var heard: [String] = []
    }

    /// Answering an approval by voice (the desktop's voice_approval). Idle on a desktop without it.
    let approver = CallApprover()
    /// Live video: the phone's camera, one picture for each turn.
    let share = CallShare()

    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var info: CallAudioStart?
    /// The desktop's client right now. Read fresh each time (never kept), so a call follows the address that is working
    /// when the phone moves between the Kairos address and Tailscale (Cloudflare plan U8).
    private var client: APIClient? { Connection.shared.client }
    @ObservationIgnored private var audio: CallAudio?
    @ObservationIgnored private var audioAllowed = false
    @ObservationIgnored private var audioRunning = false
    @ObservationIgnored private var recordID: String?
    @ObservationIgnored private var recordEnded = false
    @ObservationIgnored private var speechModel = ""
    @ObservationIgnored private var voice: CallVoiceChoice = .device
    /// In a room's call: each bot's own voice.
    @ObservationIgnored private var roomVoices: [String: CallVoiceChoice] = [:]
    /// The desktop phrases its replies for its own voice, and that voice speaks this call (voice_natural).
    @ObservationIgnored private var phrased = false
    @ObservationIgnored private var smartTurn = false
    /// The desktop's quicker turns: the words are heard at the first short pause, and a whole sentence ends the turn sooner.
    private var quickTurns: Bool { DeskFeatures.shared.has(.quickTurns) }
    @ObservationIgnored private var early: (id: Int, words: Task<String?, Never>)?
    @ObservationIgnored private var covered: Task<String?, Never>?
    @ObservationIgnored private var lastEarly = ""
    @ObservationIgnored private var turnFailures = 0
    /// call_quick_turns: the turn just sent while its end may still change, whether any of its answer has sounded,
    /// and when its last words ended.
    @ObservationIgnored private var openTurn: CallOpenTurn?
    @ObservationIgnored private var openSounded = false
    @ObservationIgnored private var saidUntil: Date?
    /// The sound going on, and those the desktop was told could not be read: it asks about them.
    @ObservationIgnored private var sounds = 0
    @ObservationIgnored private var sound: Int?
    @ObservationIgnored private var askedAbout: Set<Int> = []
    /// A turn taken back because the person went on: its words go again with the rest, unless the desktop had begun a change.
    @ObservationIgnored private var takenBack: (free: Task<Bool, Never>, text: String, reply: Int?)?
    /// After one was taken back, the next waits to hear everything.
    @ObservationIgnored private var again = false
    /// Transcriptions and turns that failed in a row; three and the call cannot go on.
    @ObservationIgnored private var failureStreak = 0
    /// The error line a failed transcription or turn put up, cleared by the next one that works.
    @ObservationIgnored private var errorLine: String?
    /// A reply was started and has not finished playing (or was cut): stopping it now means telling the desktop.
    @ObservationIgnored private var replyPending = false
    @ObservationIgnored private var idleMinutes = 5
    @ObservationIgnored private var lastActivity = Date()
    @ObservationIgnored private var lastContact = Date()

    @ObservationIgnored private var active = false
    @ObservationIgnored private var muted = false
    @ObservationIgnored private var mode: Mode = .preparing
    @ObservationIgnored private var openingRunning = false
    @ObservationIgnored private var speechActive = false
    @ObservationIgnored private var transcribing = false
    /// What is being read now.
    @ObservationIgnored private var reading: Utterance?
    @ObservationIgnored private var dispatching = false
    @ObservationIgnored private var voiceBusy = false
    @ObservationIgnored private var flushQueued = false
    @ObservationIgnored private var endWhenQuiet = false
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var audioQueue: [Utterance] = []
    @ObservationIgnored private var texts: [String] = []
    @ObservationIgnored private var workUpdates: [String] = []
    @ObservationIgnored private var announced: Set<String> = []
    @ObservationIgnored private var deferredReply: KeptReply?
    @ObservationIgnored private var utterance: (during: Bool, asked: Bool) = (false, false)
    /// Somebody talks over the bot: its voice waits, nothing is cancelled yet. What was said decides (Backchannel.over).
    @ObservationIgnored private var waiting: (id: Int, heard: [String])? { didSet { quietChanged() } }
    /// The voice has played all it had, and the reply goes on.
    @ObservationIgnored private var voiceDry = false { didSet { quietChanged() } }
    /// The silence has lasted 0.4 s: the screen stops saying "speaking". Only what is shown, never the mode (agentCall.js shownState).
    @ObservationIgnored private var quietLong = false
    @ObservationIgnored private var quietTick = 0
    @ObservationIgnored private var waitings = 0
    /// The number of the reply being taken in or said. nil until its first event, and on a desktop that gives it none.
    @ObservationIgnored private var replyNumber: Int?
    /// How long the steps of the last answers took. Numbers only, on this phone only, gone with the app.
    private(set) var times = CallTimes()
    @ObservationIgnored private var turnTimes = CallTimes.Turn()
    @ObservationIgnored private var nextTimes: CallTimes.Turn?
    @ObservationIgnored private var captionTask: Task<Void, Never>?
    /// When the microphone last opened, when the person began to speak, and when the call's own voice last stopped:
    /// what an answer by voice is checked against, so the phone never hears itself.
    @ObservationIgnored private var micOpened: Date?
    @ObservationIgnored private var speechBegan: Date?
    @ObservationIgnored private var voiceEnded: Date?
    /// What is being said now began over the call's own voice.
    @ObservationIgnored private var overVoice = false
    @ObservationIgnored private let ear = CallEar()
    @ObservationIgnored private var earReady = false
    @ObservationIgnored private var askingEar = false
    /// The last thing the call said was a question, so a plain "yes" or "no" answers that, not a waiting approval.
    @ObservationIgnored private var askedLast = false

    // The bot's voice: sentences of the reply now playing.
    @ObservationIgnored private var sentences: [CallSentence] = []
    @ObservationIgnored private var head = 0
    @ObservationIgnored private var replyFinished = false
    @ObservationIgnored private var replyEndSent = false
    @ObservationIgnored private var heldBytes = 0
    @ObservationIgnored private var playGeneration = 0
    @ObservationIgnored private var chunker = SentenceChunker()
    @ObservationIgnored private var lastHeard: [String] = []
    @ObservationIgnored private var synthesizer: AVSpeechSynthesizer?
    @ObservationIgnored private var fetches: [Int: Task<Void, Never>] = [:]

    // Every task of the call, cancelled when it ends.
    @ObservationIgnored private var setupTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var approvalTask: Task<Void, Never>?
    @ObservationIgnored private var turnTask: Task<Void, Never>?
    @ObservationIgnored private var transcribeTask: Task<Void, Never>?
    @ObservationIgnored private var flushTimer: Task<Void, Never>?
    @ObservationIgnored private var chores: [UUID: Task<Void, Never>] = [:]

    /// The longest a sent turn may be (call_routes.py: Turn.text).
    private let turnLimit = 6000
    /// The most reply audio held back for later sentences while an earlier one still downloads.
    private let heldLimit = 24_000_000

    private init() {}

    #if DEBUG
    /// Answers given on the call screen's card, for the made-up call (CallVoiceChecks.swift).
    static var debugAnswers: [String] = []

    /// The made-up call reads as a live one: listening, or saying `words`.
    func debugLive(_ id: UUID?) {
        callID = id
        phase = .listening
        openedAt = Date().addingTimeInterval(-83)
    }

    func debugSpeak(_ words: String?) {
        phase = words == nil ? .listening : .speaking
        caption = words
        captionIsYou = false
    }
    #endif

    // MARK: The call center's bridge

    /// The audio session is live for this call. A second start for the same call is CallKit giving the audio back.
    func start(_ start: CallAudioStart) async {
        if callID == start.callID {
            audioAllowed = true
            resumeAudio()
            return
        }
        if callID != nil { stop() }
        // Not paired: the pretend call on sample data, exactly as before. No network, no microphone.
        guard !Connection.isDebugViewLaunch, Connection.shared.isPaired else { return }
        epoch += 1
        let mine = epoch
        callID = start.callID
        info = start
        audioAllowed = true
        line = nil
        modelWords = nil
        level = 0
        openedAt = nil
        mode = .preparing
        phase = .connecting
        setupTask = Task { await self.setUp(mine) }
    }

    /// The call ended (any way at all): stop the audio, every task and timer, and tell the desktop once.
    func stop() {
        guard callID != nil else { return }
        teardown()
        callID = nil
        info = nil
        phase = .idle
        line = nil
        modelWords = nil
        level = 0
        openedAt = nil
    }

    /// CallKit took the audio session away (didDeactivate): stop the engine and wait for it to come back. The engine is
    /// suspended even while a start is still on its way (the suspend runs after it on the engine's queue).
    func audioPaused() {
        guard callID != nil else { return }
        audioAllowed = false
        guard let audio else { return }
        audio.suspend()
        audioRunning = false
        hold()
    }

    /// Call B's "Type to Kairos": the words join the call as the person's next turn, marked typed in the transcript
    /// (POST .../turn with typed, as the desktop's call bar sends it). The phone holds no event feed for the call, so
    /// .../typed (for a bridge that does) would reach nothing here. While Kairos speaks it waits for the reply to end.
    @discardableResult
    func type(_ raw: String) async -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, !text.isEmpty, recordID != nil else { return false }
        texts.append(Self.clip(text, turnLimit))
        batchTyped = true
        // A typed line ends a hold on the voice.
        if quickTurns, let waiting { goOn(waiting.id) }
        captionTask?.cancel()
        caption = CallCaption.parts(text).last; captionIsYou = true
        scheduleFlush()
        return true
    }

    /// Whether the words waiting to be sent were typed, spoken, or both (a turn is marked typed only if all were typed).
    private var batchTyped = false
    private var batchSpoken = false

    /// Tell the desktop what Call settings say about this call's transcript. At the start only what differs from the
    /// desktop's default (kept until deleted) is sent; a change in the settings sheet sends that switch or choice.
    func tellTranscript(changed: Bool = true) {
        guard let id = recordID, let client else { return }
        let keep = CallBPrefs.saveTranscript, days = CallBPrefs.keepDays
        Task {
            if changed || !keep { try? await client.callKeepTranscript(id, keep: keep) }
            if keep, changed || days != nil { try? await client.callKeepDays(id, days: days) }
        }
    }

    /// Mute stops capture and stops sending. It comes from CallKit's mute action, which the call screen's key asks for.
    func setMuted(_ value: Bool) {
        muted = value
        guard active else { return }
        if value {
            // Capture stops and the segmenter forgets the half-said sentence, so no end of it will ever come.
            speechActive = false
            utterance = (false, false)
            overVoice = false
            level = 0
            loseSound()
            if let waiting { goOn(waiting.id) }
        }
        applyMicrophone()
        updatePhase()
        scheduleFlush()
    }

    // MARK: Setting up

    private func current(_ mine: Int) -> Bool { epoch == mine && callID != nil }

    private func setUp(_ mine: Int) async {
        guard let info else { return }
        guard let client = Connection.shared.client else {
            fail("Your desktop is not connected. Try again once it is.")
            return
        }
        switch AVAudioApplication.shared.recordPermission {
        case .denied:
            fail("Allow the microphone for Kairos in Settings to talk on a call.")
            return
        case .undetermined:
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard current(mine) else { return }
            if !allowed {
                fail("Allow the microphone for Kairos in Settings to talk on a call.")
                return
            }
        default:
            break
        }
        // An answered ring is open once the desktop has the answer; its reply names the bot and its conversation.
        let deadline = Date().addingTimeInterval(70)
        while true {
            guard current(mine), let session = CallCenter.shared.session, session.uuid == info.callID else { return }
            if session.connectedAt != nil { break }
            if Date() > deadline {
                fail("Your desktop did not take the call. Try again.")
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let session = CallCenter.shared.session, session.uuid == info.callID else { return }
        // A Chats session's call (CallCenter.startChatCall) has no bot: agent_id is "", the parent is that session, and
        // the connection and voice are the defaults with no bot's own, as the desktop's call bar picks them.
        let chatCall = session.chatCall
        let room = session.room
        let botID = chatCall ? "" : room?.opener ?? session.bot.id
        guard chatCall || !botID.isEmpty else {
            fail("The call could not start. Try again.")
            return
        }
        do {
            async let status = client.speechStatus()
            async let choices = client.callChoices()
            async let catalog = try? client.callVoices()
            async let roster = client.agentRoster()
            async let settings = try? client.callLiveSettings()
            async let features = try? client.callFeatures()
            async let phrases = try? client.callPhrases()
            let speech = try await status, connections = try await choices, bots = try await roster
            let voices = await catalog, live = await settings, pieces = await phrases
            let extras = await features
            guard current(mine) else { return }
            share.offered = (extras ?? nil)?.callLiveVideo == true && room == nil
            let agent = chatCall ? nil : bots.first(where: { $0.id == botID })
            if !chatCall && agent == nil {
                fail("This bot is not on your desktop any more.")
                return
            }
            guard let model = CallDefaults.speechModel(speech) else {
                fail(Self.setUpSpeechLine)
                return
            }
            guard let conversation = CallDefaults.conversation(connections, botEndpoint: agent?.endpointId, botModel: agent?.modelOverride) else {
                fail("Add a model in Kairos on your desktop to talk on a call.")
                return
            }
            speechModel = model
            voice = CallDefaults.voice(voices, botVoice: agent?.voiceId)
            if let room {
                roomVoices = Dictionary(uniqueKeysWithValues: room.members.map { member in
                    (member.id, CallDefaults.voice(voices, botVoice: bots.first { $0.id == member.id }?.voiceId))
                })
            }
            if case .neural = voice { phrased = pieces == true } else { phrased = false }
            idleMinutes = max(1, min(60, live?.idleMinutes ?? 5))
            smartTurn = speech.turnDetect?.ready == true
            if agent?.callMode == "realtime" || agent?.callMode == "live" {
                line = "Realtime voice is not on the \(Device.noun), so this call uses Kairos Voice."
            }
            let parent: String
            if chatCall {
                guard let sessionID = session.chatID, !sessionID.isEmpty else {
                    fail("The call could not start. Try again.")
                    return
                }
                parent = sessionID
            } else if let room {
                parent = room.id
            } else {
                parent = try await conversationID(client, botID: botID, known: session.chatID)
            }
            guard current(mine) else { return }
            // The ring's reason becomes the bot's first words. A ring the desktop no longer offers still gets a call.
            let ring = info.ringID.flatMap { Self.isRingID($0) ? $0 : nil }
            let talkEndpoint = conversation.endpoint, talkModel = conversation.model
            // Its own task, not cancelled with the setup: a record the desktop opened always comes back here, so a
            // call hung up meanwhile still ends it below.
            let opened = Task { () async throws -> (CallRecordDTO, Bool) in
                try await Self.openRecord(ring: ring, talk: (talkEndpoint, talkModel), listed: {
                    // A bot may keep its own list of models; a Chats call has no bot.
                    guard !chatCall, let list = try? await client.callBotModels(botID) else { return nil }
                    return CallDefaults.listed(list, connections, instead: (talkEndpoint, talkModel))
                }, start: { talk, ring in
                    try await client.callStart(parentID: parent, agentID: botID, endpointID: talk.endpoint,
                                               model: talk.model, ringID: ring, roomID: room?.id)
                })
            }
            let (record, opening) = try await opened.value
            guard current(mine) else {
                Self.endRecord(record.id, client: client)
                return
            }
            recordID = record.id
            modelWords = record.modelWords
            if CallCenter.shared.session?.chatCall == true { tellTranscript(changed: false) }
            recordEnded = false
            // The desktop ends a call it has not seen for 90 seconds, and loading a cold model can take that long:
            // the keep-alive runs from here, through the preparing, as the web client's does.
            lastContact = Date()
            pollTask = Task { await self.keepAlive(mine) }
            try await client.callPrepare(record.id)
            guard current(mine) else { return }
            _ = try await client.speechPrepare(model: model, backend: "auto")
            guard current(mine) else { return }

            let audio = CallAudio(ownsSession: info.ownsAudioSession)
            self.audio = audio
            eventsTask = Task {
                for await event in audio.events {
                    guard self.current(mine) else { return }
                    self.handle(event)
                }
            }
            muted = CallCenter.shared.muted
            if audioAllowed {
                try await audio.start()
                // CallKit may have taken the audio while it started (didDeactivate suspends it right after).
                audioRunning = audioAllowed
                // Starting the engine (voice processing on) resets where the sound goes: the speaker key again.
                CallCenter.shared.applySpeakerRoute()
            }
            guard current(mine) else { return }
            audio.setSmartTurn(smartTurn)
            audio.setQuickTurns(quickTurns)
            active = true
            openedAt = Date()
            lastActivity = Date()
            CallCenter.shared.voiceOpened(info.callID)
            watchTask = Task { await self.watch(mine) }
            approvalTask = Task { await self.watchApprovals(mine) }
            listen()
            if opening {
                workUpdates.append("ring-opening")
                scheduleFlush()
            }
        } catch is CancellationError {
            return
        } catch CallAudioError.noMicrophone {
            if current(mine) { fail("No microphone is available for the call.") }
        } catch let error as APIError {
            guard current(mine) else { return }
            if chatCall, recordID == nil, case .server(let status, _) = error, status == 404 {
                ChatCalls.shared.refused()
                fail(Self.noChatCallsLine)
            } else {
                fail(error.plain)
            }
        } catch {
            if current(mine) { fail("The call audio could not start. End the call and try again.") }
        }
    }

    typealias Talk = (endpoint: String, model: String)

    /// Opens the call's record. Two of the desktop's refusals (409) have another way in: a model that is not on the bot's
    /// own list (`listed` gives one that is), and a ring it no longer offers (a plain call). True: the ring was taken.
    static func openRecord(ring: String?, talk: Talk, listed: () async -> Talk?,
                           start: (Talk, String?) async throws -> CallRecordDTO) async throws -> (CallRecordDTO, Bool) {
        do {
            return (try await start(talk, ring), ring != nil)
        } catch APIError.server(let code, let detail) where code == 409 && !PricePause.says(detail) {
            var next = talk
            if let other = await listed() {
                next = other
                do {
                    return (try await start(next, ring), ring != nil)
                } catch APIError.server(let code, let detail) where code == 409 && ring != nil && !PricePause.says(detail) {}
            } else if ring == nil {
                throw APIError.server(status: code, detail: detail)
            }
            return (try await start(next, nil), false)
        }
    }

    /// The bot's conversation the call belongs to: the one the ring named, else its main one, else its oldest,
    /// else a new one (bot_attention.py: target_for picks the same way).
    private func conversationID(_ client: APIClient, botID: String, known: String?) async throws -> String {
        if let known, !known.isEmpty { return known }
        let list = try await client.agentThreads(botID)
        if let main = list.mainId, !main.isEmpty { return main }
        if let oldest = (list.threads ?? []).min(by: { ($0.createdAt ?? 0, $0.id) < ($1.createdAt ?? 0, $1.id) }) {
            return oldest.id
        }
        return try await client.agentCreateThread(botID).id
    }

    /// Ring ids are 32 lowercase hex characters (call_routes.py: Start.ring_id).
    static func isRingID(_ value: String) -> Bool {
        value.count == 32 && value.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// CallKit gave the audio back. Also while the set-up's own start is still on its way (a deactivate and an
    /// activate in between): this start then runs after that suspend, so the engine ends up running.
    private func resumeAudio() {
        guard let audio, !audioRunning, audioAllowed else { return }
        let mine = epoch
        Task {
            do {
                try await audio.start()
                // CallKit took the audio again while it started: its didDeactivate already suspended the engine.
                guard self.current(mine), self.audioAllowed else { return }
                self.audioRunning = true
                CallCenter.shared.applySpeakerRoute()
                if self.line == "Paused. Another call has the audio." { self.line = nil }
                self.listen()
                self.scheduleFlush()
            } catch {
                if self.current(mine) { self.fail("The call audio could not come back. End the call and try again.") }
            }
        }
    }

    // MARK: Ending

    /// The call cannot go on: stop everything and end the call now, saying why. The call screen stays up with that
    /// line and Try again (CallCenter keeps the failure), so nothing is left ringing or holding the audio meanwhile.
    private func fail(_ message: String) {
        guard callID != nil, phase != .ending else { return }
        teardown()
        line = message
        level = 0
        phase = .ending
        CallCenter.shared.endFromCall(failure: message)
    }

    /// A transcription or a turn failed: say so in the error line. Three in a row and the call cannot go on.
    private func stepFailed(_ message: String) {
        failureStreak += 1
        if failureStreak >= 3 {
            fail(message)
            return
        }
        line = message
        errorLine = message
    }

    /// A transcription or a turn worked: the streak is over, and its error line goes.
    private func stepWorked() {
        failureStreak = 0
        if let errorLine, line == errorLine { line = nil }
        errorLine = nil
    }

    /// At most `limit` Unicode code points: the desktop counts a text's length that way (pydantic's max_length),
    /// not in Swift's characters, so an emoji or an accent can never push a text past its limit.
    nonisolated static func clip(_ text: String, _ limit: Int) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.prefix(limit))
        return String(scalars)
    }

    /// The desktop ended the call (or no longer has it).
    private func endedByDesktop() {
        recordEnded = true
        CallCenter.shared.endFromCall(failure: nil)
    }

    /// The call hangs up from this side (idle too long, or the bot asked to end it).
    private func hangUp() {
        CallCenter.shared.endCall()
    }

    /// Stops the audio and every task, and posts the end once. Leaves `callID` and the line for the caller.
    private func teardown() {
        epoch += 1
        active = false
        for task in [setupTask, eventsTask, pollTask, watchTask, approvalTask, turnTask, transcribeTask, flushTimer] { task?.cancel() }
        approver.close()
        share.stop(tell: nil, client: nil)
        share.offered = false
        micOpened = nil; speechBegan = nil; voiceEnded = nil; askedLast = false
        openTurn = nil; takenBack = nil; sound = nil; saidUntil = nil; askedAbout = []; again = false
        setupTask = nil; eventsTask = nil; pollTask = nil; watchTask = nil; approvalTask = nil; turnTask = nil; transcribeTask = nil; flushTimer = nil
        for task in chores.values { task.cancel() }
        chores = [:]
        cancelSpeech()
        synthesizer = nil
        audio?.close()
        audio = nil
        audioRunning = false
        if let id = recordID, let client {
            if !recordEnded { Self.endRecord(id, client: client) }
            Self.followSummary(id, client: client)
        }
        recordEnded = true
        recordID = nil
        caption = nil; captionIsYou = false; speaking = nil; roomVoices = [:]
        audioQueue = []; texts = []; batchTyped = false; batchSpoken = false; workUpdates = []; announced = []; deferredReply = nil
        work = CallWork()
        speechActive = false; transcribing = false; dispatching = false; voiceBusy = false; flushQueued = false
        endWhenQuiet = false; openingRunning = false; turnFailures = 0; revision += 1
        failureStreak = 0; errorLine = nil; replyPending = false
        utterance = (false, false)
        mode = .preparing
    }

    /// POST /end once, with a little background time so a locked phone can finish sending it (10 second timeout).
    private static func endRecord(_ id: String, client: APIClient) {
        let hold = BackgroundHold()
        hold.id = UIApplication.shared.beginBackgroundTask(withName: "End a call") { hold.end() }
        Task {
            try? await client.callEnd(id)
            hold.end()
        }
    }

    /// The desktop writes the call's summary into its conversation some seconds after the end and sends no event for it
    /// (agent_calls.py: schedule_summary), so the record is asked until it is there, as the desktop's own page does.
    private static func followSummary(_ id: String, client: APIClient) {
        Task {
            var shown = false
            for look in 0..<60 {
                // A short call's summary is there quickly, a long one's takes a slow desktop minutes.
                try? await Task.sleep(for: .seconds(look < 5 ? 1 : look < 30 ? 3 : 6))
                guard let record = try? await client.callStatus(id) else { continue }
                if record.summaryState == "saved" || record.summaryState == "failed" {
                    if let parent = record.parentId { ChatStore.shared.callSummarySaved(in: parent) }
                    return
                }
                if record.linesSaved == true, !shown, let parent = record.parentId {
                    shown = true
                    ChatStore.shared.callSummarySaved(in: parent)
                }
            }
        }
    }

    /// A short request that must not outlive the call.
    private func chore(_ work: @escaping @MainActor () async -> Void) {
        let key = UUID()
        chores[key] = Task {
            await work()
            self.chores[key] = nil
        }
    }

    // MARK: Keeping the call alive

    /// The web client's poll: at once, then every 2 seconds, from the moment the record exists (through the preparing),
    /// which is also the desktop's keep-alive (a call unseen for 90 seconds is ended there). Finished work is
    /// announced, and a call the desktop ended ends here. One slow or failed poll is not a lost desktop: the call ends
    /// only after two or more misses in a row and 20 seconds without an answer.
    private func keepAlive(_ mine: Int) async {
        var misses = 0
        while current(mine) {
            guard let client, let id = recordID else { return }
            do {
                let record = try await client.callStatus(id)
                guard current(mine) else { return }
                lastContact = Date()
                misses = 0
                if modelWords != record.modelWords { modelWords = record.modelWords }
                if record.ended == true {
                    endedByDesktop()
                    return
                }
                var known = self.work
                known.read(record.jobs ?? [])
                if self.work != known { self.work = known }
                for job in record.jobs ?? [] where !["ready", "running"].contains(job.status ?? "") {
                    announceWork(job.taskId)
                }
            } catch is CancellationError {
                return
            } catch APIError.unauthorized {
                guard current(mine) else { return }
                Connection.shared.note(APIError.unauthorized)
                fail("This \(Device.noun) is no longer paired with your desktop.")
                return
            } catch APIError.server(let code, _) where code == 404 {
                guard current(mine) else { return }
                endedByDesktop()
                return
            } catch {
                guard current(mine) else { return }
                misses += 1
                if misses >= 2, Date().timeIntervalSince(lastContact) >= 20 {
                    fail("Lost the connection to your desktop.")
                    return
                }
            }
            if active, Date().timeIntervalSince(lastActivity) > Double(idleMinutes) * 60, !voiceBusy, !speechActive {
                hangUp()
                return
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// The call's push channel: finished work, text typed in the bot's chat, and the bot asking to end.
    private func watch(_ mine: Int) async {
        var quick = 0
        while current(mine) {
            guard let client, let id = recordID else { return }
            let opened = Date()
            do {
                for try await data in try client.callLines("/api/agent-calls/\(id)/watch", json: [:], idle: 60, limit: 3600) {
                    guard current(mine) else { return }
                    guard let event = try? KJSON.decode(CallLineDTO.self, from: data) else { continue }
                    switch event.type {
                    case "work":
                        if let task = event.taskId { announceWork(task) }
                    case "typed":
                        if active, let text = event.text, !text.isEmpty {
                            texts.append(Self.clip(text, 2000))
                            scheduleFlush()
                        }
                    case "end":
                        endWhenQuiet = true
                        if mode != .speaking, !voiceBusy { endSoon(after: 1.2) }
                    default:
                        break
                    }
                }
            } catch {
                // Reconnect below; the poll is the fallback.
            }
            guard current(mine) else { return }
            quick = Date().timeIntervalSince(opened) < 1 ? quick + 1 : 0
            if quick >= 5 { return }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func announceWork(_ taskID: String) {
        if work.isRunning { work.finished(taskID) }
        guard active, !announced.contains(taskID), announced.count < 50 else { return }
        announced.insert(taskID)
        workUpdates.append(taskID)
        scheduleFlush()
    }

    private func endSoon(after seconds: Double) {
        let mine = epoch
        chore {
            try? await Task.sleep(for: .seconds(seconds))
            guard self.current(mine), self.endWhenQuiet, self.active, self.mode != .speaking, !self.voiceBusy else { return }
            self.hangUp()
        }
    }

    // MARK: Audio events

    private func handle(_ event: CallAudioEvent) {
        switch event {
        case .micLevel(let value):
            if mode != .speaking, mode != .paused, !muted { level = value }
        case .playLevel(let value):
            if mode == .speaking { level = value }
        case .speechStarted:
            guard active, !muted, !approver.deaf else { return }
            speechBegan = Date()
            if !utterance.during { utterance = (mode == .speaking || mode == .thinking || voiceBusy, false) }
            if mode == .speaking { overVoice = true }
            speechActive = true
            beginSound()
            early = nil
            covered = nil
            lastEarly = ""
        case .hearEarly(let id, let wav):
            hearEarly(id, wav: wav)
        case .covered(let id):
            covered = early?.id == id ? early?.words : nil
        case .utterance(let wav, let endpointMs):
            segmentEnded(wav, quiet: Double(endpointMs) / 1000)
        case .askTurn(let id, let wav):
            askTurn(id, wav: wav)
        case .bargeDuck:
            // The engine pauses and resumes the bot's voice itself, on its own queue.
            break
        case .bargeClear(let wav):
            shortSound(wav)
        case .bargeIn:
            talkedOver()
        case .sentenceBegan(let generation, let index):
            guard generation == playGeneration, sentences.indices.contains(index) else { return }
            if approver.stage != .reading { openSounded = true }
            sentences[index].began = true
            if times.heard(turnTimes) { turnTimes = CallTimes.Turn() }
            showCaption(index)
            if active, mode != .speaking {
                setMode(.speaking)
            }
        case .voiceDry(let generation, let dry):
            guard generation == playGeneration else { return }
            voiceDry = dry
        case .replyPlayed(let generation):
            guard generation == playGeneration else { return }
            replyEnded()
        case .deviceSentenceDone(let generation, let index, let ok):
            guard generation == playGeneration, sentences.indices.contains(index), !sentences[index].done else { return }
            sentences[index].done = true
            if !ok { line = "This \(Device.noun)'s voice could not speak. Set up Kairos Voice on your desktop." }
            pump()
        case .playbackLost(let generation):
            guard generation == playGeneration, active, mode == .speaking || voiceBusy else { return }
            if approver.stage == .reading {
                // An approval's read-back is no reply: nothing is told to the desktop, and nothing is offered.
                approver.readingEnded(whole: false)
                return
            }
            interruptReply(spoken: false)
        case .interrupted:
            audioRunning = false
            line = "Paused. Another call has the audio."
            hold()
        case .resumed:
            guard audioAllowed else { return }
            audioRunning = true
            CallCenter.shared.applySpeakerRoute()
            if line == "Paused. Another call has the audio." { line = nil }
            listen()
            scheduleFlush()
        case .notice(let message):
            line = message
        case .failed(let message):
            // The engine is stopped or has no microphone: the call cannot go on, so it ends, honestly.
            fail(message)
        }
    }

    /// The call is on hold (CallKit took the audio, or another app interrupted it): nothing is captured, no turn
    /// runs, and the screen says "On hold". A reply on its way is stopped and the desktop is told how much of it was
    /// heard. What was said and not yet sent waits for the audio to come back.
    private func hold() {
        // Capture stops and the segmenter forgets the half-said sentence, so no end of it will ever come.
        speechActive = false
        utterance = (false, false)
        overVoice = false
        guard active else { return }
        loseSound()
        if voiceBusy || replyPending {
            sendInterrupt(spoken: false, heard: heardNow())
            voiceBusy = false
            openingRunning = false
            revision += 1
            // Utterances already cut still count; only the reply is dropped.
            let next = revision
            audioQueue = audioQueue.map { Utterance(wav: $0.wav, revision: next, during: false, asked: false, approval: $0.approval, short: $0.short, said: $0.said, times: $0.times, early: $0.early, sound: $0.sound, began: $0.began) }
            turnTask?.cancel()
        }
        stopPlayback()
        setMode(.paused)
    }

    private func setMode(_ next: Mode) {
        mode = next
        if [.speaking, .thinking, .transcribing].contains(next) { lastActivity = Date() }
        level = 0
        applyMicrophone()
        updatePhase()
    }

    /// The microphone listens in every state but speaking, paused and preparing. While the bot speaks it stays open
    /// to notice the person talking over it (barge-in). Muted, it is off.
    private func applyMicrophone() {
        let duplex = active && !muted && audioRunning && mode == .speaking
        // While an approval is read out, and just after, it is off altogether: the phone must not hear its own phrase.
        let enabled = active && !muted && audioRunning && !approver.deaf && (duplex || ![.speaking, .paused, .preparing].contains(mode))
        if !enabled { micOpened = nil } else if micOpened == nil { micOpened = Date() }
        audio?.setCapture(enabled: enabled, barge: duplex && enabled)
    }

    private func updatePhase() {
        guard phase != .ending, callID != nil else { return }
        switch mode {
        case .preparing: phase = .connecting
        case .listening: phase = .listening
        case .transcribing, .thinking: phase = openingRunning ? .opening : .thinking
        case .speaking: phase = openingRunning ? .opening : Self.shownSpeaking(long: quietLong, held: waiting != nil, dry: voiceDry)
        case .paused: phase = .paused
        }
        // A Chats call's Live Activity follows its state (Call B). Bot calls keep "On a call" as before.
        if CallCenter.shared.session?.chatCall == true, let step = status(botName: "Kairos", muted: muted) {
            LiveActivities.shared.updateCall(step: step)
        }
    }

    /// What the screen says inside an answer: held for a sound it listens, with nothing left to say it thinks.
    static func shownSpeaking(long: Bool, held: Bool, dry: Bool) -> Phase {
        !long ? .speaking : held ? .listening : dry ? .thinking : .speaking
    }

    /// A gap under 0.4 s between sentences keeps "speaking".
    private func quietChanged() {
        guard waiting != nil || voiceDry else {
            quietTick += 1
            if quietLong { quietLong = false; updatePhase() }
            return
        }
        if quietLong { updatePhase(); return }
        quietTick += 1
        let mine = epoch, tick = quietTick
        chore {
            try? await Task.sleep(for: .seconds(0.4))
            guard self.current(mine), self.quietTick == tick else { return }
            self.quietLong = true
            self.updatePhase()
        }
    }

    /// Back to listening, unless the call is on hold (no audio): then it stays paused and says so.
    private func listen() {
        guard active else { return }
        setMode(audioRunning ? .listening : .paused)
    }

    // MARK: Your turn

    private func segmentEnded(_ wav: Data?, quiet: Double) {
        speechActive = false
        let spoke = utterance, began = speechBegan, over = overVoice
        utterance = (false, false)
        speechBegan = nil
        overVoice = false
        let first = covered
        covered = nil
        let number = sound
        sound = nil
        guard active, !muted, !approver.deaf else {
            settle(number, .nothing)
            return
        }
        // Too short to be speech.
        if wav == nil { settle(number, .nothing) }
        // Too short to be speech: the bot goes on.
        if wav == nil, let waiting {
            audio?.notAPerson(sure: false)
            goOn(waiting.id)
        }
        if let wav {
            // A desktop that is behind: a short sound over the voice goes first, and it is told as unread.
            if quickTurns, audioQueue.count >= 6, let at = audioQueue.firstIndex(where: \.short) {
                settle(audioQueue.remove(at: at).sound, .unread)
            }
            if audioQueue.count >= 6 {
                line = "Speech is arriving faster than your desktop can follow. The microphone is muted while it catches up."
                if !CallCenter.shared.muted { CallCenter.shared.toggleMute() }
                return
            }
            // The segmenter keeps the last 0.46 seconds before the start it reports, but none from before it was open.
            let from = began.map { max($0.addingTimeInterval(-0.46), micOpened ?? .distantPast) }
            audioQueue.append(Utterance(wav: wav, revision: revision, during: spoke.during, asked: spoke.asked,
                                        approval: approver.spoken(from: from, over: over, voiceEnded: voiceEnded, asked: askedLast),
                                        over: waiting?.id, times: CallTimes.Turn(spoken: Date().addingTimeInterval(-quiet), decided: Date()),
                                        early: first, sound: number ?? 0, began: began))
            if let number, openTurn?.sounds.contains(number) == true { waitFor(number) }
            if let waiting { hurry(waiting.id) }
            transcribeQueued()
        }
        scheduleFlush()
    }

    private func transcribeQueued() {
        guard !transcribing, active else { return }
        transcribing = true
        let mine = epoch
        transcribeTask = Task { await self.transcribeLoop(mine) }
    }

    private func transcribeLoop(_ mine: Int) async {
        while active, current(mine), !audioQueue.isEmpty, let client {
            let item = audioQueue.removeFirst()
            if item.revision != revision { continue }
            reading = item
            var failed = false
            // Whatever it was, a turn that waits for this sound hears of it.
            defer {
                reading = nil
                if current(mine) { settle(item.sound, failed ? .unread : .nothing) }
            }
            if !voiceBusy, audioRunning, waiting == nil, !item.short { setMode(.transcribing) }
            // An approval is waiting for its answer: these words may be it. The desktop decides, and an answer never goes
            // to the bot. Anything else goes on below as usual.
            if let spoken = item.approval, await approver.hear(item.wav, spoken) == .answer {
                guard active, current(mine) else { return }
                if let over = item.over { goOn(over) }
                continue
            }
            guard active, current(mine) else { return }
            if item.revision != revision { continue }
            do {
                // Never asked twice about the same sound; no words the first time, and the whole of it is heard once more.
                var words = await item.early?.value ?? ""
                if words.isEmpty {
                    let heard = try await client.speechTranscribe(wav: item.wav, model: speechModel, backend: "auto")
                    words = (heard.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                guard active, current(mine), revision == item.revision else { continue }
                stepWorked()
                let text = words
                // A short sound over the bot's voice, which went on meanwhile: "no" or "stop" ends it now, the rest changes nothing.
                if item.short {
                    guard isWords(text, item, over: item.said) else { continue }
                    if waiting == nil, mode == .speaking { takeTheFloor(heard: heardNow()) }
                }
                // Said over the bot's voice while that waits: words stop it, anything else lets it go on.
                else if let over = item.over, let waiting, waiting.id == over {
                    guard isWords(text, item, over: waiting.heard) else {
                        goOn(over)
                        continue
                    }
                    takeTheFloor(heard: waiting.heard)
                }
                // A nod over the bot's voice ("mm-hm") is not a turn: nothing is sent, nothing interrupts.
                else if !text.isEmpty, item.during, Backchannel.isBackchannel(text, asked: item.asked) { continue }
                if let spoken = item.approval, approver.keeps(text, spoken) { continue }
                if !text.isEmpty {
                    if quickTurns, !goesWithOpenTurn(text, item) { continue }
                    texts.append(text)
                    batchSpoken = true
                    var times = item.times
                    times.words = Date()
                    nextTimes = times
                    captionTask?.cancel()
                    caption = CallCaption.parts(text).last; captionIsYou = true
                    if mode == .speaking {
                        // A reply already fully sent is being cut off in the person's ears: the desktop keeps only
                        // what was heard. One still streaming is held back instead (runTurn defers it).
                        if !voiceBusy { sendInterrupt(spoken: true, heard: heardNow()) }
                        stopPlayback()
                        listen()
                    }
                    // More may still be on its way: a whole sentence goes early.
                    if quickTurns { scheduleFlush() }
                }
            } catch is CancellationError {
                return
            } catch {
                failed = true
                if current(mine), let over = item.over { goOn(over) }
                if active, current(mine), item.revision == revision { stepFailed(APIError.plain(error)) }
            }
        }
        guard current(mine) else { return }
        transcribing = false
        if active {
            if !voiceBusy, !speechActive, mode != .speaking { listen() }
            scheduleFlush()
        }
    }

    /// Quick turns: the words up to a short pause. A whole sentence ends the turn sooner, and at once when a later
    /// pause finds the same words. A failure says nothing: the utterance is then heard when it ends, as before.
    private func hearEarly(_ id: Int, wav: Data) {
        guard quickTurns, active, let client else { return }
        let mine = epoch, model = speechModel
        let words = Task<String?, Never> {
            let heard = try? await client.speechTranscribe(wav: wav, model: model, backend: "auto")
            let text = (heard?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            if self.current(mine), self.early?.id == id {
                let same = text == self.lastEarly && !Backchannel.leavesOpen(text)
                self.lastEarly = text
                if same || Backchannel.isWhole(text) { self.audio?.whole(id, sure: same) }
            }
            return text
        }
        early = (id, words)
    }

    /// Smart Turn: ask the desktop whether a pause ends the sentence. No answer within 700 ms is no opinion, and
    /// the ordinary silence wait ends the turn (turnEndpoint.js). Off for good when it is not set up or keeps failing.
    private func askTurn(_ id: Int, wav: Data) {
        guard smartTurn, active, let client, let audio else { return }
        let mine = epoch
        chore {
            do {
                let answer = try await client.speechTurn(wav: wav, timeout: 0.7)
                guard self.current(mine) else { return }
                self.turnFailures = 0
                if answer.available == false {
                    self.smartTurn = false
                    audio.setSmartTurn(false)
                    return
                }
                audio.verdict(id, complete: answer.complete ?? true)
            } catch {
                guard self.current(mine) else { return }
                self.turnFailures += 1
                if self.turnFailures >= 3 {
                    self.smartTurn = false
                    audio.setSmartTurn(false)
                }
            }
        }
    }

    /// Sound held over the bot's voice, which the engine has already paused and keeps paused while it records what is said.
    /// Nothing is cancelled until that is known to be words: a cough, a "mm-hm" or the bot's own voice heard back used to
    /// stop the reply for good.
    private func talkedOver() {
        guard active, !approver.deaf else { return }
        speechActive = true
        beginSound()
        guard waiting == nil else { return }
        guard mode == .speaking || voiceBusy || replyPending else {
            audio?.carryOn()
            return
        }
        let heard = heardNow()
        overVoice = true
        utterance = (true, Backchannel.endsInQuestion(heard))
        waitings += 1
        waiting = (waitings, heard)
    }

    /// The voice paused for a moment and has gone on: what was said decides. Never an answer to an approval, it is too short.
    private func shortSound(_ wav: Data) {
        guard active, !muted, !approver.deaf, mode == .speaking, waiting == nil, audioQueue.count < 3 else { return }
        let said = heardNow()
        audioQueue.append(Utterance(wav: wav, revision: revision, during: true, asked: Backchannel.endsInQuestion(said), short: true, said: said,
                                    times: CallTimes.Turn(spoken: Date(), decided: Date())))
        transcribeQueued()
    }

    /// Whether what was said over the voice is a turn. The microphone's watch learns from what was not a person.
    private func isWords(_ text: String, _ item: Utterance, over said: [String]) -> Bool {
        let found = Backchannel.over(text, asked: item.asked, spoken: said, names: names, short: item.short)
        if found == .echo || found == .noise { audio?.notAPerson(sure: found == .echo) }
        return found == .turn
    }

    /// Something longer than a short sound is still to be read: the person may be talking on.
    private var wordsComing: Bool { audioQueue.contains { !$0.short } || reading.map { !$0.short } == true }

    /// It was no turn: the bot goes on where its voice waits.
    private func goOn(_ id: Int) {
        guard let waiting, waiting.id == id else { return }
        self.waiting = nil
        audio?.carryOn()
    }

    /// A desktop too slow to say what was heard must not keep the bot silent. Words that arrive later still stop it.
    private func hurry(_ id: Int) {
        let mine = epoch
        chore {
            try? await Task.sleep(for: .seconds(4))
            guard self.current(mine) else { return }
            self.goOn(id)
        }
    }

    /// Real words over the bot's voice: it stops now, the desktop is told what was heard of the reply, and what was said
    /// after them is still the person's turn.
    private func takeTheFloor(heard: [String]) {
        waiting = nil
        sendInterrupt(spoken: true, heard: heard)
        voiceBusy = false
        revision += 1
        let next = revision
        audioQueue = audioQueue.map { item in
            Utterance(wav: item.wav, revision: next, during: item.during, asked: item.asked, approval: item.approval, short: item.short, said: item.said, times: item.times, early: item.early)
        }
        texts = []; batchTyped = false; batchSpoken = false; deferredReply = nil
        openTurn = nil; takenBack = nil
        turnTask?.cancel()
        stopPlayback()
        listen()
    }

    // MARK: A turn that is still open (call_quick_turns)

    private func beginSound() {
        guard sound == nil else { return }
        sounds += 1
        sound = sounds
        openTurn?.began(sounds)
    }

    /// The sound going on will never be read: the call is on hold or muted.
    private func loseSound() {
        let number = sound
        sound = nil
        settle(number, .unread)
    }

    /// What a sound was, as far as the open turn waits for it.
    private func settle(_ number: Int?, _ was: CallOpenTurn.Answer, please: String? = nil) {
        guard let number, var turn = openTurn, turn.sounds.contains(number) else { return }
        let waited = turn.sounds
        let step = turn.known(number, was, please: please)
        openTurn = turn
        if step == .unread { askedAbout.formUnion(waited) }
        if let step { tell(turn, step) }
    }

    private func tell(_ turn: CallOpenTurn, _ was: CallOpenTurn.Answer) {
        guard let client, let id = recordID else { return }
        let please = turn.extra.joined(separator: " ")
        chore {
            // A lost "nothing" is sent once more: a change waits for it.
            let told = try? await client.callLeftover(id, requestID: turn.id, was: was, text: please)
            if told == nil, was == .nothing { _ = try? await client.callLeftover(id, requestID: turn.id, was: was, text: please) }
        }
    }

    /// A sound that is over and not read yet: "late" after 1.5 s, "unread" after 4 s.
    private func waitFor(_ number: Int) {
        guard let id = openTurn?.id else { return }
        let mine = epoch
        chore {
            try? await Task.sleep(for: .seconds(CallOpenTurn.slowAfter))
            guard self.current(mine), var turn = self.openTurn, turn.id == id else { return }
            let step = turn.isSlow(number)
            self.openTurn = turn
            if let step { self.tell(turn, step) }
            try? await Task.sleep(for: .seconds(CallOpenTurn.unreadAfter - CallOpenTurn.slowAfter))
            guard self.current(mine), self.openTurn?.id == id else { return }
            self.settle(number, .unread)
        }
    }

    /// The turn just sent stays open for 0.6 s: the person may go on.
    private func listenAfter(_ id: String) {
        let mine = epoch
        chore {
            try? await Task.sleep(for: .seconds(CallOpenTurn.window))
            guard self.current(mine), var turn = self.openTurn, turn.id == id else { return }
            let step = turn.close()
            self.openTurn = turn
            if let step { self.tell(turn, step) }
        }
    }

    /// Words recognized while a turn is open. False: they are no turn of their own.
    private func goesWithOpenTurn(_ text: String, _ item: Utterance) -> Bool {
        let nothing = Backchannel.isCourtesy(text) || [.nod, .noise].contains(Backchannel.over(text, asked: item.asked, spoken: [], names: names, short: item.short))
        // Read after Kairos asked for it: an "okay" or a noise is no answer to that question.
        if nothing, askedAbout.contains(item.sound) { return false }
        guard let turn = openTurn, item.over == nil, !item.short else { return true }
        let waited = turn.sounds.contains(item.sound)
        let adds = !openSounded && CallOpenTurn.joins(began: item.began, ended: saidUntil)
        guard waited || adds else { return true }
        // "Please" after the request starts no second turn.
        if Backchannel.isCourtesy(text), !item.asked {
            settle(item.sound, .nothing, please: text)
            return false
        }
        if waited, nothing { return false }
        if openSounded { goOver() } else { takeBack(turn) }
        return true
    }

    /// Nothing of the answer has sounded and the person went on: the turn is taken back, and both halves go as one.
    private func takeBack(_ turn: CallOpenTurn) {
        guard let client, let id = recordID else { return }
        openTurn = nil
        again = true
        let old = turnTask, heard = heardNow()
        let free = Task {
            let ok = (try? await client.callLeftover(id, requestID: turn.id, was: .words, heard: heard)) ?? false
            old?.cancel()
            return ok
        }
        let returned = ([turn.text] + turn.extra).joined(separator: " ")
        takenBack = (free, returned, replyNumber)
        dropReply()
        texts.insert(returned, at: 0)
        batchSpoken = true
        deferredReply = nil
    }

    /// Some of the answer was heard: what they say now is a turn of its own, and a change that still waits is not made.
    private func goOver() {
        sendInterrupt(spoken: true, heard: heardNow())
        openTurn = nil
        deferredReply = nil
        turnTask?.cancel()
        dropReply()
    }

    private func dropReply() {
        voiceBusy = false
        revision += 1
        let next = revision
        audioQueue = audioQueue.map { item in
            Utterance(wav: item.wav, revision: next, during: item.during, asked: item.asked, approval: item.approval, short: item.short, said: item.said, times: item.times, early: item.early, sound: item.sound, began: item.began)
        }
        stopPlayback()
        listen()
    }

    /// The sounds a whole sentence may go ahead of: each over, none over the bot's voice or answering an approval.
    private func soundsToGoAheadOf() -> Set<Int>? {
        guard quickTurns, !again, !speechActive, !batchTyped, CallCenter.shared.session?.room == nil,
              let last = texts.last, Backchannel.isWhole(last) else { return nil }
        let behind = audioQueue + (reading.map { [$0] } ?? [])
        // What has been read is in `texts` already, its item still being closed.
        let unread = behind.filter { $0.revision == revision }
        guard !unread.isEmpty, unread.allSatisfy({ $0.over == nil && !$0.short && $0.approval == nil && CallOpenTurn.joins(began: $0.began, ended: saidUntil) }) else { return nil }
        return Set(unread.map(\.sound))
    }

    /// Who the call is with: a name said over the voice always counts.
    private var names: [String] {
        let session = CallCenter.shared.session
        return ["Kairos", session?.bot.name ?? "", speaking?.name ?? ""] + (session?.room?.members.map(\.name) ?? [])
    }

    /// Stop the reply for good (the audio route changed under it), as the web's Interrupt does.
    private func interruptReply(spoken: Bool) {
        let heard = (mode == .speaking || voiceBusy) ? heardNow() : nil
        sendInterrupt(spoken: spoken, heard: heard)
        voiceBusy = false
        revision += 1
        audioQueue = []; texts = []; batchTyped = false; batchSpoken = false; deferredReply = nil
        openTurn = nil; takenBack = nil
        turnTask?.cancel()
        stopPlayback()
        listen()
        scheduleFlush()
    }

    private func sendInterrupt(spoken: Bool, heard: [String]?) {
        guard let client, let id = recordID else { return }
        let reply = replyNumber
        chore { try? await client.callInterrupt(id, spoken: spoken, heard: heard, reply: reply) }
    }

    // MARK: Live video

    /// The camera, from the call's + menu.
    func showCamera() async {
        guard active else { return }
        await share.begin()
    }

    func hideCamera() { share.stop(tell: recordID, client: client) }

    // MARK: Approving by voice

    /// Runs only on a desktop that takes an answer by voice. Looks for the approval waiting in this conversation a few
    /// times a second, and keeps the read-back, the microphone and the listening in step.
    private func watchApprovals(_ mine: Int) async {
        // A room's approvals are answered on their own cards: each belongs to one bot's work, not to the call.
        guard CallCenter.shared.session?.room == nil else { return }
        guard let client, (try? await client.callVoiceFeatures())?.voiceApproval == true, current(mine) else { return }
        if let session = CallCenter.shared.session, !session.chatCall, !session.bot.id.isEmpty {
            // The bot's own waiting cards arrive once its conversation has been read.
            let chat = ChatStore.shared.botChat(session.bot.id)
            if chat.threadID == nil { await chat.load(thread: session.chatID) }
            guard current(mine) else { return }
        }
        approver.open(
            desk: CallApprover.Desk(
                offer: { id in
                    guard let client = Connection.shared.client, let call = self.recordID else { throw APIError.notPaired }
                    return try await client.callApprovalOffer(call, requestID: id)
                },
                hear: { heard in
                    guard let client = Connection.shared.client, let call = self.recordID else { throw APIError.notPaired }
                    return try await client.callApprovalHear(call, heard: heard)
                }),
            ear: ear,
            call: CallApprover.Call(
                read: { words in self.readApproval(words) },
                stopReading: {
                    guard self.active, self.mode == .speaking else { return }
                    self.stopPlayback()
                    self.listen()
                },
                changed: {
                    self.applyMicrophone()
                    self.scheduleFlush()
                }))
        earReady = false
        askingEar = false
        var nextLook = Date.distantPast
        while current(mine) {
            let request = Self.waitingApproval(CallCenter.shared.session)
            if request != nil, !earReady, !askingEar, Date() >= nextLook {
                askingEar = true
                nextLook = Date().addingTimeInterval(3)
                // The permission question can only be asked while the app is on screen.
                let ask = UIApplication.shared.applicationState == .active
                chore {
                    self.earReady = await self.ear.ready(ask: ask)
                    self.askingEar = false
                }
            }
            let free = mode == .listening && !voiceBusy && !dispatching && !speechActive && !transcribing
                && audioQueue.isEmpty && texts.isEmpty && deferredReply == nil
            approver.tick(request: request, canHear: active && !muted && audioRunning && earReady, floorFree: free)
            if deferredReply != nil || !workUpdates.isEmpty { scheduleFlush() }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Says an approval's read-back in the call's own voice. It is not a reply: cutting it off tells the desktop nothing.
    private func readApproval(_ words: String) {
        guard active else { return }
        say(KeptReply(text: words, pieces: []))
        replyPending = false
    }

    // MARK: The bot's turn

    private func scheduleFlush() {
        guard active, !flushQueued else { return }
        flushQueued = true
        let mine = epoch
        Task {
            guard self.current(mine) else { return }
            self.flushQueued = false
            self.flushText()
        }
    }

    /// Send what was said (or a finished piece of work, or the ring's opening) once nothing else is going on.
    private func flushText() {
        // On hold nothing is sent: it waits until the audio is back.
        guard active, audioRunning else { return }
        if texts.isEmpty, workUpdates.isEmpty, deferredReply == nil, !transcribing, audioQueue.isEmpty { return }
        if dispatching || voiceBusy || mode == .speaking { return }
        var ahead: Set<Int>?
        if speechActive || transcribing || !audioQueue.isEmpty {
            // call_quick_turns: a whole sentence goes while the sound after it is still being recognized.
            ahead = soundsToGoAheadOf()
            if ahead == nil { return }
        }
        // An approval is being read out: nothing else starts. While its answer is awaited, only the person's words do.
        if approver.deaf || (texts.isEmpty && approver.expectsAnswer()) { return }
        if texts.isEmpty, workUpdates.isEmpty {
            if let reply = deferredReply {
                deferredReply = nil
                say(reply)
            }
            return
        }
        // Stopped in the middle of a sentence: the person is thinking. What they say next joins it; if nothing comes, it goes as it is.
        if let last = texts.last, batchSpoken, !batchTyped, let spoken = nextTimes?.spoken, Backchannel.leavesOpen(last) {
            let left = Backchannel.openWait - Date().timeIntervalSince(spoken)
            if left > 0 {
                let mine = epoch
                chore {
                    try? await Task.sleep(for: .seconds(left))
                    if self.current(mine) { self.scheduleFlush() }
                }
                return
            }
        }
        let text = Self.clip(texts.joined(separator: " "), turnLimit)
        let work = text.isEmpty && !workUpdates.isEmpty ? workUpdates.removeFirst() : nil
        let typed = batchTyped && !batchSpoken
        texts = []; batchTyped = false; batchSpoken = false
        guard !text.isEmpty || work != nil else { return }
        // A new turn before the ready answer sounded: the desktop hears first that nobody heard it.
        let unheard = quickTurns ? deferredReply : nil
        let unheardNumber = replyNumber
        deferredReply = nil
        turnTimes = text.isEmpty ? CallTimes.Turn() : nextTimes ?? CallTimes.Turn()
        nextTimes = nil
        replyNumber = nil
        let mine = epoch, turn = revision
        dispatching = true
        if work == "ring-opening" { openingRunning = true }
        setMode(.thinking)
        voiceBusy = true
        resetSpeech()
        // Every spoken turn stays open for a moment; typed lines, finished work and rooms do not.
        let spokenTurn = quickTurns && !text.isEmpty && !typed && CallCenter.shared.session?.room == nil
        openTurn = spokenTurn ? CallOpenTurn(id: UUID().uuidString, text: text, early: ahead != nil, sounds: ahead ?? []) : nil
        openSounded = false
        if !text.isEmpty {
            again = false
            saidUntil = typed ? nil : turnTimes.spoken
        }
        let back = text.isEmpty ? nil : takenBack
        if back != nil { takenBack = nil }
        turnTask = Task {
            var words = text
            // The desktop had begun a change for the first half: it stands, and only what came after it is new.
            if let back, await !back.free.value, words.hasPrefix(back.text + " ") {
                words = String(words.dropFirst(back.text.count + 1))
                self.openTurn?.text = words
                await self.tellUnheard([], reply: back.reply)
            }
            if let unheard { await self.tellUnheard(unheard.heard, reply: unheardNumber) }
            guard !Task.isCancelled else {
                if self.current(mine) { self.dispatching = false; self.scheduleFlush() }
                return
            }
            if let open = self.openTurn {
                if open.early { open.sounds.forEach(self.waitFor) } else { self.listenAfter(open.id) }
            }
            await self.runTurn(text: words, work: work, mine: mine, turn: turn, typed: typed)
        }
    }

    /// Waited for 400 ms at most: a slow desktop must not hold the next turn back.
    private func tellUnheard(_ heard: [String], reply: Int?) async {
        guard let client, let id = recordID else { return }
        var told = false
        chore {
            try? await client.callInterrupt(id, spoken: true, heard: heard, reply: reply)
            told = true
        }
        for _ in 0..<8 where !told { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func runTurn(text: String, work: String?, mine: Int, turn: Int, typed: Bool = false) async {
        guard let client, let id = recordID else { return }
        let path: String
        var body: [String: Any] = [:]
        switch work {
        case "ring-opening"?: path = "/api/agent-calls/\(id)/opening"
        case let task?: path = "/api/agent-calls/\(id)/work/\(task)/update"
        case nil:
            path = "/api/agent-calls/\(id)/turn"
            // Said or typed here: Kip's page on this phone gets the panel (nothing happens without that page in front).
            KipHands.shared.claim(again: true)
            body = CallReply.turnBody(text, typed: typed, pieces: phrased, requestID: openTurn?.id ?? UUID().uuidString, open: openTurn)
        }
        var reply = CallReply()
        var deferred = false
        var heard: [String] = []
        // With the camera on, the bot sees how it looks as the person finishes speaking.
        if work == nil { await share.beforeTurn(id, client: client) }
        do {
            for try await data in try client.callLines(path, json: body, idle: 90, limit: 300) {
                guard active, current(mine), revision == turn else { break }
                guard let event = try? KJSON.decode(CallLineDTO.self, from: data) else { continue }
                if let number = event.generation { replyNumber = number }
                switch event.type {
                case "error":
                    throw APIError.server(status: 0, detail: event.message ?? "The conversation model failed. Check its connection on your desktop.")
                case "text", "speech":
                    let said = reply.take(event)
                    if turnTimes.first == nil, !deferred { turnTimes.first = Date() }
                    // The person is already talking again: keep the reply until they finish instead of talking over them.
                    // Over its voice it only waits; what they say decides.
                    if !deferred, waiting == nil, speechActive || wordsComing || !texts.isEmpty {
                        deferred = true
                        // The last sentence that began was cut: it is said again, those before it are not.
                        heard = Array(heardNow().dropLast())
                        turnTimes = CallTimes.Turn()
                        stopPlayback()
                    }
                    if !deferred {
                        switch said {
                        case .words(let delta)?: feedSpeech(delta)
                        case .piece(let piece)?: enqueuePiece(piece)
                        case nil: break
                        }
                    }
                case "speaker":
                    if let id = event.id, let bot = CallCenter.shared.session?.room?.member(id) {
                        speaking = bot
                        voice = roomVoices[id] ?? voice
                    }
                case "job":
                    self.work.started(event.job)
                case "notice":
                    if let message = event.message, !message.isEmpty { line = message }
                default:
                    break
                }
            }
            if active, current(mine), revision == turn {
                voiceBusy = false
                stepWorked()
                if deferred {
                    let rest = reply.rest(after: heard)
                    deferredReply = KeptReply(text: rest.text, pieces: rest.pieces, heard: heard)
                    openingRunning = false
                    listen()
                } else {
                    finishSpeech()
                }
            }
        } catch {
            if active, current(mine), revision == turn {
                voiceBusy = false
                openingRunning = false
                // A turn that failed is not one to add to.
                openTurn = nil
                stopPlayback()
                listen()
                if !(error is CancellationError) { stepFailed(APIError.plain(error)) }
            }
        }
        guard current(mine) else { return }
        dispatching = false
        if revision == turn { voiceBusy = false }
        scheduleFlush()
    }

    private func say(_ reply: KeptReply) {
        guard active, !reply.pieces.isEmpty || !reply.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            listen()
            return
        }
        setMode(.speaking)
        resetSpeech()
        if reply.pieces.isEmpty { feedSpeech(reply.text) } else { reply.pieces.forEach(enqueuePiece) }
        finishSpeech()
    }

    /// The reply finished playing.
    private func replyEnded() {
        guard active else { return }
        openingRunning = false
        replyPending = false
        waiting = nil
        voiceDry = false
        voiceEnded = Date()
        askedLast = Backchannel.endsInQuestion(sentences.last(where: \.began).map { [$0.raw] } ?? [])
        if approver.stage == .reading {
            approver.readingEnded(whole: !sentences.isEmpty && sentences.allSatisfy(\.began))
        }
        if mode == .speaking || (mode == .thinking && !voiceBusy) {
            if voiceBusy { setMode(.thinking) } else { listen() }
            scheduleFlush()
        } else {
            updatePhase()
        }
        if endWhenQuiet, !voiceBusy { endSoon(after: 0.4) }
    }

    // MARK: The bot's voice

    private func resetSpeech() {
        cancelSpeech()
        lastHeard = []
        replyPending = true
    }

    /// Stop the voice: the playing sentence, the queued ones and their downloads.
    private func stopPlayback() {
        if mode == .speaking { mode = .paused }
        cancelSpeech()
    }

    private func cancelSpeech() {
        if !sentences.isEmpty { lastHeard = heardNow() }
        if mode == .speaking || mode == .paused { voiceEnded = Date() }
        replyPending = false
        waiting = nil
        voiceDry = false
        captionTask?.cancel()
        playGeneration += 1
        audio?.cancelPlayback(generation: playGeneration)
        for task in fetches.values { task.cancel() }
        fetches = [:]
        synthesizer?.stopSpeaking(at: .immediate)
        sentences = []
        head = 0
        heldBytes = 0
        replyFinished = false
        replyEndSent = false
        chunker.reset()
        flushTimer?.cancel()
        flushTimer = nil
        if mode != .listening { level = 0 }
    }

    /// The sentences that began to play, as said: what the desktop keeps of a reply the person talked over.
    private func heardNow() -> [String] {
        sentences.isEmpty ? lastHeard : CallSentence.heard(sentences)
    }

    /// The words being said, a few lines at a time: a long sentence moves on with the voice instead of ending in "…".
    private func showCaption(_ index: Int) {
        captionTask?.cancel()
        let parts = CallCaption.parts(sentences[index].caption), generation = playGeneration
        guard let first = parts.first else { return }
        caption = first; captionIsYou = false
        guard parts.count > 1 else { return }
        captionTask = Task {
            for (at, part) in parts.enumerated().dropFirst() {
                // As long as its sound lasts, once all of it is here; until then as long as such words usually take.
                var spent = 0.0
                while true {
                    guard !Task.isCancelled, self.playGeneration == generation, self.sentences.indices.contains(index) else { return }
                    let sentence = self.sentences[index]
                    if spent >= CallCaption.seconds(parts, until: at, sound: sentence.done ? sentence.seconds : nil, pace: sentence.pace) { break }
                    try? await Task.sleep(for: .milliseconds(100))
                    if self.waiting == nil { spent += 0.1 }
                }
                self.caption = part
            }
        }
    }

    private func feedSpeech(_ delta: String) {
        for sentence in chunker.feed(delta) { enqueueSentence(sentence) }
        flushTimer?.cancel()
        let mine = epoch, generation = playGeneration
        // A sentence that already ends in punctuation goes after 100 ms without waiting for the next word.
        flushTimer = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, self.current(mine), self.playGeneration == generation else { return }
            for sentence in self.chunker.flushSentence() { self.enqueueSentence(sentence) }
        }
    }

    private func finishSpeech() {
        flushTimer?.cancel()
        flushTimer = nil
        for sentence in chunker.finish() { enqueueSentence(sentence) }
        replyFinished = true
        pump()
    }

    private func enqueueSentence(_ raw: String) {
        guard sentences.count < 200, let sentence = CallSentence(index: sentences.count, sentence: raw) else { return }
        sentences.append(sentence)
        launch()
    }

    /// A piece the desktop phrased goes in as it is: its cuts and its pace are the point.
    private func enqueuePiece(_ piece: CallPiece) {
        guard sentences.count < 200, let sentence = CallSentence(index: sentences.count, piece: piece) else { return }
        sentences.append(sentence)
        launch()
    }

    /// Start downloading the next sentences: up to three ahead for the desktop's voice, one at a time for the
    /// phone's own voice (its buffers go straight to the player).
    private func launch() {
        let ahead: Int
        if case .device = voice { ahead = 1 } else { ahead = 3 }
        guard head < sentences.count else { return }
        for index in head..<min(sentences.count, head + ahead) where !sentences[index].started {
            sentences[index].started = true
            switch voice {
            case .neural(let model, let name): fetchSentence(index, model: model, voice: name)
            case .device: speakOnPhone(index)
            }
        }
    }

    private func fetchSentence(_ index: Int, model: String, voice name: String) {
        guard let client else { return }
        let mine = epoch, generation = playGeneration, body = sentences[index].speakBody(model: model, voice: name)
        fetches[index] = Task {
            var rate: Double?
            var decoder = PCM16Decoder()
            var failed = false
            do {
                for try await data in try client.callLines("/api/agent-calls/speak", json: body,
                                                          idle: 30, limit: 120) {
                    guard self.current(mine), self.playGeneration == generation else { return }
                    guard let event = try? KJSON.decode(CallLineDTO.self, from: data) else { continue }
                    if event.error != nil { failed = true; break }
                    if let value = event.sampleRate { rate = value }
                    guard let audioText = event.audio else { continue }
                    guard let rate, let bytes = decoder.decode(audioText) else { failed = true; break }
                    self.deliver(index, bytes: bytes, rate: rate)
                }
                if decoder.incomplete { failed = true }
            } catch is CancellationError {
                return
            } catch {
                failed = true
            }
            guard self.current(mine), self.playGeneration == generation, self.sentences.indices.contains(index) else { return }
            if failed { self.line = "Voice playback failed. Check the voice in Kairos on your desktop." }
            self.fetches[index] = nil
            self.sentences[index].done = true
            self.pump()
        }
    }

    private func speakOnPhone(_ index: Int) {
        guard let audio else { return }
        let synthesizer = self.synthesizer ?? AVSpeechSynthesizer()
        self.synthesizer = synthesizer
        let generation = playGeneration, mine = epoch
        DeviceVoice.speak(sentences[index].text, with: synthesizer, into: audio, sentence: index, generation: generation)
        // A voice that never answers must not hold the call silent.
        chore {
            try? await Task.sleep(for: .seconds(15))
            guard self.current(mine), self.playGeneration == generation, self.sentences.indices.contains(index),
                  !self.sentences[index].done else { return }
            self.synthesizer?.stopSpeaking(at: .immediate)
            self.handle(.deviceSentenceDone(generation: generation, sentence: index, ok: false))
        }
    }

    /// Audio of one sentence: the sentence playing now goes to the player at once; a later one waits its turn.
    private func deliver(_ index: Int, bytes: Data, rate: Double) {
        guard sentences.indices.contains(index), let audio else { return }
        sentences[index].seconds += Double(bytes.count) / 2 / rate
        if index == head {
            audio.play(pcm16: bytes, rate: rate, sentence: index, generation: playGeneration)
        } else if heldBytes + bytes.count <= heldLimit {
            sentences[index].held.append((bytes, rate))
            heldBytes += bytes.count
        }
    }

    /// Play the sentences strictly in order: the head sentence's waiting audio goes out, and once it is all
    /// downloaded the next sentence becomes the head.
    private func pump() {
        guard let audio else { return }
        while head < sentences.count {
            for (bytes, rate) in sentences[head].held {
                audio.play(pcm16: bytes, rate: rate, sentence: head, generation: playGeneration)
                heldBytes -= bytes.count
            }
            sentences[head].held = []
            guard sentences[head].done else { break }
            audio.finishSentence(head, generation: playGeneration)
            head += 1
        }
        launch()
        if head >= sentences.count, replyFinished, !replyEndSent {
            replyEndSent = true
            audio.endReply(generation: playGeneration)
        }
    }
}
