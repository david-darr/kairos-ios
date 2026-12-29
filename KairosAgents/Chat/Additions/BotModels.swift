import SwiftUI

/// One bot's list of allowed models, as its Access page shows and changes it. Every save answers the new list.
@Observable
final class BotModels {
    @ObservationIgnored private static var known: [String: BotModels] = [:]
    @ObservationIgnored private static var owner = ""

    static func of(_ botID: String) -> BotModels {
        if owner != SearchLiveModel.accountKey {
            owner = SearchLiveModel.accountKey
            known = [:]
        }
        if let one = known[botID] { return one }
        let made = BotModels(botID: botID)
        known[botID] = made
        return made
    }

    let botID: String
    private(set) var list: BotModelListDTO?
    /// What is being saved ("on", "add", "fix:<key>"), or "".
    private(set) var busy = ""
    private(set) var problem: String?
    @ObservationIgnored private var asked = 0

    init(botID: String) { self.botID = botID }

    private var path: String { "/api/bots/\(ChatsWire.part(botID))/models" }
    /// The setting shows for this bot.
    var offered: Bool { DeskFeatures.shared.has(.modelChoice) && list?.offered == true }
    var models: [BotListModelDTO] { list?.models ?? [] }
    var full: Bool { list?.max.map { models.count >= $0 } ?? false }

    func load(fresh: Bool = false) async {
        guard DeskFeatures.shared.has(.modelChoice) else { return }
        asked += 1
        let mine = asked
        guard let read: BotModelListDTO = try? await ChatsWire.ask("GET", path, query: ["fresh": fresh ? "true" : nil]), mine == asked, busy.isEmpty || busy.hasPrefix("fix:") else { return }
        withAnimation(Motion.snappy) { list = read }
    }

    @discardableResult
    func change(_ op: String, _ fields: [String: Any] = [:], what: String? = nil) async -> Bool {
        guard busy.isEmpty else { return false }
        busy = what ?? op
        problem = nil
        defer { busy = "" }
        do {
            asked += 1
            let next: BotModelListDTO = try await ChatsWire.ask("POST", path, json: fields.merging(["op": op]) { old, _ in old })
            withAnimation(Motion.snappy) { list = next }
            return true
        } catch {
            withAnimation(Motion.snappy) { problem = ChatsWire.refusal(error) ?? "Could not save. Nothing changed. Try again." }
            return false
        }
    }

    private func naming(_ model: BotListModelDTO) -> [String: Any] {
        var out: [String: Any] = ["endpoint_id": model.endpointId ?? ""]
        if let id = model.model, !id.isEmpty { out["model"] = id }
        if let effort = model.effort, !effort.isEmpty { out["effort"] = effort }
        return out
    }

    func add(_ model: BotListModelDTO) async -> Bool { await change("add", naming(model), what: "add:\(model.key)") }
    func setGoodFor(_ model: BotListModelDTO, _ value: String) async { await change("good_for", ["key": model.key, "good_for": value]) }
    func makeDefault(_ model: BotListModelDTO) async { await change("default", ["key": model.key]) }

    func remove(_ model: BotListModelDTO) async -> Bool {
        let at = models.firstIndex { $0.key == model.key } ?? 0
        guard await change("remove", ["key": model.key]) else { return false }
        ActionNotices.shared.show("\(model.shownName) removed", action: "Undo", symbol: "minus.circle", seconds: 12) {
            Task { await self.change("add", self.naming(model).merging(["good_for": model.goodFor ?? "everyday", "at": at]) { old, _ in old }) }
        }
        return true
    }

    /// Everything connected, by account, with what is on the list already marked.
    func addable() async throws -> [BotAddableDTO.Account] {
        let read: BotAddableDTO = try await ChatsWire.ask("GET", path + "/addable")
        return read.accounts ?? []
    }

    func fix(_ model: BotListModelDTO) async {
        guard busy.isEmpty else { return }
        busy = "fix:\(model.key)"
        problem = nil
        await BotReconnect.run(kind: model.kind, endpointID: model.endpointId, model: model.model, provider: model.provider)
        await load(fresh: true)
        busy = ""
    }
}

/// Getting a connection back. A subscription signs in in its own window on the desktop, so away from it the phone says
/// where; a model Kairos runs itself is started from here.
enum BotReconnect {
    static func run(kind: String?, endpointID: String?, model: String?, provider: String?) async {
        if ChatsWire.sample {
            let _: AnyAnswer? = try? await ChatsWire.ask("POST", "/api/sample/reconnect", json: ["endpoint_id": endpointID ?? ""])
            return
        }
        if kind == "local" {
            if let model, !model.isEmpty {
                let _: AnyAnswer? = try? await ChatsWire.ask("POST", "/api/cookbook/engine/start/\(ChatsWire.part(model))", json: [:])
            }
            return
        }
        let place = Connection.shared.desktop.map { $0.serverName.isEmpty ? "your desktop" : $0.serverName } ?? "your desktop"
        ActionNotices.shared.show(kind?.hasSuffix("_cli") == true ? "Sign in to \(provider ?? "it") on \(place)." : "Reconnect \(provider ?? "it") on \(place).",
                                  symbol: "desktopcomputer")
    }
}

/// The holds of jobs that are not in a conversation (routines), for the Inbox and a routine's page.
enum BotHolds {
    static func path(_ hold: BotModelHoldDTO, _ tail: String) -> String { "/api/bot-model-holds/\(ChatsWire.part(hold.jobID ?? ""))/\(tail)" }

    nonisolated struct Answer: Decodable, Sendable { var hold: BotModelHoldDTO?; var cancelled: Bool? }
    nonisolated struct All: Decodable, Sendable { var holds: [BotModelHoldDTO]? }

    static func all() async -> [BotModelHoldDTO] {
        guard DeskFeatures.shared.has(.modelChoice) else { return [] }
        let read: All? = try? await ChatsWire.ask("GET", "/api/bot-model-holds")
        return read?.holds ?? []
    }
}
