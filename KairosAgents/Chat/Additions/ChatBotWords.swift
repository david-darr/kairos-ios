import Foundation

// A bot that answers in an ordinary chat: the desktop's shapes (services/chat_bot_service.py) and its sentences
// (static/js/chatBotModel.js).

/// What a face, a name and a job need.
nonisolated struct ChatBotFace: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String?
    var job: String?
    var color: String?
    var avatar: AgentAvatarDTO?
    /// ready, off or no_model, in the pick list.
    var status: String?
    var model: String?

    private enum CodingKeys: String, CodingKey { case id, name, job, color, avatar, status, model }

    init(id: String, name: String?, job: String? = nil) {
        self.id = id
        self.name = name
        self.job = job
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(String.self, forKey: .id)
        name = try? box.decodeIfPresent(String.self, forKey: .name)
        job = try? box.decodeIfPresent(String.self, forKey: .job)
        color = try? box.decodeIfPresent(String.self, forKey: .color)
        avatar = try? box.decodeIfPresent(AgentAvatarDTO.self, forKey: .avatar)
        status = try? box.decodeIfPresent(String.self, forKey: .status)
        model = try? box.decodeIfPresent(String.self, forKey: .model)
    }

    var shownName: String { name?.isEmpty == false ? name! : "Bot" }

    /// The face as every screen draws it.
    var bot: Bot {
        Bot(id: id, name: shownName, role: job ?? "",
            colorHex: BotAvatarRules.hex(avatar?.color) ?? BotAvatarRules.hex(color) ?? BotAvatarRules.defaultColor(id), status: .online,
            shape: MascotShape(rawValue: avatar?.shape ?? "") ?? BotAvatarRules.defaultShape(id),
            accessory: MascotAccessory(rawValue: avatar?.acc ?? "") ?? MascotAccessory.none)
    }
}

/// Who answers in a chat, and what the chat says about it.
nonisolated struct ChatAnswererDTO: Decodable, Hashable, Sendable {
    nonisolated struct Pending: Decodable, Hashable, Sendable { var bot: ChatBotFace? }
    nonisolated struct Waiting: Decodable, Hashable, Sendable { var index: Int?; var busy: Int? }
    nonisolated struct Named: Decodable, Hashable, Sendable { var id: String?; var name: String? }
    nonisolated struct Moved: Decodable, Hashable, Sendable { var to: Named?; var from: Named? }
    nonisolated struct Model: Decodable, Hashable, Sendable { var endpointId: String?; var model: String?; var connected: Bool?; var name: String? }

    var sessionId: String?
    var canChange: Bool?
    var bot: ChatBotFace?
    /// kairos, ready, off, archived, no_model, missing.
    var status: String?
    var pending: Pending?
    var waiting: Waiting?
    var deleted: Named?
    var moved: Moved?
    var model: Model?
    var approvals: String?
    var approvalMode: String?
    /// Host feature bot_model_choice: the message here that waits for one of the bot's models, and the bot's own list.
    var modelHold: BotRoutineLossy<BotModelHoldDTO>?
    var modelChoice: BotRoutineLossy<BotModelChoiceDTO>?
}

/// "Pia answers from here": the line a change writes into the chat.
nonisolated struct ChatAnswererLineDTO: Decodable, Hashable, Sendable {
    var id: String?
    var bot: ChatBotFace?
    var before: ChatBotFace?
    var undo: Bool?
}

nonisolated struct ChatBotAccessDTO: Decodable, Hashable, Sendable {
    nonisolated struct Brings: Decodable, Hashable, Sendable { var approvals: String?; var connections: [String]?; var memory: String? }
    nonisolated struct Gives: Decodable, Hashable, Sendable { var project: ChatAnswererDTO.Named?; var folder: String?; var messages: String? }
    var bot: ChatBotFace?
    var status: String?
    var model: ChatAnswererDTO.Model?
    var brings: Brings?
    var gives: Gives?
    var notShared: [String]?
}

nonisolated struct ChatBotsDTO: Decodable, Sendable { var bots: [ChatBotFace]? }

nonisolated struct ChatBotChatsDTO: Decodable, Sendable {
    nonisolated struct Chat: Decodable, Identifiable, Hashable, Sendable {
        var id: String
        var title: String?
        var updatedAt: Double?
        var project: String?
    }
    var chats: [Chat]?
}

/// Who a saved reply came from.
nonisolated struct ChatAnsweredByDTO: Decodable, Hashable, Sendable {
    var id: String?
    var name: String?
    var job: String?
}

nonisolated enum ChatBotWords {
    /// Pick rows from this many bots up get a Find box.
    static let findFrom = 8

    static func line(_ line: ChatAnswererLineDTO) -> String { "\(line.bot?.shownName ?? "Kairos") answers from here" }

    /// Undo stays on the newest line while it can be taken back, and only where someone was replaced.
    static func canUndo(_ line: ChatAnswererLineDTO, newest: Bool) -> Bool {
        newest && line.undo == true && (line.before != nil || line.bot == nil)
    }

    static func find(_ bots: [ChatBotFace], _ query: String) -> [ChatBotFace] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return bots }
        return bots.filter { "\($0.shownName) \($0.job ?? "")".lowercased().contains(q) }
    }

    nonisolated struct Row: Hashable, Sendable { var symbol: String; var name: String; var value: String }

    /// The desktop shows these on its own screen only.
    static func accessOnDesktop(_ name: String) -> String { "What \(name) may use in this chat is shown on your desktop, in Kairos. You can change it there." }
    static func chatsOnDesktop(_ name: String) -> String { "The chats \(name) answers in are listed on your desktop, in Kairos." }

    static func brings(_ access: ChatBotAccessDTO) -> [Row] {
        let connections = access.brings?.connections ?? []
        return [Row(symbol: "checkmark.shield", name: "Approvals", value: access.brings?.approvals ?? "Asks first"),
                Row(symbol: "powerplug", name: "Connections", value: connections.isEmpty ? "None" : connections.joined(separator: ", ")),
                Row(symbol: "book.closed", name: "Memory", value: access.brings?.memory ?? "Its own notes")]
    }

    static func gives(_ access: ChatBotAccessDTO) -> [Row] {
        var rows = [Row(symbol: "folder", name: "Project", value: access.gives?.project?.name ?? "None")]
        if let folder = access.gives?.folder, !folder.isEmpty { rows.append(Row(symbol: "chevron.left.forwardslash.chevron.right", name: "Folder", value: "Read and change")) }
        rows.append(Row(symbol: "bubble.left", name: "Messages", value: access.gives?.messages ?? "Everything said here"))
        return rows
    }

    static func notShared(_ access: ChatBotAccessDTO) -> String? {
        guard let names = access.notShared, !names.isEmpty else { return nil }
        return "Not shared: \(names.joined(separator: ", ")), connected for Kairos only."
    }

    static func jobAndModel(_ job: String?, _ model: String?) -> String {
        [job, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: The bar over the prompt

    nonisolated enum Act: Hashable, Sendable { case retry, undoLater, askKairos, undoKairos, turnOn, restore, fix, pick, undoMove }
    nonisolated struct Button: Hashable, Sendable {
        var act: Act
        var title: String
        /// gold, glass or link.
        var look: Look = .glass
        nonisolated enum Look: Hashable, Sendable { case gold, glass, link }
    }
    nonisolated struct Bar: Hashable, Sendable {
        var key: String
        var text: String
        var symbol: String
        /// The prompt takes no message for the bot until something is chosen.
        var blocks = false
        var failed = false
        var buttons: [Button] = []
    }
    nonisolated struct Failure: Hashable, Sendable {
        var botID: String?
        var text: String
    }

    static func couldNotAdd(_ name: String?, still: String?) -> String {
        name.map { "Could not add \($0). \(still ?? "Kairos") still answers." } ?? "Could not remove \(still ?? "the bot")."
    }

    /// The one bar over the prompt, or nil.
    static func bar(_ state: ChatAnswererDTO?, failed: Failure? = nil, forKairos: Bool = false) -> Bar? {
        if let failed {
            return Bar(key: "failed", text: failed.text, symbol: "exclamationmark.circle", failed: true, buttons: [Button(act: .retry, title: "Try again", look: .link)])
        }
        guard let state else { return nil }
        let own = state.canChange == true
        let kairos = Button(act: .askKairos, title: "Ask Kairos")
        if let pending = state.pending {
            return Bar(key: "later", text: "\(pending.bot?.shownName ?? "Kairos") answers after this reply.", symbol: "clock",
                       buttons: own ? [Button(act: .undoLater, title: "Undo", look: .link)] : [])
        }
        let name = state.bot?.shownName ?? "The bot"
        if state.waiting != nil, state.bot != nil {
            return Bar(key: "busy", text: "\(name) is busy. You are next.", symbol: "clock", blocks: true, buttons: own ? [kairos] : [])
        }
        // Its card in the chat says it.
        if state.modelHold?.value != nil, state.bot != nil { return nil }
        if forKairos, state.bot != nil {
            return Bar(key: "once", text: "Kairos answers your next message.", symbol: "sparkle", buttons: [Button(act: .undoKairos, title: "Undo", look: .link)])
        }
        if state.bot != nil {
            switch state.status {
            case "off":
                return Bar(key: "off", text: "\(name) is off.", symbol: "power", blocks: true,
                           buttons: own ? [kairos, Button(act: .turnOn, title: "Turn on", look: .gold)] : [kairos])
            case "archived":
                return Bar(key: "archived", text: "\(name) is archived.", symbol: "archivebox", blocks: true,
                           buttons: own ? [kairos, Button(act: .restore, title: "Restore", look: .gold)] : [kairos])
            case "no_model":
                return Bar(key: "no_model", text: "None of \(name)’s models is connected.", symbol: "powerplug", blocks: true,
                           buttons: own ? [kairos, Button(act: .fix, title: "Fix", look: .gold)] : [kairos])
            default: break
            }
        }
        if let deleted = state.deleted {
            return Bar(key: "deleted", text: "\(deleted.name ?? "The bot") was deleted. Kairos answers now.", symbol: "person.slash",
                       buttons: own ? [Button(act: .pick, title: "Choose a bot")] : [])
        }
        if let moved = state.moved, state.bot != nil {
            let from = moved.from?.name
            let text = moved.to?.name.map { to in "Now in \(to). \(name) can use its files\(from.map { ", not \($0)’s" } ?? "")." }
                ?? "Out of \(from ?? "its project"). \(name) cannot use its files now."
            return Bar(key: "moved", text: text, symbol: "folder", buttons: own ? [Button(act: .undoMove, title: "Undo", look: .link)] : [])
        }
        return nil
    }
}
