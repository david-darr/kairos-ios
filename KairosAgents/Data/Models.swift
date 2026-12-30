import Foundation

nonisolated enum BotStatus: Hashable, Sendable { case online, working, needsYou, offline }

nonisolated struct Bot: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var role: String
    var colorHex: UInt32
    var status: BotStatus
    var shape: MascotShape = .round
    var accessory: MascotAccessory = .none
    var isKip = false
    /// A team lists its member bots here; a single bot leaves it empty.
    var members: [String] = []
    var model = "Claude Sonnet"
    var approval = "Ask before acting"
    var voice = "Iris"
    /// What it says while idle in place of "Ready" ("Paused: price unknown").
    var statusNote: String? = nil
    var paused: BotPausedDTO? = nil
}

nonisolated enum ConversationKind: Hashable, Sendable {
    case bot(String)
    case model
}

/// Whose model a chat uses, for its row in the chat lists: the logo it shows, and the name VoiceOver reads (ChatRowModel.swift).
nonisolated struct ChatRowModel: Hashable, Sendable {
    var name: String
    var logo: String?
}

nonisolated struct Conversation: Identifiable, Hashable, Sendable {
    let id: String
    var kind: ConversationKind
    var title: String
    var preview: String
    var time: String
    var unread = false
    var working = false
    /// A starred model chat sorts to the top of Home.
    var starred = false
    /// The chat project this model chat belongs to, or nil.
    var projectID: String? = nil
    /// The bot that answers in this model chat, or nil (Kairos).
    var answererID: String? = nil
    /// The model this model chat uses, or nil when it is not known.
    var model: ChatRowModel? = nil
}

nonisolated struct ChatMessage: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case mine(String)
        case theirs(String)
        case status(String)
        case receipt(String)
    }

    let id = UUID()
    var kind: Kind
}

nonisolated struct InboxItem: Identifiable, Hashable, Sendable {
    enum State: Hashable, Sendable { case needsYou, working, done }
    let id = UUID()
    var state: State
    var text: String
}

nonisolated struct ChatStep: Identifiable, Hashable, Sendable {
    let id = UUID()
    var text: String
    var done: Bool
}

nonisolated struct ChatDocument: Identifiable, Hashable, Sendable {
    enum Look: Hashable, Sendable { case design, sheet, page }
    let id: String
    var name: String
    var label: String
    var details: [String]
    var look: Look
}

/// The work the pill over the tab bar names, and where a tap on it goes.
nonisolated struct LiveWork: Hashable, Sendable {
    /// The bot at work, or answering in the chat, whose face shows. nil for a chat a model answers in.
    var botID: String?
    var text: String
    /// How many more are running.
    var others: Int
    /// The chat, or the bot's own conversation, that is running.
    var chatID: String? = nil
    var place = ChatPlace.chat
    var model: ChatRowModel? = nil
}

/// What a conversation is on the desktop, so it opens in the right place.
nonisolated enum ChatPlace: Hashable, Sendable {
    case chat
    case bot(String)
    /// A bot's seat in a room.
    case room(String, bot: String)
    case gone
}

nonisolated struct MadeItem: Identifiable, Hashable, Sendable {
    let id = UUID()
    var title: String
    var when: String
    var look: ChatDocument.Look
    var fresh = false
}

nonisolated struct ListEntry: Identifiable, Hashable, Sendable {
    let id = UUID()
    var title: String
    var detail: String
    var symbol: String
}

nonisolated struct ForgeSession: Identifiable, Hashable, Sendable {
    let id = UUID()
    var title: String
    var project: String
    var added: Int
    var removed: Int
    var note: String
    var waiting: Bool
}

/// Every area of Kairos. Each one has exactly one home in the app.
nonisolated enum JumpArea: String, CaseIterable, Identifiable, Hashable, Sendable {
    case vault, notes, calendar, mail, tasks, studio, designs, forge, computer, browse, toolStore, addTab

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vault: "Vault"
        case .notes: "Notes"
        case .calendar: "Calendar"
        case .mail: "Mail"
        case .tasks: "Tasks"
        case .studio: "Studio"
        case .designs: "Designs"
        case .forge: "Forge"
        case .computer: "Computer"
        case .browse: "Browse"
        case .toolStore: "Tool Store"
        case .addTab: "Add a tab"
        }
    }

    var symbol: String {
        switch self {
        case .vault: "archivebox"
        case .notes: "note.text"
        case .calendar: "calendar"
        case .mail: "envelope"
        case .tasks: "checklist"
        case .studio: "film.stack"
        case .designs: "paintpalette"
        case .forge: "hammer"
        case .computer: "cursorarrow.rays"
        case .browse: "globe"
        case .toolStore: "bag"
        case .addTab: "plus.square.dashed"
        }
    }

    var about: String {
        switch self {
        case .vault: "Your notes folder, with its folders and map."
        case .notes: "Quick Kairos notes."
        case .calendar: "Your events and due dates."
        case .mail: "Important mail and your accounts."
        case .tasks: "The work board, schedules and automations."
        case .studio: "The Content dashboard and your channels."
        case .designs: "Everything made on the design canvas."
        case .forge: "Coding sessions on your desktop."
        case .computer: "Watch a computer Kairos is using."
        case .browse: "The browser in Kairos on your desktop."
        case .toolStore: "Skills, tools, tabs and add-ons."
        case .addTab: "Add a tab from the Tool Store."
        }
    }
}

nonisolated struct AddedTab: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var symbol: String
}

nonisolated enum Route: Hashable, Sendable {
    case bot(String)
    case chat(String)
    case newChat
    /// A new model chat that joins this project at its first message.
    case newChatInProject(String)
    /// A new chat started from the Make tab's prompt card: its first message is already on its way. The text is the
    /// token `ChatStore.stageMadeChat` gave it, which finds the chat's state.
    case madeChat(String)
    /// One chat project and its chats.
    case project(String)
    /// The archived chats, of one project or (nil) all of them.
    case archive(String?)
    case area(JumpArea)
    case page(String) // Custom tab slug
}

nonisolated enum LibrarySection: String, CaseIterable, Hashable, Sendable {
    case files = "Files", notes = "Notes", calendar = "Calendar", mail = "Mail", tasks = "Tasks"

    var addLabel: String {
        switch self {
        case .files: "New document"
        case .notes: "New note"
        case .calendar: "New event"
        case .mail: "Check mail"
        case .tasks: "New card"
        }
    }

    var addSymbol: String {
        switch self {
        case .files: "doc.badge.plus"
        case .notes: "square.and.pencil"
        case .calendar: "calendar.badge.plus"
        case .mail: "arrow.clockwise"
        case .tasks: "plus"
        }
    }
}

// The price pause (Features/Bots/PricePause.swift). Here because `Bot` carries it and the widgets draw a `Bot` too.

/// A model without a price: a card's `price`, a room line's `meta.price`, one row of the limit's `unpriced`.
nonisolated struct BotPriceDTO: Decodable, Hashable, Identifiable, Sendable {
    var endpointId: String?
    /// "" for a sign-in that names no model: no price can be saved for it.
    var model: String?
    var name: String?
    /// The bots on it, by name (only in the limit's list).
    var bots: [String]?

    var id: String { (endpointId ?? "") + "|" + (model ?? "") }
    var shownName: String { name?.isEmpty == false ? name! : model?.isEmpty == false ? model! : "This model" }
    var takesPrice: Bool { model?.isEmpty == false }
}

/// `paused` of a bot (GET /api/agents).
nonisolated struct BotPausedDTO: Decodable, Hashable, Sendable {
    var reason: String?
    /// "Paused: price unknown"
    var label: String?
    var text: String?
    var endpointId: String?
    var model: String?
    var name: String?

    var price: BotPriceDTO { BotPriceDTO(endpointId: endpointId, model: model, name: name) }
}
