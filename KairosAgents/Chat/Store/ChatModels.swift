import Foundation

// What Home and the chats show, whichever desktop (the sample one or the real one) it came from.
// Screens read these through `ChatStore`; they never read SampleData or the desktop's own shapes.

// MARK: - Home

nonisolated struct GlanceUsage: Identifiable, Hashable, Sendable {
    var provider: String
    var percent: Int
    /// When the provider's limit starts over, when the desktop says.
    var resetsAt: Date? = nil
    /// Which sign-in, when the provider has more than one; nil otherwise.
    var accountName: String? = nil
    /// "Claude", or "Claude · Personal" when there are several Claude accounts.
    var label: String {
        guard let accountName, !accountName.trimmingCharacters(in: .whitespaces).isEmpty else { return provider }
        return "\(provider) · \(accountName)"
    }
    var id: String { label }
    /// The account name to show beside the logo: only when the provider has several accounts (the desktop sends none
    /// otherwise), so a single Claude reads as its logo alone.
    var shownAccount: String? {
        guard let name = accountName?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        return name
    }
    /// The provider's logo in the asset catalog (`model-<key>`, see Resources/ModelMarks-NOTICE.md), or nil when the
    /// app has none, in which case the provider's name stands in for it.
    var modelMark: String? {
        let marks = ["claude": "model-claude", "codex": "model-openai", "chatgpt": "model-openai", "openai": "model-openai",
                     "gemini": "model-gemini", "ollama": "model-ollama"]
        return marks[provider.lowercased().trimmingCharacters(in: .whitespaces)]
    }
}

/// The slim row at the top of Home.
nonisolated struct Glance: Hashable, Sendable {
    var usage: [GlanceUsage] = []
    /// "Fri · Report due", or nil when nothing is coming up.
    var nextEvent: String?
    /// The same event as the desktop sent it, for widgets.
    var nextEventTitle: String?
    var nextEventStart: Date?
    var nextEventAllDay = false
    var needsYou = 0
    var running = 0

    var isEmpty: Bool { usage.isEmpty && nextEvent == nil && needsYou == 0 && running == 0 }
}

nonisolated struct HomeData: Sendable {
    var bots: [Bot]
    /// The bots the person pinned (on the desktop too). Kip leads Home's row whatever this holds.
    var pinned: [String]
    var conversations: [Conversation]
    var projects: [ChatProject] = []
}

/// A chat project (core/projects.py): shared instructions and documents for the chats in it.
nonisolated struct ChatProject: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var instructions: String = ""
    var documentCount = 0
}

// MARK: - Files

/// A file in a chat: one the person sent, or one the model made.
nonisolated struct ChatFile: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: String, Hashable, Sendable { case image, pdf, sheet, document, deck, text, video, audio, other }

    /// The desktop's own link ("/generated-files/...", "/chat-files/...") or a local id.
    var id: String
    var name: String
    var kind: Kind
    var size: Int?
    /// Bytes already on the phone (a staged attachment, a sample).
    var local: Data?
    /// A still of a video picked on this phone, for its chip and its tile in the conversation.
    var poster: Data? = nil
    /// Sample files are drawn, not loaded.
    var sampleLook: ChatDocument.Look?
    var sampleDetails: [String] = []
    var missing = false

    var ext: String {
        let parts = name.split(separator: ".")
        return parts.count > 1 ? String(parts[parts.count - 1]).uppercased() : ""
    }

    /// "Design 1", "Sheet 2": the kind in a word, then the position.
    func label(at index: Int) -> String {
        let word: String
        switch kind {
        case .image: word = "Picture"
        case .pdf: word = "PDF"
        case .sheet: word = "Sheet"
        case .document: word = "Document"
        case .deck: word = "Deck"
        case .text: word = "Text"
        case .video: word = "Video"
        case .audio: word = "Audio"
        case .other: word = "File"
        }
        if sampleLook == .design { return "Design \(index + 1)" }
        return "\(word) \(index + 1)"
    }

    var details: [String] {
        if !sampleDetails.isEmpty { return sampleDetails }
        var parts: [String] = []
        if !ext.isEmpty { parts.append(ext) }
        if let size { parts.append(ChatFile.sizeText(size)) }
        return parts
    }

    static func sizeText(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) B" }
        if bytes < 1_000_000 { return "\(bytes / 1000) kB" }
        return String(format: "%.1f MB", Double(bytes) / 1_000_000)
    }

    static func kind(forName name: String) -> Kind {
        let ext = name.split(separator: ".").last.map { $0.lowercased() } ?? ""
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "svg": return .image
        case "pdf": return .pdf
        case "xlsx", "xls", "csv", "tsv", "numbers": return .sheet
        case "docx", "doc", "rtf", "pages": return .document
        case "pptx", "ppt", "key": return .deck
        case "mp4", "mov", "m4v", "webm": return .video
        case "mp3", "wav", "m4a", "aac", "ogg": return .audio
        case "txt", "md", "markdown", "json", "html", "htm", "js", "ts", "py", "swift", "css", "yaml", "yml", "xml", "log": return .text
        default: return .other
        }
    }

    static func mimeType(forName name: String) -> String {
        let ext = name.split(separator: ".").last.map { $0.lowercased() } ?? ""
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic": return "image/heic"
        case "svg": return "image/svg+xml"
        case "pdf": return "application/pdf"
        case "txt", "md", "log": return "text/plain"
        case "csv": return "text/csv"
        case "json": return "application/json"
        case "html", "htm": return "text/html"
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xlsx": return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case "pptx": return "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        default: return "application/octet-stream"
        }
    }

    /// The name without the desktop's 12 character id prefix ("1a2b3c4d5e6f_Launch plan.docx").
    static func cleanName(_ raw: String) -> String {
        let name = raw.removingPercentEncoding ?? raw
        guard name.count > 13 else { return name }
        let prefix = name.prefix(12)
        let rest = name.dropFirst(12)
        if rest.first == "_", prefix.allSatisfy({ $0.isHexDigit }) { return String(rest.dropFirst()) }
        return name
    }

    static func sample(_ document: ChatDocument) -> ChatFile {
        let kind: Kind
        switch document.look {
        case .design: kind = .image
        case .sheet: kind = .sheet
        case .page: kind = .document
        }
        return ChatFile(id: document.id, name: document.name, kind: kind, sampleLook: document.look, sampleDetails: document.details)
    }
}

/// A file picked on the phone and waiting to go with the next message.
nonisolated struct StagedAttachment: Identifiable, Hashable, Sendable {
    nonisolated enum Phase: Hashable, Sendable { case uploading, ready, failed(String) }
    let id: String
    var file: ChatFile
    /// The desktop's id for it, once uploaded.
    var remoteID: String?
    var phase: Phase
    /// How much of it has gone up, 0 to 1, while it uploads.
    var progress: Double = 0

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }
}

nonisolated struct SourceLink: Identifiable, Hashable, Sendable {
    var site: String
    var title: String
    var url: String
    var id: String { url }
}

// MARK: - Transcript

/// One step of a tool the model used, as a line of the live checklist.
nonisolated struct StepLine: Identifiable, Hashable, Sendable {
    var id: String
    var text: String
    var done: Bool
    var failed = false
    /// The tool's own name ("Read", "Bash", "mcp__server__tool"), so the chat can say what it did in plain words.
    /// Empty for a line that is already plain (the sample desktop's).
    var name = ""
    /// When the step began and ended, where the desktop says (step times). nil on an older desktop.
    var started: Date?
    var ended: Date?

    /// How long it took, or has taken so far.
    func duration(now: Date = Date()) -> TimeInterval? {
        guard let started else { return nil }
        return max(0, (ended ?? (done ? nil : now) ?? started).timeIntervalSince(started))
    }
}

/// One thing in a model chat's transcript.
extension TranscriptEntry {
    /// The words a person's message shows under its files. None for a message of files alone, whether its text
    /// is the phone's own placeholder ("(attachment)") or the empty text the desktop gives back once the chat
    /// reloads (TranscriptParsing), and none for an empty message: an empty bubble is never drawn.
    nonisolated var userWords: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if trimmed == "(attachment)" && !files.isEmpty { return nil }
        return text
    }
}

nonisolated struct TranscriptEntry: Identifiable, Hashable, Sendable {
    nonisolated enum Role: Hashable, Sendable {
        case user
        case assistant
        /// A quiet centred line: "Stopped", "Background command finished".
        case note
        /// Live work drawn as cards (sample data and background work).
        case browser(site: String)
        case backgroundTask(progress: Double)
    }

    var id: String
    var role: Role
    var text: String
    var time: Date?
    var steps: [StepLine] = []
    /// Interim narration folded into the work row.
    var workNotes = ""
    var files: [ChatFile] = []
    var sources: [SourceLink] = []
    /// Why a reply failed, in one plain line. nil for a good reply.
    var failure: String?
    /// The reply is still being written.
    var streaming = false
    /// This reply cannot be undone, and the desktop's sentence says why.
    var undoMissing: UndoMissingDTO?
    /// Where the message sits in the saved chat, for fork and edit. nil for anything not saved yet.
    var index: Int?
    /// "After background work", above a follow-up.
    var caption: String?
    /// Designs the reply links, drawn as cards while paired.
    var designs: [ChatThumbRef] = []
    /// A line a command typed in words wrote (a permission or model change): drawn as a quiet line, not a reply.
    var control: ApprovalTextControl?
    /// The card with a proposed list of chats to archive: its batch's id.
    var archiveBatch: String?
    /// The card for a setting changed from the chat: the change's id.
    var settingChange: String?
    /// The card that gives tasks or bots connectors: its id. Drawn only while the desktop lets this phone answer it.
    var connectorGrant: String?
    /// "Pia answers from here".
    var answererLine: ChatAnswererLineDTO?
    /// The bot that wrote this reply.
    var answeredBy: ChatAnsweredByDTO?
    /// The model that bot picked for it, and the run it came from.
    var pick: BotModelPickDTO?
    var runID: String?

    /// What a message was sent with (a note, a file, a chat), and its whole text where the lines naming them were taken out.
    var references: [JSONValue] = []
    var full: String?

    var isUser: Bool { role == .user }
    var isAssistant: Bool { role == .assistant }
}

// MARK: - Approvals and questions

/// Something waiting on the person: an approval with choices, or one or more questions.
nonisolated struct PendingRequest: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: Hashable, Sendable { case approval, question }
    /// How it is answered on the desktop.
    nonisolated enum Channel: Hashable, Sendable {
        /// `/api/permissions/{id}/answer` and `/respond`.
        case permission
        /// `/api/bot-cards/{id}/respond`, with the revision that was read.
        case botCard(revision: Int)
        /// Sample data: answered on the phone only.
        case sample
    }

    nonisolated struct Choice: Identifiable, Hashable, Sendable {
        var id: String
        var label: String
        var allows: Bool
        /// "once", "session", "forever" or "team", for a bot card's `remember`.
        var scope: String = "once"
    }

    nonisolated struct Question: Identifiable, Hashable, Sendable {
        /// The key the answer is sent under (the question's text, or a bot card's question id).
        var id: String
        var text: String
        var header: String
        var multiple: Bool
        var options: [Option]
    }

    nonisolated struct Option: Hashable, Sendable {
        var label: String
        var detail: String
    }

    var id: String
    var kind: Kind
    var channel: Channel
    var title: String
    var detail: String
    /// The command, path or address it is about.
    var target: String?
    var choices: [Choice] = []
    var questions: [Question] = []
    var expiresAt: Date?

    /// "Run a command?" has the terminal's mark.
    var isCommand: Bool { title.localizedCaseInsensitiveContains("command") }

    /// A bot card's live request on the desktop, when the desktop names it.
    var liveID: String?

    /// One part of what a request would do, in full.
    nonisolated struct Part: Hashable, Sendable {
        var label: String
        var value: String
    }

    /// A step the desktop holds while the rest of the work goes on, so nothing else waits for its answer.
    var held = false
    /// Set once a held step was allowed: the card says what became of it, with nothing left to press.
    var became: Became?

    nonisolated struct Became: Hashable, Sendable {
        var state: String
        var text: String

        /// The desktop's words (static/js/stepOutcome.js outcomeLine).
        var line: String { state == "done" && !text.isEmpty ? text : text.isEmpty ? "Allowed." : "Allowed. " + text }
        /// How long the card stays with it, in seconds; nil: until it changes.
        var stands: Double? { state == "running" ? nil : state == "done" ? 8 : 30 }
    }
    /// What its text shortens, for Show all.
    var whole: [Part] = []

    /// The id a voice approval names: the desktop's own request, never a card's.
    var voiceID: String? {
        switch channel {
        case .permission: return id
        case .botCard: return liveID
        case .sample: return nil
        }
    }
}

/// What the person picked for one question: options, and optionally their own words.
nonisolated struct QuestionAnswer: Hashable, Sendable {
    var picked: Set<String> = []
    var typed = ""

    var isEmpty: Bool { picked.isEmpty && typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// One text, or a list when several were picked.
    func value(multiple: Bool) -> Any {
        let own = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = picked.sorted()
        if !own.isEmpty { all.append(own) }
        if multiple { return all }
        return all.first ?? ""
    }
}

// MARK: - A running turn

/// A turn the desktop is running for a chat or a bot conversation.
nonisolated struct RunState: Hashable, Sendable {
    nonisolated enum Status: String, Hashable, Sendable { case processing, done, failed, stopped }

    var turnID: String
    var title = ""
    var prompt = ""
    var text = ""
    var status: Status = .processing
    var stopping = false
    var request: PendingRequest?
    var steps: [StepLine] = []
    /// Narration the model streamed between tool calls ("Let me check..."), kept out of the answer and shown inside
    /// the work row. `boundary` is where the text stood at the last tool call or interim mark.
    var notes = ""
    var boundary = 0
    var error: String?
    var startedAt: Date?
    var provider = ""
    var providerDetail: String?
    var revision = 0
    /// What a command typed in words did, when this turn is one (it starts and ends at once).
    var control: ApprovalTextControl?
    /// The bot answering, in a chat a bot answers in.
    var answeredBy: ChatAnsweredByDTO?
    /// The model a bot picked for this job.
    var pick: BotModelPickDTO?
    var undoMissing: UndoMissingDTO?

    var isRunning: Bool { status == .processing }

    /// The turn with a mark in place of what it says: whether it has begun to, and nothing that changes with each word.
    var withoutWords: RunState {
        var turn = self
        turn.text = text.isEmpty ? "" : "…"
        turn.notes = notes.isEmpty ? "" : "…"
        turn.boundary = 0
        turn.revision = 0
        return turn
    }
}

/// A change to a running turn. Only what is set changes.
nonisolated struct RunChange: Hashable, Sendable {
    var status: RunState.Status?
    var stopping: Bool?
    var requestChanged = false
    var request: PendingRequest?
    var errorChanged = false
    var error: String?
    var providerDetailChanged = false
    var providerDetail: String?
    var textControl: ApprovalTextControl?
    var undoChanged = false
    var undoMissing: UndoMissingDTO?
}

/// A message typed while a reply runs, waiting its turn.
nonisolated struct QueuedMessage: Identifiable, Hashable, Sendable {
    var id: String
    var text: String
    var attachments: [StagedAttachment] = []
    /// A bot's queue is kept by the desktop; this is its state there ("pending", "interrupted").
    var state = "pending"
    /// How the words came: dictated words stay dictated when they leave the queue.
    var origin: ApprovalTextOrigin = .typed
    /// What an edited message was sent with, sent again with it.
    var references: [JSONValue] = []
}

/// Work going on behind a chat.
nonisolated struct BackgroundItem: Identifiable, Hashable, Sendable {
    var id: String
    var kind: String
    var label: String
    var status: String
    var activity: String
    var startedAt: Date?
    var endedAt: Date?

    var isRunning: Bool { status == "running" || status == "queued" || status == "waiting" || status == "scheduled" }

    var kindWord: String {
        switch kind {
        case "subagent": return "Subagent"
        case "command": return "Command"
        case "agent": return "Agent"
        case "helper": return "Helper"
        case "computer": return "Computer"
        case "app_server": return "App server"
        case "scheduled": return "Scheduled"
        default: return "Task"
        }
    }

    var statusWord: String {
        switch status {
        case "running": return "Running"
        case "queued": return "Queued"
        case "waiting": return "Waiting on you"
        case "scheduled": return "Scheduled"
        case "done": return "Done"
        case "failed": return "Failed"
        case "stopped": return "Stopped"
        default: return status.capitalized
        }
    }
}

// MARK: - Model, effort, approval

/// A model connection the person can pick for a chat.
nonisolated struct ModelOption: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    /// "Claude subscription", "This PC", a model id.
    var source: String
    var takesImages = true
    /// The desktop's word for whose model this is (core/model_marks.py).
    var mark: String? = nil

    /// The provider logo beside the name (ModelLogo), or nil.
    var logo: String? { ModelLogo.key(source.components(separatedBy: " · ").first, mark, name) }
}

/// One version a connection offers, with the thinking levels it supports.
nonisolated struct ModelVersion: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var efforts: [String]
}

/// A chat's model, how hard it thinks and how it asks before acting.
nonisolated struct ChatSettings: Hashable, Sendable {
    var modelID: String?
    var modelName = "Choose a model"
    var source = ""
    var versionID: String?
    var versionName: String?
    /// The desktop's word for whose model the connection runs (core/model_marks.py).
    var mark: String?
    /// The provider logo beside the name (ModelLogo), or nil. The first part of `source` is the provider's own word for
    /// a subscription ("Claude subscription", "Codex"); "API" and "This PC" say nothing about whose model it is.
    var logo: String? { ModelLogo.key(source.components(separatedBy: " · ").first, mark, versionID, versionName ?? modelName) }
    /// The level in force, as the desktop names it ("high"), or nil for the model's own default.
    var effort: String?
    var efforts: [String] = []
    var fast: Bool?
    /// The approval in force, as one of `approvals`.
    var approval = "Ask first"
    var approvals: [String] = ["Ask first", "Full access"]
    /// A bot conversation only: true while it follows its bot's own model. nil in a model chat.
    var followsBot: Bool?

    /// The chip under the composer: the model, then the level when one is set.
    var chip: String {
        let name = versionName ?? modelName
        guard let effort else { return name }
        return "\(name) · \(ChatSettings.effortWord(effort))"
    }

    static func effortWord(_ effort: String) -> String {
        switch effort.lowercased() {
        case "minimal": return "Min"
        case "low": return "Low"
        case "medium", "med": return "Med"
        case "high": return "High"
        case "xhigh": return "XHigh"
        case "max": return "Max"
        default: return effort.capitalized
        }
    }
}

// MARK: - Chat details

/// Context and usage for the "Chat details" sheet. A figure nobody reported is nil, never 0.
nonisolated struct ChatDetails: Hashable, Sendable {
    nonisolated struct Part: Identifiable, Hashable, Sendable {
        var id: String
        var label: String
        var tokens: Int
        var estimated: Bool
    }

    var usedTokens: Int?
    var windowTokens: Int?
    var percent: Double?
    var windowEstimated = false
    var parts: [Part] = []
    var model: String?
    var provider: String?
    var rows: [Row] = []
    var note: String?

    nonisolated struct Row: Identifiable, Hashable, Sendable {
        var id: String
        var value: String
    }

    static func tokens(_ value: Int) -> String {
        if value < 1000 { return "\(value)" }
        if value < 1_000_000 {
            let thousands = Double(value) / 1000
            return thousands < 100 ? String(format: "%.1fK", thousands).replacingOccurrences(of: ".0K", with: "K") : "\(Int(thousands.rounded()))K"
        }
        return String(format: "%.1fM", Double(value) / 1_000_000).replacingOccurrences(of: ".0M", with: "M")
    }
}

// MARK: - A model chat, as loaded

nonisolated struct ModelChatSnapshot: Sendable {
    var title: String
    var entries: [TranscriptEntry]
    var settings: ChatSettings
    var starred = false
    var contextPercent: Double?
    var background: [BackgroundItem] = []
    /// The desktop's lines about finished background work. nil: they could not be read.
    var backgroundNotes: [BackgroundNote]?
    /// When it was archived (epoch seconds), or nil.
    var archivedAt: Double?
    var answerer: ChatAnswererDTO?
    var answerFaces: [String: ChatBotFace]?
}

// MARK: - A bot conversation

/// One thing in a bot conversation.
nonisolated struct BotEntry: Identifiable, Hashable, Sendable {
    nonisolated enum Kind: Hashable, Sendable {
        case mine
        case theirs
        /// A quiet centred line ("Stopped", a handoff, a routine note).
        case note
        /// "Read 9:41" under the person's last message.
        case receipt
        /// A small pulsing chip while the bot works ("Kip is reading your notes").
        case status
        /// A card the bot posted (a brief, a reminder, a call summary): a title and lines.
        case card(title: String)
    }

    var id: String
    var kind: Kind
    var text: String
    var time: Date?
    var files: [ChatFile] = []
    var failed = false
    /// Designs the reply links, drawn as cards while paired.
    var designs: [ChatThumbRef] = []
    /// What the bot did for this reply, and what it said meanwhile. Only while it works and until the app closes: the
    /// desktop does not send a finished reply's steps again.
    var steps: [StepLine] = []
    var workNotes = ""
    var running = false
    /// A notice of Kip's (a reminder, a meeting's prep), drawn as a gold card.
    var notice: ChatNotice?
    /// Kip's morning brief, drawn with its rows.
    var brief: KipBrief?
    /// An idea of Kip's, and his daily note.
    var idea: KipIdea?
    var kipNote: KipNote?
    /// The card for a setting changed from the chat: the change's id.
    var settingChange: String?
    /// The card that gives tasks or bots connectors: its id. Drawn only while the desktop lets this phone answer it.
    var connectorGrant: String?
    /// The model the bot picked for this reply, and the run it came from.
    var pick: BotModelPickDTO?
    var runID: String?
}

/// What a gold notice card says above its words, and the reminder its buttons answer.
nonisolated struct ChatNotice: Hashable, Sendable {
    /// "Reminder", "Meeting soon", "Prep".
    var kind: String
    /// "3:00 PM", as the desktop says it.
    var when: String?
    var reminderID: String?
    /// The meeting's own page.
    var join: URL?
}

nonisolated struct BotThreadSummary: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var preview: String
    var time: String
    var unread: Bool
    var working: Bool
    var isMain: Bool
}

nonisolated struct BotChatSnapshot: Sendable {
    /// The conversation shown (a session id on the desktop).
    var threadID: String
    var threads: [BotThreadSummary]
    var entries: [BotEntry]
    var hasOlder: Bool
    /// The id to page back from.
    var firstID: String?
    /// The newest message, to send against.
    var leafID: String?
    var queue: [QueuedMessage] = []
    var queueRevision = 0
    var queuePaused = false
    var requests: [PendingRequest] = []
    var modelLine: String?
    /// The id of the newest message, for the read mark.
    var lastID: String?
    var choice: BotModelChoiceDTO?
    var hold: BotModelHoldDTO?
    var branchRevision = 0
}

nonisolated struct BotMessagePage: Sendable {
    var entries: [BotEntry]
    var hasOlder: Bool
    var firstID: String?
    var leafID: String?
    var lastID: String?
}

/// What happened to a message sent to a bot.
nonisolated struct BotSendOutcome: Sendable {
    var queued: Bool
    var turnID: String?
    var leafID: String?
}

// MARK: - Events from the desktop

/// Everything the live stream (or the sample desktop's timers) can tell the store.
nonisolated enum StoreEvent: Sendable {
    /// Every turn running right now. A turn not listed is over.
    case snapshot([String: RunState])
    case started(chatID: String, run: RunState)
    case chunk(chatID: String, turnID: String, text: String)
    /// The text streamed since the last tool call was interim narration, not the answer.
    case interim(chatID: String, turnID: String)
    case step(chatID: String, turnID: String, id: String, name: String, text: String, finished: Bool, failed: Bool)
    case changed(chatID: String, turnID: String, change: RunChange)
    /// A saved reply's folder answered later: its line now says this, or goes.
    case undoNotice(chatID: String, checkpoint: JSONValue, value: UndoMissingDTO?)
    case background(chatID: String, items: [BackgroundItem], notes: [BackgroundNote]?)
    case followup(chatID: String, entry: TranscriptEntry)
    /// Something said in a call in this chat.
    case callLine(chatID: String, entry: TranscriptEntry)
    /// Something was archived or came back, on any device. The chat, when the desktop names one.
    case archiveChanged(chatID: String?)
    /// Who answers in this chat changed.
    case answererChanged(chatID: String)
    /// A job waits for one of the bot's models, or no longer does.
    case modelHold(threadID: String?, hold: BotModelHoldDTO?)
    /// The names of the models were read.
    case modelNames
    case botQueue(threadID: String, items: [QueuedMessage], revision: Int, paused: Bool)
    case botRequest(threadID: String, request: PendingRequest, open: Bool)
    /// Something in a bot conversation changed that is not a run: reload its newest messages.
    case botChanged(threadID: String)
    /// A design changed on the desktop. `chatID` is the chat that changed it, nil when none did.
    case designChanged(chatID: String?)
}
