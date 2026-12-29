import Foundation

// A bot that picks its model for each job: the desktop's shapes (services/bot_model_choice.py, bot_model_holds.py) and
// its sentences (static/js/botsModelChoice.js).

/// One model on a bot's list.
nonisolated struct BotListModelDTO: Decodable, Identifiable, Hashable, Sendable {
    var key: String
    var endpointId: String?
    var model: String?
    var effort: String?
    /// quick, everyday or hard.
    var goodFor: String?
    var name: String?
    var account: String?
    var provider: String?
    var kind: String?
    /// The provider's mark (a file name in the desktop's model-marks, the same names as ModelLogo's), or nil.
    var mark: String?
    var `default`: Bool?
    var ok: Bool?
    /// signed_out, limit, not_running, unreachable, removed.
    var why: String?
    var whyText: String?
    var until: Double?
    /// In "Add a model": already on the bot's list.
    var listed: Bool?

    var id: String { key }
    var shownName: String { name?.isEmpty == false ? name! : "Model" }
    var isDefault: Bool { `default` == true }
    var works: Bool { ok != false }
}

nonisolated struct BotModelListDTO: Decodable, Hashable, Sendable {
    var botId: String?
    var offered: Bool?
    var on: Bool?
    var `default`: BotListModelDTO?
    var models: [BotListModelDTO]?
    var usable: Int?
    var connected: Bool?
    var max: Int?
}

nonisolated struct BotAddableDTO: Decodable, Sendable {
    nonisolated struct Account: Decodable, Identifiable, Hashable, Sendable {
        var account: String?
        var kind: String?
        var models: [BotListModelDTO]?
        var id: String { (account ?? "") + "|" + (kind ?? "") }
    }
    var accounts: [Account]?
}

/// Which model a job used, and why (`model_pick`).
nonisolated struct BotModelPickDTO: Decodable, Hashable, Sendable {
    nonisolated struct Unused: Decodable, Hashable, Sendable { var name: String?; var why: String? }
    var key: String?
    var endpointId: String?
    var model: String?
    var name: String?
    var account: String?
    var mark: String?
    var by: String?
    var reason: String?
    var detail: String?
    var notUsed: [Unused]?
}

/// A job that waits for one of the bot's models.
nonisolated struct BotModelHoldDTO: Decodable, Identifiable, Hashable, Sendable {
    nonisolated struct Fix: Decodable, Hashable, Sendable {
        var endpointId: String?
        var account: String?
        var provider: String?
        var kind: String?
        var name: String?
        var model: String?
        var why: String?
    }
    /// nil: no job waits, the chat only cannot start (`reason` "price").
    var jobID: String?
    var kind: String?
    var botId: String?
    var botName: String?
    var sessionId: String?
    var taskId: String?
    /// waiting, going, failed, paused.
    var state: String?
    /// none, limit, lost, spend, busy, off, price.
    var reason: String?
    var until: Double?
    var title: String?
    var body: String?
    var fix: [Fix]?
    /// With `reason` "price": the model that has none.
    var price: BotPriceDTO?

    var id: String { jobID ?? "paused|\(botId ?? "")|\(sessionId ?? "")" }

    private enum CodingKeys: String, CodingKey {
        case jobID = "id", kind, botId, botName, sessionId, taskId, state, reason, until, title, body, fix, price
    }
}

/// What a bot's conversation says about its model (`model_choice` of its state).
nonisolated struct BotModelChoiceDTO: Decodable, Hashable, Sendable {
    var on: Bool?
    var count: Int?
    var usable: Int?
    var models: [BotListModelDTO]?
    /// The key of the model the person set here, or nil while the bot picks for each job.
    var pinned: String?

    private enum CodingKeys: String, CodingKey { case on, count, usable, models, pinned, pinnedKey }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        on = try? box.decodeIfPresent(Bool.self, forKey: .on)
        count = try? box.decodeIfPresent(Int.self, forKey: .count)
        usable = try? box.decodeIfPresent(Int.self, forKey: .usable)
        models = (try? box.decodeIfPresent([BotRoutineLossy<BotListModelDTO>].self, forKey: .models))?.compactMap(\.value)
        // The key has its own field where `pinned` is only yes or no, for builds 45 to 47 (F93).
        pinned = (try? box.decodeIfPresent(String.self, forKey: .pinnedKey)) ?? (try? box.decodeIfPresent(String.self, forKey: .pinned))
    }

    var pinnedModel: BotListModelDTO? { pinned.flatMap { key in models?.first { $0.key == key } } }
}

nonisolated struct BotRunFactsDTO: Decodable, Sendable {
    nonisolated struct Inner: Decodable, Sendable { var startedAt: Double?; var endedAt: Double?; var costUsd: Double? }
    var run: Inner?
    var startedAt: Double?
    var endedAt: Double?
    var costUsd: Double?
    var facts: Inner { run ?? Inner(startedAt: startedAt, endedAt: endedAt, costUsd: costUsd) }
}

nonisolated enum BotModelWords {
    nonisolated struct GoodFor: Identifiable, Hashable, Sendable {
        var id: String
        /// On a list row's chip.
        var short: String
        var title: String
        var detail: String
    }
    static let goodFor = [
        GoodFor(id: "quick", short: "Quick", title: "Quick jobs", detail: "Checks, sorting, short replies"),
        GoodFor(id: "everyday", short: "Everyday", title: "Everyday jobs", detail: "Most of the work"),
        GoodFor(id: "hard", short: "Hard", title: "Hard jobs", detail: "Long write-ups, tricky problems"),
    ]
    static func short(_ id: String?) -> String { goodFor.first { $0.id == id }?.short ?? "Everyday" }

    static func clock(_ seconds: Double) -> String {
        Date(timeIntervalSince1970: seconds).formatted(date: .omitted, time: .shortened)
    }

    /// The line under a model's name.
    static func rowLine(_ model: BotListModelDTO) -> String {
        guard !model.works else { return model.account ?? "" }
        let why = model.whyText ?? whyNot(model.why)?.capitalizedFirst ?? "Not connected"
        if model.why == "limit", let until = model.until { return "\(why) until \(clock(until))" }
        return why
    }
    /// The row is red: it needs the person. One at its limit comes back by itself.
    static func isLost(_ model: BotListModelDTO) -> Bool { !model.works && model.why != "limit" }
    /// The row offers Fix.
    static func canFix(_ model: BotListModelDTO) -> Bool { isLost(model) && model.why != "removed" }

    static func allLost(_ list: BotModelListDTO) -> Bool {
        let models = list.models ?? []
        return list.on == true && !models.isEmpty && (list.usable ?? 0) == 0 && models.allSatisfy { $0.why != "limit" }
    }

    /// The switch's own line: the phone's short words (spec, section 3).
    static func switchLine(_ list: BotModelListDTO) -> String {
        if list.on != true { return "Off" }
        return allLost(list) ? "None is connected. Jobs wait." : "Only from the list below"
    }

    static func whyNot(_ why: String?) -> String? {
        switch why {
        case "signed_out": "signed out"
        case "limit": "at its limit"
        case "not_running": "not running"
        case "unreachable": "did not answer"
        case "removed": "removed"
        default: nil
        }
    }

    /// "Opus 5.6 · long write-up"
    static func pickLine(_ pick: BotModelPickDTO) -> (name: String, why: String)? {
        guard let name = pick.name, !name.isEmpty else { return nil }
        return (name, pick.reason?.isEmpty == false ? pick.reason! : "default")
    }
    static func pickDetail(_ pick: BotModelPickDTO) -> String {
        if let detail = pick.detail, !detail.isEmpty { return detail }
        return (pick.reason?.isEmpty == false ? pick.reason! : "default").capitalizedFirst + "."
    }
    static func notUsed(_ pick: BotModelPickDTO) -> String? {
        let names = (pick.notUsed ?? []).compactMap { one -> String? in
            guard let name = one.name, !name.isEmpty else { return nil }
            return name + (whyNot(one.why).map { " (\($0))" } ?? "")
        }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    static func spell(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        let s = Int(seconds.rounded()), m = s / 60, h = m / 60
        if h > 0 { return "\(h) h \(m % 60) min" }
        if m > 0 { return "\(m) min" + (s % 60 > 0 ? " \(s % 60) s" : "") }
        return "\(max(1, s)) s"
    }
    static func cost(_ usd: Double) -> String { usd > 0 && usd < 0.01 ? "Under $0.01" : String(format: "$%.2f", usd) }

    // MARK: A job that waits

    nonisolated enum HoldAct: Hashable, Sendable { case retry, another, connect, cancel, fix, back, kairos, price, model }
    nonisolated struct HoldButton: Hashable, Sendable { var act: HoldAct; var title: String; var gold = false; var quiet = false }

    static func holdSymbol(_ hold: BotModelHoldDTO) -> String {
        if hold.state == "failed" || hold.reason == "off" { return "exclamationmark.circle" }
        if hold.reason == "price" { return "pause.circle" }
        return ["limit", "spend", "busy"].contains(hold.reason) ? "clock" : "powerplug"
    }

    /// In a chat the bot answers in, Kairos can take the message, and it can always be given up.
    static func chatHoldButtons(_ hold: BotModelHoldDTO) -> [HoldButton] {
        guard hold.state != "going" else { return [] }
        // Nothing waits: there is no job to give up or to hand to Kairos.
        guard hold.jobID != nil else { return holdButtons(hold) }
        let nothingToFix = hold.state != "failed" && ["spend", "busy", "off"].contains(hold.reason)
        return (nothingToFix ? [] : holdButtons(hold).filter { $0.act != .cancel })
            + [HoldButton(act: .kairos, title: "Ask Kairos"), HoldButton(act: .cancel, title: "Cancel the job", quiet: true)]
    }

    static func holdButtons(_ hold: BotModelHoldDTO) -> [HoldButton] {
        let another = HoldButton(act: .another, title: "Use another model")
        if hold.state == "going" { return [] }
        if hold.state == "failed" { return [HoldButton(act: .retry, title: "Try again", gold: true), another] }
        switch hold.reason {
        case "none": return [HoldButton(act: .connect, title: "Connect a model", gold: true)]
        case "limit": return [another, HoldButton(act: .cancel, title: "Cancel the job", quiet: true)]
        // Two ways on. A sign-in that names no model can have no price.
        case "price":
            return (hold.price?.takesPrice == true ? [HoldButton(act: .price, title: "Add price", gold: true)] : [])
                + [HoldButton(act: .model, title: "Change model")]
                + (hold.jobID == nil ? [] : [HoldButton(act: .cancel, title: "Cancel the job", quiet: true)])
        // The bot's own limit, its other work, or it is off: no model changes that, so the desktop offers none either.
        case "spend", "busy", "off": return [HoldButton(act: .cancel, title: "Cancel the job", quiet: true)]
        default:
            guard let first = hold.fix?.first, first.why != "removed" else { return [another] }
            return [HoldButton(act: .fix, title: fixTitle(kind: first.kind, name: first.name, provider: first.provider), gold: true), another]
        }
    }

    /// The model to start for "Start …". The desktop's row carries no `model`: for one it runs itself, the name is its id.
    static func startable(_ fix: BotModelHoldDTO.Fix) -> String? { fix.model ?? (fix.kind == "local" ? fix.name : nil) }

    static func fixTitle(kind: String?, name: String?, provider: String?) -> String {
        if kind == "local" { return "Start \(name ?? "it")" }
        if kind?.hasSuffix("_cli") == true { return "Sign in to \(provider ?? "it")" }
        return "Reconnect \(provider ?? "it")"
    }
}

nonisolated extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
