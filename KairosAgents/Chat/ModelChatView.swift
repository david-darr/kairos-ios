import SwiftUI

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
            if chatID == nil, let projectID {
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
    @State private var selection: TextSelection?
    @State private var showModel = false
    @State private var showTools = false
    /// What the + sheet asked for; it runs once the sheet has gone.
    @State private var toolChoice: ToolsSheet.Action?
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var viewer: ViewerStart?
    /// A photo, video or file the person sent, open full screen.
    @State private var mediaViewer: ViewerStart?
    /// The design open in the full-screen cover. Held here, not by a card, so it stays open when the turn ends.
    @State private var openDesign: ChatThumbOpen?
    @State private var showDetails = false
    @State private var confirmFull = false
    @FocusState private var typing: Bool

    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        let transcript = chat.transcript
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content(transcript)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(chat.id == nil ? .top : .bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: transcript.last?.text.count) {
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: transcript.count) {
                withAnimation(Motion.snappy) { proxy.scrollTo("end", anchor: .bottom) }
            }
            // A card that arrives is brought into view; its second starts only once it is actually on screen.
            .onChange(of: chat.request?.id) {
                guard chat.request != nil else { return }
                withAnimation(Motion.snappy) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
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
        .sheet(isPresented: $showTools, onDismiss: runToolChoice) {
            ToolsSheet(onAction: { toolChoice = $0 })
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
        .sheet(item: $viewer) { start in
            let files = chat.files
            if files.isEmpty {
                DocumentViewer(documents: SampleData.documents, index: 0).kSheet()
            } else {
                FileViewer(files: files, index: min(start.id, files.count - 1), load: chat.fileData, thumbChat: chat.thumbKey,
                           fetch: chat.fileURL).kSheet()
            }
        }
        .fullScreenCover(item: $openDesign) { design in
            ChatThumbDesignCover(designID: design.id)
                .environment(router)
                .environment(chrome)
        }
        // A design opened from one desktop or account closes when the phone unpairs or the account changes.
        .onChange(of: ChatThumbAccount.key) { openDesign = nil }
        .task { await chat.load() }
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
        .onChange(of: showsStop, initial: true) {
            if showsStop {
                router.escapeStop = (hostTab, { stop() })
            } else if router.escapeStop?.tab == hostTab {
                router.escapeStop = nil
            }
        }
        .onChange(of: chat.composer.fills) { selection = nil }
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
            case "modelsheet": router.debugScreen = nil; showModel = true
            case "tools": router.debugScreen = nil; showTools = true
            case "docviewer": router.debugScreen = nil; viewer = ViewerStart(id: 0)
            default: break
            }
        }
        .onChange(of: chat.notice) {
            guard let notice = chat.notice else { return }
            chrome.say(notice)
            chat.notice = nil
        }
        .onChange(of: chat.restoredDraft) {
            guard let text = chat.restoredDraft else { return }
            // Words the app puts back can never answer a card.
            chat.fill(text)
            chat.restoredDraft = nil
        }
        .onChange(of: store.generation) { dismiss() }
    }

    /// The person can see this chat: the app in front, the screen up, and no sheet or cover over it.
    private var canSeeChat: Bool {
        let covered = showModel || showDetails || showTools || confirmFull || showPhotos || showCamera || showFiles
            || viewer != nil || mediaViewer != nil || openDesign != nil
        // The app's own presentations over the whole shell: Search or You, a bar panel, a call, notification
        // settings, the notification ask.
        let shellCovered = router.sheet != nil || chrome.jumpOpen || CallCenter.shared.showingCall
            || NativeLinks.shared.showSettings || PairedAsk.shared.showing
        return ApprovalTextVisibility.canSee(open: onScreen, active: scenePhase == .active, chatCovered: covered,
                                             shellCovered: shellCovered, cardInView: cardInView,
                                             tabShown: hostTab.map { router.tab == $0 } ?? true)
    }

    /// The composer's words. What the person types goes through `typed`, which records the card a draft begins under.
    private var draftBinding: Binding<String> {
        Binding(get: { chat.composer.text }, set: { chat.typed($0) })
    }

    /// The composer's selection. Selecting all of the words, then typing or pasting, starts a fresh draft.
    private var selectionBinding: Binding<TextSelection?> {
        Binding(get: { selection }, set: { new in
            selection = new
            let text = chat.composer.text
            var all = false
            if let new, case .selection(let range) = new.indices {
                all = ApprovalTextSelection.isWhole(range, of: text)
            }
            chat.selectionChanged(coversAll: all)
        })
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top) {
            GlassIconButton(symbol: "chevron.left", label: "Back to Home") { dismiss() }
            Spacer(minLength: 8)
            VStack(spacing: 5) {
                Text(chat.title)
                    .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 15)
                    .frame(height: 44)
                    .kGlass(Capsule())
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
            if let id = chat.id, !chat.isSample {
                callButton(id)
            }
            Menu {
                Button("Documents", systemImage: "doc.on.doc") {
                    if chat.files.isEmpty && !chat.isSample {
                        chrome.say("This chat has no files yet.")
                    } else {
                        viewer = ViewerStart(id: 0)
                    }
                }
                Button("Model and details", systemImage: "chart.bar") { showModel = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
                    .kGlass(Circle(), interactive: true)
            }
            .accessibilityLabel("More: documents, model and details")
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background { HeaderFade() }
    }

    /// Call (iPhone redesign, Calls): a call with Kairos in this chat, Call B. During this chat's call it has a gold ring
    /// and opens the call screen again.
    private func callButton(_ id: String) -> some View {
        let mine = CallCenter.shared.session.map { $0.chatCall && $0.chatID == id } ?? false
        return GlassIconButton(symbol: "phone", label: mine ? "Open the call" : "Call Kairos in this chat") {
            Haptics.tap()
            if mine { CallCenter.shared.showingCall = true } else { CallCenter.shared.startChatCall(sessionID: id) }
        }
        .overlay { if mine { Circle().strokeBorder(Palette.gold, lineWidth: 1.5) } }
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
            if chat.isEmpty {
                emptyState
            } else {
                ForEach(Array(transcript.enumerated()), id: \.element.id) { offset, entry in
                    line(entry).arrives(offset)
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
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            BotFace(bot: SampleData.kip, size: 104, blinks: true)
            Text("What should we work on?")
                .font(KFont.display(32))
                .foregroundStyle(Palette.ink)
            Text("Ask anything, or tap + to add a file, browse the web or use your computer.")
                .font(KFont.ui(15.5, relativeTo: .subheadline))
                .foregroundStyle(Palette.inkDim)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private func line(_ entry: TranscriptEntry) -> some View {
        switch entry.role {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                if !entry.files.isEmpty {
                    SentMedia(files: entry.files, load: chat.fileData, thumbChat: chat.thumbKey) { openMedia($0) }
                }
                // A message of files alone has no words to show.
                if let words = entry.userWords {
                    UserLine(text: words)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            reply(entry)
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
    private func reply(_ entry: TranscriptEntry) -> some View {
        if let control = entry.control {
            ApprovalTextLine(entry: entry, control: control, chat: chat)
        } else {
            answer(entry)
        }
    }

    private func answer(_ entry: TranscriptEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let caption = entry.caption {
                Text(caption)
                    .font(KFont.ui(12.5, .medium, relativeTo: .caption))
                    .foregroundStyle(Palette.inkFaint)
            }
            if !entry.steps.isEmpty {
                WorkStrip(steps: entry.steps, notes: entry.workNotes, running: entry.streaming)
            }
            if !entry.text.isEmpty {
                MarkdownText(text: entry.text, streaming: entry.streaming)
            }
            if !entry.files.isEmpty {
                FileStack(files: entry.files, load: chat.fileData, thumbChat: chat.thumbKey) { open($0) }
            }
            let designs = chat.designCards(for: entry)
            if let key = chat.thumbKey, !designs.isEmpty {
                ChatThumbCards(designs: designs, chat: key) { openDesign = ChatThumbOpen(id: $0) }
            }
            ForEach(entry.sources) { source in
                SourceCard(site: source.site, title: source.title)
            }
            if let failure = entry.failure {
                HStack(spacing: 10) {
                    Text(failure)
                        .font(KFont.ui(14.5, relativeTo: .subheadline))
                        .foregroundStyle(Palette.inkDim)
                    if !chat.isBusy, entry.id == chat.transcript.last?.id {
                        Button("Try again") { chat.retryLast() }
                            .font(KFont.ui(14.5, .semibold, relativeTo: .subheadline))
                            .foregroundStyle(Palette.goldText)
                            .frame(minHeight: 44)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func open(_ file: ChatFile) {
        let index = chat.files.firstIndex(where: { $0.id == file.id }) ?? 0
        viewer = ViewerStart(id: index)
    }

    private func openMedia(_ file: ChatFile) {
        let index = chat.files.firstIndex(where: { $0.id == file.id }) ?? 0
        mediaViewer = ViewerStart(id: index)
    }

    /// The + sheet's choice, once the sheet is gone (a picker cannot open over a closing sheet).
    private func runToolChoice() {
        guard let choice = toolChoice else { return }
        toolChoice = nil
        switch choice {
        case .photos, .camera, .files:
            // A message already carrying all it can take says so, instead of opening a picker it cannot use.
            if let full = chat.tray.fullRefusal {
                chrome.say(full)
                return
            }
            if choice == .photos { showPhotos = true } else if choice == .camera { showCamera = true } else { showFiles = true }
        case .starter(let words):
            chat.fill(words)
            typing = true
        case .compact, .summary:
            break
        }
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

    private var chatBottom: some View {
        VStack(spacing: 8) {
            if !chat.queue.isEmpty {
                QueueStrip(
                    items: chat.queue, paused: chat.queuePaused,
                    sendNow: chat.isBusy ? nil : { _ in chat.sendNextQueued() },
                    edit: { chat.editQueued($0) },
                    remove: { chat.removeQueued($0) })
            }
            composer
        }
    }

    /// Words or picked files (also ones still being made ready, which the send waits for).
    private var hasDraft: Bool { !chat.composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chat.tray.isEmpty }
    private var buttons: (stop: Bool, stopBeside: Bool) {
        ApprovalTextRule.buttons(running: chat.isBusy && chat.run?.isRunning == true, hasDraft: hasDraft, waiting: chat.waitingCard)
    }
    private var showsStop: Bool { buttons.stop }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !chat.tray.isEmpty {
                StagedStrip(items: chat.staged, preparing: chat.tray.preparing,
                            remove: { item in withAnimation(Motion.snappy) { chat.tray.remove(item) } },
                            retry: { chat.tray.retry($0) })
                    .padding(.trailing, 8)
            }
            TextField("Reply", text: draftBinding, selection: selectionBinding, axis: .vertical)
                .font(KFont.ui(16.5))
                .foregroundStyle(Palette.ink)
                .lineLimit(1...6)
                .focused($typing)
                .padding(.top, 4)
            HStack(spacing: 8) {
                Button { showTools = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Palette.inkDim)
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Add photos, files and tools")
                Button { showModel = true } label: { Chip(text: chat.settings.chip).lineLimit(1) }
                    .accessibilityLabel("Model: \(chat.settings.chip)")
                Button {
                    Haptics.select()
                    cycleApproval()
                } label: {
                    Chip(text: chat.settings.approval, filled: false)
                        .contentTransition(.numericText())
                }
                .accessibilityLabel("Approval: \(chat.settings.approval)")
                Spacer(minLength: 0)
                if buttons.stopBeside {
                    // Words held under a card keep Send; Stop stays one tap away.
                    Button(action: stop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 36, height: 36)
                            .background(Palette.ink.opacity(0.12), in: Circle())
                            .opacity(chat.isStopping ? 0.5 : 1)
                            .frame(width: 40, height: 44)
                    }
                    .disabled(chat.isStopping)
                    .accessibilityLabel("Stop the reply")
                    .transition(.scale.combined(with: .opacity))
                }
                Button(action: showsStop ? stop : send) {
                    Image(systemName: showsStop ? "stop.fill" : "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(Palette.onGold)
                        .frame(width: 36, height: 36)
                        .background(Palette.gold, in: Circle())
                        .opacity(chat.isStopping ? 0.5 : 1)
                        .frame(width: 44, height: 44)
                }
                .disabled(chat.isStopping || chat.answeringInWords)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(ApprovalTextRule.sendLabel(stop: showsStop, busy: chat.isBusy, waiting: chat.waitingCard))
            }
            .buttonStyle(PressStyle(scale: 0.93))
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .kGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .animation(Motion.snappy, value: chat.settings.approval)
        .animation(Motion.snappy, value: showsStop)
        .animation(Motion.snappy, value: chat.staged.isEmpty)
    }

    private func send() {
        let text = chat.composer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !chat.tray.isEmpty else {
            typing = true
            return
        }
        Haptics.tap()
        // The store decides: send, queue, answer the card the draft began under, or hold the words.
        withAnimation(Motion.bouncy) { chat.sendComposer() }
    }

    /// The approval chip steps through what the desktop allows; full access asks first.
    private func cycleApproval() {
        let all = chat.settings.approvals
        guard all.count > 1 else {
            chrome.say("Only an admin of the desktop can give a chat full access.")
            return
        }
        let index = all.firstIndex(of: chat.settings.approval) ?? 0
        let next = all[(index + 1) % all.count]
        if next == "Full access" {
            confirmFull = true
        } else {
            chat.apply { $0.approval = next }
        }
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
