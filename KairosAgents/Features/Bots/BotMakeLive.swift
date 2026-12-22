import SwiftUI

/// Everything the maker reads from the paired desktop: saved defaults, presets, the ready-made bots, tool servers and
/// whether it drafts from a sentence. Models and channels are read by `BotsSettingsLive`, as a bot's settings do.
@Observable
final class BotMakeLive {
    static let shared = BotMakeLive()

    private(set) var load: BotsLiveLoad = .idle
    /// This desktop answered that it cannot make a bot this way.
    private(set) var tooOld = false
    private(set) var defaults: BotMakeDefaultsDTO?
    private(set) var presets: [BotMakeStartDTO] = []
    private(set) var ready: [BotMakeStartDTO] = []
    private(set) var categories: [BotMakeCategoryDTO] = []
    private(set) var readyLoad: BotsLiveLoad = .idle
    private(set) var presetsLoad: BotsLiveLoad = .idle
    private(set) var servers: [BotMakeServer] = []
    private(set) var serversLoad: BotsLiveLoad = .idle
    private(set) var canDescribe = false
    private(set) var describing = false
    let sender = BotMakeSender()

    @ObservationIgnored private var account = "sample"
    @ObservationIgnored private var debugging = false

    var active: Bool { debugging || !Connection.shared.usesSampleData }

    /// The desktop has no model connection at all, so there is nothing to draft with.
    var noModels: Bool { BotsSettingsLive.shared.choicesLoad == .loaded && BotsSettingsLive.shared.choices.isEmpty }

    /// Names already in use, archived bots included.
    var taken: [String] { (BotsStore.shared.bots + BotsStore.shared.archived).map(\.name) }

    private func current(_ account: String) -> Bool { !debugging && BotsStore.accountKey == account }

    private func client() throws -> APIClient {
        guard let client = Connection.shared.client else { throw APIError.notPaired }
        return client
    }

    func follow() {
        guard !debugging, account != BotsStore.accountKey else { return }
        account = BotsStore.accountKey
        load = .idle; readyLoad = .idle; presetsLoad = .idle; serversLoad = .idle
        tooOld = false; canDescribe = false
        defaults = nil; presets = []; ready = []; categories = []; servers = []
    }

    /// Read what the page shows. The saved defaults must be read before a bot can be made; each other part says so on
    /// its own when it could not be read.
    func read() async {
        guard active, !debugging else { return }
        follow()
        let account = self.account
        if load != .loaded { load = .loading }
        await BotsStore.waitWhileConnecting()
        do {
            let view = try await client().botMakeDefaults()
            guard current(account) else { return }
            defaults = view.defaults
            tooOld = false
            load = .loaded
        } catch {
            guard current(account) else { return }
            if error is CancellationError { if load == .loading { load = .idle }; return }
            if case APIError.server(let status, _) = error, status == 404 || status == 405 {
                tooOld = true
                load = .loaded
                return
            }
            Connection.shared.note(error)
            if load != .loaded { load = .failed("Your desktop could not be read. " + error.plainWords) }
            return
        }
        async let presets: Void = readPresets(account)
        async let ready: Void = readReady(account)
        async let servers: Void = readServers(account)
        async let words: Void = readWords(account)
        async let models: Void = BotsSettingsLive.shared.loadChoices()
        async let channels: Void = BotsSettingsLive.shared.loadChannels()
        _ = await (presets, ready, servers, words, models, channels)
    }

    private func failed(_ error: Error, _ what: String, was: BotsLiveLoad) -> BotsLiveLoad {
        if error is CancellationError { return was == .loading ? .idle : was }
        return was == .loaded ? .loaded : .failed(what + " " + error.plainWords)
    }

    private func readPresets(_ account: String) async {
        do {
            let list = try await client().botMakePresets()
            guard current(account) else { return }
            presets = BotSetWire.items(list).items.filter { !($0.id ?? "").isEmpty }
            presetsLoad = .loaded
        } catch {
            guard current(account) else { return }
            presetsLoad = failed(error, "Your presets could not be read.", was: presetsLoad)
        }
    }

    private func readReady(_ account: String) async {
        do {
            let templates = try await client().botMakeTemplates()
            guard current(account) else { return }
            ready = BotSetWire.items(templates.ready?.bots).items.filter { !($0.id ?? "").isEmpty }
            categories = BotSetWire.items(templates.ready?.categories).items
            readyLoad = .loaded
        } catch {
            guard current(account) else { return }
            readyLoad = failed(error, "The ready-made bots could not be read.", was: readyLoad)
        }
    }

    private func readServers(_ account: String) async {
        do {
            let list = try await client().botMakeServers()
            guard current(account) else { return }
            servers = list
            serversLoad = .loaded
        } catch {
            guard current(account) else { return }
            serversLoad = failed(error, "The tool servers could not be read.", was: serversLoad)
        }
    }

    private func readWords(_ account: String) async {
        guard let client = try? client() else { return }
        let can = await client.botMakeCanDescribe()
        if current(account) { canDescribe = can }
    }

    /// Delete a saved preset. nil when it is gone, else why not.
    func deletePreset(_ id: String) async -> String? {
        guard !debugging else { return nil }
        let account = self.account
        do {
            try await client().botMakeDeletePreset(id)
        } catch APIError.server(let status, _) where status == 404 {
            // Already gone.
        } catch {
            return "The preset was not deleted. " + error.plainWords
        }
        if current(account) { presets.removeAll { $0.id == id } }
        return nil
    }

    // MARK: Starts

    /// Full access, as on the desktop. An account that is not an admin starts at Ask: the desktop refuses Full to one
    /// without access to the computer, and does not tell this phone which those are.
    private var approval: ApprovalLevel { debugging || Connection.shared.desktop?.isAdmin == true ? .full : .ask }

    func blank() -> NewBotDraft { BotMakeWire.blank(defaults, approval: approval) }

    func draft(_ start: BotMakeStartDTO, _ kind: BotMakeWire.StartKind) -> NewBotDraft {
        BotMakeWire.draft(from: start, kind: kind, defaults: defaults, taken: taken, approval: approval)
    }

    nonisolated enum Described { case draft(NewBotDraft), refused(String), busy }

    /// Draft a bot from the person's words. Nothing is made.
    func describe(_ words: String) async -> Described {
        guard !describing else { return .busy }
        describing = true
        defer { describing = false }
        let account = self.account
        do {
            let answer = try await client().botMakeSentence(words)
            guard current(account) else { return .busy }
            guard answer.kind == "bot", let raw = answer.draft, var start = raw.profile else {
                return .refused("That describes a team. This \(Device.noun) makes one bot at a time: describe one bot, or make the team in Kairos on your desktop.")
            }
            start.routines = raw.routines
            start.memorySeed = raw.memorySeed
            start.approvalMode = raw.approvalMode
            var draft = draft(start, .sentence)
            draft.drafted = true
            return .draft(draft)
        } catch APIError.server(let status, _) where status == 404 || status == 405 {
            canDescribe = false
            return .refused("Your desktop does not draft from a sentence right now.")
        } catch {
            return .refused(BotMakeWire.sentence(error.plainWords))
        }
    }

    // MARK: Create

    /// Make the bot, then read the roster and Home again so it is in both.
    func create(_ draft: NewBotDraft, base: NewBotDraft, form: UUID) async -> BotMakeOutcome {
        let account = BotsStore.accountKey
        let outcome = await sender.create(form: form, name: BotMakeWire.squash(draft.name),
                                          body: BotMakeWire.body(draft, base: base, defaults: defaults),
                                          roster: { try await self.client().agentRoster() },
                                          send: { try await self.client().botMake($0) })
        guard current(account) else { return .refused("This \(Device.noun) is now paired with another desktop.") }
        if case .made = outcome {
            await BotsStore.shared.loadRoster()
            await ChatStore.shared.refreshHome()
        }
        return outcome
    }

    // MARK: Pictures

    /// Made-up answers for a picture of the paired screens.
    func debugFill(describe: Bool = true, models: Bool = true, state: BotsLiveLoad = .loaded, old: Bool = false) {
        // Once: the picture's own page reads these, so filling them on every draw would draw it forever.
        guard !debugging else { return }
        debugging = true
        load = state
        tooOld = old
        canDescribe = describe
        defaults = try? KJSON.decode(BotMakeDefaultsViewDTO.self, from: BotMakeChecks.defaultsJSON).defaults
        presets = BotSetWire.items(try? KJSON.decode([BotSetLossy<BotMakeStartDTO>].self, from: BotMakeChecks.presetsJSON)).items
        let made = try? KJSON.decode(BotMakeTemplatesDTO.self, from: BotMakeChecks.templatesJSON)
        ready = BotSetWire.items(made?.ready?.bots).items
        categories = BotSetWire.items(made?.ready?.categories).items
        servers = [BotMakeServer(id: "m1", name: "Notion"), BotMakeServer(id: "m2", name: "Linear")]
        readyLoad = .loaded; presetsLoad = .loaded; serversLoad = .loaded
        let settings = BotsSettingsLive.shared
        settings.choices = !models ? [] : [ModelChoiceDTO(id: "e1", name: "Claude", model: "claude-sonnet", kind: "claude_cli"),
                                           ModelChoiceDTO(id: "e2", name: "Qwen on this Mac", model: "qwen3", kind: "local")]
        settings.choicesLoad = .loaded
        settings.channels = [TaskChannelDTO(id: "telegram", label: "Telegram", configured: true)]
        settings.channelsLoad = .loaded
    }
}
