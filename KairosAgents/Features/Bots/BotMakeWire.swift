import Foundation

/// Where a problem in a new bot's form is, so the form can open that part.
nonisolated enum BotMakePart: Hashable, Sendable { case name, identity, soul, routines }

nonisolated struct BotMakeProblem: Hashable, Sendable {
    var part: BotMakePart
    var text: String
}

/// The new-bot form as plain data: starts laid over the saved defaults, what stops a create, and the one body that
/// is sent. The rules are the desktop's own (static/js/botsCreateModel.js).
nonisolated enum BotMakeWire {
    static let headings = ["About this work", "Preferences", "Corrections", "Notes"]

    /// The four starting roles every desktop has. They are constants in its own page, not served by a route.
    static let starters: [BotMakeStartDTO] = [
        BotMakeStartDTO(id: "starter-researcher", name: "Researcher", role: "Looks into questions and checks the sources",
                        blurb: "Curious and careful. Brings back findings you can trust, with the evidence shown.",
                        soul: "Ask what the answer will be used for before digging in. Compare more than one reliable source, say which claims are well supported and which are guesses, and name the sources you used."),
        BotMakeStartDTO(id: "starter-triage", name: "Inbox triage", role: "Sorts incoming messages by what needs you",
                        blurb: "Keeps a calm eye on the pile and tells you what is worth your attention.",
                        soul: "Group messages by urgency, summarize the decision each one needs, and keep the list short. Never send or reply to anything without asking first."),
        BotMakeStartDTO(id: "starter-writer", name: "Writer", role: "Drafts and tightens writing",
                        blurb: "A careful writing partner that keeps your voice.",
                        soul: "Write plainly and keep the author\u{2019}s voice. Offer one clean version and note anything that needs a fact check, instead of listing many variations."),
        BotMakeStartDTO(id: "starter-watcher", name: "Watcher", role: "Watches chosen topics and reports real changes",
                        blurb: "Quiet until something actually changes.",
                        soul: "Check only the sources you are given, report changes that matter, and stay silent when nothing is new. Do not repeat an alert you already sent."),
    ]

    enum StartKind: String, Sendable { case preset, ready, sentence }

    // MARK: Text

    static func squash(_ text: String?) -> String {
        (text ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func trim(_ text: String?) -> String {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Length as the desktop counts it.
    static func length(_ text: String) -> Int { text.unicodeScalars.count }

    /// "Name", then "Name 2", "Name 3".
    static func freeName(_ wanted: String?, taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        let base = squash(wanted)
        guard !base.isEmpty, used.contains(base.lowercased()) else { return base }
        return (2..<1000).lazy.map { "\(base) \($0)" }.first { !used.contains($0.lowercased()) } ?? base
    }

    /// The desktop's own reason as a sentence.
    static func sentence(_ text: String) -> String {
        var out = trim(text)
        guard let first = out.first else { return "The bot could not be created." }
        out = first.uppercased() + out.dropFirst()
        if out.hasPrefix("An agent called ") { out = "A bot called " + out.dropFirst("An agent called ".count) }
        if let last = out.last, !".!?".contains(last) { out += "." }
        return out
    }

    // MARK: Starts

    /// A blank draft with the saved defaults under it.
    /// `approval` is what a bot starts at when nothing names one: Full access, as on the desktop's own page.
    static func blank(_ defaults: BotMakeDefaultsDTO?, approval: ApprovalLevel = .full) -> NewBotDraft {
        var draft = NewBotDraft()
        draft.approval = named(defaults?.approvalMode) ?? approval
        draft.job = defaults?.role ?? ""
        draft.introduction = defaults?.blurb ?? ""
        draft.instructions = defaults?.soul ?? ""
        draft.group = defaults?.section ?? ""
        if let color = BotAvatarRules.hex(defaults?.color), BotAvatarRules.colors.contains(color) { draft.colorHex = color }
        draft.tidyNotes = defaults?.memoryUpkeep ?? false
        draft.staySignedIn = defaults?.keepSignedIn ?? false
        draft.notes = notes(defaults?.memorySeed)
        draft.routines = routines(defaults?.routines, on: true)
        return draft
    }

    /// An approval something names for itself. Custom cannot be given to a new bot, so it asks.
    static func named(_ mode: String?) -> ApprovalLevel? {
        mode == "custom" ? .ask : mode.flatMap(ApprovalLevel.init(rawValue:))
    }

    /// A start laid over the defaults. Identity, notes and routines move, and an approval it names: never a model or access.
    static func draft(from start: BotMakeStartDTO, kind: StartKind, defaults: BotMakeDefaultsDTO?, taken: [String],
                      approval: ApprovalLevel = .full) -> NewBotDraft {
        let under = blank(defaults, approval: approval)
        var draft = under
        draft.approval = named(start.approvalMode) ?? under.approval
        draft.name = freeName(start.name, taken: taken)
        draft.job = start.role ?? ""
        draft.introduction = start.blurb ?? ""
        draft.instructions = start.soul ?? ""
        if let avatar = start.avatar?.object, let version = avatar["version"]?.int, version == 3 || version == 4 {
            look(avatar, on: &draft)
        } else if let look = start.look {
            draft.colorHex = palette(look.color) ?? draft.colorHex
            draft.shape = MascotShape(rawValue: look.shape ?? "") ?? .round
            draft.accessory = MascotAccessory(rawValue: look.acc ?? "") ?? .none
        } else if let color = palette(start.color) {
            draft.colorHex = color
        }
        draft.notes = notes(start.memorySeed)
        // A ready-made bot's routines are offered switched off, beside the saved defaults.
        draft.routines = routines(start.routines, on: kind != .ready)
        if kind == .ready {
            draft.notes = under.notes + draft.notes
            draft.routines = under.routines + draft.routines
        }
        if kind != .sentence, let id = start.id, !id.isEmpty {
            draft.originKind = kind.rawValue
            draft.originID = String(id.prefix(80))
        }
        return draft
    }

    private static func palette(_ text: String?) -> UInt32? {
        BotAvatarRules.hex(text).flatMap { BotAvatarRules.colors.contains($0) ? $0 : nil }
    }

    /// A preset's stored look. It is kept whole, and sent whole while the person leaves the look alone, because the
    /// desktop has parts this app does not draw.
    private static func look(_ avatar: [String: JSONValue], on draft: inout NewBotDraft) {
        draft.colorHex = BotAvatarRules.hex(avatar["color"]?.string) ?? draft.colorHex
        draft.shape = MascotShape(rawValue: avatar["shape"]?.string ?? "") ?? .round
        draft.accessory = AgentAvatarDTO(avatar).accessory
        draft.savedLook = avatar
        draft.savedLookKey = lookKey(draft)
    }

    static func lookKey(_ draft: NewBotDraft) -> String {
        "\(draft.shape.rawValue)|\(draft.colorHex)|\(draft.accessory.rawValue)"
    }

    static func notes(_ list: [BotSetLossy<BotMakeNoteDTO>]?) -> [StartingNote] {
        BotSetWire.items(list).items.compactMap { note in
            guard let heading = headings.first(where: { $0.lowercased() == trim(note.section).lowercased() }) else { return nil }
            return StartingNote(heading: heading, text: note.text ?? "")
        }
    }

    static func routines(_ list: [BotSetLossy<BotMakeRoutineDTO>]?, on: Bool) -> [Routine] {
        BotSetWire.items(list).items.map { item in
            var routine = Routine(botID: "", name: item.name ?? "", instructions: item.prompt ?? "")
            routine.mode = item.scheduleKind == "interval" ? .interval : .daily
            let clock = (item.runTime ?? "").split(separator: ":").compactMap { Int($0) }
            routine.hour = clock.count == 2 ? clock[0] : 8
            routine.minute = clock.count == 2 ? clock[1] : 0
            routine.intervalMinutes = max(1, Int(((item.intervalSeconds ?? 21_600) / 60).rounded()))
            routine.rememberLast = item.reportWhen == "always"
            routine.timeZoneID = item.timeZone
            if let days = item.weekdays, !days.isEmpty { routine.days = Set(days.compactMap(Weekday.init(rawValue:))) }
            routine.on = on
            return routine
        }
    }

    static func servers(_ list: [YouSettingsIntegrationDTO]) -> [BotMakeServer] {
        list.filter { $0.kind?.string == "mcp_server" }.map { BotMakeServer(id: $0.id, name: $0.name?.string ?? $0.id) }
    }

    // MARK: Before it is sent

    /// What stops this draft being created. The first one is shown.
    static func problems(_ draft: NewBotDraft, taken: [String]) -> [BotMakeProblem] {
        var out: [BotMakeProblem] = []
        let name = squash(draft.name)
        if name.isEmpty { out.append(.init(part: .name, text: "Give the bot a name to create it.")) }
        else if length(name) > 100 { out.append(.init(part: .name, text: "A name is 100 characters at most.")) }
        else if taken.contains(where: { $0.lowercased() == name.lowercased() }) {
            out.append(.init(part: .name, text: "A bot called \(name) already exists."))
        }
        if length(trim(draft.job)) > 200 { out.append(.init(part: .name, text: "A job is 200 characters at most.")) }
        if length(draft.introduction) > 4_000 { out.append(.init(part: .identity, text: "The introduction is 4,000 characters at most.")) }
        if length(squash(draft.group)) > 60 { out.append(.init(part: .identity, text: "A group name is 60 characters at most.")) }
        if draft.instructions.utf8.count > 24_000 { out.append(.init(part: .soul, text: "The standing instructions are 24,000 bytes at most.")) }
        if draft.notes.reduce(0, { $0 + length(squash($1.text)) }) > 8_000 {
            out.append(.init(part: .soul, text: "The starting notes are 8,000 characters at most."))
        }
        let active = draft.routines.enumerated().filter { $0.element.on }
        if active.count > 10 { out.append(.init(part: .routines, text: "A bot can start with 10 routines at most.")) }
        for (index, routine) in active {
            let label = "Routine \(index + 1)"
            if squash(routine.name).isEmpty || trim(routine.instructions).isEmpty {
                out.append(.init(part: .routines, text: "\(label) needs a name and what to do."))
            } else if length(squash(routine.name)) > 200 {
                out.append(.init(part: .routines, text: "\(label): the name is 200 characters at most."))
            } else if length(trim(routine.instructions)) > 8_000 {
                out.append(.init(part: .routines, text: "\(label): the instructions are 8,000 characters at most."))
            }
        }
        return out
    }

    // MARK: The one body

    /// `base` is the draft as the form opened. A blank start where only the name, job, look, model or approval
    /// changed sends just those, and the desktop fills in the saved defaults. Anything else is sent whole.
    static func body(_ draft: NewBotDraft, base: NewBotDraft, defaults: BotMakeDefaultsDTO?) -> [String: Any] {
        var profile: [String: Any] = ["name": squash(draft.name), "role": trim(draft.job), "avatar": avatar(draft)]
        if BotAvatarRules.colors.contains(draft.colorHex) { profile["color"] = String(format: "#%06x", draft.colorHex) }
        // The desktop fills an empty text from the defaults, so a text the person cleared must switch them off.
        let cleared = [(draft.job, defaults?.role), (draft.introduction, defaults?.blurb),
                       (draft.instructions, defaults?.soul), (draft.group, defaults?.section)]
            .contains { trim($0.0).isEmpty && !trim($0.1).isEmpty }
        var origin: [String: Any] = ["kind": draft.originKind]
        if let id = draft.originID { origin["id"] = id }
        // The approval is always said, so the bot gets what the form showed.
        var out: [String: Any] = ["approval_mode": draft.approval.rawValue, "use_defaults": !cleared, "origin": origin]
        if draft.modelTouched {
            out["model"] = ["endpoint_id": orNull(draft.modelID), "model_override": orNull(draft.modelVersion),
                            "model_effort": orNull(draft.modelEffort)] as [String: Any]
        }
        if cleared || draft.originKind != "blank" || !onlySimple(draft, base) {
            profile["blurb"] = draft.introduction
            profile["soul"] = draft.instructions
            profile["section"] = squash(draft.group)
            profile["deliver_to_channel"] = draft.channel
            if let servers = draft.toolServers { out["integration_ids"] = servers.sorted() }
            out["keep_signed_in"] = draft.staySignedIn
            out["memory_upkeep"] = draft.tidyNotes
            // Sent even when empty: a left-out list would bring the saved defaults back.
            out["memory_seed"] = draft.notes.compactMap { note -> [String: Any]? in
                let text = squash(note.text)
                return text.isEmpty ? nil : ["section": note.heading, "text": text]
            }
            out["routines"] = draft.routines.filter(\.on).map(template)
        }
        out["profile"] = profile
        return out
    }

    private static func onlySimple(_ draft: NewBotDraft, _ base: NewBotDraft) -> Bool {
        // A draft drawn up from a sentence is a blank start with the rest filled in, so it is never "only simple".
        guard !base.drafted else { return false }
        var same = draft
        same.name = base.name; same.job = base.job
        same.colorHex = base.colorHex; same.shape = base.shape; same.accessory = base.accessory
        same.modelTouched = base.modelTouched; same.modelID = base.modelID
        same.modelVersion = base.modelVersion; same.modelEffort = base.modelEffort
        same.approval = base.approval
        return same == base
    }

    private static func orNull(_ text: String?) -> Any {
        guard let text, !text.isEmpty else { return NSNull() }
        return text
    }

    private static func avatar(_ draft: NewBotDraft) -> [String: Any] {
        if let saved = draft.savedLook, draft.savedLookKey == lookKey(draft) { return saved.mapValues(plain) }
        guard let saved = draft.savedLook else {
            return AgentAvatarDTO([:]).with(shape: draft.shape, color: draft.colorHex, accessory: draft.accessory)
        }
        // A preset's look with what the person changed on it. The parts this app does not draw stay.
        var was = draft
        look(saved, on: &was)
        return AgentAvatarDTO(saved).with(shape: draft.shape == was.shape ? nil : draft.shape,
                                          color: draft.colorHex == was.colorHex ? nil : draft.colorHex,
                                          accessory: draft.accessory == was.accessory ? nil : draft.accessory)
    }

    private static func plain(_ value: JSONValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value): return value == value.rounded() ? Int(value) as Any : value as Any
        case .string(let value): return value
        case .array(let list): return list.map(plain)
        case .object(let object): return object.mapValues(plain)
        }
    }

    private static func template(_ routine: Routine) -> [String: Any] {
        var out: [String: Any] = ["name": squash(routine.name), "prompt": trim(routine.instructions),
                                  "report_when": routine.rememberLast ? "always" : "notable"]
        if routine.mode == .interval {
            out["schedule_kind"] = "interval"
            out["interval_seconds"] = max(1, routine.intervalMinutes) * 60
        } else {
            out["schedule_kind"] = "daily"
            out["run_time"] = String(format: "%02d:%02d", routine.hour, routine.minute)
            if !routine.days.isEmpty, routine.days.count < 7 { out["weekdays"] = routine.days.map(\.rawValue).sorted() }
        }
        if let zone = routine.timeZoneID { out["time_zone"] = zone }
        return out
    }

    // MARK: Answers

    static func describes(_ error: Error) -> Bool {
        if case APIError.server(let status, _) = error { return status == 422 }
        return false
    }

    /// The desktop may have made the bot although no usable answer came back.
    static func lost(_ error: Error) -> Bool {
        guard let api = error as? APIError else { return true }
        switch api {
        case .unreadable: return true
        case .server(let status, _): return status >= 500
        case .offline:
            let neverSent: [URLError.Code] = [.notConnectedToInternet, .cannotFindHost, .secureConnectionFailed,
                                              .appTransportSecurityRequiresSecureConnection]
            return !neverSent.contains { APIError.from(URLError($0)) == api }
        default: return false
        }
    }
}

/// How pressing Create ended.
nonisolated enum BotMakeOutcome: Sendable {
    case made(AgentDTO, [String])
    /// Nothing was made, and why.
    case refused(String)
    /// No answer came and the bot is not on the desktop yet. Pressing Create again looks first.
    case unsure(String)
    /// A create is already on its way: this press did nothing.
    case busy
}

/// Sends one create at a time. Names are unique on the desktop, so after a lost answer the roster says whether the
/// bot was made; the same form never makes a second one, even under a new name.
@Observable
final class BotMakeSender {
    private(set) var sending = false
    @ObservationIgnored private var lost: (form: UUID, name: String, before: Set<String>)?

    func create(form: UUID, name: String, body: [String: Any], roster: () async throws -> [AgentDTO],
                send: ([String: Any]) async throws -> BotMakeAnswerDTO) async -> BotMakeOutcome {
        guard !sending else { return .busy }
        sending = true
        defer { sending = false }
        let listed: [AgentDTO]
        do {
            listed = try await roster()
        } catch {
            return lost?.form == form
                ? .unsure("Your desktop could not be read to check the earlier try. Nothing was sent. " + error.plainWords)
                : .refused("The bot was not created. " + error.plainWords)
        }
        if lost?.form != form { lost = nil }
        if let earlier = found(in: listed) { return already(earlier) }
        if listed.contains(where: { ($0.name ?? "").lowercased() == name.lowercased() }) {
            return .refused("A bot called \(name) already exists.")
        }
        let before = lost?.before ?? Set(listed.map(\.id))
        do {
            let answer = try await send(body)
            lost = nil
            return .made(answer.agent, BotSetWire.items(answer.warnings).items)
        } catch {
            let doubtful = BotMakeWire.lost(error)
            guard doubtful || lost != nil else { return .refused(BotMakeWire.sentence(error.plainWords)) }
            if doubtful { lost = (form, name, before) }
            if case APIError.server(_, let detail) = error, detail.contains("Something was left behind") {
                // It failed and says what it could not undo: a leftover is not the bot that was asked for.
                lost = nil
                return .refused(BotMakeWire.sentence(detail))
            }
            guard let now = try? await roster() else {
                return .unsure("Your desktop did not answer, so this \(Device.noun) could not confirm the bot was made. Press Create again: it checks first.")
            }
            if let earlier = found(in: now) { return already(earlier) }
            // A server error with the desktop's own words is an answer: it undid what it had started.
            if case APIError.server(_, let detail) = error, !detail.isEmpty {
                lost = nil
                return .refused(BotMakeWire.sentence(detail))
            }
            return .unsure("Your desktop did not answer, and the bot is not there yet. Press Create again: it checks first.")
        }
    }

    private func already(_ agent: AgentDTO) -> BotMakeOutcome {
        lost = nil
        return .made(agent, [])
    }

    private func found(in roster: [AgentDTO]) -> AgentDTO? {
        guard let lost else { return nil }
        return roster.first { !lost.before.contains($0.id) && ($0.name ?? "").lowercased() == lost.name.lowercased() }
    }
}
