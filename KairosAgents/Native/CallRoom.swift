import Foundation

/// The room a group call is in (agent_calls.py: start with room_id). The desktop answers as the bot named in what was
/// said, else the room's own choice, else whoever spoke last.
nonisolated struct CallRoom: Hashable, Sendable {
    let id: String
    let name: String
    /// The bots that can answer: the room's members that are not on hold.
    let members: [Bot]
    /// The bot the desktop opens the call with. It must be one of the members.
    let opener: String

    /// nil when no bot in the room can answer.
    init?(id: String, name: String, members: [Bot], chosen: String? = nil) {
        guard let first = members.first else { return nil }
        self.id = id
        self.name = name
        self.members = members
        opener = members.first(where: { $0.id == chosen })?.id ?? first.id
    }

    /// Stands where a call's bot goes (CallKit, the pill, the call screen): the room's name, and the opener's face. Its
    /// id is no bot's, so a call in a room never reads as a call with one of its bots.
    var standIn: Bot {
        let face = member(opener) ?? members[0]
        return Bot(id: "room-" + id, name: name, role: "", colorHex: face.colorHex, status: .online, shape: face.shape,
                   accessory: face.accessory, isKip: face.isKip)
    }

    func member(_ id: String?) -> Bot? { members.first { $0.id == id } }

    /// Under the face until somebody speaks: who is here, and how to choose who answers.
    var hint: String { members.count > 1 ? "With \(names). Say a name to choose who answers." : "With \(names)." }

    /// "Scout and Quill", "Scout, Quill and Ledger".
    var names: String {
        let all = members.map(\.name)
        guard let last = all.last, all.count > 1 else { return all.first ?? "" }
        return all.dropLast().joined(separator: ", ") + " and " + last
    }
}
