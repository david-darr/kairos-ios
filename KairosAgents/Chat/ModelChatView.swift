import SwiftUI
import UIKit

/// A chat with a model: a title pill, the work strip, live work as cards in the
/// conversation, and a composer with the model chip and the approval chip.
/// Everything comes from `ChatStore`: the sample desktop until one is paired, the person's desktop after.
struct ModelChatView: View {
    /// The chat's id on the desktop (or in the sample data). nil means a brand new chat.
    let chatID: String?
    /// A new chat made from a project's page joins that project at its first message.
    var projectID: String? = nil
    /// A chat already made by the screen that opened this one (the Make tab's prompt card), first message sent.
    var started: ModelChatState? = nil
    #if DEBUG
    /// Debug pictures: a chat already in a given state.
    var debugState: ModelChatState? = nil
    #endif

    @State private var chat: ModelChatState?

    var body: some View {
        Group {
            if let chat {
                ModelChatScreen(chat: chat)
            } else {
                Color.clear.kScreen()
            }
        }
        .onAppear {
            guard chat == nil else { return }
            #if DEBUG
            if let debugState {
                chat = debugState
                return
            }
            #endif
            if let started {
                chat = started
                return
            }
            if chatID == nil {
                chat = ChatStore.shared.newModelChat(inProject: projectID)
            } else {
                chat = ChatStore.shared.modelChat(chatID)
            }
        }
    }
}

private struct ModelChatScreen: View {
    let chat: ModelChatState

    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// The tab this chat is pushed on. Other tabs stay alive, hidden, so a chat on one of them is not seen.
    @Environment(\.kHostTab) private var hostTab
    /// This screen is up (it may be under a sheet, or the app may be in the background).
    @State private var onScreen = false
    /// The approval card itself is in the visible part of the conversation (not scrolled away, not under the keyboard).
    @State private var cardInView = false
    /// The composer's selection, so a whole-text replacement is known to be one the person made.
    @State private var selection = BoxSelection()
    @State private var showModel = false
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var viewer: ViewerStart?
    /// The screenshots' file reader (chatfile, chatfilediff): a held file, no desktop.
    @State private var debugFile: FileReadTarget?
    @State private var debugFileDiff = false
    /// A photo, video or file the person sent, open full screen.
    @State private var mediaViewer: ViewerStart?
    /// The design open in the full-screen cover. Held here, not by a card, so it stays open when the turn ends.
    @State private var openDesign: ChatThumbOpen?
    @State private var showDetails = false
    @State private var confirmFull = false
    @FocusState private var typing: Bool
    /// The glass popup over the chat (usage, •••, +, model), one at a time.
    @State private var popups = ChatPopups()
    private var popup: ChatPopupKind? {
        get { popups.open }
        nonmutating set { popups.open = newValue }
    }
    /// The drawer a menu choice opens. It opens once the popup has gone.
    @State private var drawer: ChatDrawerKind?
    /// Rename edits the title in place in the capsule.
    @State private var renaming = false
    @State private var renameText = ""
    @FocusState private var renameFocus: Bool
    /// Find in chat.
    @State private var finding = false
    @State private var findQuery = ""
    @State private var findAt = 0
    /// The desktop's usage readings, one per connection; the ring, its drawer and the model card show this chat's own.
    @State private var usagePlan: BotKnowPlanDTO?
    /// Reads under way, and the number of the newest one to have answered (an older answer never replaces it).
    @State private var usageReads = 0
    @State private var usageAsked = 0
    @State private var usageShown = 0
    /// Replies that finished while this chat is open: each one reads usage again.
    @State private var usageTurn = 0
    /// The new chat's heading and placeholder, drawn once per opening (HomeWords).
    @State private var words: (heading: String, placeholder: String)?
    /// A new chat's three starts from your work (GET /api/chat/suggestions); empty on a desktop without it.
    @State private var suggestions: [ChatSuggestionDTO] = []
    @State private var dictation = ChatDictation()
    /// Where the conversation is: at its end or not, and what arrived meanwhile (the scroll-down button).
    @State private var follow = ChatFollow()
    /// What a drawer asked for once it has gone (open a file, ask a follow-up): a sheet cannot open over a closing one.
    @State private var afterDrawer: AfterDrawer?
    /// Wait on the Limit card: the bar comes back.
    @State private var limitWaived = false
    /// GET /api/sessions/{id}/limit: nil until read, and on a desktop without it (then the usage rings decide).
    @State private var limit: ChatLimitDTO?
    /// Your message being edited (C-Msg-edit): the next send cuts the chat back to before it and sends the new words.
    @State private var editing: TranscriptEntry?
    /// The page of the bot that answers here.
    @State private var openingBot: BotOpening?
    /// Why the bot used the model a reply names.
    @State private var why: ReplyWhy?

    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        #if DEBUG
        let _ = ChatRowCount.screens += 1
        #endif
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
                .opensAtEnd(chat.id == nil ? .top : .bottom, writing: chat.isBusy)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: findAt) { scrollToMatch(proxy) }
                // The newest match first: the oldest would build the whole of a long chat for one letter.
                .onChange(of: findQuery) { findAt = max(0, findMatches.count - 1); scrollToMatch(proxy) }
                .followsEnd(follow, proxy,
                            stamp: ChatFollowStamp(count: transcript.count, first: transcript.first?.id, last: transcript.last?.id,
                                                   mine: transcript.last?.role == .user, growth: transcript.last?.text.utf8.count ?? 0),
                            busy: chat.isBusy,
                            arrived: transcript.last?.streaming == true && !(transcript.last?.text.isEmpty ?? true),
                            steps: transcript.last?.steps ?? [], ids: { [chat] in chat.transcript.map(\.id) }) { newReplies(since: $0) }
                .onChange(of: chat.waiting.count) { old, new in if new > old { follow.toEnd(proxy) } }
                .onChange(of: chat.news.passing.count) { old, new in if new > old, !follow.showsButton { follow.toEnd(proxy) } }
                .onChange(of: chat.answerer.hold?.id) { if chat.answerer.hold != nil { follow.toEnd(proxy) } }
                // A card that arrives is brought into view; its second starts only once it is actually on screen.
                .onChange(of: chat.request?.id) {
                    guard chat.request != nil else { return }
                    follow.toEnd(proxy)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
        // In front of the page's own ground, behind everything else.
        .background { NewChatDrawing(chat: chat) }
        .kScreen(glowAt: UnitPoint(x: 0.8, y: -0.05))
        .sheet(isPresented: $showModel) {
            ChatModelSheet(chat: chat) {
                showModel = false
                Task {
                    try? await Task.sleep(for: .seconds(0.35))
                    showDetails = true
                }
            }
        }
        .sheet(isPresented: $showDetails) {
            ChatDetailsSheet(chat: chat)
        }
        .confirmationDialog("Give this chat full access?", isPresented: $confirmFull, titleVisibility: .visible) {
            Button("Give full access", role: .destructive) {
                Haptics.thud()
                chat.apply { $0.approval = "Full access" }
            }
            Button("Keep asking first", role: .cancel) {}
        } message: {
            Text("The model will act on your desktop without asking, also after reading outside content. You can switch back at any time.")
        }
        .sheet(item: $drawer, onDismiss: runAfterDrawer) { kind in drawerView(kind) }
        .sheet(item: $why) { one in
            ModelWhySheet(botID: one.botID, why: one.why, edit: { Task { try? await Task.sleep(for: .milliseconds(450)); openingBot = BotOpening(id: one.botID, tab: .access) } },
                          runAgain: { key in Task { await chat.runAgain(one.reply, with: key) } }, canEdit: chat.answerer.canChange)
        }
        .overlay { popupLayer }
        .environment(popups)
        .task { await loadLimit() }
        .task { await ChatCalls.shared.refresh() }
        .task(id: UsageAsk(model: chat.settings.modelID, turn: usageTurn)) {
            await loadUsage()
            // The desktop keeps a reading for 45 seconds, so the first one after a reply can be from before it.
            guard usageTurn > 0, (try? await Task.sleep(for: .seconds(46))) != nil else { return }
            await loadUsage()
        }
        // Opening the drawer asks the providers again, as clicking a ring does on the desktop.
        .onChange(of: popup) { if popup == .usage { Task { await loadUsage(refresh: true) } } }
        .onChange(of: chat.isBusy) {
            guard !chat.isBusy else { return }
            usageTurn += 1
            Task { await loadLimit() }
        }
        .onAppear {
            guard words == nil, chat.isEmpty else { return }
            words = HomeWords.next(served: chat.isSample ? nil : HomeWordsServed.stored)
            if !chat.isSample { Task { await HomeWordsServed.refresh() } }
        }
        .task {
            guard chat.isEmpty, !chat.isSample, let client = Connection.shared.client,
                  let read = try? await client.chatSuggestions() else { return }
            withAnimation(Motion.snappy) { suggestions = read }
        }
        .onChange(of: dictation.phase) {
            if case .failed(let reason) = dictation.phase {
                chrome.say(reason)
                dictation.cancel()
            }
        }
        .chatMediaPickers(photos: $showPhotos, camera: $showCamera, files: $showFiles, tray: chat.tray,
                          refuse: { chrome.say($0) })
        .fullScreenCover(item: $mediaViewer) { start in
            let files = chat.files
            if !files.isEmpty {
                FileViewer(files: files, index: min(start.id, files.count - 1), load: chat.fileData,
                           thumbChat: chat.thumbKey, close: { mediaViewer = nil }, fetch: chat.fileURL)
                    .background(Palette.ground.ignoresSafeArea())
            }
        }
        // A file opens full screen over the chat, in the one viewer frame (Opening files).
        .sheet(item: $debugFile) { target in
            FileReaderSheet(sessionID: "c-bike", target: target, unavailable: {}, sample: .debug, start: debugFileDiff ? .change : .file)
        }
        .fullScreenCover(item: $viewer) { start in
            let files = chat.files
            if files.isEmpty {
                DocumentViewer(documents: SampleData.documents, index: 0)
                    .background(Palette.ground.ignoresSafeArea())
                    .overlay(alignment: .topLeading) {
                        GlassIconButton(symbol: "chevron.left", label: "Back to the chat") { viewer = nil }.padding(.leading, 16)
                    }
            } else {
                ChatFileViewer(files: files, index: min(start.id, files.count - 1), load: chat.fileData, thumbChat: chat.thumbKey,
                               fetch: chat.fileURL, close: { viewer = nil }, pictures: chat.pictures, attach: attachMarked, ask: askAbout)
            }
        }
        .task(id: "\(chat.id ?? "")|\(chat.ownPictures)") {
            if chat.ownPictures > 0 { await chat.pictures.refresh() }
        }
        .fullScreenCover(item: $openingBot, onDismiss: { Task { await chat.answerer.refresh() } }) { one in
            BotPanelView(bot: store.bot(one.id), tab: one.tab)
                .environment(router)
                .environment(chrome)
        }
        .actionNotice(bottom: 100)
        .fullScreenCover(item: $openDesign) { design in
            ChatThumbDesignCover(designID: design.id)
                .environment(router)
                .environment(chrome)
        }
        // A design opened from one desktop or account closes when the phone unpairs or the account changes.
        .onChange(of: ChatThumbAccount.key) { openDesign = nil }
        .task { await chat.load() }
        .opensSafely(chat.id.map { "chat|" + $0 })
        .readsWhileOpen(chat)
        // The one-second rule for answering a card in words counts from when the person can see the card.
        .onAppear {
            onScreen = true
            chat.screenChanged(open: true, visible: canSeeChat)
            CallCenter.shared.chatOnScreen = chat.id
        }
        .onDisappear {
            onScreen = false
            if CallCenter.shared.chatOnScreen == chat.id { CallCenter.shared.chatOnScreen = nil }
            chat.screenChanged(open: false, visible: false)
            if router.escapeStop?.tab == hostTab { router.escapeStop = nil }
        }
        // Esc stops the reply while this chat shows Stop (hardware keyboard).
        .background {
            Apart {
                Color.clear
                    .onChange(of: showsStop, initial: true) {
                        if showsStop {
                            router.escapeStop = (hostTab, { stop() })
                        } else if router.escapeStop?.tab == hostTab {
                            router.escapeStop = nil
                        }
                    }
                    .onChange(of: chat.composer.fills) { selection.range = BoxSelection.end(of: chat.composer.text) }
            }
        }
        // Call B's + menu (Camera, Photos, Files): the call minimised to this chat, whose picker opens here.
        .onChange(of: CallCenter.shared.attachRequest, initial: true) {
            guard let asked = CallCenter.shared.attachRequest, asked.sessionID == chat.id else { return }
            CallCenter.shared.attachRequest = nil
            if let full = chat.tray.fullRefusal { chrome.say(full); return }
            switch asked.kind {
            case .camera: showCamera = true
            case .photos: showPhotos = true
            case .files: showFiles = true
            }
        }
        .onChange(of: canSeeChat) { chat.screenChanged(open: onScreen, visible: canSeeChat) }
        .onChange(of: chat.waitingCard) { chat.screenChanged(open: onScreen, visible: canSeeChat) }
        .onAppear {
            switch router.debugScreen {
            case "modelsheet": router.debugScreen = nil; popup = .model
            case "chatusage": router.debugScreen = nil; popup = .usage
            case "chatusage-codex", "chatusage-qwen":
                // Switched mid-chat: the ring and drawer follow at once.
                let id = router.debugScreen == "chatusage-codex" ? "ep-codex" : "ep-qwen"
                router.debugScreen = nil
                popup = .usage
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    guard let option = await chat.options().first(where: { $0.id == id }) else { return }
                    chat.apply { ModelPickerList.pick(option, nil, into: &$0) }
                }
            case "tools": router.debugScreen = nil; popup = .plus
            case "chatmore": router.debugScreen = nil; popup = .more
            case "botinchat-more": router.debugScreen = nil; Task { try? await Task.sleep(for: .seconds(1.2)); popup = .more }
            case "botinchat-who": router.debugScreen = nil; Task { try? await Task.sleep(for: .seconds(1.2)); drawer = .bot }
            case "botinchat-add": router.debugScreen = nil; Task { try? await Task.sleep(for: .seconds(1.2)); drawer = .pickBot }
            case "botinchat-models": router.debugScreen = nil; Task { try? await Task.sleep(for: .seconds(1.2)); openModel() }
            case "botinchat-why":
                router.debugScreen = nil
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    if let reply = chat.transcript.last(where: { $0.pick != nil }) { showWhy(reply) }
                }
            case "docviewer": router.debugScreen = nil; viewer = ViewerStart(id: 0)
            case "chatfile", "chatfilediff":
                debugFileDiff = router.debugScreen == "chatfilediff"
                router.debugScreen = nil
                debugFile = FileReadTarget(path: "src/ReviewsSkeleton.jsx", name: "ReviewsSkeleton.jsx")
            default: break
            }
        }
        .onChange(of: chat.notice) {
            guard let notice = chat.notice else { return }
            // The short toast is drawn under the keyboard; a refused message is read with the keyboard up.
            if PricePause.says(notice) {
                ActionNotices.shared.show(notice, symbol: "pause.circle", seconds: 4)
            } else if chat.answerer.hold != nil || chat.answerer.choice != nil {
                ActionNotices.shared.show(notice, failed: true)
            } else {
                chrome.say(notice)
            }
            chat.notice = nil
        }
        .onChange(of: chat.restoredDraft) {
            // The store has put the words in the box already (they can never answer a card).
            if chat.restoredDraft != nil { chat.restoredDraft = nil }
        }
        // The chat was left in the middle of an edit: the edit is over, and what was typed before it is back.
        .onAppear { if editing == nil { chat.endEdit() } }
        .onChange(of: store.generation) { dismiss() }
    }

    /// The person can see this chat: the app in front, the screen up, and no sheet or cover over it.
    private var canSeeChat: Bool { inFront(card: cardInView) }

    /// The conversation itself, whether or not a card in it is in view.
    private func inFront(card: Bool) -> Bool {
        let covered = showModel || showDetails || confirmFull || showPhotos || showCamera || showFiles
            || viewer != nil || mediaViewer != nil || openDesign != nil || openingBot != nil || popup != nil || drawer != nil || why != nil || renaming
        // The app's own presentations over the whole shell: Search or You, a bar panel, a call, notification
        // settings, the notification ask.
        let shellCovered = router.sheet != nil || chrome.jumpOpen || CallCenter.shared.showingCall
            || NativeLinks.shared.showSettings || PairedAsk.shared.showing
        return ApprovalTextVisibility.canSee(open: onScreen, active: scenePhase == .active, chatCovered: covered,
                                             shellCovered: shellCovered, cardInView: card,
                                             tabShown: hostTab.map { router.tab == $0 } ?? true)
    }

    /// The composer's words. What the person types goes through `typed`, which records the card a draft begins under.
    private var draftBinding: Binding<String> {
        Binding(get: { chat.composer.text }, set: { chat.typed($0) })
    }

    /// Selecting all of the words, then typing or pasting, starts a fresh draft.
    private func selected(_ new: TextSelection) {
        var all = false
        if case .selection(let range) = new.indices {
            all = ApprovalTextSelection.isWhole(range, of: chat.composer.text)
        }
        chat.selectionChanged(coversAll: all)
    }

    // MARK: Header

    /// Back · the chat's name in its capsule (the field while renaming) · one glass capsule with the usage ring for this
    /// chat's model and •••. The header blur stays HeaderFade, exactly as before. Call is in the prompt bar now.
    private var header: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                GlassIconButton(symbol: "chevron.left", label: "Back to Home") { dismiss() }
                Spacer(minLength: 8)
                VStack(spacing: 5) {
                    titleCapsule
                    if let line = statusLine {
                        HStack(spacing: 6) {
                            CalmDot(color: Palette.working, size: 6)
                            Text(line).font(KFont.ui(12.5, .medium, relativeTo: .caption)).foregroundStyle(Palette.ink)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .kGlass(Capsule())
                    }
                }
                Spacer(minLength: 8)
                headerCapsule
            }
            if finding {
                FindBar(query: $findQuery, position: findMatches.isEmpty ? 0 : findAt + 1, count: findMatches.count,
                        previous: { if !findMatches.isEmpty { findAt = (findAt - 1 + findMatches.count) % findMatches.count } },
                        next: { if !findMatches.isEmpty { findAt = (findAt + 1) % findMatches.count } },
                        close: { withAnimation(Motion.snappy) { finding = false; findQuery = "" } })
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if offline {
                AwayPill()
            }
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background { HeaderFade() }
    }

    @ViewBuilder
    private var titleCapsule: some View {
        if renaming {
            TextField("Chat name", text: $renameText)
                .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .focused($renameFocus)
                .submitLabel(.done)
                .onSubmit(finishRename)
                .padding(.horizontal, 15)
                .frame(minWidth: 140, maxWidth: 240)
                .frame(height: 44)
                .kGlass(Capsule())
                .overlay(Capsule().strokeBorder(Palette.gold, lineWidth: 1.5))
                .onAppear { renameFocus = true }
                .onChange(of: renameFocus) { if !renameFocus { finishRename() } }
        } else {
            Text(chat.title)
                .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 15)
                .frame(height: 44)
                .kGlass(Capsule())
        }
    }

    /// The usage ring (34 pt, gold, the 5-hour percent inside) and •••, in one glass capsule.
    private var headerCapsule: some View {
        HStack(spacing: 0) {
            Button { Haptics.thud(); popup = .usage } label: {
                ChatUsageRing(percent: usageRow?.ring)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(usageLabel)
            Button { Haptics.thud(); popup = .more } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More: files, workspace, project, summary and more")
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .padding(.horizontal, 2)
        .kGlass(Capsule(), interactive: true)
        .chatPopupSource(.header)
    }

    private struct UsageAsk: Equatable {
        let model: String?
        let turn: Int
    }

    private var usageRow: ChatUsageReading? { ChatUsageReading.reading(for: chat.settings, in: usagePlan) }

    private var usageLabel: String {
        guard let row = usageRow, let used = row.ring else { return "Model usage" }
        return "Model usage, \(row.name), \(Int(used.rounded())) percent of \(row.hour?.label ?? row.own?.label ?? "it") used"
    }

    private var offline: Bool { chat.isSample ? chat.isAway : !Connection.shared.isConnected }

    /// A failed read keeps the last plan: every number in it is still its own connection's.
    private func loadUsage(refresh: Bool = false) async {
        usageAsked += 1
        let mine = usageAsked
        usageReads += 1
        defer { usageReads -= 1 }
        guard let read = try? await store.loadUsagePlan(refresh: refresh), mine > usageShown else { return }
        usageShown = mine
        usagePlan = read
    }

    private func loadLimit() async {
        guard let id = chat.id, !chat.isSample, let client = Connection.shared.client else { return }
        if let read = try? await client.chatLimit(sessionID: id) { limit = read }
    }

    /// The limit card's "Use …": the existing model change, to the connection the desktop suggests.
    private func switchModel(_ to: ChatLimitDTO.Switch) {
        Haptics.tap()
        chat.apply { settings in
            settings.modelID = to.endpointId
            settings.modelName = to.name ?? to.model ?? "Model"
            settings.source = LiveBackend.sourceWord(kind: to.kind, model: to.model)
            settings.mark = nil
            settings.versionID = nil
            settings.versionName = nil
            settings.effort = nil
            settings.efforts = []
        }
        withAnimation(Motion.snappy) { limit = nil }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            await loadLimit()
        }
    }

    private func startRename() {
        renameText = chat.title
        withAnimation(Motion.snappy) { renaming = true }
    }

    private func finishRename() {
        guard renaming else { return }
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        withAnimation(Motion.snappy) { renaming = false }
        if !name.isEmpty, name != chat.title { chat.rename(name) }
    }

    /// The entries whose words hold the query, oldest first.
    private var findMatches: [String] {
        let query = findQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        return chat.transcript.filter { $0.wording.localizedCaseInsensitiveContains(query) }.map(\.id)
    }

    private func scrollToMatch(_ proxy: ScrollViewProxy) {
        let matches = findMatches
        guard !matches.isEmpty else { return }
        follow.toEntry(matches[min(findAt, matches.count - 1)], anchor: .center, proxy)
    }

    /// The replies that arrived since `index` (the first entry the person had not seen).
    private func newReplies(since index: Int) -> [String] {
        chat.transcript.dropFirst(index).filter { $0.role == .assistant }.map(\.id)
    }

    // MARK: Popups and drawers

    private var popupLayer: some View {
        ChatPopupLayer(popups: popups, width: { $0 == .usage ? 320 : $0 == .model ? 340 : 252 }, label: { kind in
            switch kind {
            case .usage: "Model usage"
            case .more: "More"
            case .plus: "Add"
            case .model: "Model"
            case .sections: ""
            }
        }) { kind in
            switch kind {
            case .usage:
                ChatUsagePanel(reading: usageRow, modelLine: ChatUsageReading.heading(usageRow, chat.settings), loading: usageReads > 0)
            case .more:
                ChatMoreMenu(fileCount: chat.files.count, canAct: chat.id != nil && !chat.isSample,
                             answers: chat.answerer.canChange ? chat.answerer.bot?.shownName ?? "Kairos" : nil,
                             archived: ChatArchive.shared.on && chat.id != nil ? chat.archivedAt != nil : nil, choose: moreChoice)
            case .plus:
                ChatPlusMenu(choose: plusChoice)
            case .model:
                ChatModelCard(chat: chat, usage: usageRow, askFullAccess: {
                    closePopup()
                    confirmFull = true
                }, say: { chrome.say($0) })
            // Kip's page alone has sections.
            case .sections: EmptyView()
            }
        }
    }

    private func closePopup() { popup = nil }

    private func moreChoice(_ choice: ChatMoreMenu.Choice) {
        closePopup()
        switch choice {
        case .newChat: router.push(.newChat, on: hostTab ?? router.tab)
        case .rename: startRename()
        case .find: withAnimation(Motion.snappy) { finding = true }
        case .files:
            if chat.files.isEmpty && !chat.isSample { chrome.say("This chat has no files yet.") } else { drawer = .files }
        case .workspace: drawer = .workspace
        case .project: drawer = .project
        case .summary: drawer = .summary
        case .compact: drawer = .compact
        case .delete: drawer = .delete
        case .bot: drawer = .bot
        case .archive:
            guard let id = chat.id else { return }
            if chat.archivedAt != nil { Task { await restore() } } else {
                dismiss()
                Task { await ChatArchive.shared.archive([id], title: chat.title) }
            }
        }
    }

    private func restore() async {
        guard let id = chat.id, await ChatArchive.shared.restore([id], title: chat.title, quiet: true) else { return }
        Haptics.success()
        chat.cameBack()
    }

    /// A button of the bar over the prompt.
    private func answererAct(_ act: ChatBotWords.Act) {
        switch act {
        case .pick: drawer = .pickBot
        case .fix: if let bot = chat.answerer.bot { openingBot = BotOpening(id: bot.id, tab: .access) }
        default: Task { await chat.answerer.press(act) }
        }
    }

    private struct BotOpening: Identifiable { let id: String; let tab: BotPanelView.Tab }
    private struct ReplyWhy: Identifiable {
        let id = UUID()
        var botID: String
        var why: ModelWhy
        var reply: TranscriptEntry
    }

    private func showWhy(_ reply: TranscriptEntry) {
        guard let pick = reply.pick, let bot = reply.answeredBy?.id else { return }
        why = ReplyWhy(botID: bot, why: ModelWhy(pick: pick, runID: reply.runID, canRunAgain: chat.questionToRunAgain(reply) != nil), reply: reply)
    }

    /// The chat's model, or the list of the bot that picks its own here.
    private func openModel() {
        if chat.answerer.choice != nil { drawer = .botModels } else { popup = .model }
    }

    private func changeBotApproval() {
        let all = chat.settings.approvals
        guard all.count > 1, let at = all.firstIndex(of: chat.settings.approval) else {
            drawer = nil
            chrome.say("Only an admin of the desktop can give a chat full access.")
            return
        }
        let next = all[(at + 1) % all.count]
        if next == "Full access" {
            afterDrawer = .fullAccess
            drawer = nil
        } else {
            chat.apply { $0.approval = next }
        }
    }

    private func plusChoice(_ choice: ChatPlusMenu.Choice) {
        closePopup()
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
    private func drawerView(_ kind: ChatDrawerKind) -> some View {
        switch kind {
        case .files:
            FilesDrawer(files: chat.files, sessionID: chat.isSample ? nil : chat.id, library: chat.library, read: { await chat.readLibrary() }) { file in
                afterDrawer = .open(file)
                drawer = nil
            }
        case .workspace:
            if let id = chat.id { WorkspaceDrawer(sessionID: id) }
        case .project:
            SendToProjectDrawer(chat: chat) { problem in
                drawer = nil
                chrome.say(problem ?? "Sent to the project.")
            }
        case .summary:
            SummaryDrawer(chat: chat) {
                afterDrawer = .followUp
                drawer = nil
            }
        case .compact:
            CompactDrawer(chat: chat) { ok in
                drawer = nil
                if !ok { chrome.say("The chat could not be compacted.") }
            }
        case .delete:
            DeleteDrawer(title: chat.title, delete: {
                Task {
                    if await chat.delete() {
                        drawer = nil
                        dismiss()
                    }
                }
            }, cancel: { drawer = nil })
        case .bot, .pickBot:
            WhoAnswersSheet(answerer: chat.answerer, startOnList: kind == .pickBot) { id in
                afterDrawer = .bot(id)
                drawer = nil
            }
        case .botModels:
            ChatBotModelsSheet(answerer: chat.answerer, approval: chat.settings.approval, changeApproval: changeBotApproval)
        case .connectors:
            ConnectorsDrawer(sessionID: chat.id) {
                afterDrawer = .connectorsSettings
                drawer = nil
            }
        }
    }

    private enum AfterDrawer { case open(ChatFile), followUp, connectorsSettings, bot(String), fullAccess }

    private func runAfterDrawer() {
        guard let next = afterDrawer else { return }
        afterDrawer = nil
        switch next {
        case .open(let file): open(file)
        case .followUp: typing = true
        case .fullAccess: confirmFull = true
        case .bot(let id): openingBot = BotOpening(id: id, tab: .inbox)
        // You has no deep link to one page yet, so Settings opens at its top; Connectors is one tap in.
        case .connectorsSettings: router.sheet = .you
        }
    }

    /// "Waiting for you", "Stopping", "2 running".
    private var statusLine: String? {
        if let activity = chat.activity { return activity }
        let count = chat.runningCount
        return count > 0 ? "\(count) running" : nil
    }

    // MARK: Transcript

    @ViewBuilder
    private func content(_ transcript: [TranscriptEntry]) -> some View {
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
            if chat.showsEmptyState {
                emptyState
            } else {
                // No entrance animation on rows: a chat opens with its messages already in place. A staggered one held the
                // newest rows back for half a second, then faded and slid them in (Tools/check_chat_open.py).
                let busy = chat.isBusy, newest = transcript.last?.id
                ChatRows(entries: follow.shown(BackgroundNote.place(chat.news.staying, in: transcript), id: \.id), look: { entry in
                    ChatRowState(busy: busy, newest: entry.id == newest, designs: entry.isAssistant ? chat.designCards(for: entry) : [])
                }) { line($0, $1) }
                if !chat.news.passing.isEmpty {
                    BackgroundPassing(notes: chat.news.passing, seen: inFront(card: true)) { chat.newsPassed() }
                        .transition(.opacity)
                }
                if let hold = chat.answerer.hold {
                    ModelHoldCard(hold: hold, busy: chat.answerer.holdBusy, botName: chat.answerer.bot?.shownName ?? "the bot", inChat: true,
                                  pickModel: openModel, changed: { Task { await chat.answerer.refresh() } }) { tail, body in
                        Task { await chat.answerer.actOnHold(tail, body) }
                    }
                    .id("model-hold")
                    .transition(.opacity)
                }
                if let request = chat.request {
                    RequestCard(
                        request: request,
                        onChoice: { chat.answer(request, choice: $0) },
                        onRespond: { chat.respond(request, answers: $0, skip: $1) })
                        .id(request.id)
                        // Measured on the card's top band, so a card taller than the space above the keyboard counts.
                        .overlay(alignment: .top) {
                            Color.clear
                                .frame(height: ApprovalTextVisibility.anchorHeight)
                                .onScrollVisibilityChange(threshold: ApprovalTextVisibility.anchorThreshold) { cardInView = $0 }
                                .allowsHitTesting(false)
                        }
                        .onDisappear { cardInView = false }
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                ForEach(chat.waiting) { item in
                    WaitingLine(text: item.text, away: chat.isAway, asks: chat.request != nil,
                                edit: { withAnimation(Motion.snappy) { chat.editWaiting(item) } },
                                remove: { withAnimation(Motion.snappy) { chat.removeWaiting(item) } },
                                send: { Task { await chat.sendWaiting() } })
                        .id("waiting-" + item.id)
                }
            }
        }
    }

    /// A new chat (C-New-chat): the heading in the serif and the box's placeholder drawn from HomeWords, never the same
    /// line as last time, and the project chip when the chat joins one. The board's three suggestions "from your work"
    /// have no desktop read yet, so they are not drawn.
    private var emptyState: some View {
        VStack(spacing: 14) {
            Text(words?.heading ?? "What should we work on?")
                .font(KFont.display(34))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .modifier(OnDrawing())
            if chat.id == nil && !store.projects.isEmpty {
                NewChatProjectPicker(chat: chat, projects: store.projects)
            } else if let name = projectName {
                Text("In \(name)")
                    .font(KFont.ui(14, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkDim)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .kGlass(Capsule())
            }
            if !suggestions.isEmpty {
                VStack(spacing: 8) {
                    ForEach(suggestions) { suggestion in
                        SuggestionRow(suggestion: suggestion) { pick(suggestion) }
                    }
                }
                .padding(.top, 18)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, suggestions.isEmpty ? 150 : 110)
        .padding(.horizontal, 20)
    }

    /// A chat suggestion opens that chat; a calendar one puts its words in the box to send or change.
    private func pick(_ suggestion: ChatSuggestionDTO) {
        Haptics.tap()
        if suggestion.kind == "chat", let id = suggestion.sessionId {
            router.push(.chat(id), on: hostTab ?? router.tab)
        } else {
            chat.typed(suggestion.text)
            typing = true
        }
    }

    private var projectName: String? {
        guard let projectID = chat.projectID ?? chat.id.flatMap({ id in store.conversations.first { $0.id == id }?.projectID }) else { return nil }
        return store.projects.first { $0.id == projectID }?.name
    }

    @ViewBuilder
    private func line(_ entry: TranscriptEntry, _ state: ChatRowState) -> some View {
        switch entry.role {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                if !entry.files.isEmpty {
                    SentMedia(files: entry.files, load: chat.fileData, thumbChat: chat.thumbKey) { openMedia($0) }
                }
                // A message of files alone has no words to show.
                if let words = entry.userWords {
                    UserLine(text: words)
                        .contextMenu { messageMenu(entry, mine: true, state) }
                }
                let chips = ChatReferenceText.chips(entry.references)
                if !chips.isEmpty {
                    SentReferences(chips: chips)
                        .contextMenu { messageMenu(entry, mine: true, state) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            reply(entry, state)
        case .note where entry.archiveBatch != nil:
            ArchiveCard(batchID: entry.archiveBatch ?? "", closing: { $0 ? follow.lift(entry.id) : follow.settle(entry.id) }) { router.push(.archive(nil), on: hostTab ?? router.tab) }
        case .note where entry.settingChange != nil:
            SettingChangeCard(changeID: entry.settingChange ?? "", text: entry.text) { router.sheet = .you }
        case .note where entry.answererLine != nil:
            if let line = entry.answererLine {
                let newest = chat.entries.last { $0.answererLine != nil }?.id == entry.id
                AnswererLine(line: line, face: chat.answerer.face(line.bot?.id),
                             undo: ChatBotWords.canUndo(line, newest: newest) && chat.answerer.canChange ? { Task { await chat.answerer.undo(line: line.id) } } : nil)
            }
        case .note:
            Text(entry.text)
                .font(KFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Palette.inkFaint)
                .frame(maxWidth: .infinity)
        case .browser(let site):
            BrowserCard(site: site, onTakeOver: { router.open(.computer) }, onFullScreen: { router.open(.browse) })
        case .backgroundTask(let progress):
            BackgroundTaskCard(title: entry.text, progress: progress)
        }
    }

    @ViewBuilder
    private func reply(_ entry: TranscriptEntry, _ state: ChatRowState) -> some View {
        if let control = entry.control {
            ApprovalTextLine(entry: entry, control: control, chat: chat)
        } else if let grant = entry.connectorGrant, DeskFeatures.shared.has(.connectorGrants) {
            ConnectorGrantCard(batchID: grant, text: entry.text)
        } else {
            answer(entry, state)
        }
    }

    private func answer(_ entry: TranscriptEntry, _ state: ChatRowState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let by = entry.answeredBy { AnsweredHead(by: by, face: chat.answerer.face(by.id)) }
            if let caption = entry.caption {
                Text(caption)
                    .font(KFont.ui(12.5, .medium, relativeTo: .caption))
                    .foregroundStyle(Palette.inkFaint)
            }
            if !entry.steps.isEmpty {
                if ChatWorkStyle.current == .card && entry.streaming {
                    ChatWorkCard(steps: entry.steps, running: entry.streaming, notes: entry.workNotes)
                } else {
                    WorkStrip(steps: entry.steps, notes: entry.workNotes, running: entry.streaming)
                }
            }
            if !entry.text.isEmpty {
                MarkdownText(text: entry.text, streaming: entry.streaming)
            }
            if !entry.files.isEmpty {
                FileStack(files: chat.pictures.placed(entry.files), load: chat.fileData, thumbChat: chat.thumbKey) { open($0) }
            }
            if let key = chat.thumbKey, !state.designs.isEmpty {
                ChatThumbCards(designs: state.designs, chat: key) { openDesign = ChatThumbOpen(id: $0) }
            }
            ForEach(entry.sources) { source in
                SourceCard(site: source.site, title: source.title)
            }
            if let pick = entry.pick, entry.answeredBy?.id != nil, DeskFeatures.shared.has(.modelChoice), !entry.streaming, !entry.text.isEmpty {
                ModelLine(pick: pick) { showWhy(entry) }.padding(.top, -6)
            }
            if let failure = entry.failure {
                FailedCard(reason: failure, canRetry: !state.busy && state.newest,
                           retry: { chat.retryLast() }, otherModel: openModel)
            } else if !entry.streaming && !entry.text.isEmpty {
                ReplyFooter(text: entry.text)
            }
            if let line = entry.undoMissing?.line, !line.isEmpty {
                Text(line).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu { messageMenu(entry, mine: false, state) }
    }

    /// Holding a message (C-Msg-menu): Copy, Read aloud, Select text, then Retry and Branch from here. Holding your own
    /// message adds Edit: its words go into the box, and sending redoes the chat from there (ModelChatState.edit).
    @ViewBuilder
    private func messageMenu(_ entry: TranscriptEntry, mine: Bool, _ state: ChatRowState) -> some View {
        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry.copied }
        if !mine {
            Button("Read aloud", systemImage: "speaker.wave.2") { ReadAloud.shared.toggle(entry.text) }
        }
        if mine {
            if entry.index != nil, chat.id != nil, !state.busy {
                Button("Edit", systemImage: "pencil") {
                    editing = entry
                    chat.beginEdit(entry.typed)
                    typing = true
                }
            }
        }
        Divider()
        if !mine, !state.busy, state.newest {
            Button("Retry", systemImage: "arrow.clockwise") { chat.retryLast() }
        }
        if chat.id != nil, !chat.isSample {
            Button("Branch from here", systemImage: "arrow.triangle.branch") {
                Task {
                    if let id = await chat.fork(at: entry) { router.push(.chat(id), on: hostTab ?? router.tab) }
                }
            }
        }
    }

    private func open(_ file: ChatFile) {
        let index = chat.files.firstIndex(where: { $0.id == file.id }) ?? 0
        viewer = ViewerStart(id: index)
    }

    /// Ask about this: the file's name goes into the reply box, and the chat comes back with the keyboard up.
    private func askAbout(_ file: ChatFile) {
        viewer = nil
        let before = chat.composer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        chat.typed((before.isEmpty ? "" : before + " ") + "About \(file.name): ")
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            typing = true
        }
    }

    /// A picture marked in the viewer goes on the message, its words in the box. Nothing is sent until the person sends it.
    private func attachMarked(_ made: PictureResultDTO, words: String, picture: Data?) {
        guard let id = made.id, chat.tray.addReady(name: made.filename ?? "Marked picture.png", picture: picture, remoteID: id) else { return }
        viewer = nil
        let before = chat.composer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        chat.typed((before.isEmpty ? "" : before + " ") + words)
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            typing = true
        }
    }

    private func openMedia(_ file: ChatFile) {
        let index = chat.files.firstIndex(where: { $0.id == file.id }) ?? 0
        mediaViewer = ViewerStart(id: index)
    }

    // MARK: Composer

    /// This chat's own call, minimised: the call bar takes the prompt bar's place (CallB-min-chat). The prompt bar comes
    /// back under it only while something picked from the call's + menu waits in the tray to be sent.
    private var ownCallBar: Bool {
        CallCenter.shared.minimizedPlace == .ownChatBar && CallCenter.shared.session?.chatID == chat.id
    }

    @ViewBuilder
    private var bottom: some View {
        if ownCallBar {
            VStack(spacing: 8) {
                CallBBar()
                if !chat.tray.isEmpty { composer }
            }
        } else {
            chatBottom
        }
    }

    /// This chat's model is used up (its 5-hour reading at 100%), and the person has not chosen to wait.
    private var limited: LimitShown? {
        // A bot that picks its own models does not wait for the chat's usual one.
        guard !limitWaived, chat.answerer.choice == nil else { return nil }
        if let limit {
            guard limit.limited == true else { return nil }
            return LimitShown(name: limit.name ?? chat.settings.modelName,
                              resets: limit.resetsAt.map { Date(timeIntervalSince1970: $0) }, switches: limit.switchTo ?? [])
        }
        guard let row = usageRow, (row.hour?.percent ?? 0) >= 100 || (row.week?.percent ?? 0) >= 100 else { return nil }
        return LimitShown(name: row.name, resets: row.hour?.reset ?? row.week?.reset, switches: [])
    }

    private var chatBottom: some View {
        VStack(spacing: 8) {
            if let limited {
                LimitCard(shown: limited, use: switchModel, otherModel: openModel,
                          wait: { withAnimation(Motion.snappy) { limitWaived = true } })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !chat.queue.isEmpty {
                QueueStrip(
                    items: chat.queue, paused: chat.queuePaused,
                    sendNow: chat.isBusy ? nil : { _ in chat.sendNextQueued() },
                    edit: { chat.editQueued($0) },
                    remove: { chat.removeQueued($0) })
            }
            if let editing {
                EditingStrip(words: editing.copied, cancel: {
                    withAnimation(Motion.snappy) { self.editing = nil }
                    chat.endEdit()
                })
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let at = chat.archivedAt, ChatArchive.shared.on {
                ArchivedChatBar(at: at, restore: restore)
            } else if limited == nil, let bar = chat.answerer.bar {
                AnswererBar(bar: bar, press: answererAct).id(bar.key)
            }
            composer
        }
        .animation(Motion.snappy, value: editing?.id)
        .animation(Motion.snappy, value: chat.answerer.bar)
        .animation(Motion.snappy, value: chat.archivedAt)
    }

    /// Words or picked files (also ones still being made ready, which the send waits for).
    private var hasDraft: Bool { !chat.composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chat.tray.isEmpty }
    private var buttons: (stop: Bool, stopBeside: Bool) {
        ApprovalTextRule.buttons(running: chat.isBusy && chat.turn?.isRunning == true, hasDraft: hasDraft, waiting: chat.waitingCard)
    }
    private var showsStop: Bool { buttons.stop }

    /// The box's words for where the chat is.
    private var placeholder: String {
        if chat.waitingCard != nil { return "Or tell it what to do instead" }
        if chat.archivedAt != nil, ChatArchive.shared.on { return "Write to bring it back" }
        if let bot = chat.answerer.bot, !chat.answerer.forKairos { return chat.isBusy ? "Message \(bot.shownName) while it works" : "Message \(bot.shownName)" }
        if chat.isBusy { return "Reply while it works" }
        if chat.isEmpty { return words?.placeholder ?? "Ask anything, or type / for commands" }
        return "Reply"
    }

    /// The bot's model here when the person set one, "It picks" while it picks, or the chat's own model.
    private var modelName: String {
        guard let choice = chat.answerer.choice else { return chat.settings.versionName ?? chat.settings.modelName }
        return choice.pinnedModel?.shownName ?? "It picks"
    }
    private var modelLogo: String? {
        guard let choice = chat.answerer.choice else { return chat.settings.logo }
        return choice.pinnedModel.flatMap { ModelLogo.key($0.mark, $0.name) }
    }

    private var inOwnCall: Bool {
        CallCenter.shared.session.map { $0.chatCall && $0.chatID == chat.id } ?? false
    }

    private var composer: some View { Apart { box } }

    @ViewBuilder
    private var box: some View {
        if dictation.isOn {
            DictationBar(dictation: dictation, cancel: { dictation.cancel() }, stop: {
                Task {
                    if let words = await dictation.stop() {
                        let before = chat.composer.text
                        chat.typed(before.isEmpty ? words : before + " " + words)
                    }
                }
            })
        } else {
            ChatPromptBar(
                text: draftBinding, selection: $selection.range, onSelect: selected, focus: $typing, placeholder: placeholder,
                hasDraft: hasDraft, showsStop: showsStop, stopBeside: buttons.stopBeside, stopping: chat.isStopping,
                sendDisabled: chat.isStopping || chat.answeringInWords || chat.answerer.blocks,
                sendLabel: ApprovalTextRule.sendLabel(stop: showsStop, busy: chat.isBusy, waiting: chat.waitingCard),
                modelName: modelName, modelEffort: chat.answerer.choice == nil ? chat.settings.effort.map(ChatSettings.effortWord) : nil,
                modelLogo: modelLogo,
                canCall: chat.id != nil && (!chat.isSample || ChatCalls.madeUp) && (ChatCalls.shared.offered || inOwnCall), inCall: inOwnCall, dimmed: limited != nil || chat.answerer.closes,
                tray: {
                    if !chat.tray.isEmpty {
                        StagedStrip(items: chat.staged, preparing: chat.tray.preparing,
                                    remove: { item in withAnimation(Motion.snappy) { chat.tray.remove(item) } },
                                    retry: { chat.tray.retry($0) })
                            .padding(.trailing, 8)
                    }
                },
                onPlus: { Haptics.thud(); popup = .plus },
                onModel: { Haptics.thud(); openModel() },
                onMic: { Haptics.tap(); Task { await dictation.start() } },
                onCall: call,
                onSend: send,
                onStop: stop)
            .animation(Motion.snappy, value: chat.staged.isEmpty)
        }
    }

    /// Call (spec section 1): a call with Kairos in this chat, Call B. During this chat's call it opens the call again.
    private func call() {
        guard let id = chat.id, !chat.isSample else { return }
        Haptics.tap()
        if inOwnCall { CallCenter.shared.showingCall = true } else { CallCenter.shared.startChatCall(sessionID: id) }
    }

    private func send() {
        let text = chat.composer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !chat.tray.isEmpty else {
            typing = true
            return
        }
        guard !chat.answerer.blocks else { return }
        Haptics.tap()
        if let editing {
            Task {
                if await chat.edit(editing, to: text) {
                    self.editing = nil
                    chat.endEdit(sent: true)
                }
            }
            return
        }
        // The store decides: send, queue, answer the card the draft began under, or hold the words.
        withAnimation(Motion.bouncy) { chat.sendComposer() }
    }

    private func stop() {
        Haptics.thud()
        chat.stop()
    }
}

/// A line a command typed in words wrote ("Permission set to Supervised.", "Model changed to ..."), drawn quietly.
/// A line asking to raise to Full access carries "Switch to Full access" while its offer lasts on this phone, then
/// "Offer ended. Use the permission control." (specs/phone-api.md, text controls step 5).
struct ApprovalTextLine: View {
    let entry: TranscriptEntry
    let control: ApprovalTextControl
    let chat: ModelChatState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: control.kind == "model" ? "cpu" : "lock.shield")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.inkFaint)
                Text(entry.text.isEmpty ? control.line : entry.text)
                    .font(KFont.ui(14.5, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if control.asksFullAccess {
                // Redrawn each second, so the button leaves when its time is up even if nothing else changes.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if chat.offerIsLive(entry) {
                        Button {
                            Haptics.thud()
                            chat.acceptOffer(entry)
                        } label: {
                            Text("Switch to Full access")
                                .font(KFont.ui(14.5, .semibold, relativeTo: .subheadline))
                                .foregroundStyle(Palette.onGold)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(Palette.gold, in: Capsule())
                        }
                        .buttonStyle(PressStyle(scale: 0.95))
                        .accessibilityHint("Lets tools in this chat run without asking")
                    } else {
                        Text(chat.offerAccepted && chat.permissionMode == "auto" ? "Switched to Full access." : ApprovalTextOffer.endedLine)
                            .font(KFont.ui(13, relativeTo: .footnote))
                            .foregroundStyle(Palette.inkFaint)
                    }
                }
                .padding(.leading, 21)
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension EnvironmentValues {
    /// The tab a pushed screen lives on (set by the shell's tab roots). nil outside the shell (debug pictures).
    @Entry var kHostTab: AppTab? = nil
}
