import Foundation
import Observation
import SwiftUI

/// The one data store in front of Home and the chats. Screens read it and call it; it talks to
/// whichever backend is in use (the sample one until a desktop is paired, the live one after).
@Observable
final class ChatStore {
    static let shared = ChatStore()

    private(set) var isSample = true
    /// Goes up when the data source changes (paired, unpaired), so open screens can go back to Home.
    private(set) var generation = 0

    // Home
    private(set) var bots: [Bot] = []
    private(set) var pinnedIDs: [String] = []
    private(set) var conversations: [Conversation] = []
    private(set) var glance = Glance()
    private(set) var projects: [ChatProject] = []
    /// Teams the person pinned on Home. The desktop has no pin for a team, so these stay on this phone.
    private(set) var pinnedTeamIDs: [String]
    private(set) var homeLoaded = false
    /// Why Home could not be read, in plain words. nil when it could.
    private(set) var homeError: String?

    /// Every turn the desktop is running (and ones that just ended), by chat or bot conversation id.
    private(set) var runs: [String: RunState] = [:] {
        didSet {
            let now = runs.mapValues(\.withoutWords)
            if now != turns { turns = now }
        }
    }
    /// The same turns without what they are saying, so they change when a turn does and not with every word. A screen asks
    /// these what goes on; only the conversation itself reads the words.
    private(set) var turns: [String: RunState] = [:]

    @ObservationIgnored private var backend: ChatBackend
    private let connection: Connection
    @ObservationIgnored private var modelChats: [String: ModelChatState] = [:]
    @ObservationIgnored private var botChats: [String: BotChatState] = [:]
    private var threadOwners: [String: String] = [:]
    /// What a conversation Home does not list turned out to be.
    private var places: [String: ChatPlace] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var deletedChats: Set<String> = []
    @ObservationIgnored private var homeRefresh: Task<Void, Never>?
    /// Chats on screen now (model chat ids, and bot ids): they read as read whatever the list says.
    @ObservationIgnored private var openChats: Set<String> = []
    @ObservationIgnored private var openBots: Set<String> = []
    @ObservationIgnored private var polls = 0
    /// The desktop and account the chats on screen belong to.
    @ObservationIgnored private var shownAccount = UnsentText.sample
    @ObservationIgnored private var loadingHome = false

    private static let teamPinsKey = "homeTeamPins"
    private static let sampleTeamPins = ["content"]

    private init() {
        connection = Connection.shared
        backend = SampleBackend()
        pinnedTeamIDs = ChatStore.sampleTeamPins
        attach()
        connection.onChange = { [weak self] in self?.connectionChanged() }
        connection.onPacket = { [weak self] data in
            KipHands.shared.heard(data)
            (self?.backend as? LiveBackend)?.handle(packet: data)
        }
        connection.onStreamOpen = { [weak self] in
            guard let self, !self.isSample else { return }
            Task { await self.refreshHome() }
        }
        connectionChanged()
    }

    private func attach() {
        backend.onEvent = { [weak self] event in self?.apply(event) }
    }

    /// The connection moved between sample data and a paired desktop (or the other way).
    private func connectionChanged() {
        let wantSample = connection.usesSampleData
        // The unsent words change hands first: the chats made below read them.
        UnsentText.shared.follow()
        WaitingText.shared.follow()
        let account = BotsStore.accountKey
        if wantSample != backend.isSample || account != shownAccount {
            shownAccount = account
            backend.onEvent = nil
            backend = wantSample ? SampleBackend() : LiveBackend(connection: connection)
            isSample = wantSample
            attach()
            bots = []
            pinnedIDs = []
            conversations = []
            projects = []
            pinnedTeamIDs = wantSample ? ChatStore.sampleTeamPins : (UserDefaults.standard.stringArray(forKey: ChatStore.teamPinsKey) ?? [])
            glance = Glance()
            runs = [:]
            modelChats = [:]
            botChats = [:]
            madeChats = [:]
            threadOwners = [:]
            places = [:]
            deletedChats = []
            homeLoaded = false
            homeError = nil
            // Pictures and design lists read from one desktop never stay for another, or for the sample chats.
            ChatThumbLive.shared.reset()
            ChatThumbDesigns.shared.reset()
            generation += 1
            publishNumbers()
        }
        if !wantSample {
            switch connection.state {
            case .connected:
                Task {
                    await sendWaiting()
                    await refreshHome()
                }
            case .signedOut:
                homeError = "This \(Device.noun) is no longer paired. Pair it again to see your chats."
            default:
                break
            }
        }
    }

    /// The desktop is back: what was written while it was away goes now, chat by chat.
    func sendWaiting() async {
        for place in WaitingText.shared.places {
            if place.hasPrefix(UnsentText.chat("")) {
                await modelChat(String(place.dropFirst(UnsentText.chat("").count))).sendWaiting()
            } else if place.hasPrefix(UnsentText.bot("")) {
                await botChat(String(place.dropFirst(UnsentText.bot("").count))).sendWaiting()
            }
        }
    }

    // MARK: Home

    func bot(_ id: String) -> Bot {
        if let bot = bots.first(where: { $0.id == id }) { return bot }
        return isSample ? SampleData.bot(id) : Bot(id: id, name: "Bot", role: "", colorHex: Palette.botSand, status: .offline)
    }

    /// Kip, the front desk: always first on Home.
    var kip: Bot? { bots.first(where: \.isKip) ?? (isSample ? SampleData.kip : nil) }

    /// The bots the person pinned, without Kip (Home always shows Kip first).
    var pinnedBots: [Bot] { pinnedIDs.filter { id in bots.contains { $0.id == id && !$0.isKip } }.map(bot) }

    /// Every single bot (not teams), Kip first, then the roster order.
    var singleBots: [Bot] {
        let all = bots.filter(\.members.isEmpty)
        return all.filter(\.isKip) + all.filter { !$0.isKip }
    }

    /// Model chats only, starred first, then newest.
    var chats: [Conversation] { conversations.filter { $0.kind == .model } }

    /// The newest conversation with each bot, by bot id.
    var botConversations: [String: Conversation] {
        var result: [String: Conversation] = [:]
        for conversation in conversations {
            if case .bot(let id) = conversation.kind, result[id] == nil { result[id] = conversation }
        }
        return result
    }

    func project(_ id: String) -> ChatProject? { projects.first { $0.id == id } }

    func chats(inProject id: String) -> [Conversation] { chats.filter { $0.projectID == id } }

    func isPinned(bot id: String) -> Bool { pinnedIDs.contains(id) }

    func isPinned(team id: String) -> Bool { pinnedTeamIDs.contains(id) }

    /// Pin or unpin a bot on Home. Saved on the desktop, so its Bots sidebar shows the same pins.
    func togglePin(bot id: String) async -> String? {
        let wanted = !pinnedIDs.contains(id)
        let before = pinnedIDs
        if wanted { pinnedIDs.append(id) } else { pinnedIDs.removeAll { $0 == id } }
        do {
            try await backend.pinBot(id, pinned: wanted)
            return nil
        } catch {
            pinnedIDs = before
            return error.plainWords
        }
    }

    /// The desktop's bot pins, read by the Bots area with its roster: Home's list follows, keeping its order.
    func adoptPins(_ pins: Set<String>, order: [String]) {
        guard !isSample else { return }
        let kept = pinnedIDs.filter { pins.contains($0) }
        let fresh = kept + order.filter { pins.contains($0) && !kept.contains($0) }
        if fresh != pinnedIDs { pinnedIDs = fresh }
    }

    /// Swap two pinned bots on Home. Only the sample can reorder pins; the desktop keeps its own order.
    func swapPins(_ first: String, _ second: String) {
        guard isSample, let a = pinnedIDs.firstIndex(of: first), let b = pinnedIDs.firstIndex(of: second) else { return }
        pinnedIDs.swapAt(a, b)
        (backend as? SampleBackend)?.pinOrder(pinnedIDs)
    }

    /// Pin or unpin a team on Home. Kept on this phone: the desktop has no pin for a team.
    func togglePin(team id: String) {
        if pinnedTeamIDs.contains(id) { pinnedTeamIDs.removeAll { $0 == id } } else { pinnedTeamIDs.append(id) }
        if !isSample { UserDefaults.standard.set(pinnedTeamIDs, forKey: ChatStore.teamPinsKey) }
    }

    /// Put a chat in a project, or take it out (nil).
    func move(chat id: String, toProject projectID: String?) async -> String? {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return nil }
        let before = conversations[index].projectID
        withAnimation(Motion.snappy) { conversations[index].projectID = projectID }
        do {
            try await backend.setChatProject(id, projectID: projectID)
            refreshHomeSoon()
            return nil
        } catch {
            if let again = conversations.firstIndex(where: { $0.id == id }) { withAnimation(Motion.snappy) { conversations[again].projectID = before } }
            return error.plainWords
        }
    }

    func createProject(name: String, instructions: String) async throws -> ChatProject {
        let made = try await backend.createProject(name: name, instructions: instructions)
        if !projects.contains(where: { $0.id == made.id }) {
            projects.append(made)
            projects.sort { $0.name.lowercased() < $1.name.lowercased() }
        }
        return made
    }

    /// A starred chat moves to the top at once; the desktop's list follows on the next read.
    fileprivate func starChanged(_ id: String, starred: Bool) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        var remaining = conversations
        var moved = remaining.remove(at: index)
        moved.starred = starred
        let models = remaining.filter { $0.kind == .model }
        let others = remaining.filter { $0.kind != .model }
        let stars = models.filter(\.starred)
        let rest = models.filter { !$0.starred }
        withAnimation(Motion.snappy) {
            conversations = starred ? [moved] + stars + rest + others : stars + [moved] + rest + others
        }
    }

    /// The sample's pill is a made-up line. Checks and real-tap tests (`-kLiveWork`) see the one a paired phone works out.
    #if DEBUG
    static var showsRealWork = UserDefaults.standard.string(forKey: "kLiveWork") != nil
    #else
    private static let showsRealWork = false
    #endif

    /// What the live-work pill above the tab bar says, or nil when nothing runs.
    var liveWork: LiveWork? {
        if isSample, !Self.showsRealWork { return SampleData.liveWork }
        let active = turns.filter { $0.value.isRunning }
        // The one running longest, and always the same one of two that began together.
        guard let first = active.min(by: {
            ($0.value.startedAt ?? .distantPast, $0.key) < ($1.value.startedAt ?? .distantPast, $1.key)
        }) else { return nil }
        let id = first.key, others = active.count - 1
        if let botID = threadOwners[id] {
            return LiveWork(botID: botID, text: "\(bot(botID).name) is working", others: others, chatID: id, place: places[id] ?? .bot(botID))
        }
        let row = conversations.first { $0.id == id }
        return LiveWork(botID: row.flatMap(ChatRowBot.of)?.id, text: "Working on \(currentTitle(id, first.value))", others: others, chatID: id,
                        model: row?.model ?? backend.rowModel(chat: id))
    }

    /// What a conversation is. Only one Home does not list, and this phone did not start, is asked about: a bot's other
    /// conversation, or its seat in a room, looks like a chat until then.
    func place(of id: String, known: ChatPlace = .chat) async -> ChatPlace {
        if deletedChats.contains(id) { return .gone }
        if let place = places[id] { return place }
        guard known == .chat, threadOwners[id] == nil, modelChats[id] == nil, !conversations.contains(where: { $0.id == id }) else { return known }
        let source = backend
        // No answer: the chat opens, and says itself what is wrong.
        guard let place = try? await source.place(of: id), source === backend else { return known }
        places[id] = place
        switch place {
        case .bot(let botID), .room(_, bot: let botID): threadOwners[id] = botID
        case .chat, .gone: break
        }
        return place
    }

    /// Learn what the running conversations are, so the pill names a bot as a bot.
    private func learnPlaces() {
        guard homeLoaded else { return }
        for (id, run) in runs where run.isRunning && !asking.contains(id) {
            guard threadOwners[id] == nil, places[id] == nil, modelChats[id] == nil, !conversations.contains(where: { $0.id == id }) else { continue }
            asking.insert(id)
            Task {
                _ = await place(of: id)
                asking.remove(id)
            }
        }
    }

    /// A chat's title now. A turn keeps the title it started under, and a new chat is named after that.
    func currentTitle(_ id: String, _ run: RunState) -> String {
        if threadOwners[id] == nil {
            if let row = conversations.first(where: { $0.id == id }), row.kind == .model, !row.title.isEmpty { return row.title }
            if let open = modelChats[id], open.title != "New chat" { return open.title }
        }
        return run.title.isEmpty ? "A chat" : run.title
    }

    /// The rows name the models again: a chat's model, this phone's default or the names themselves changed.
    func modelsChanged() {
        for index in conversations.indices where conversations[index].kind == .model {
            let model = backend.rowModel(chat: conversations[index].id)
            if conversations[index].model != model { conversations[index].model = model }
        }
    }

    /// The model of a chat that is not in Home's list.
    func rowModel(endpointID: String?) -> ChatRowModel? { backend.rowModel(endpointID: endpointID) }

    func refreshHome() async {
        guard !loadingHome else { return }
        loadingHome = true
        defer { loadingHome = false }
        let source = backend
        do {
            let home = try await source.loadHome()
            guard source === backend else { return }
            show(home)
            homeLoaded = true
            homeError = nil
        } catch {
            guard source === backend else { return }
            homeError = error.plainWords
        }
        await refreshGlance()
        // The desktop's optional parts, and how many chats are archived.
        await DeskFeatures.shared.refresh()
        await KipFigureStore.follow()
        for id in openChats { await modelChats[id]?.switchesRead() }
        await ChatCalls.shared.refresh()
        await ChatArchive.shared.refresh()
        if homeWanted {
            homeWanted = false
            loadingHome = false
            await refreshHome()
        }
    }

    // MARK: Archived chats (ChatArchive)

    /// Chats just archived, and when: a Home read already on its way still lists them.
    @ObservationIgnored private var leftHome: [String: Date] = [:]
    @ObservationIgnored private var homeWanted = false

    /// These rows leave now.
    func dropArchived(_ ids: Set<String>) {
        for id in ids { leftHome[id] = Date() }
        withAnimation(Motion.snappy) { conversations.removeAll { ids.contains($0.id) } }
    }

    /// Some of them are back: what was hidden may show again.
    func letBack() { leftHome = [:] }

    /// Read Home's list again, after the read under way if there is one.
    func homeChanged() async {
        guard loadingHome else { return await refreshHome() }
        homeWanted = true
    }

    func refreshGlance() async {
        let source = backend
        if let fresh = try? await source.loadGlance(), source === backend {
            glance = fresh
            publishNumbers()
        }
    }

    func loadModelUsage() async throws -> [ModelUsageGroup] {
        let source = backend
        let groups = try await source.loadModelUsage()
        guard source === backend else { throw CancellationError() }
        try Task.checkCancellation()
        return groups
    }

    func loadUsagePlan(refresh: Bool = false) async throws -> BotKnowPlanDTO {
        let source = backend
        let plan = try await source.loadUsagePlan(refresh: refresh)
        guard source === backend else { throw CancellationError() }
        try Task.checkCancellation()
        return plan
    }

    /// The slim poll, while Home is on screen.
    func poll() async {
        guard !isSample, connection.isConnected else { return }
        polls += 1
        let source = backend
        if let home = try? await source.pollHome(), source === backend {
            show(home)
            homeError = nil
        }
        if polls % 3 == 0 { await refreshGlance() }
    }

    private func show(_ home: HomeData) {
        bots = home.bots
        pinnedIDs = home.pinned
        leftHome = leftHome.filter { Date().timeIntervalSince($0.value) < 6 }
        conversations = leftHome.isEmpty ? home.conversations : home.conversations.filter { leftHome[$0.id] == nil }
        projects = home.projects
        for conversation in home.conversations {
            if case .bot(let botID) = conversation.kind, threadOwners[conversation.id] != botID { threadOwners[conversation.id] = botID }
        }
        for chat in botChats.values { chat.botChanged() }
        clearOpenUnread()
        learnPlaces()
    }

    /// A chat came on screen (`on`) or left it. Opening one ends its Live Activity and clears its unread mark
    /// here at once; the backend keeps it read (the desktop for a bot, this phone's seen times for a model chat).
    func chatOnScreen(chatID: String?, botID: String?, _ on: Bool) {
        if let botID {
            if on { openBots.insert(botID) } else { openBots.remove(botID) }
        } else if let chatID {
            if on { openChats.insert(chatID) } else { openChats.remove(chatID) }
            backend.markChatSeen(chatID)
        }
        if on { ConnectionSeam.chatOpened(chatID, botID) }
        // The desktop's live design news is wanted for the chats on screen.
        if let chatID, !isSample { ChatThumbDesigns.shared.watch(chatID, on) }
        clearOpenUnread()
    }

    /// Whether this bot's conversation is on screen right now.
    func isOpen(bot botID: String) -> Bool { openBots.contains(botID) }

    private func clearOpenUnread() {
        for index in conversations.indices where conversations[index].unread {
            switch conversations[index].kind {
            case .model: if openChats.contains(conversations[index].id) { conversations[index].unread = false }
            case .bot(let botID): if openBots.contains(botID) { conversations[index].unread = false }
            }
        }
    }

    private func refreshHomeSoon() {
        homeRefresh?.cancel()
        homeRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            await self?.refreshHome()
        }
    }

    // MARK: Chats

    /// The state for one model chat. nil makes a brand new one, created on the desktop at the first send.
    /// A Chats session already open in this launch, without making one (the call screen and its Live Activity name it).
    func knownModelChat(_ id: String) -> ModelChatState? { modelChats[id] }

    func modelChat(_ id: String?) -> ModelChatState {
        if let id, let known = modelChats[id] { return known }
        let state = ModelChatState(store: self, id: id)
        if let id { modelChats[id] = state }
        return state
    }

    /// The New chat screen: a brand new model chat, in this project if one is named. What was typed there and not sent
    /// is still in its box.
    func newModelChat(inProject projectID: String?) -> ModelChatState {
        let state = ModelChatState(store: self, id: nil, place: UnsentText.newChat(inProject: projectID))
        state.projectID = projectID
        return state
    }

    /// Chats begun by another screen (the Make tab's prompt card) and not yet on screen, found by the route's token.
    @ObservationIgnored private var madeChats: [String: ModelChatState] = [:]

    /// Keep a chat whose first message was just sent, and hand back the token that opens it.
    func stageMadeChat(_ chat: ModelChatState) -> String {
        let token = UUID().uuidString
        madeChats[token] = chat
        return token
    }

    /// The staged chat for a token. Kept, not taken: the route's screen may be built more than once, and each
    /// time it must find the same chat.
    func madeChat(_ token: String) -> ModelChatState {
        madeChats[token] ?? ModelChatState(store: self, id: nil)
    }

    func botChat(_ botID: String) -> BotChatState {
        if let known = botChats[botID] { return known }
        let state = BotChatState(store: self, botID: botID)
        botChats[botID] = state
        return state
    }

    fileprivate var source: ChatBackend { backend }

    fileprivate func adopt(_ chat: ModelChatState, id: String) {
        modelChats[id] = chat
    }

    fileprivate func own(thread id: String, botID: String) {
        threadOwners[id] = botID
    }

    fileprivate func forgetRun(_ id: String, turnID: String) {
        if let run = runs[id], run.turnID == turnID, !run.isRunning { runs[id] = nil }
    }

    fileprivate func removed(chatID: String) {
        modelChats[chatID] = nil
        deletedChats.insert(chatID)
        UnsentText.shared.set("", at: UnsentText.chat(chatID))
        WaitingText.shared.clear(UnsentText.chat(chatID))
        runs[chatID] = nil
        withAnimation(Motion.snappy) { conversations.removeAll { $0.id == chatID } }
        refreshHomeSoon()
    }

    fileprivate func touched() { refreshHomeSoon() }

    fileprivate func note(_ error: Error) { connection.note(error) }

    // MARK: Events

    func apply(_ event: StoreEvent) {
        switch event {
        case .snapshot(let fresh):
            let ended = runs.filter { $0.value.isRunning && fresh[$0.key] == nil }
            var next = fresh
            for (id, run) in ended {
                // It finished while this phone was away from the stream: the saved chat has the result.
                var done = run
                done.status = .done
                done.request = nil
                next[id] = done
            }
            runs = next
            for (id, run) in ended { runEnded(id, run: run) }
            for (id, run) in fresh where run.isRunning { ConnectionSeam.runChanged(info(id, run)) }
            ConnectionSeam.runsRunning(Set(fresh.values.filter(\.isRunning).map(\.turnID)))
            learnPlaces()
        case .started(let chatID, let run):
            runs[chatID] = run
            modelChats[chatID]?.runStarted(run)
            markWorking(chatID, true)
            ConnectionSeam.runBegan(info(chatID, run))
            learnPlaces()
        case .chunk(let chatID, let turnID, let text):
            guard var run = runs[chatID], run.turnID == turnID else { return }
            run.text += text
            runs[chatID] = run
        case .interim(let chatID, let turnID):
            guard var run = runs[chatID], run.turnID == turnID else { return }
            let cut = min(run.boundary, run.text.count)
            let tail = String(run.text.dropFirst(cut)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                run.notes += (run.notes.isEmpty ? "" : "\n\n") + tail
                run.text = String(run.text.prefix(cut))
            }
            runs[chatID] = run
        case .step(let chatID, let turnID, let id, let name, let text, let finished, let failed):
            guard var run = runs[chatID], run.turnID == turnID else { return }
            TranscriptParsing.apply(id: id, name: name, text: text, finished: finished, failed: failed, to: &run.steps)
            run.boundary = run.text.count
            runs[chatID] = run
            ConnectionSeam.runChanged(info(chatID, run))
        case .changed(let chatID, let turnID, let change):
            guard var run = runs[chatID], run.turnID == turnID else { return }
            let wasRunning = run.isRunning
            if let status = change.status { run.status = status }
            if let stopping = change.stopping { run.stopping = stopping }
            if change.requestChanged { run.request = change.request }
            if change.errorChanged { run.error = change.error }
            if change.undoChanged { run.undoMissing = change.undoMissing }
            if change.providerDetailChanged { run.providerDetail = change.providerDetail }
            if let control = change.textControl {
                // A command typed in words: its line, and (for a raise to Full access) the button's offer.
                run.control = control
                modelChats[chatID]?.controlArrived(control)
            }
            runs[chatID] = run
            if wasRunning && !run.isRunning {
                runEnded(chatID, run: run)
            } else {
                ConnectionSeam.runChanged(info(chatID, run))
            }
        case .undoNotice(let chatID, let checkpoint, let value):
            modelChats[chatID]?.undoNotice(checkpoint, value)
            if runs[chatID]?.undoMissing?.checkpoint == checkpoint { runs[chatID]?.undoMissing = value }
        case .background(let chatID, let items, let notes):
            modelChats[chatID]?.background = items
            if let notes { modelChats[chatID]?.heard(notes) }
        case .followup(let chatID, let entry):
            modelChats[chatID]?.followup(entry)
        case .callLine(let chatID, let entry):
            modelChats[chatID]?.said(entry)
        case .botQueue(let threadID, let items, let revision, let paused):
            botChat(forThread: threadID)?.queueChanged(items, revision: revision, paused: paused)
        case .botRequest(let threadID, let request, let open):
            botChat(forThread: threadID)?.requestChanged(request, open: open)
            refreshHomeSoon()
        case .botChanged(let threadID):
            botChat(forThread: threadID)?.refreshNewest()
        case .designChanged(let chatID):
            ChatThumbDesigns.shared.changed(chat: chatID)
        case .archiveChanged(let chatID):
            Task { await ChatArchive.shared.changed() }
            if let chatID, openChats.contains(chatID), let chat = modelChats[chatID], !chat.isBusy { Task { await chat.load() } }
        case .answererChanged(let chatID):
            if let chat = modelChats[chatID] {
                Task {
                    await chat.answerer.refresh()
                    if openChats.contains(chatID), !chat.isBusy { await chat.load() }
                }
            }
            refreshHomeSoon()
        case .modelNames:
            modelsChanged()
        case .modelHold(let threadID, let hold):
            if let threadID {
                botChat(forThread: threadID)?.holdChanged(hold)
                modelChats[threadID]?.answerer.holdChanged(hold)
            }
        }
    }

    /// A call's summary is in its conversation now: what is on screen reads it.
    func callSummarySaved(in id: String) {
        if openChats.contains(id), let chat = modelChats[id], !chat.isBusy { Task { await chat.load() } }
        botChat(forThread: id)?.refreshNewest()
    }

    private func botChat(forThread id: String) -> BotChatState? {
        if let botID = threadOwners[id], let chat = botChats[botID] { return chat }
        return botChats.values.first { $0.threadID == id }
    }

    private func runEnded(_ id: String, run: RunState) {
        markWorking(id, false)
        modelChats[id]?.runEnded(run)
        botChat(forThread: id)?.runEnded(run)
        if modelChats[id] == nil && botChat(forThread: id) == nil {
            // Nobody is looking at it: there is nothing to reload, so let the finished turn go.
            runs[id] = nil
        }
        ConnectionSeam.runEnded(info(id, run))
        refreshHomeSoon()
    }

    private func markWorking(_ id: String, _ working: Bool) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].working = working
        if working {
            conversations[index].time = "now"
            // The same words the desktop read gives a working chat (LiveBackend.composeHome), so a poll after this
            // changes nothing in the row. The prompt used here before flipped the row's text on every reload.
            if case .model = conversations[index].kind { conversations[index].preview = "Working on it" }
        }
    }

    // MARK: The native seam

    private func info(_ id: String, _ run: RunState) -> ConnectionSeam.RunInfo {
        let botID = threadOwners[id]
        return ConnectionSeam.RunInfo(
            chatID: id, turnID: run.turnID, title: botID == nil ? currentTitle(id, run) : run.title, botID: botID, botName: botID.map { bot($0).name },
            step: (run.steps.last(where: { !$0.done }) ?? run.steps.last)?.plainLabel(running: true) ?? "",
            status: run.status.rawValue, waitingOnPerson: run.request != nil, error: run.error)
    }

    private func publishNumbers() {
        guard !isSample else { return }
        ConnectionSeam.homeChanged(ConnectionSeam.HomeNumbers(
            needsYou: glance.needsYou, running: glance.running,
            usage: glance.usage.map { ConnectionSeam.Usage(provider: $0.label, percent: $0.percent) },
            nextEvent: glance.nextEvent))
    }

    /// Stop the turn a Live Activity or a notification names (`NativeBridge.stop`).
    func stopRun(turnID: String) async {
        guard let entry = runs.first(where: { $0.value.turnID == turnID }) else { return }
        do {
            if let botID = threadOwners[entry.key] {
                _ = botID
                try await backend.interrupt(threadID: entry.key, turnID: turnID)
            } else {
                try await backend.stop(chatID: entry.key, turnID: turnID)
            }
        } catch {
            connection.note(error)
        }
    }
}

#if DEBUG
extension ChatStore {
    /// Checks only: the same chat is asked something on the desktop.
    func debugAskElsewhere(_ id: String, _ text: String, _ references: [JSONValue]) async throws {
        _ = try await source.sendModel(chatID: id, text: text, references: references, attachments: [], requestID: UUID().uuidString,
                                       approvalID: nil, origin: .typed, answerBy: nil, modelKey: nil)
    }

    /// Checks only: put a turn in place (or take it away) without the live stream, so no Live Activity starts.
    func debugSetRun(_ chatID: String, _ run: RunState?) { runs[chatID] = run }

    /// Real-tap checks only (`-kLiveWork kip`, `scout`, `project`, `new`): made-up work that began before any other.
    func debugLiveWork(_ which: String) {
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            switch which {
            case "project": runs["c-garden"] = RunState(turnID: "debug-live", title: "New Chat", startedAt: .distantPast)
            case "kip", "scout":
                threadOwners["t-" + which] = which
                runs["t-" + which] = RunState(turnID: "debug-live", title: which, startedAt: .distantPast)
            case "ends":
                // Its reply ends, and the pill with it, a moment after it shows.
                runs["c-trip"] = RunState(turnID: "debug-live", title: "New Chat", startedAt: .distantPast)
                try? await Task.sleep(for: .seconds(6))
                runs["c-trip"]?.status = .done
            default: break
            }
        }
    }

    /// Checks: the pill as a paired phone works it out for these runs, and nothing else running.
    func debugWork(for made: [String: RunState], owners: [String: String] = [:], _ read: (LiveWork?) throws -> Void) rethrows {
        let before = (runs, threadOwners, Self.showsRealWork)
        defer { (runs, threadOwners, Self.showsRealWork) = before }
        Self.showsRealWork = true
        runs = made
        threadOwners.merge(owners) { _, new in new }
        try read(liveWork)
    }

    func debugDeleted(_ id: String) { deletedChats.insert(id) }

    /// Real-tap checks only: a made-up reply that arrives a few words at a time for about a minute.
    /// A made-up reply that stays at work, for pictures of the work card and Kip's work row.
    func debugWork(_ chatID: String) {
        var run = RunState(turnID: "debug-work", prompt: "Check reviews for Ride Lab too", startedAt: Date().addingTimeInterval(-42))
        run.steps = [StepLine(id: "w1", text: "Opened the shop's reviews", done: true), StepLine(id: "w2", text: "Read the newest 40", done: true),
                     StepLine(id: "w3", text: "Compared three shops", done: true), StepLine(id: "w4", text: "Read the opening hours", done: true),
                     StepLine(id: "w5", text: "Summing up what people say", done: false)]
        // Kip's page: the step works with a seat, and the seat lights.
        if UserDefaults.standard.string(forKey: "kKipTable") == "YES" { run.steps[4] = StepLine(id: "w5", text: "Reading your calendar", done: false, name: "calendar_events") }
        runs[chatID] = run
    }

    /// Two commands finish and one fails, as the desktop tells it.
    func debugNews(_ chatID: String, after wait: Double) {
        Task {
            let old = BackgroundNote(id: "old", text: "Background command finished: Old work", at: .distantPast, passes: true)
            apply(.background(chatID: chatID, items: [], notes: [old]))
            try? await Task.sleep(for: .seconds(wait))
            apply(.background(chatID: chatID, items: [], notes: [old] + [("Export the prices", true), ("Build the site", false), ("Sort the pictures", true)].map { label, done in
                BackgroundNote(id: label, text: "Background command \(done ? "finished" : "failed"): \(label)", at: Date(), passes: done)
            }))
        }
    }

    func debugStream(_ chatID: String, after wait: Double, parts: Int = 300) {
        Task {
            try? await Task.sleep(for: .seconds(wait))
            var run = RunState(turnID: "debug-stream", prompt: "One more thing: what about Sunday?")
            run.steps = [StepLine(id: "s1", text: "Read the opening hours", done: true, failed: false, name: "Read"),
                         StepLine(id: "s2", text: "Checking Sunday", done: false, failed: false, name: "Read")]
            for part in 1...parts {
                run.text += part % 30 == 0 ? "Line \(part).\n\n" : "The shop could open late on Sunday. "
                runs[chatID] = run
                try? await Task.sleep(for: .milliseconds(200))
            }
            run.status = .done
            runs[chatID] = run
        }
    }
}
#endif

// MARK: - One model chat

/// Everything one model chat screen shows and does. Made by `ChatStore.modelChat(_:)`.
/// What decides where design cards sit. Small and cheap to compare: no text, so a streamed token never changes it.
nonisolated struct ChatCardsStamp: Equatable, Sendable {
    var designs: Int
    var count: Int
    var first: String?
    var last: String?
    var turn: String?
    var running: Bool
    var started: Bool
}

@Observable
final class ModelChatState {
    nonisolated enum Phase: Equatable, Sendable { case idle, loading, loaded, failed(String) }

    private unowned let store: ChatStore
    /// nil until the chat exists on the desktop (a new chat is made at the first send).
    private(set) var id: String?
    private(set) var title = "New chat"
    private(set) var entries: [TranscriptEntry] = []
    private(set) var settings: ChatSettings
    private(set) var starred = false
    /// When it was archived (epoch seconds). Sending in it brings it back.
    private(set) var archivedAt: Double?
    /// Who answers in this chat.
    let answerer = ChatAnswerer()
    /// The desktop's tools for the pictures this chat made, and the copies they made.
    let pictures = PictureTools()
    private(set) var contextPercent: Double?
    fileprivate(set) var background: [BackgroundItem] = []
    /// The quiet lines about background work (BackgroundLines.swift).
    private(set) var news = BackgroundNews()
    private(set) var phase: Phase = .idle
    private(set) var queue: [QueuedMessage] = []
    private(set) var queuePaused = false
    /// Photos, videos and files picked for the next message, each uploading as soon as it is picked.
    let tray: AttachmentTray
    /// The message was sent and the desktop has not said "started" yet.
    private(set) var sending = false
    /// One plain line to show as a toast, then clear.
    var notice: String?
    /// Text to put back in the composer (a send that failed, a queued message taken back to edit).
    var restoredDraft: String?
    private(set) var deleted = false
    /// The project a new chat joins when it is made on the desktop.
    fileprivate(set) var projectID: String?
    /// The composer's words, and the approval card the draft was begun under (specs/phone-api.md, text controls).
    private(set) var composer = ApprovalTextDraft() {
        didSet { if composer.text != oldValue.text { keepWords() } }
    }
    /// The box the unsent words are kept under. nil for a chat no person types a first message in.
    @ObservationIgnored private var place: String?
    /// The words that were in the box when a sent message was taken into it to edit. They stay the ones kept.
    @ObservationIgnored private var setAside: String?
    /// Words answering a card are on their way to the desktop.
    private(set) var answeringInWords = false
    /// The "Switch to Full access" button's offer, from a line that arrived on the live stream while the chat was open.
    private(set) var offer: ApprovalTextOffer?
    /// This phone pressed the offer's button.
    private(set) var offerAccepted = false

    @ObservationIgnored private var keptSteps: [StepLine] = []
    private(set) var library = ChatLibrary.More()
    @ObservationIgnored private var sendingWaiting = false
    /// The desktop holds no model for this chat; `settings` has this phone's default, saved with the next message.
    @ObservationIgnored private var fromDefault = false
    @ObservationIgnored private var loadedOnce = false
    /// Which card the person can see, and since when.
    @ObservationIgnored private var cardClock = ApprovalTextCardClock()
    /// The chat screen is up (it may be covered or in the background).
    @ObservationIgnored private var screenOpen = false
    /// The person can see the chat: the app in front, the chat on screen, nothing over it.
    @ObservationIgnored private var screenVisible = false
    /// Where design cards sit, worked out again when the chat, the turn or the design list changes.
    @ObservationIgnored private var cardsStamp: ChatCardsStamp?
    @ObservationIgnored private var cardsPlaced: [String: [ChatThumbDesign]] = [:]

    init(store: ChatStore, id: String?, place: String? = nil) {
        self.store = store
        self.id = id
        self.place = id.map(UnsentText.chat) ?? place
        // The name the list already shows, so a chat does not open as "New chat" and then rename itself.
        if let known = store.conversations.first(where: { $0.id == id }) { title = known.title }
        settings = store.isSample ? SampleBackend.settings : ChatSettings()
        tray = AttachmentTray(upload: { file, progress in try await store.source.upload(file, progress: progress) })
        if id == nil {
            phase = .loaded
            // A new chat starts with the model set as default on this phone (the model card's Set as default).
            if !store.isSample { ChatDefaultModel.fill(&settings) }
        }
        tray.onNotice = { [weak self] words in self?.notice = words }
        pictures.chat = { [weak self] in
            guard let self, let id = self.id else { return nil }
            return self.isSample && self.pictures.standIn == nil ? nil : id
        }
        answerer.chatID = id
        answerer.reload = { [weak self] in if self?.isBusy == false { await self?.load() } }
        tray.knownNames = { [weak self] in self?.entries.flatMap(\.files).map(\.name) ?? [] }
        // Words kept from before are the app's to put back, so they never answer an approval card.
        let kept = self.place.map(UnsentText.shared.text) ?? ""
        if !kept.isEmpty { composer.filled(kept) }
    }

    private func keepWords() {
        guard let place, setAside == nil else { return }
        UnsentText.shared.set(composer.text, at: place)
    }

    /// Put unsent words back in the box, before anything typed since. The box holds them even when the screen is gone.
    private func putBack(_ text: String) {
        composer.filled(UnsentText.putBack(text, before: composer.text))
        restoredDraft = text
    }

    /// Edit a sent message: its words take the box, and what was typed there waits.
    func beginEdit(_ text: String) {
        if setAside == nil { setAside = composer.text }
        typed(text)
    }

    /// The edit was sent or given up: what was typed before it comes back.
    func endEdit(sent: Bool = false) {
        guard let words = setAside else { return }
        setAside = nil
        // A sent edit cleared the box, unless its words came straight back.
        composer.filled(sent ? UnsentText.putBack(composer.text, before: words) : words)
        keepWords()
    }

    var staged: [StagedAttachment] { tray.items }

    /// The project a chat not made yet will start in. A made chat moves through Send to project instead.
    func chooseProject(_ id: String?) {
        guard self.id == nil, !sending else { return }
        projectID = id
    }

    var isSample: Bool { store.isSample }
    var run: RunState? { id.flatMap { store.runs[$0] } }
    /// The turn without its words: what the screen around the conversation asks (`ChatStore.turns`).
    var turn: RunState? { id.flatMap { store.turns[$0] } }
    var isBusy: Bool { sending || turn?.isRunning == true }
    var isStopping: Bool { turn?.stopping == true }
    var request: PendingRequest? { turn?.isRunning == true ? turn?.request : nil }
    /// The approval card a typed "yes" or "no" may answer: one on the desktop's permission channel.
    var waitingCard: String? { ApprovalTextRule.answerable(request) }
    /// The chat's permission mode as the desktop names it.
    var permissionMode: String { settings.approval == "Full access" ? "auto" : "base" }
    var runningCount: Int { background.filter(\.isRunning).count }
    var isEmpty: Bool { entries.isEmpty && turn == nil && !sending }
    /// The New chat screen. A saved chat whose read has not started is not an empty one: drawn so, it flashed "New
    /// chat" while sliding in.
    var showsEmptyState: Bool { isEmpty && !(id != nil && phase == .idle) }

    /// What the screen draws: the saved messages, then the turn that is running or just ended.
    var transcript: [TranscriptEntry] {
        let waits = answerer.hold != nil
        guard let run = self.run else { return entries }
        // Every row asks for this, several times for each word that arrives: made once, until something in it changes.
        // Unchanged messages and words are the same storage, so the comparison does not read them through.
        if let made, made.waits == waits, made.run == run, made.entries == entries { return made.result }
        let result = transcript(with: run, waits: waits)
        made = (entries, run, waits, result)
        timesMade += 1
        return result
    }

    @ObservationIgnored private var made: (entries: [TranscriptEntry], run: RunState, waits: Bool, result: [TranscriptEntry])?
    /// For the checks.
    @ObservationIgnored private(set) var timesMade = 0

    private func transcript(with run: RunState, waits: Bool) -> [TranscriptEntry] {
        var result = entries
        let lastTalk = result.last { $0.isUser || $0.isAssistant }
        // Work asked for in a call runs on the person's own spoken line; its prompt is the call's rewording of it.
        let spoken = result.last { $0.isUser }.map { $0.id.hasPrefix(TranscriptParsing.callLineID) && abs(($0.time ?? .distantPast).timeIntervalSince(run.startedAt ?? .distantFuture)) < 120 } == true
        if !run.prompt.isEmpty, !spoken, !(lastTalk?.isUser == true && lastTalk?.wording == run.prompt) {
            // A turn started somewhere else: show its question too.
            if run.isRunning || lastTalk?.isUser == true || lastTalk == nil {
                result.append(TranscriptEntry(id: "live-user-\(run.turnID)", role: .user, text: run.prompt, time: run.startedAt))
            } else {
                // The saved chat already holds this finished turn.
                return result
            }
        }
        // It waits for a model: its card says so, and no reply is coming yet.
        if run.status == .stopped, run.text.isEmpty, waits { return result }
        let parsed = TranscriptParsing.body(run.text)
        var live = TranscriptEntry(id: "live-\(run.turnID)", role: .assistant, text: parsed.text, time: run.startedAt)
        live.steps = run.steps
        live.workNotes = run.notes
        live.files = parsed.files
        live.sources = parsed.sources
        live.streaming = run.isRunning
        live.control = run.control
        live.answeredBy = run.answeredBy
        live.pick = run.pick
        live.undoMissing = run.undoMissing
        switch run.status {
        case .failed: live.failure = run.error ?? "The reply failed. Check the model's connection, or pick another model."
        case .stopped: live.failure = run.text.isEmpty ? "Stopped before a response started." : "Stopped. The partial reply was saved."
        default: break
        }
        result.append(live)
        return result
    }

    /// The live line under the title while a turn runs.
    var activity: String? {
        guard let run = turn, run.isRunning else { return sending ? "Sending" : nil }
        if run.stopping { return "Stopping" }
        if run.request != nil { return "Waiting for you" }
        if let detail = run.providerDetail, !detail.isEmpty { return detail }
        if run.text.isEmpty && run.steps.isEmpty { return "Waiting for \(run.provider.isEmpty ? "the model" : run.provider)" }
        return nil
    }

    /// What a call in this chat shows of the chat's own turn: that it waits for the person, or the step running now.
    var callActivity: String? {
        guard let run = turn, run.isRunning, !run.stopping else { return nil }
        if run.request != nil { return "Waiting for you" }
        return run.steps.last(where: { !$0.done })?.plainLabel(running: true)
    }

    // MARK: Loading

    /// The desktop's switches were read. A chat opened before that (from a notification, or at a start) could not
    /// ask who answers in it, so it asks now.
    func switchesRead() async {
        if loadedOnce, answerer.state == nil { await answerer.refresh() }
    }

    func load() async {
        guard let id, phase != .loading else { return }
        if !loadedOnce { phase = .loading }
        do {
            let snapshot = try await store.source.openModelChat(id)
            show(snapshot)
            phase = .loaded
            loadedOnce = true
            // A chat no bot ever answered in says nothing about who answers, nor whether this person may add one.
            if answerer.state == nil { await answerer.refresh() }
            // Paired: read the chat's designs too (each open, and after each turn). Not paired: nothing is read.
            if !isSample { ChatThumbDesigns.shared.refresh(chat: id) }
            // Left waiting by a try that failed, or by a card: tried again on each open and after each turn.
            if !waiting.isEmpty, !sendingWaiting { Task { await sendWaiting(loaded: true) } }
        } catch {
            if !loadedOnce { phase = .failed(error.plainWords) } else { notice = error.plainWords }
        }
    }

    private func show(_ snapshot: ModelChatSnapshot) {
        title = snapshot.title
        var fresh = snapshot.entries
        if !keptSteps.isEmpty, let index = fresh.lastIndex(where: { $0.isAssistant }), fresh[index].steps.isEmpty {
            fresh[index].steps = keptSteps
        }
        entries = fresh
        settings = snapshot.settings
        fromDefault = false
        if settings.modelID == nil, !isSample, snapshot.answerer?.bot == nil {
            // It has no model yet: it starts with this phone's default, as a new chat does, and as its row says.
            ChatDefaultModel.fill(&settings)
            fromDefault = settings.modelID != nil
        }
        store.modelsChanged()
        starred = snapshot.starred
        if archivedAt != snapshot.archivedAt { withAnimation(Motion.snappy) { archivedAt = snapshot.archivedAt } }
        if snapshot.answerer != nil || answerer.bot != nil { answerer.take(snapshot.answerer, faces: snapshot.answerFaces) }
        contextPercent = snapshot.contextPercent
        background = snapshot.background
        if let notes = snapshot.backgroundNotes { heard(notes) }
    }

    /// The desktop's list of background lines, with the chat or while it is open.
    fileprivate func heard(_ notes: [BackgroundNote]) {
        var next = news
        next.take(notes, open: screenOpen)
        if next.passing != news.passing || next.staying != news.staying { withAnimation(Motion.gentle) { news = next } } else { news = next }
    }

    /// The finished ones have been seen.
    func newsPassed() { news.pass() }

    /// It is back in the list (Restore, or a message sent in it).
    func cameBack() { withAnimation(Motion.snappy) { archivedAt = nil } }

    // MARK: Sending, queueing, stopping

    // MARK: The composer and the card on screen

    /// The chat screen came up or went (`open`), and whether the person can see it now (`visible`: the app in
    /// front, this chat on screen, no sheet over it). Also called when the card changes.
    func screenChanged(open: Bool, visible: Bool, now: TimeInterval = ApprovalTextClock.now()) {
        if screenOpen, !open { news.close() }
        screenOpen = open
        screenVisible = open && visible
        cardClock.update(card: waitingCard, visible: screenVisible, now: now)
    }

    /// The person changed the composer's words.
    func typed(_ text: String, now: TimeInterval = ApprovalTextClock.now()) {
        // Bring the card's clock up to date first: a card that changed since the screen last said so starts now.
        cardClock.update(card: waitingCard, visible: screenVisible, now: now)
        composer.typed(text, eligible: cardClock.eligible(now: now))
    }

    /// The composer's selection changed (`coversAll`: all of its words are selected).
    func selectionChanged(coversAll: Bool) {
        composer.selected(coversAll: coversAll)
    }

    /// The app put words in the composer itself. They can never answer a card.
    func fill(_ text: String) {
        composer.filled(text)
    }

    /// Send what the composer holds.
    func sendComposer() {
        send(composer.text)
    }

    /// Send now, or wait in the queue when a reply is running. While an approval card waits, words answer it only
    /// when the draft was begun under that card (`composer`); otherwise nothing is sent or queued and the words stay.
    func send(_ text: String, references: [JSONValue] = [], origin: ApprovalTextOrigin = .typed) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !tray.isEmpty || !references.isEmpty, !answeringInWords else { return }
        switch ApprovalTextRule.decide(text: trimmed, draft: composer, waiting: waitingCard, hasFiles: !tray.isEmpty, origin: origin) {
        case .hold:
            // Dictated words that came with no box keep a place in it, still unable to answer anything.
            if composer.text.isEmpty, !trimmed.isEmpty { composer.filled(trimmed) }
            notice = ApprovalTextRule.holdLine
            return
        case .answer(let approvalID):
            answerInWords(trimmed, approvalID: approvalID)
            return
        case .ordinary:
            break
        }
        if isAway, let id {
            // Files go up to the desktop as they are picked, so a message with files stays in the box.
            guard tray.isEmpty, tray.preparing == 0 else {
                if composer.text.isEmpty, !trimmed.isEmpty { composer.filled(trimmed) }
                notice = Self.filesAwayLine
                return
            }
            WaitingText.shared.add(WaitingText.Item(text: trimmed, spoken: origin == .voice), at: UnsentText.chat(id))
            if composer.text.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed { composer.clear() }
            return
        }
        guard let ready = tray.takeForSend() else {
            putBack(text)
            return
        }
        if composer.text.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed { composer.clear() }
        if isBusy {
            queue.append(QueuedMessage(id: UUID().uuidString, text: trimmed, attachments: ready, origin: origin, references: references))
            return
        }
        start(trimmed, references: references, attachments: ready, origin: origin)
    }

    static let filesAwayLine = "Your desktop is offline. Send this with its files once it's back."

    /// The desktop is not answering: a message sent now waits in the chat.
    var isAway: Bool { WaitingText.shared.away(sample: isSample) }
    var waiting: [WaitingText.Item] { WaitingText.shared.items(at: id.map(UnsentText.chat)) }

    /// The desktop is back: the first waiting message goes, the rest queue behind its reply. A card that asks comes
    /// first: words written before it was read never go past it.
    func sendWaiting(loaded: Bool = false) async {
        guard let id, !waiting.isEmpty, !isAway, !sendingWaiting else { return }
        sendingWaiting = true
        defer { sendingWaiting = false }
        if !loaded { await load() }
        let place = UnsentText.chat(id)
        while phase == .loaded, !isAway, request == nil, !answerer.blocks, answerer.hold == nil, let item = WaitingText.shared.items(at: place).first {
            WaitingText.shared.remove(item.id, at: place)
            let origin: ApprovalTextOrigin = item.spoken ? .voice : .typed
            if isBusy {
                queue.append(QueuedMessage(id: item.id, text: item.text, origin: origin))
            } else {
                start(item.text, attachments: [], origin: origin)
            }
        }
    }

    func removeWaiting(_ item: WaitingText.Item) {
        guard let id else { return }
        WaitingText.shared.remove(item.id, at: UnsentText.chat(id))
    }

    /// Take a waiting message back into the box.
    func editWaiting(_ item: WaitingText.Item) {
        removeWaiting(item)
        putBack(item.text)
    }

    /// Words answering the card the draft was begun under. The desktop answers it only while it is the one waiting.
    private func answerInWords(_ text: String, approvalID: String) {
        guard let id else { return }
        answeringInWords = true
        let requestID = UUID().uuidString
        Task {
            defer { answeringInWords = false }
            do {
                let answer = try await store.source.sendModel(chatID: id, text: text, references: [], attachments: [], requestID: requestID,
                                                              approvalID: approvalID, origin: .typed, answerBy: nil, modelKey: nil)
                switch ApprovalTextRule.reply(to: answer) {
                case .sent, .answered:
                    // Clear the box unless the person typed more while it went.
                    if composer.text.trimmingCharacters(in: .whitespacesAndNewlines) == text { composer.clear() }
                    if answer.turnID != nil { store.touched() }
                case .kept(let line):
                    notice = line
                }
            } catch {
                // A refusal (409) or a lost answer: the words and the draft's card stay as they were.
                notice = error.plainWords
            }
        }
    }

    /// A command typed in words finished. A line asking to raise to Full access gets the button's offer, but only
    /// while this chat is open: never from a reload or another device catching up.
    func controlArrived(_ control: ApprovalTextControl, now: TimeInterval = ApprovalTextClock.now()) {
        // Any newer permission or model line ends an older offer, as on the desktop (only the newest line is live).
        offer = nil
        guard screenOpen, let made = ApprovalTextOffer(control: control, arrivedAt: now) else { return }
        offer = made
        offerAccepted = false
    }

    /// Whether this line's "Switch to Full access" button is live now: the newest line asking for it, offered on
    /// this phone, within its time, with the chat's mode still the one the line was written under.
    func offerIsLive(_ entry: TranscriptEntry, now: TimeInterval = ApprovalTextClock.now()) -> Bool {
        guard let offer, let control = entry.control, control.asksFullAccess, control.line == offer.line,
              transcript.last(where: { $0.control != nil })?.id == entry.id else { return false }
        return offer.isLive(now: now, mode: permissionMode)
    }

    /// The person pressed "Switch to Full access": the header's own change (POST /api/sessions/{id}/permission-mode).
    func acceptOffer(_ entry: TranscriptEntry, now: TimeInterval = ApprovalTextClock.now()) {
        guard offerIsLive(entry, now: now) else {
            notice = ApprovalTextOffer.endedLine
            return
        }
        offerAccepted = true
        apply { $0.approval = "Full access" }
    }

    /// `references`: what a message sent again was sent with. It goes with them once more, as on the desktop.
    private func start(_ text: String, references: [JSONValue] = [], attachments: [StagedAttachment], origin: ApprovalTextOrigin = .typed, modelKey: String? = nil) {
        sending = true
        let wording = ChatReferenceText.adding(references, to: text)
        keptSteps = []
        let requestID = UUID().uuidString
        var mine = TranscriptEntry(id: "local-\(requestID)", role: .user, text: wording.isEmpty ? "(attachment)" : wording, time: Date())
        mine.files = attachments.map(\.file)
        mine.take(references)
        entries.append(mine)
        let answerBy = modelKey == nil && answerer.forKairos ? "kairos" : nil
        Task {
            do {
                var chatID = id
                if chatID == nil {
                    let created = try await store.source.createModelChat(projectID: projectID)
                    let made = created.id
                    id = made
                    chatID = made
                    answerer.chatID = made
                    // Anything typed since the send belongs to the made chat now.
                    if let place { UnsentText.shared.set("", at: place) }
                    place = UnsentText.chat(made)
                    keepWords()
                    store.adopt(self, id: made)
                    if title == "New chat" { title = String((text.isEmpty ? attachments.first?.file.name ?? title : text).prefix(48)) }
                    if settings.modelID != nil, !isSample { settings = (try? await store.source.saveSettings(chatID: made, settings: settings)) ?? settings }
                    if let projectID, let words = NewChatProject.after(
                        project: store.projects.first { $0.id == projectID }?.name, folder: created.folder,
                        admin: NewChatProject.isAdmin(sample: isSample)) {
                        notice = words
                    }
                }
                guard let chatID else { return }
                if fromDefault {
                    settings = try await store.source.saveSettings(chatID: chatID, settings: settings)
                    fromDefault = false
                }
                _ = try await store.source.sendModel(chatID: chatID, text: wording, references: references, attachments: attachments, requestID: requestID,
                                                     approvalID: nil, origin: origin, answerBy: answerBy, modelKey: modelKey)
                if modelKey == nil { answerer.sent() }
                if archivedAt != nil {
                    cameBack()
                    store.letBack()
                    Task { await ChatArchive.shared.changed() }
                }
                store.touched()
                // The bot is busy elsewhere: the message waits, and the bar over the prompt says so.
                if answerer.bot != nil, run == nil {
                    await answerer.refresh()
                    if answerer.state?.waiting != nil, run == nil {
                        sending = false
                        await load()
                        return
                    }
                }
                // "started" usually arrives first on the stream; if the stream is down, do not stay stuck.
                try? await Task.sleep(for: .seconds(4))
                if sending, run == nil {
                    sending = false
                    await load()
                }
            } catch {
                sending = false
                entries.removeAll { $0.id == mine.id }
                // The box has no chips: the lines keep their names.
                putBack(wording)
                // The files are already on the desktop: they go back in the composer, ready to send again.
                tray.restore(attachments)
                notice = error.plainWords
                // Nothing will finish and send what waited behind it.
                if !queue.isEmpty { queuePaused = true }
                if answerer.bot != nil { await answerer.refresh() }
            }
        }
    }

    fileprivate func runStarted(_ run: RunState) {
        let elsewhere = !sending
        sending = false
        guard elsewhere, screenOpen, ChatReferenceText.mayName(run.prompt) else { return }
        // Asked on the desktop, with chips it seems: the run has only the text, so the saved message is read for them. It is
        // saved a moment after the turn starts.
        Task {
            for wait in [1.0, 2.5, 6] {
                try? await Task.sleep(for: .seconds(wait))
                guard phase == .loaded, let now = self.run, now.turnID == run.turnID, now.isRunning,
                      entries.last(where: { $0.isUser })?.wording != run.prompt else { return }
                await load()
            }
        }
    }

    fileprivate func runEnded(_ run: RunState) {
        sending = false
        keptSteps = run.steps
        Task {
            await load()
            if phase == .loaded, let id { store.forgetRun(id, turnID: run.turnID) }
            if run.status == .done {
                sendNextQueued()
            } else if !queue.isEmpty {
                queuePaused = true
            }
        }
    }

    /// A line said in a call. A chat read just before it arrived may hold it already, as a saved message.
    fileprivate func undoNotice(_ checkpoint: JSONValue, _ value: UndoMissingDTO?) {
        for index in entries.indices where entries[index].undoMissing?.checkpoint == checkpoint {
            entries[index].undoMissing = value
        }
    }

    fileprivate func said(_ line: TranscriptEntry) {
        let known = entries.suffix(6).contains { entry in
            entry.role == line.role && entry.text == line.text && abs((entry.time ?? .distantPast).timeIntervalSince(line.time ?? .distantFuture)) < 3
        }
        if !known { followup(line) }
    }

    fileprivate func followup(_ entry: TranscriptEntry) {
        if !entries.contains(where: { $0.id == entry.id }) { entries.append(entry) }
    }

    func stop() {
        guard let id, let run, run.isRunning else { return }
        Task {
            do {
                try await store.source.stop(chatID: id, turnID: run.turnID)
            } catch {
                notice = error.plainWords
            }
        }
    }

    /// Send the first waiting message now (also un-pauses the queue).
    func sendNextQueued() {
        guard !isBusy, !queue.isEmpty else { return }
        queuePaused = false
        let next = queue.removeFirst()
        start(next.text, references: next.references, attachments: next.attachments, origin: next.origin)
    }

    func removeQueued(_ item: QueuedMessage) {
        queue.removeAll { $0.id == item.id }
        if queue.isEmpty { queuePaused = false }
    }

    /// Take a waiting message back into the composer.
    func editQueued(_ item: QueuedMessage) {
        removeQueued(item)
        putBack(ChatReferenceText.adding(item.references, to: item.text))
        tray.restore(item.attachments)
    }

    /// Send the last question again, after a reply that failed or was stopped.
    func retryLast() {
        guard !isBusy, let last = entries.last(where: { $0.isUser }) else { return }
        // The failed reply stays in the chat, as on the desktop when a model is switched and the turn continued.
        start(last.typed, references: last.references, attachments: [])
    }

    /// The question this reply answers, while "Run again with" is offered: the newest reply, by the bot that answers here
    /// and picks its model. A question with files is left out: they cannot be sent again.
    func questionToRunAgain(_ reply: TranscriptEntry) -> TranscriptEntry? {
        guard !isBusy, answerer.canChange, answerer.choice != nil, answerer.hold == nil, let bot = reply.answeredBy?.id, bot == answerer.bot?.id,
              entries.last?.id == reply.id, let question = entries.dropLast().last, question.isUser, question.index != nil,
              question.files.isEmpty else { return nil }
        return question
    }

    /// Answer the newest question again with this model of the bot's list. The old reply goes, so what the desktop would
    /// refuse is asked first.
    func runAgain(_ reply: TranscriptEntry, with key: String) async {
        await answerer.refresh()
        guard let id, let question = questionToRunAgain(reply), let keep = question.index else {
            notice = isBusy ? "Wait for the reply to finish." : "This reply cannot run again now."
            return
        }
        guard let model = answerer.choice?.models?.first(where: { $0.key == key }) else {
            notice = "That model is not on \(answerer.bot?.shownName ?? "the bot")’s list."
            return
        }
        guard model.works else {
            notice = "\(model.shownName): \(BotModelWords.rowLine(model))."
            return
        }
        if let paused = await PricePause.keepsBack(model) {
            notice = paused
            return
        }
        do {
            try await store.source.rewindChat(id, keep: keep)
            entries = Array(entries.prefix { $0.id != question.id })
            start(question.typed, references: question.references, attachments: [], modelKey: key)
        } catch {
            notice = error.plainWords
        }
    }

    // MARK: Requests

    /// `failed` hears why the answer did not go through, for a screen over the chat that cannot show its notice.
    func answer(_ request: PendingRequest, choice: PendingRequest.Choice, failed: ((String) -> Void)? = nil) {
        Task {
            do {
                try await store.source.answer(request, choice: choice)
            } catch {
                notice = error.plainWords
                failed?(error.plainWords)
            }
        }
    }

    func respond(_ request: PendingRequest, answers: [String: QuestionAnswer], skip: Bool) {
        Task {
            do {
                try await store.source.respond(request, answers: answers, skip: skip)
            } catch {
                notice = error.plainWords
            }
        }
    }

    // MARK: Settings

    func options() async -> [ModelOption] {
        (try? await store.source.modelOptions()) ?? []
    }

    func versions(of modelID: String) async -> [ModelVersion] {
        (try? await store.source.modelVersions(modelID: modelID)) ?? []
    }

    /// Change the model, level or approval. A turn in progress keeps what it started with.
    func apply(_ change: (inout ChatSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        let before = settings
        settings = next
        guard let id else { return }
        if run?.isRunning == true, next.modelID != before.modelID || next.versionID != before.versionID || next.effort != before.effort {
            settings = before
            notice = "Wait for the reply to finish before changing the model."
            return
        }
        Task {
            do {
                settings = try await store.source.saveSettings(chatID: id, settings: next)
                fromDefault = false
                store.modelsChanged()
            } catch {
                settings = before
                notice = error.plainWords
            }
        }
    }

    func details() async throws -> ChatDetails {
        guard let id else { throw ChatFailure("Details appear after the first message.") }
        return try await store.source.chatDetails(id)
    }

    func summary(refresh: Bool) async throws -> String {
        guard let id else { throw ChatFailure("There is nothing to summarise yet.") }
        return try await store.source.chatSummary(id, refresh: refresh)
    }

    func compact() async -> Bool {
        guard let id else { return false }
        do {
            try await store.source.compactChat(id)
            await load()
            return true
        } catch {
            notice = error.plainWords
            return false
        }
    }

    // MARK: The chat itself

    func rename(_ new: String) {
        let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != title else { return }
        let before = title
        title = trimmed
        guard let id else { return }
        Task {
            do {
                try await store.source.renameChat(id, title: trimmed)
                store.touched()
            } catch {
                title = before
                notice = error.plainWords
            }
        }
    }

    func toggleStar() {
        starred.toggle()
        let wanted = starred
        guard let id else { return }
        store.starChanged(id, starred: wanted)
        Task {
            do {
                try await store.source.starChat(id, starred: wanted)
                store.touched()
            } catch {
                starred = !wanted
                store.starChanged(id, starred: !wanted)
                notice = error.plainWords
            }
        }
    }

    /// A new chat that ends at this message (the last one when nil). Answers the new chat's id.
    /// Edit a message you sent (C-Msg-edit): the chat is cut back to just before it, then the new words are sent, so the
    /// replies after it are redone. Uses POST /api/sessions/{id}/rewind {keep}, refused by the desktop while a reply runs.
    func edit(_ entry: TranscriptEntry, to text: String) async -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id, let index = entry.index, !words.isEmpty || !entry.references.isEmpty else { return false }
        guard !isBusy else {
            notice = "Wait for the reply to finish before editing."
            return false
        }
        do {
            try await store.source.rewindChat(id, keep: index)
            entries = entries.filter { ($0.index ?? Int.max) < index }
            composer.clear()
            send(words, references: entry.references)
            return true
        } catch {
            notice = error.plainWords
            return false
        }
    }

    func fork(at entry: TranscriptEntry?) async -> String? {
        guard let id else { return nil }
        let index = entry?.index ?? entries.last(where: { $0.index != nil })?.index
        guard let index else {
            notice = "There is nothing to fork yet."
            return nil
        }
        do {
            let made = try await store.source.forkChat(id, throughIndex: index)
            store.touched()
            return made
        } catch {
            notice = error.plainWords
            return nil
        }
    }

    func delete() async -> Bool {
        guard let id else {
            deleted = true
            return true
        }
        do {
            try await store.source.deleteChat(id)
            deleted = true
            store.removed(chatID: id)
            return true
        } catch {
            notice = error.plainWords
            return false
        }
    }

    // MARK: Files

    /// Every file in the chat, in order, for the viewer: the ones its messages show, then the rest the desktop holds.
    var files: [ChatFile] {
        var seen = Set<String>()
        let shown = pictures.placed(transcript.flatMap(\.files).filter { seen.insert($0.id).inserted })
        seen = Set(shown.map(\.id))
        return shown + library.files.filter { seen.insert($0.id).inserted }
    }

    /// Read when Files in this chat opens. Nothing on a desktop without the route.
    func readLibrary() async {
        guard let id, let read = try? await store.source.chatLibrary(id) else { return }
        library = ChatLibrary.more(read, shown: transcript.flatMap(\.files))
    }

    /// How many pictures the chat made: the tools are asked for only when there are some. A reply still being written is
    /// not looked at, so a streamed token costs nothing here.
    var ownPictures: Int {
        let saved = entries.reduce(0) { $0 + $1.files.filter(PictureTools.isOwn).count }
        guard turn?.isRunning == false, run?.text.contains("/generated-images/") == true else { return saved }
        return saved + 1
    }

    func fileData(_ file: ChatFile) async throws -> Data {
        if let local = file.local { return local }
        guard let id else { throw ChatFailure("This file is not on the desktop yet.") }
        return try await store.source.fileData(chatID: id, file: file)
    }

    func fileURL(_ file: ChatFile) async throws -> URL {
        guard let id else { throw ChatFailure("This file is not on the desktop yet.") }
        return try await store.source.fileURL(chatID: id, file: file)
    }

    /// The chat's id for real thumbnails and design cards, or nil while the phone shows sample chats.
    var thumbKey: String? { isSample ? nil : id }

    /// The design cards that sit under one reply. Empty while not paired.
    func designCards(for entry: TranscriptEntry) -> [ChatThumbDesign] {
        guard let key = thumbKey else { return [] }
        let designs = ChatThumbDesigns.shared
        // A chat with no designs: one lookup, nothing else, however many tokens stream.
        if entry.designs.isEmpty, !designs.hasDesigns(in: key) { return [] }
        // Worked out again only when the design list, the saved messages or the turn change, never per token.
        let stamp = ChatCardsStamp(designs: designs.stamp, count: entries.count, first: entries.first?.id, last: entries.last?.id,
                                   turn: turn?.turnID, running: turn?.isRunning == true, started: turn?.text.isEmpty == false)
        if stamp != cardsStamp {
            cardsStamp = stamp
            cardsPlaced = ChatThumbPlacement.place(
                slots: transcript.map {
                    ChatThumbSlot(id: $0.id, assistant: $0.isAssistant, saved: $0.index != nil, time: $0.time, refs: $0.designs)
                },
                listed: designs.designs(in: key))
        }
        return cardsPlaced[entry.id] ?? []
    }
}

// MARK: - One bot conversation

/// Everything one bot chat screen shows and does. Made by `ChatStore.botChat(_:)`.
@Observable
final class BotChatState {
    private unowned let store: ChatStore
    let botID: String
    private(set) var bot: Bot
    private(set) var threadID: String?
    /// What is typed and not sent. Kept apart from the screen, and when the app closes (`UnsentText`).
    var draft: String {
        get { UnsentText.shared.text(UnsentText.bot(botID)) }
        set { UnsentText.shared.set(newValue, at: UnsentText.bot(botID)) }
    }
    private(set) var threads: [BotThreadSummary] = []
    private(set) var entries: [BotEntry] = []
    private(set) var hasOlder = false
    private(set) var loadingOlder = false
    private(set) var phase: ModelChatState.Phase = .idle
    private(set) var queue: [QueuedMessage] = []
    private(set) var queuePaused = false
    private(set) var cardRequests: [PendingRequest] = []
    /// Held steps the person allowed, while their card still says what became of them.
    private(set) var told: [PendingRequest] = []
    @ObservationIgnored private var toldLeaving: [String: Task<Void, Never>] = [:]
    /// Photos, videos and files picked for the next message, each uploading as soon as it is picked.
    let tray: AttachmentTray
    private(set) var sending = false
    private(set) var modelLine: String?
    /// The bot picks its model for each job (nil: that is off, or the desktop has no such setting).
    private(set) var choice: BotModelChoiceDTO?
    /// The job waiting for one of the bot's models.
    private(set) var hold: BotModelHoldDTO?
    private(set) var holdBusy = false
    @ObservationIgnored private var holdLeaving: Task<Void, Never>?
    /// This conversation's model, read when the model drawer first opens. nil until then.
    private(set) var model: ChatSettings?
    var notice: String?
    var restoredDraft: String?

    @ObservationIgnored private var sendingWaiting = false
    @ObservationIgnored private var firstID: String?
    @ObservationIgnored private var leafID: String?
    @ObservationIgnored private var lastID: String?
    @ObservationIgnored private var queueRevision = 0
    @ObservationIgnored private var loadedOnce = false
    /// Where design cards sit, worked out again when the chat, the turn or the design list changes.
    @ObservationIgnored private var cardsStamp: ChatCardsStamp?
    @ObservationIgnored private var cardsPlaced: [String: [ChatThumbDesign]] = [:]
    /// What the bot did for the replies that finished while the app was open, by the reply's id.
    private var finishedWork: [String: (steps: [StepLine], notes: String)] = [:] { didSet { made = nil } }
    @ObservationIgnored private var made: (entries: [BotEntry], run: RunState?, result: [BotEntry])?
    /// For the checks.
    @ObservationIgnored private(set) var timesMade = 0

    init(store: ChatStore, botID: String) {
        self.store = store
        self.botID = botID
        bot = store.bot(botID)
        tray = AttachmentTray(upload: { file, progress in try await store.source.upload(file, progress: progress) })
        tray.onNotice = { [weak self] words in self?.notice = words }
        tray.knownNames = { [weak self] in self?.entries.flatMap(\.files).map(\.name) ?? [] }
    }

    var staged: [StagedAttachment] { tray.items }

    var isSample: Bool { store.isSample }
    var run: RunState? { threadID.flatMap { store.runs[$0] } }
    /// The turn without its words, as in a model chat.
    var turn: RunState? { threadID.flatMap { store.turns[$0] } }
    var isBusy: Bool { turn?.isRunning == true }

    /// Requests waiting on the person: the running turn's own, else the cards the bot left open.
    var requests: [PendingRequest] {
        if let turn, turn.isRunning, let request = turn.request { return [request] }
        return cardRequests
    }

    /// The cards on the screen: those that wait, then those that say what became of a yes. Only `requests` waits for anything.
    var cards: [PendingRequest] {
        let waiting = requests
        return waiting + told.filter { done in !waiting.contains { $0.id == done.id } }
    }

    /// The saved messages, then the reply being written.
    /// Made once, until something in it changes, as in a model chat.
    var transcript: [BotEntry] {
        let run = self.run, work = !finishedWork.isEmpty
        if run == nil, !work { return entries }
        if let made, made.run == run, made.entries == entries { return made.result }
        let result = transcript(with: run)
        made = (entries, run, result)
        timesMade += 1
        return result
    }

    private func transcript(with run: RunState?) -> [BotEntry] {
        var result = entries
        if !finishedWork.isEmpty {
            for index in result.indices {
                guard let work = finishedWork[result[index].id] else { continue }
                result[index].steps = work.steps
                result[index].workNotes = work.notes
            }
        }
        guard let run else { return result }
        if !run.prompt.isEmpty, run.isRunning, result.last(where: { $0.kind == .mine })?.text != run.prompt {
            result.append(BotEntry(id: "live-mine-\(run.turnID)", kind: .mine, text: run.prompt, time: run.startedAt))
        }
        let text = TranscriptParsing.body(run.text).text
        // A saved reply has its design links taken out (they are drawn as cards). So once the turn has ended, the
        // live copy is compared in that same form, or a reply that links a design would show twice. While the
        // reply is still being written nothing extra is parsed.
        let savedForm = run.isRunning ? text : TranscriptParsing.body(run.text, takeDesigns: true).text
        if (!text.isEmpty && result.last(where: { $0.kind == .theirs })?.text != savedForm) || (text.isEmpty && run.isRunning && !run.steps.isEmpty) {
            result.append(BotEntry(id: "live-\(run.turnID)", kind: .theirs, text: text, time: run.startedAt,
                                   steps: run.steps, workNotes: run.notes, running: run.isRunning, pick: run.pick))
        }
        return result
    }

    /// The design cards that sit under one reply. Empty while not paired.
    func designCards(for entry: BotEntry) -> [ChatThumbDesign] {
        guard !isSample, let key = threadID else { return [] }
        let designs = ChatThumbDesigns.shared
        if entry.designs.isEmpty, !designs.hasDesigns(in: key) { return [] }
        let stamp = ChatCardsStamp(designs: designs.stamp, count: entries.count, first: entries.first?.id, last: entries.last?.id,
                                   turn: turn?.turnID, running: turn?.isRunning == true, started: turn?.text.isEmpty == false)
        if stamp != cardsStamp {
            cardsStamp = stamp
            cardsPlaced = ChatThumbPlacement.place(
                slots: transcript.map {
                    ChatThumbSlot(id: $0.id, assistant: $0.kind == .theirs, saved: !$0.id.hasPrefix("live-"), time: $0.time, refs: $0.designs)
                },
                listed: designs.designs(in: key))
        }
        return cardsPlaced[entry.id] ?? []
    }

    /// "Kip is reading your notes": what the bot is doing right now, or nil.
    var statusLine: String? {
        guard let run = turn, run.isRunning else { return sending ? "Sending" : nil }
        if run.stopping { return "Stopping" }
        if run.request != nil { return "\(bot.name) is waiting for you" }
        if let step = run.steps.last(where: { !$0.done }) {
            let label = step.plainLabel(running: true)
            let words = label.prefix(1).lowercased() + String(label.dropFirst())
            return "\(bot.name) is \(words)"
        }
        return run.text.isEmpty ? "\(bot.name) is thinking" : nil
    }

    fileprivate func botChanged() {
        bot = store.bot(botID)
    }

    // MARK: Loading

    /// Open on this conversation. A read already on its way finishes first, so it cannot put another in its place.
    func show(thread id: String) {
        Task {
            for _ in 0..<200 where phase == .loading { try? await Task.sleep(for: .milliseconds(50)) }
            if threadID != id { await load(thread: id) }
        }
    }

    func load(thread wanted: String? = nil) async {
        guard phase != .loading else { return }
        if !loadedOnce || wanted != nil { phase = .loading }
        do {
            let snapshot = try await store.source.openBotChat(botID: botID, threadID: wanted ?? threadID)
            if let threadID, threadID != snapshot.threadID { told = [] }
            threadID = snapshot.threadID
            store.own(thread: snapshot.threadID, botID: botID)
            threads = snapshot.threads
            entries = snapshot.entries
            hasOlder = snapshot.hasOlder
            firstID = snapshot.firstID
            leafID = snapshot.leafID
            lastID = snapshot.lastID
            queue = snapshot.queue
            queueRevision = snapshot.queueRevision
            queuePaused = snapshot.queuePaused
            cardRequests = snapshot.requests
            modelLine = snapshot.modelLine
            choice = snapshot.choice
            if snapshot.hold != nil || hold?.state != "going" { hold = snapshot.hold }
            model = nil
            bot = store.bot(botID)
            phase = .loaded
            loadedOnce = true
            markRead()
            if !isSample { ChatThumbDesigns.shared.refresh(chat: snapshot.threadID) }
            if !waiting.isEmpty, !sendingWaiting { Task { await sendWaiting(loaded: true) } }
        } catch {
            if !loadedOnce { phase = .failed(error.plainWords) } else { notice = error.plainWords }
        }
    }

    func loadOlder() async {
        guard let threadID, let firstID, hasOlder, !loadingOlder else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        do {
            let page = try await store.source.olderBotMessages(threadID: threadID, before: firstID)
            let known = Set(entries.map(\.id))
            entries.insert(contentsOf: page.entries.filter { !known.contains($0.id) }, at: 0)
            hasOlder = page.hasOlder
            self.firstID = page.firstID ?? firstID
        } catch {
            notice = error.plainWords
        }
    }

    fileprivate func refreshNewest() {
        guard let threadID else { return }
        Task {
            guard let page = try? await store.source.newestBotMessages(threadID: threadID) else { return }
            merge(page)
            // Only the conversation on screen reads its designs; the others wait until they are opened.
            if !isSample, store.isOpen(bot: botID) { ChatThumbDesigns.shared.refresh(chat: threadID) }
        }
    }

    /// Put the newest page in place of the same stretch of messages, keeping older pages already loaded.
    private func merge(_ page: BotMessagePage) {
        if let first = page.entries.first, let cut = entries.firstIndex(where: { $0.id == first.id }) {
            entries = Array(entries[..<cut]) + page.entries
        } else if !page.entries.isEmpty || !hasOlder {
            entries = page.entries
            hasOlder = page.hasOlder
            firstID = page.firstID
        }
        if let leaf = page.leafID { leafID = leaf }
        lastID = page.lastID ?? lastID
    }

    private func markRead() {
        guard let threadID else { return }
        let newest = lastID
        Task { try? await store.source.markRead(threadID: threadID, messageID: newest) }
    }

    // MARK: Sending, the queue, stopping

    /// Put unsent words back in the box, before anything typed since. The box holds them even when the screen is gone.
    private func putBack(_ text: String) {
        draft = UnsentText.putBack(text, before: draft)
        restoredDraft = text
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !tray.isEmpty, let threadID else { return }
        if isAway {
            guard tray.isEmpty, tray.preparing == 0 else {
                putBack(text)
                notice = ModelChatState.filesAwayLine
                return
            }
            WaitingText.shared.add(WaitingText.Item(text: trimmed, thread: threadID), at: UnsentText.bot(botID))
            return
        }
        guard let ready = tray.takeForSend() else {
            putBack(text)
            return
        }
        post(trimmed, attachments: ready, in: threadID)
    }

    var isAway: Bool { WaitingText.shared.away(sample: isSample) }
    /// Waiting for the desktop in the conversation shown.
    var waiting: [WaitingText.Item] { WaitingText.shared.items(at: UnsentText.bot(botID)).filter { $0.thread == threadID } }

    /// The desktop is back: each waiting message goes to the conversation it was written in. The desktop keeps a bot's queue.
    func sendWaiting(loaded: Bool = false) async {
        let place = UnsentText.bot(botID)
        guard !WaitingText.shared.items(at: place).isEmpty, !isAway, !sendingWaiting else { return }
        sendingWaiting = true
        defer { sendingWaiting = false }
        if !loaded { await load(thread: threadID ?? WaitingText.shared.items(at: place).first?.thread) }
        guard phase == .loaded else { return }
        for item in WaitingText.shared.items(at: place) where !isAway {
            if item.thread == threadID || item.thread == nil {
                guard requests.allSatisfy(\.held), let threadID else { continue }
                WaitingText.shared.remove(item.id, at: place)
                await post(item.text, attachments: [], in: threadID).value
            } else if let thread = item.thread {
                // Another of its conversations: sent there without leaving the one on screen.
                WaitingText.shared.remove(item.id, at: place)
                do {
                    _ = try await store.source.sendBot(threadID: thread, text: item.text, attachments: [], sendID: item.id, leafID: nil)
                } catch {
                    WaitingText.shared.add(item, at: place)
                    notice = error.plainWords
                }
            }
        }
    }

    func removeWaiting(_ item: WaitingText.Item) { WaitingText.shared.remove(item.id, at: UnsentText.bot(botID)) }

    func editWaiting(_ item: WaitingText.Item) {
        removeWaiting(item)
        putBack(item.text)
    }

    @discardableResult
    private func post(_ trimmed: String, attachments ready: [StagedAttachment], in threadID: String) -> Task<Void, Never> {
        let sendID = UUID().uuidString
        let wasBusy = isBusy
        let localID = "local-" + sendID
        if wasBusy {
            queue.append(QueuedMessage(id: localID, text: trimmed, attachments: ready))
        } else {
            sending = true
            entries.removeAll { $0.kind == .status }
            entries.append(BotEntry(id: localID, kind: .mine, text: trimmed, time: Date(), files: ready.map(\.file)))
        }
        return Task {
            do {
                let outcome = try await store.source.sendBot(threadID: threadID, text: trimmed, attachments: ready, sendID: sendID, leafID: leafID)
                if let leaf = outcome.leafID { leafID = leaf }
                sending = false
                if outcome.queued && !wasBusy {
                    // The bot was busy after all (another conversation, a routine): it waits in the queue.
                    entries.removeAll { $0.id == localID }
                    if !queue.contains(where: { $0.text == trimmed }) { queue.append(QueuedMessage(id: localID, text: trimmed, attachments: ready)) }
                }
                store.touched()
            } catch {
                sending = false
                entries.removeAll { $0.id == localID }
                queue.removeAll { $0.id == localID }
                putBack(trimmed)
                // The files are already on the desktop: they go back in the composer, ready to send again.
                tray.restore(ready)
                notice = error.plainWords
                if PricePause.refusal(error) != nil { await readHold() }
            }
        }
    }

    fileprivate func queueChanged(_ items: [QueuedMessage], revision: Int, paused: Bool) {
        queue = items
        queueRevision = revision
        queuePaused = paused
    }

    fileprivate func requestChanged(_ request: PendingRequest, open: Bool) {
        cardRequests.removeAll { $0.id == request.id }
        if open { cardRequests.append(request) }
        tell(request, open: open)
    }

    /// Keeps the card of an allowed step for as long as its outcome stands.
    func tell(_ request: PendingRequest, open: Bool) {
        toldLeaving.removeValue(forKey: request.id)?.cancel()
        guard !open, let became = request.became else { return told.removeAll { $0.id == request.id } }
        withAnimation(Motion.snappy) {
            if let at = told.firstIndex(where: { $0.id == request.id }) { told[at] = request } else { told.append(request) }
        }
        guard let seconds = became.stands else { return }
        toldLeaving[request.id] = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { withAnimation(Motion.snappy) { self.told.removeAll { $0.id == request.id } } }
        }
    }

    /// A new conversation with this bot, and it is the one shown. The one before stays under Conversations.
    func startConversation() async {
        do {
            let id = try await store.source.newBotThread(botID: botID)
            await load(thread: id)
        } catch {
            notice = error.plainWords
        }
    }

    fileprivate func runEnded(_ run: RunState) {
        sending = false
        guard let threadID else { return }
        Task {
            if let page = try? await store.source.newestBotMessages(threadID: threadID) {
                merge(page)
                if !run.steps.isEmpty, let reply = entries.last(where: { $0.kind == .theirs }),
                   reply.text == TranscriptParsing.body(run.text, takeDesigns: true).text {
                    finishedWork[reply.id] = (run.steps.map { var step = $0; step.done = true; return step }, run.notes)
                }
                store.forgetRun(threadID, turnID: run.turnID)
                markRead()
                if !isSample { ChatThumbDesigns.shared.refresh(chat: threadID) }
            }
            if run.status == .failed, let error = run.error { notice = error }
        }
    }

    /// Stop the reply that is running.
    func interrupt() {
        guard let threadID, let run, run.isRunning else { return }
        Task {
            do {
                try await store.source.interrupt(threadID: threadID, turnID: run.turnID)
            } catch {
                notice = error.plainWords
            }
        }
    }

    /// Send a waiting message now: the running reply stops first.
    func steer(_ item: QueuedMessage) {
        guard let threadID else { return }
        let turnID = run?.isRunning == true ? run?.turnID : nil
        Task {
            do {
                try await store.source.steer(threadID: threadID, queueID: item.id, turnID: turnID, revision: queueRevision)
            } catch {
                notice = error.plainWords
            }
        }
    }

    func resumeQueue() {
        guard let threadID else { return }
        Task {
            do {
                try await store.source.resumeQueue(threadID: threadID)
                queuePaused = false
            } catch {
                notice = error.plainWords
            }
        }
    }

    func removeQueued(_ item: QueuedMessage) {
        guard let threadID else { return }
        queue.removeAll { $0.id == item.id }
        Task {
            do {
                try await store.source.removeQueued(threadID: threadID, queueID: item.id)
            } catch {
                notice = error.plainWords
            }
        }
    }

    func editQueued(_ item: QueuedMessage) {
        guard let threadID else { return }
        queue.removeAll { $0.id == item.id }
        Task {
            do {
                let text = try await store.source.editQueued(threadID: threadID, queueID: item.id)
                putBack(text.isEmpty ? item.text : text)
            } catch {
                notice = error.plainWords
            }
        }
    }

    // MARK: Requests

    /// `failed` hears why the answer did not go through, for a screen over the chat that cannot show its notice.
    func answer(_ request: PendingRequest, choice: PendingRequest.Choice, failed: ((String) -> Void)? = nil) {
        Task {
            do {
                try await store.source.answer(request, choice: choice)
                cardRequests.removeAll { $0.id == request.id }
            } catch {
                notice = error.plainWords
                failed?(error.plainWords)
            }
        }
    }

    func respond(_ request: PendingRequest, answers: [String: QuestionAnswer], skip: Bool) {
        Task {
            do {
                try await store.source.respond(request, answers: answers, skip: skip)
                cardRequests.removeAll { $0.id == request.id }
            } catch {
                notice = error.plainWords
            }
        }
    }

    // MARK: A job that waits for a model

    /// The desktop says the job waits, started, or no longer waits. "Starting with" stays six seconds, then goes.
    func holdChanged(_ next: BotModelHoldDTO?) {
        if next == nil, hold?.state == "going" { return }
        holdLeaving?.cancel()
        withAnimation(Motion.snappy) { hold = next }
        guard next?.state == "going" else { return }
        holdLeaving = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { withAnimation(Motion.snappy) { self.hold = nil } }
        }
    }

    /// Read the card alone: nothing comes when a pause ends.
    func readHold() async {
        guard let threadID else { return }
        do {
            let next = try await store.source.botHold(threadID: threadID)
            if next != hold { holdChanged(next) }
        } catch {
            // Not read: the card stays as it was, and is read again.
        }
    }

    /// Try again, use this model, or cancel the job.
    func actOnHold(_ tail: String, _ body: [String: Any] = [:]) async {
        guard let now = hold, !holdBusy else { return }
        holdBusy = true
        defer { holdBusy = false }
        do {
            let answer: BotHolds.Answer = try await ChatsWire.ask("POST", BotHolds.path(now, tail), json: body)
            if tail == "cancel" { withAnimation(Motion.snappy) { hold = nil } } else if let next = answer.hold { holdChanged(next) }
            await load()
        } catch {
            if ChatsWire.isMissing(error) {
                withAnimation(Motion.snappy) { hold = nil }
                await load()
            }
            notice = ChatsWire.refusal(error) ?? "Could not do that. Try again."
        }
    }

    /// Answer the newest question again with this model of the bot's list.
    func runAgain(with key: String) async {
        guard let threadID, !isBusy else {
            notice = "Wait for the reply to finish."
            return
        }
        do {
            try await store.source.rerunBot(threadID: threadID, modelKey: key)
            store.touched()
        } catch {
            notice = error.plainWords
        }
    }

    // MARK: Model

    func options() async -> [ModelOption] {
        (try? await store.source.modelOptions()) ?? []
    }

    func versions(of modelID: String) async -> [ModelVersion] {
        (try? await store.source.modelVersions(modelID: modelID)) ?? []
    }

    func loadModel() async {
        guard let threadID else { return }
        do {
            model = try await store.source.botModel(threadID: threadID)
        } catch {
            notice = error.plainWords
        }
    }

    /// Choose this conversation's model. A nil `modelID` follows the bot's own model again.
    func applyModel(_ change: (inout ChatSettings) -> Void) {
        guard let threadID, var next = model else { return }
        change(&next)
        guard next != model else { return }
        if isBusy {
            notice = "Wait for the reply to finish before changing the model."
            return
        }
        let before = model
        model = next
        Task {
            do {
                let saved = try await store.source.saveBotModel(threadID: threadID, settings: next)
                model = saved
                modelLine = saved.versionName ?? saved.modelName
                // Whether the bot picks here now, or always uses this one.
                if choice?.on == true, let now = try? await store.source.botChoice(threadID: threadID) { choice = now }
                if hold?.reason == "price" { await readHold() }
            } catch {
                model = before
                notice = error.plainWords
            }
        }
    }

    // MARK: Files

    var files: [ChatFile] {
        var seen = Set<String>()
        return transcript.flatMap(\.files).filter { seen.insert($0.id).inserted }
    }

    func fileData(_ file: ChatFile) async throws -> Data {
        if let local = file.local { return local }
        guard let threadID else { throw ChatFailure("This file is not on the desktop yet.") }
        return try await store.source.fileData(chatID: threadID, file: file)
    }

    func fileURL(_ file: ChatFile) async throws -> URL {
        guard let threadID else { throw ChatFailure("This file is not on the desktop yet.") }
        return try await store.source.fileURL(chatID: threadID, file: file)
    }
}

extension View {
    /// While this chat is on screen it reads as read, and opening it ends its Live Activity.
    func readsWhileOpen(_ chat: ModelChatState) -> some View {
        onAppear { ChatStore.shared.chatOnScreen(chatID: chat.id, botID: nil, true) }
            .onDisappear { ChatStore.shared.chatOnScreen(chatID: chat.id, botID: nil, false) }
    }

    /// While this bot's chat is on screen it reads as read, and opening a thread ends that thread's Live Activity
    /// (and only that thread's), including when the person moves to another thread of the same bot.
    func readsWhileOpen(_ chat: BotChatState) -> some View {
        onAppear { ChatStore.shared.chatOnScreen(chatID: chat.threadID, botID: chat.botID, true) }
            .onChange(of: chat.threadID) {
                if let threadID = chat.threadID { ChatStore.shared.chatOnScreen(chatID: threadID, botID: chat.botID, true) }
            }
            .onDisappear { ChatStore.shared.chatOnScreen(chatID: chat.threadID, botID: chat.botID, false) }
    }
}

#if DEBUG
extension ModelChatState {
    /// Checks only: the last reply is not there yet.
    func debugDropLast() { entries.removeLast() }
}
#endif
