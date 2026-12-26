import SwiftUI

/// A bot's chat (boards B-Chat, B-Chat-work, B-Chat-approve, B-More, B-Plus and K-Chat): the bot's face and name top centre,
/// ••• top right, then the same parts as a chat with a model: plain replies, quiet bubbles for your own words, the
/// work card, the approval card and the prompt bar. Tap the face for the bot's page.
/// Everything comes from `ChatStore`: the sample desktop until one is paired, the person's desktop after.
struct BotChatView: View {
    /// The bot's id on the desktop (or in the sample data).
    let botID: String

    @State private var chat: BotChatState?
    /// The face tapped on Home or All bots, flying into this chat's header. nil when the chat was opened another way.
    @State private var arrival: FaceFlight?
    @State private var fromHome = false

    var body: some View {
        Group {
            if let chat {
                BotChatScreen(chat: chat, arrival: arrival, fromHome: fromHome)
            } else {
                Color.clear.kScreen()
            }
        }
        .onAppear {
            guard chat == nil else { return }
            if let trip = FaceDeparture.shared.take(botID) {
                arrival = trip.flight
                fromHome = trip.home
            }
            chat = ChatStore.shared.botChat(botID)
        }
    }
}

/// The bot's page, open over its chat.
private struct BotPageOpening: Identifiable {
    let id = UUID()
    let tab: BotPanelView.Tab
    var route: BotsRoute?
    let flight: FaceFlight
}

private struct BotChatScreen: View {
    let chat: BotChatState
    let arrival: FaceFlight?
    let fromHome: Bool

    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kHostTab) private var hostTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The bot's page, and where the header's face is on screen: the page opens from it.
    @State private var page: BotPageOpening?
    @State private var faceFrame: CGRect = .zero
    @State private var showCall = false
    @State private var popups = ChatPopups()
    @State private var follow = ChatFollow()
    @State private var dictation = ChatDictation()
    @State private var selection = BoxSelection()
    @State private var drawer: BotDrawerKind?
    /// What a drawer asked for once it has gone: a cover cannot open over a closing sheet.
    @State private var afterDrawer: AfterDrawer?
    @State private var finding = false
    @State private var findQuery = ""
    @State private var findAt = 0
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var showModel = false
    @State private var modelAfterLoad = false
    /// A photo, video or file from the conversation, open full screen.
    @State private var mediaViewer: ViewerStart?
    /// The design open in the full-screen cover. Held here, not by a card, so it stays open when the turn ends.
    @State private var openDesign: ChatThumbOpen?
    /// Why the bot picked the model of one reply.
    @State private var why: ModelWhy?
    @FocusState private var typing: Bool

    private enum AfterDrawer { case open(ChatFile), connectorsSettings }

    private var bot: Bot { chat.bot }
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        // By itself: a word that arrives redraws the conversation, not the bars, the box and the sheets around it.
        Apart {
            let transcript = chat.transcript
            ScrollViewReader { proxy in
                ScrollView {
                    ChatColumn {
                        content(transcript)
                        PlainChatLine()
                        ChatFollowEnd(follow: follow)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .opensAtEnd(writing: chat.isBusy)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: findAt) { scrollToMatch(proxy) }
                // The newest match first: the oldest would build the whole of a long chat for one letter.
                .onChange(of: findQuery) { findAt = max(0, findMatches.count - 1); scrollToMatch(proxy) }
                .followsEnd(follow, proxy,
                            stamp: ChatFollowStamp(count: transcript.count, first: transcript.first?.id, last: transcript.last?.id,
                                                   mine: transcript.last?.kind == .mine, growth: transcript.last?.text.utf8.count ?? 0),
                            busy: chat.isBusy, arrived: chat.turn?.text.isEmpty == false, steps: chat.isBusy ? chat.turn?.steps ?? [] : [],
                            ids: { [chat] in chat.transcript.map(\.id) }) { index in
                    chat.transcript.dropFirst(index).filter { entry in
                        switch entry.kind {
                        case .theirs, .card: true
                        default: false
                        }
                    }.map(\.id)
                }
                // A card that asks is brought into view, as in a model chat.
                .onChange(of: chat.waiting.count) { old, new in if new > old { follow.toEnd(proxy) } }
                .onChange(of: chat.requests.last?.id) { if chat.requests.last != nil { follow.toEnd(proxy) } }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
        .kScreen(glowAt: UnitPoint(x: 0.8, y: -0.05))
        // Esc stops the reply while this chat shows Stop (hardware keyboard).
        .background {
            Apart {
                Color.clear.onChange(of: showsStop, initial: true) {
                    if showsStop {
                        router.escapeStop = (hostTab, { stop() })
                    } else if router.escapeStop?.tab == hostTab {
                        router.escapeStop = nil
                    }
                }
            }
        }
        .onDisappear { if router.escapeStop?.tab == hostTab { router.escapeStop = nil } }
        .fullScreenCover(item: $page) { opening in
            BotPanelView(bot: bot, tab: opening.tab, route: opening.route, flight: opening.flight)
                .environment(router)
                .environment(chrome)
        }
        .fullScreenCover(isPresented: $showCall) {
            // A call from this conversation belongs to it: its summary comes back here.
            CallView(bot: bot, chatID: chat.isSample ? nil : chat.threadID)
        }
        .overlay { popupLayer }
        .overlay { if let arrival { FaceFlightLayer(flight: arrival, bot: bot) } }
        .environment(popups)
        .sheet(item: $drawer, onDismiss: runAfterDrawer) { kind in drawerView(kind) }
        .chatMediaPickers(photos: $showPhotos, camera: $showCamera, files: $showFiles, tray: chat.tray,
                          refuse: { chrome.say($0) })
        .fullScreenCover(item: $mediaViewer) { start in
            let files = chat.files
            if !files.isEmpty {
                FileViewer(files: files, index: min(start.id, files.count - 1), load: chat.fileData,
                           thumbChat: chat.isSample ? nil : chat.threadID, close: { mediaViewer = nil }, fetch: chat.fileURL)
                    .background(Palette.ground.ignoresSafeArea())
            }
        }
        .sheet(isPresented: $showModel) {
            BotModelSheet(chat: chat)
        }
        .sheet(item: $why) { one in
            ModelWhySheet(botID: bot.id, why: one, edit: { Task { try? await Task.sleep(for: .milliseconds(450)); openPage(.access) } },
                          runAgain: { key in Task { await chat.runAgain(with: key) } })
        }
        .fullScreenCover(item: $openDesign) { design in
            ChatThumbDesignCover(designID: design.id)
                .environment(router)
                .environment(chrome)
        }
        // A design opened from one desktop or account closes when the phone unpairs or the account changes.
        .onChange(of: ChatThumbAccount.key) { openDesign = nil }
        .task { await chat.load() }
        .opensSafely("bot|" + chat.botID)
        .task {
            // His page opens on Today at once, instead of changing to it under the face.
            if bot.isKip { await KipTodayModel.shared.load(sample: chat.isSample) }
        }
        .readsWhileOpen(chat)
        .onChange(of: dictation.phase) {
            if case .failed(let reason) = dictation.phase {
                chrome.say(reason)
                dictation.cancel()
            }
        }
        .onChange(of: chat.phase) {
            #if DEBUG
            if chat.phase == .loaded, router.debugScreen == "quill-why", let last = chat.transcript.last(where: { $0.pick != nil }), let pick = last.pick {
                router.debugScreen = nil
                why = ModelWhy(pick: pick, runID: last.runID, canRunAgain: true)
            }
            #endif
            // Debug screenshots: open the model drawer once the conversation is read.
            if modelAfterLoad && chat.phase == .loaded {
                modelAfterLoad = false
                showModel = true
            }
        }
        .onAppear(perform: arrive)
        .onAppear {
            switch router.debugScreen {
            case "botmodel":
                router.debugScreen = nil
                if chat.phase == .loaded { showModel = true } else { modelAfterLoad = true }
            case "botpanel": router.debugScreen = nil; openPage(.inbox)
            case "bottools": router.debugScreen = nil; popups.open = .plus
            case "botmore": router.debugScreen = nil; popups.open = .more
            case "quill-model": router.debugScreen = nil; openPage(.access)
            case "quill-list": router.debugScreen = nil; Task { try? await Task.sleep(for: .seconds(1.2)); drawer = .conversations }
            case "botsettings": router.debugScreen = nil; openPage(.access)
            case "call": router.debugScreen = nil; showCall = true
            default: break
            }
            // Opened by an Ask link (the Ask Kip widget): the keyboard comes up once the push has settled.
            if NativeLinks.shared.takeAskFocus(for: chat.botID) {
                Task { try? await Task.sleep(for: .milliseconds(450)); typing = true }
            }
        }
        .onChange(of: chat.notice) {
            guard let notice = chat.notice else { return }
            chrome.say(notice)
            chat.notice = nil
        }
        .onChange(of: chat.restoredDraft) {
            // The store has put the words in the box already.
            if chat.restoredDraft != nil {
                selection.range = BoxSelection.end(of: chat.draft)
                chat.restoredDraft = nil
            }
        }
        .onChange(of: store.generation) { dismiss() }
    }

    // MARK: Transcript

    @ViewBuilder
    private func content(_ transcript: [BotEntry]) -> some View {
        switch chat.phase {
        case .loading where transcript.isEmpty:
            ProgressView()
                .tint(Palette.inkDim)
                .frame(maxWidth: .infinity)
                .padding(.top, 120)
        case .failed(let reason) where transcript.isEmpty:
            VStack(spacing: 12) {
                Text(reason)
                    .font(KFont.ui(15.5, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
                    .multilineTextAlignment(.center)
                Button("Try again") { Task { await chat.load() } }
                    .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.goldText)
                    .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 120)
            .padding(.horizontal, 20)
        default:
            if chat.hasOlder, follow.showsAll(transcript, id: \.id) {
                Button {
                    Task { await chat.loadOlder() }
                } label: {
                    Text(chat.loadingOlder ? "Loading" : "Show earlier messages")
                        .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                        .foregroundStyle(Palette.goldText)
                        .frame(minHeight: 44)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PressStyle())
                .disabled(chat.loadingOlder)
            }
            // No entrance animation on rows: a chat opens with its messages already in place (Tools/check_chat_open.py).
            let busy = chat.isBusy, newest = transcript.last?.id
            ChatRows(entries: follow.shown(transcript, id: \.id), look: { entry in
                ChatRowState(busy: busy, newest: entry.id == newest, designs: entry.kind == .theirs ? chat.designCards(for: entry) : [])
            }) { row($0, $1) }
            if let line = workLine { BotStatusLine(text: line, waiting: chat.turn?.request != nil) }
            if let hold = chat.hold {
                ModelHoldCard(hold: hold, busy: chat.holdBusy, botName: bot.name) { tail, body in Task { await chat.actOnHold(tail, body) } }
                    .id("model-hold")
                    .transition(.opacity)
            }
            ForEach(chat.requests) { request in
                RequestCard(
                    request: request,
                    onChoice: { chat.answer(request, choice: $0) },
                    onRespond: { chat.respond(request, answers: $0, skip: $1) })
                    .id(request.id)
            }
            ForEach(chat.waiting) { item in
                WaitingLine(text: item.text, away: chat.isAway, asks: !chat.requests.allSatisfy(\.held),
                            edit: { withAnimation(Motion.snappy) { chat.editWaiting(item) } },
                            remove: { withAnimation(Motion.snappy) { chat.removeWaiting(item) } },
                            send: { Task { await chat.sendWaiting() } })
                    .id("waiting-" + item.id)
            }
        }
    }

    /// The quiet line under the messages: "Waiting for you", or what it does while no work card says so.
    private var workLine: String? {
        if chat.turn?.isRunning == true, chat.turn?.request != nil { return "Waiting for you" }
        guard let line = chat.statusLine else { return nil }
        return chat.turn?.steps.isEmpty == false && chat.turn?.stopping != true ? nil : line
    }

    @ViewBuilder
    private func row(_ entry: BotEntry, _ state: ChatRowState) -> some View {
        switch entry.kind {
        case .mine:
            VStack(alignment: .trailing, spacing: 6) {
                if !entry.files.isEmpty {
                    SentMedia(files: entry.files, load: chat.fileData, thumbChat: chat.isSample ? nil : chat.threadID) { openMedia($0) }
                }
                if !entry.text.isEmpty { UserLine(text: entry.text).contextMenu { copy(entry) } }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .theirs:
            reply(entry, state)
        case .receipt:
            MessageBubble(message: ChatMessage(kind: .receipt(entry.text)))
        case .status:
            BotStatusLine(text: entry.text, waiting: false)
        case .note:
            Text(entry.text)
                .font(KFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Palette.inkFaint)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case .card(let title):
            if let brief = entry.brief {
                KipBriefCard(brief: brief, working: state.busy)
            } else if let idea = entry.idea {
                KipIdeaCard(idea: idea, sample: chat.isSample)
            } else if let note = entry.kipNote {
                KipChatNote(note: note)
            } else if let change = entry.settingChange {
                SettingChangeCard(changeID: change, text: entry.text) { router.sheet = .you }
            } else if let notice = entry.notice {
                BotNoticeCard(notice: notice, text: entry.text, sample: chat.isSample)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink)
                    if !entry.text.isEmpty {
                        MarkdownText(text: entry.text, size: 15)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kCard(radius: Radius.card)
            }
        }
    }

    private func reply(_ entry: BotEntry, _ state: ChatRowState) -> some View {
        let results = AppResult.seen(entry.appResults), theirs = Set(AppResult.files(entry.appResults).map(\.id))
        // A file the reply also links stands in its app's result, once.
        let files = theirs.isEmpty ? entry.files : entry.files.filter { !theirs.contains($0.id) }
        return VStack(alignment: .leading, spacing: 12) {
            if !entry.steps.isEmpty {
                if !entry.running {
                    WorkStrip(steps: entry.steps, notes: entry.workNotes, running: false)
                } else if bot.isKip {
                    KipWorkRow(steps: entry.steps, notes: entry.workNotes)
                } else {
                    ChatWorkCard(steps: entry.steps, running: true, notes: entry.workNotes)
                }
            }
            if !entry.text.isEmpty { MarkdownText(text: entry.text, streaming: entry.running) }
            if !results.isEmpty {
                AppResultList(results: results, live: entry.running, thumbChat: chat.isSample ? nil : chat.threadID, fetch: chat.fileURL) { openMedia($0) }
            }
            if !files.isEmpty {
                SentMedia(files: files, load: chat.fileData, thumbChat: chat.isSample ? nil : chat.threadID, mine: false) { openMedia($0) }
            }
            if let key = chat.threadID, !state.designs.isEmpty { ChatThumbCards(designs: state.designs, chat: key) { openDesign = ChatThumbOpen(id: $0) } }
            if let pick = entry.pick, !entry.running, !entry.text.isEmpty {
                ModelLine(pick: pick) {
                    why = ModelWhy(pick: pick, runID: entry.runID, canRunAgain: !chat.isBusy && chat.transcript.last { $0.kind == .theirs }?.id == entry.id)
                }
                .padding(.top, -6)
            }
            if entry.failed {
                Text("This reply did not finish.")
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(Palette.inkFaint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if !entry.text.isEmpty {
                copy(entry)
                Button("Read aloud", systemImage: "speaker.wave.2") { ReadAloud.shared.toggle(entry.text) }
            }
        }
    }

    private func copy(_ entry: BotEntry) -> some View {
        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry.text }
    }

    /// A photo, video or file from a message, full screen.
    private func openMedia(_ file: ChatFile) {
        let index = chat.files.firstIndex(where: { $0.id == file.id }) ?? 0
        mediaViewer = ViewerStart(id: index)
    }

    // MARK: Find

    private var findMatches: [String] {
        let query = findQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        return chat.transcript.filter { $0.text.localizedCaseInsensitiveContains(query) }.map(\.id)
    }

    private func scrollToMatch(_ proxy: ScrollViewProxy) {
        let matches = findMatches
        guard !matches.isEmpty else { return }
        follow.toEntry(matches[min(findAt, matches.count - 1)], anchor: .center, proxy)
    }

    // MARK: Header

    /// Back · the face with its needs-you badge and its name in a small pill · •••. Call is in the prompt bar.
    private var header: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                GlassIconButton(symbol: "chevron.left", label: "Back to Home") { leave() }
                Spacer()
                Button { openPage(.inbox) } label: {
                    VStack(spacing: 5) {
                        BadgedFace(bot: bot, size: 72)
                            // While the face travels here from Home, only the travelling one shows.
                            .opacity(arrival?.flying == true && !reduceMotion ? 0 : 1)
                            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                                faceFrame = frame
                                arrival?.hero = frame
                                page?.flight.source = frame
                            }
                        Text(bot.name)
                            .font(KFont.ui(14.5, .medium, relativeTo: .subheadline))
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 11)
                            .frame(height: 26)
                            .kGlass(Capsule())
                    }
                }
                .buttonStyle(PressStyle(scale: 0.93))
                .accessibilityLabel(headerLabel)
                Spacer()
                GlassIconButton(symbol: "ellipsis", label: "More: conversation, files, inbox, routines, access and look") {
                    Haptics.thud()
                    popups.open = .more
                }
                .chatPopupSource(.header)
            }
            if finding {
                FindBar(query: $findQuery, position: findMatches.isEmpty ? 0 : findAt + 1, count: findMatches.count,
                        previous: { if !findMatches.isEmpty { findAt = (findAt - 1 + findMatches.count) % findMatches.count } },
                        next: { if !findMatches.isEmpty { findAt = (findAt + 1) % findMatches.count } },
                        close: { withAnimation(Motion.snappy) { finding = false; findQuery = "" } })
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if chat.isAway { AwayPill() }
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background { HeaderFade() }
    }

    /// The face's spoken name, with how many things need the person (the count All bots shows).
    private var headerLabel: String {
        let count = BotsStore.shared.needsCount(bot.id)
        return count > 0 ? "\(bot.name), \(HomeFaceWords.needYou(count)). Open inbox and settings" : "\(bot.name). Open inbox and settings"
    }

    // MARK: The bot's page, and the way in and out

    /// The page opens out of the header's face, and folds back into it.
    private func openPage(_ tab: BotPanelView.Tab, route: BotsRoute? = nil) {
        guard page == nil else { return }
        Haptics.thud()
        typing = false
        let flight = FaceFlight(source: faceFrame, picture: faceFrame.width > 0 ? ScreenPicture.now() : nil, dotAtStart: false, dotAtEnd: true)
        flight.under = { ScreenPicture.underCover() }
        flight.closed = { landed in
            if landed { StillChange.run { page = nil } } else { page = nil }
        }
        StillChange.run { page = BotPageOpening(tab: tab, route: route, flight: flight) }
    }

    /// Opened from a face: it flies to the header. Home's face takes it back when this chat closes.
    private func arrive() {
        guard let arrival, arrival.flying, arrival.progress == 0 else { return }
        arrival.reduceMotion = reduceMotion
        let home = fromHome ? arrival.picture : nil
        arrival.under = { home }
        arrival.closed = { landed in
            guard landed, let tab = hostTab, router.paths[tab]?.last == .bot(chat.botID) else {
                router.barReturning = false
                return dismiss()
            }
            // The chat goes first: the bar is up already, and must not be told to hide in between.
            StillChange.run {
                _ = router.paths[tab]?.removeLast()
                router.barReturning = false
            }
        }
        arrival.open()
    }

    private func leave() {
        guard let arrival, fromHome, !arrival.flying, let size = arrival.under()?.bounds.size,
              size == ScreenPicture.window?.bounds.size else { return dismiss() }
        typing = false
        // The bar comes up while the face flies back, so it is there when Home is.
        router.barReturning = true
        arrival.close()
    }

    // MARK: Popups and drawers

    private var popupLayer: some View {
        ChatPopupLayer(popups: popups, width: { _ in 252 }, label: { $0 == .more ? "More" : "Add" }) { kind in
            if kind == .more {
                BotMoreMenu(bot: bot, fileCount: chat.files.count, conversations: chat.threads.count, sample: chat.isSample, choose: moreChoice)
            } else {
                ChatPlusMenu(choose: plusChoice)
            }
        }
    }

    private func moreChoice(_ choice: BotMoreMenu.Choice) {
        popups.open = nil
        switch choice {
        case .newConversation: Task { await chat.startConversation() }
        case .conversations: drawer = .conversations
        case .find: withAnimation(Motion.snappy) { finding = true }
        case .files: if chat.files.isEmpty { chrome.say("This chat has no files yet.") } else { drawer = .files }
        case .inbox: openPage(bot.isKip ? .details : .inbox)
        case .routines: openPage(.routines)
        case .access: openPage(.access)
        case .look: openPage(bot.isKip ? .look : .access, route: bot.isKip ? nil : .settings(bot.id, .look))
        case .pause: drawer = .pause
        case .resume: Task { chrome.say(await BotSwitch.set(bot, on: true)) }
        case .archive: drawer = .archive
        }
    }

    /// The same choices as a model chat's + (ModelChatView.plusChoice).
    private func plusChoice(_ choice: ChatPlusMenu.Choice) {
        popups.open = nil
        // A message already carrying all it can take says so, instead of opening a picker it cannot use.
        if choice != .connectors, let full = chat.tray.fullRefusal {
            chrome.say(full)
            return
        }
        switch choice {
        case .camera: showCamera = true
        case .photos: showPhotos = true
        case .files: showFiles = true
        case .connectors: drawer = .connectors
        }
    }

    @ViewBuilder
    private func drawerView(_ kind: BotDrawerKind) -> some View {
        switch kind {
        case .conversations:
            if DeskFeatures.shared.has(.chatBot), !bot.isKip {
                ChatsWithBotSheet(chat: chat, open: { id in
                    drawer = nil
                    Task { await chat.load(thread: id) }
                }, openChat: { id in
                    drawer = nil
                    router.push(.chat(id), on: hostTab ?? router.tab)
                })
            } else {
                BotConversationsDrawer(chat: chat) { id in
                    drawer = nil
                    Task { await chat.load(thread: id) }
                }
            }
        case .files:
            FilesDrawer(files: chat.files, sessionID: nil) { file in
                afterDrawer = .open(file)
                drawer = nil
            }
        case .connectors:
            // A bot conversation has no connector list of its own on the desktop, so the drawer shows the account's
            // connectors without the per-chat switches.
            ConnectorsDrawer(sessionID: nil) {
                afterDrawer = .connectorsSettings
                drawer = nil
            }
        case .pause:
            ConfirmSheet(title: "Pause \(bot.name)?", detail: "It takes no new work and its routines stop until you resume it.", confirm: "Pause", danger: false) {
                Task { chrome.say(await BotSwitch.set(bot, on: false)) }
            }
        case .archive:
            ConfirmSheet(title: "Archive \(bot.name)?",
                         detail: chat.isSample ? "It is hidden from your bots. Its routines keep running, and you can bring it back from Archived bots."
                             : "It is hidden from your bots. Its routines keep running, and you can bring it back in Kairos on your desktop.",
                         confirm: "Archive") {
                Task {
                    if let problem = await BotSwitch.archive(bot) { chrome.say(problem) } else { dismiss() }
                }
            }
        }
    }

    private func runAfterDrawer() {
        guard let next = afterDrawer else { return }
        afterDrawer = nil
        switch next {
        case .open(let file): openMedia(file)
        // You has no deep link to one page yet, so Settings opens at its top; Connectors is one tap in.
        case .connectorsSettings: router.sheet = .you
        }
    }

    // MARK: Prompt bar

    @ViewBuilder
    private var bottom: some View {
        VStack(spacing: 8) {
            if !chat.queue.isEmpty {
                QueueStrip(
                    items: chat.queue, paused: chat.queuePaused,
                    sendNow: { chat.steer($0) }, sendNowTitle: "Send now",
                    edit: { chat.editQueued($0) },
                    remove: { chat.removeQueued($0) })
            }
            if dictation.isOn {
                DictationBar(dictation: dictation, cancel: { dictation.cancel() }, stop: {
                    Task {
                        if let words = await dictation.stop() {
                            selection.range = nil
                            chat.draft = chat.draft.isEmpty ? words : chat.draft + " " + words
                        }
                    }
                })
            } else {
                promptBar
            }
        }
    }

    /// Words or picked files (also ones still being made ready, which the send waits for): something to send.
    private var hasContent: Bool { !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chat.tray.isEmpty }
    private var showsStop: Bool { !hasContent && chat.isBusy }

    /// While a card waits, words typed here go to the bot after it: a bot's card is answered on the card only.
    private var placeholder: String { chat.isBusy ? "Message \(bot.name) while it works" : "Message \(bot.name)" }

    private var promptBar: some View { Apart { box } }

    private var box: some View {
        ChatPromptBar(
            text: Binding(get: { chat.draft }, set: { chat.draft = $0 }), selection: $selection.range, focus: $typing, placeholder: placeholder,
            hasDraft: hasContent, showsStop: showsStop, stopBeside: false, stopping: chat.turn?.stopping == true,
            sendDisabled: false, sendLabel: showsStop ? "Stop the reply" : (chat.isBusy ? "Add to the queue" : "Send"),
            modelName: modelName, modelEffort: modelEffort, modelLogo: modelLogo,
            canCall: true, callLabel: "Call \(bot.name)", inCall: false, boxID: "kairos-bot-composer",
            tray: {
                if !chat.tray.isEmpty {
                    StagedStrip(items: chat.staged, preparing: chat.tray.preparing,
                                remove: { item in withAnimation(Motion.snappy) { chat.tray.remove(item) } },
                                retry: { chat.tray.retry($0) })
                        .padding(.trailing, 8)
                }
            },
            onPlus: { Haptics.thud(); popups.open = .plus },
            onModel: { Haptics.tap(); if chat.phase == .loaded { showModel = true } },
            onMic: { Haptics.tap(); Task { await dictation.start() } },
            onCall: { Haptics.tap(); showCall = true },
            onSend: send,
            onStop: stop)
        .animation(Motion.snappy, value: chat.staged.isEmpty)
    }

    private var modelLogo: String? {
        if let model = chat.model, model.modelID != nil { return model.logo }
        if picks { return nil }
        return ModelLogo.key(chat.modelLine)
    }

    private var modelName: String {
        if let model = chat.model, model.modelID != nil { return model.versionName ?? model.modelName }
        if picks { return chat.choice?.count.map { "\($0) model\($0 == 1 ? "" : "s")" } ?? "Picks" }
        return chat.modelLine ?? "Model"
    }

    /// The bot chooses for each job here.
    private var picks: Bool { chat.choice?.on == true && chat.choice?.pinned == nil && chat.model?.modelID == nil }

    private var modelEffort: String? {
        guard let model = chat.model, model.modelID != nil else { return nil }
        return model.effort.map(ChatSettings.effortWord)
    }

    private func send() {
        let text = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !chat.tray.isEmpty else {
            typing = true
            return
        }
        Haptics.tap()
        selection.range = nil
        chat.draft = ""
        withAnimation(Motion.bouncy) { chat.send(text) }
    }

    private func stop() {
        Haptics.thud()
        chat.interrupt()
    }
}

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        switch message.kind {
        case .mine(let text):
            Text(text)
                .font(KFont.ui(16.5))
                .foregroundStyle(Palette.onGold)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    LinearGradient(colors: [Palette.goldHi, Palette.gold], startPoint: .top, endPoint: .bottom),
                    in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 22, bottomTrailingRadius: 8, topTrailingRadius: 22, style: .continuous)
                )
                .frame(maxWidth: 300, alignment: .trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .theirs(let text):
            Text(text)
                .font(KFont.ui(16.5))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Palette.surfaceRaised, in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 8, bottomTrailingRadius: 22, topTrailingRadius: 22, style: .continuous))
                .overlay(UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 8, bottomTrailingRadius: 22, topTrailingRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                .frame(maxWidth: 310, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .status(let text):
            HStack(spacing: 8) {
                CalmDot(color: Palette.working, size: 6)
                Text(text).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Palette.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
        case .receipt(let text):
            Text(text)
                .font(KFont.ui(12, relativeTo: .caption))
                .foregroundStyle(Palette.inkFaint)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, -4)
        }
    }
}
