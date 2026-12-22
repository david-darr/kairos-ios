import SwiftUI

/// Talking to a bot feels like texting a person: its face and name top centre, Call top right,
/// bubbles, and small status chips while it works. Tap the face for its Inbox and Settings.
/// Everything comes from `ChatStore`: the sample desktop until one is paired, the person's desktop after.
struct BotChatView: View {
    /// The bot's id on the desktop (or in the sample data).
    let botID: String

    @State private var chat: BotChatState?

    var body: some View {
        Group {
            if let chat {
                BotChatScreen(chat: chat)
            } else {
                Color.clear.kScreen()
            }
        }
        .onAppear {
            guard chat == nil else { return }
            chat = ChatStore.shared.botChat(botID)
        }
    }
}

private struct BotChatScreen: View {
    let chat: BotChatState

    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kHostTab) private var hostTab
    @Namespace private var faceSpace
    private var draft: String {
        get { chat.draft }
        nonmutating set { chat.draft = newValue }
    }
    @State private var showPanel = false
    @State private var panelTab: BotPanelView.Tab = .inbox
    @State private var showCall = false
    @State private var popups = ChatPopups()
    @State private var follow = ChatFollow()
    @State private var showConnectors = false
    /// "Add or manage connectors" was tapped: Settings opens once the drawer has gone.
    @State private var manageConnectors = false
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showFiles = false
    @State private var showModel = false
    @State private var modelAfterLoad = false
    /// A photo, video or file from the conversation, open full screen.
    @State private var mediaViewer: ViewerStart?
    /// The design open in the full-screen cover. Held here, not by a card, so it stays open when the turn ends.
    @State private var openDesign: ChatThumbOpen?
    @FocusState private var typing: Bool

    private var bot: Bot { chat.bot }
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        let transcript = chat.transcript
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    content(transcript)
                    ChatFollowEnd()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .followsEnd(follow, proxy,
                        stamp: ChatFollowStamp(count: transcript.count, first: transcript.first?.id, last: transcript.last?.id,
                                               mine: transcript.last?.kind == .mine, growth: transcript.last?.text.count ?? 0),
                        busy: chat.isBusy, arrived: chat.run?.text.isEmpty == false, steps: chat.isBusy ? chat.run?.steps ?? [] : []) { index in
                chat.transcript.dropFirst(index).filter { entry in
                    switch entry.kind {
                    case .theirs, .card: true
                    default: false
                    }
                }.map(\.id)
            }
            // A card that asks is brought into view, as in a model chat.
            .onChange(of: chat.requests.last?.id) { if chat.requests.last != nil { follow.toEnd(proxy) } }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
        .kScreen(glowAt: UnitPoint(x: 0.5, y: -0.05))
        // Esc stops the reply while this chat shows Stop (hardware keyboard).
        .onChange(of: showsStop, initial: true) {
            if showsStop {
                router.escapeStop = (hostTab, { Haptics.thud(); chat.interrupt() })
            } else if router.escapeStop?.tab == hostTab {
                router.escapeStop = nil
            }
        }
        .onDisappear { if router.escapeStop?.tab == hostTab { router.escapeStop = nil } }
        .fullScreenCover(isPresented: $showPanel) {
            BotPanelView(bot: bot, tab: panelTab)
                .navigationTransition(.zoom(sourceID: "face", in: faceSpace))
        }
        .fullScreenCover(isPresented: $showCall) {
            // A call from this conversation belongs to it: its summary comes back here.
            CallView(bot: bot, chatID: chat.isSample ? nil : chat.threadID)
        }
        .overlay {
            ChatPopupLayer(popups: popups, width: { _ in 252 }, label: { _ in "Add" }) { _ in ChatPlusMenu(choose: plusChoice) }
        }
        .environment(popups)
        .sheet(isPresented: $showConnectors, onDismiss: openConnectorSettings) {
            // A bot conversation has no connector list of its own on the desktop, so the drawer shows the account's
            // connectors without the per-chat switches.
            ConnectorsDrawer(sessionID: nil) {
                manageConnectors = true
                showConnectors = false
            }
        }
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
        .fullScreenCover(item: $openDesign) { design in
            ChatThumbDesignCover(designID: design.id)
                .environment(router)
                .environment(chrome)
        }
        // A design opened from one desktop or account closes when the phone unpairs or the account changes.
        .onChange(of: ChatThumbAccount.key) { openDesign = nil }
        .task { await chat.load() }
        .readsWhileOpen(chat)
        .onChange(of: chat.phase) {
            // Debug screenshots: open the model drawer once the conversation is read.
            if modelAfterLoad && chat.phase == .loaded {
                modelAfterLoad = false
                showModel = true
            }
        }
        .onAppear {
            switch router.debugScreen {
            case "botmodel":
                router.debugScreen = nil
                if chat.phase == .loaded { showModel = true } else { modelAfterLoad = true }
            case "botpanel": router.debugScreen = nil; showPanel = true
            case "bottools": router.debugScreen = nil; popups.open = .plus
            case "botsettings": router.debugScreen = nil; panelTab = .access; showPanel = true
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
            if chat.restoredDraft != nil { chat.restoredDraft = nil }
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
            if chat.hasOlder {
                Button {
                    Task { await chat.loadOlder() }
                } label: {
                    Text(chat.loadingOlder ? "Loading" : "Show earlier messages")
                        .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                        .foregroundStyle(Palette.goldText)
                        .frame(minHeight: 44)
                }
                .buttonStyle(PressStyle())
                .disabled(chat.loadingOlder)
            }
            ForEach(transcript) { entry in
                row(entry)
                    .id(entry.id)
            }
            ForEach(chat.requests) { request in
                RequestCard(
                    request: request,
                    onChoice: { chat.answer(request, choice: $0) },
                    onRespond: { chat.respond(request, answers: $0, skip: $1) })
                    .id(request.id)
            }
            if let status = chat.statusLine {
                MessageBubble(message: ChatMessage(kind: .status(status)))
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: BotEntry) -> some View {
        switch entry.kind {
        case .mine:
            VStack(alignment: .trailing, spacing: 6) {
                if !entry.files.isEmpty {
                    SentMedia(files: entry.files, load: chat.fileData, thumbChat: chat.isSample ? nil : chat.threadID) { openMedia($0) }
                }
                if !entry.text.isEmpty { MessageBubble(message: ChatMessage(kind: .mine(entry.text))) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .theirs:
            VStack(alignment: .leading, spacing: 6) {
                if !entry.text.isEmpty { MessageBubble(message: ChatMessage(kind: .theirs(entry.text))) }
                if !entry.files.isEmpty {
                    SentMedia(files: entry.files, load: chat.fileData, thumbChat: chat.isSample ? nil : chat.threadID, mine: false) { openMedia($0) }
                }
                let designs = chat.designCards(for: entry)
                if let key = chat.threadID, !designs.isEmpty { ChatThumbCards(designs: designs, chat: key) { openDesign = ChatThumbOpen(id: $0) } }
                if entry.failed {
                    Text("This reply did not finish.")
                        .font(KFont.ui(12.5, relativeTo: .caption))
                        .foregroundStyle(Palette.inkFaint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .receipt:
            MessageBubble(message: ChatMessage(kind: .receipt(entry.text)))
        case .status:
            MessageBubble(message: ChatMessage(kind: .status(entry.text)))
        case .note:
            Text(entry.text)
                .font(KFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Palette.inkFaint)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case .card(let title):
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                if !entry.text.isEmpty {
                    MarkdownText(text: entry.text, size: 15)
                }
            }
            .padding(14)
            .frame(maxWidth: 320, alignment: .leading)
            .kCard(radius: 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A photo, video or file from a message, full screen.
    private func openMedia(_ file: ChatFile) {
        let index = chat.files.firstIndex(where: { $0.id == file.id }) ?? 0
        mediaViewer = ViewerStart(id: index)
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
        case .connectors: showConnectors = true
        }
    }

    private func openConnectorSettings() {
        guard manageConnectors else { return }
        manageConnectors = false
        // You has no deep link to one page yet, so Settings opens at its top; Connectors is one tap in.
        router.sheet = .you
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top) {
            GlassIconButton(symbol: "chevron.left", label: "Back to Home") { dismiss() }
            Spacer()
            Button {
                Haptics.tap()
                panelTab = .inbox
                showPanel = true
            } label: {
                VStack(spacing: 5) {
                    BotFace(bot: bot, size: 72, blinks: true)
                        .matchedTransitionSource(id: "face", in: faceSpace)
                        .overlay(alignment: .topTrailing) {
                            let count = BotsStore.shared.needsCount(bot.id)
                            if count > 0 { CountBadge(count: count).offset(x: 4, y: -2) }
                        }
                    HStack(spacing: 4) {
                        Text(bot.name).font(KFont.ui(14.5, .medium, relativeTo: .subheadline))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.inkFaint)
                    }
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .kGlass(Capsule())
                }
            }
            .buttonStyle(PressStyle(scale: 0.93))
            .accessibilityLabel(headerLabel)
            Spacer()
            GlassIconButton(symbol: "phone", label: "Call \(bot.name)") { showCall = true }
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

    // MARK: Composer

    private var bottom: some View {
        VStack(spacing: 8) {
            if !chat.queue.isEmpty {
                QueueStrip(
                    items: chat.queue, paused: chat.queuePaused,
                    sendNow: { chat.steer($0) }, sendNowTitle: "Send now",
                    edit: { chat.editQueued($0) },
                    remove: { chat.removeQueued($0) })
            }
            if !chat.tray.isEmpty {
                StagedStrip(items: chat.staged, preparing: chat.tray.preparing,
                            remove: { item in withAnimation(Motion.snappy) { chat.tray.remove(item) } },
                            retry: { chat.tray.retry($0) })
                    .padding(.horizontal, 16)
            }
            if chat.phase == .loaded {
                HStack {
                    Button { showModel = true } label: {
                        Chip(text: modelChip, logo: modelLogo)
                    }
                    .buttonStyle(PressStyle(scale: 0.95))
                    .accessibilityLabel("Model for this conversation: \(modelChip)")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
            }
            composer
        }
    }

    private var modelLogo: String? {
        if let model = chat.model, model.modelID != nil { return model.logo }
        return ModelLogo.key(chat.modelLine)
    }

    /// The conversation's model, then its thinking level when one is set.
    private var modelChip: String {
        if let model = chat.model, model.modelID != nil { return model.chip }
        return chat.modelLine ?? "Model"
    }

    private var hasText: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Words or picked files (also ones still being made ready, which the send waits for): something to send.
    private var hasContent: Bool { hasText || !chat.tray.isEmpty }
    private var showsStop: Bool { !hasContent && chat.isBusy }

    private var composer: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                GlassIconButton(symbol: "plus", label: "Add a photo, file or connector", size: 46) { Haptics.thud(); popups.open = .plus }
                    .chatPopupSource(.plus)
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Message \(bot.name)", text: Binding(get: { chat.draft }, set: { chat.draft = $0 }), axis: .vertical)
                        .font(KFont.ui(16.5))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1...5)
                        .focused($typing)
                        .accessibilityIdentifier("kairos-bot-composer")
                        .padding(.vertical, 12)
                    Button {
                        if showsStop {
                            Haptics.thud()
                            chat.interrupt()
                        } else if hasContent {
                            send()
                        } else {
                            typing = true
                        }
                    } label: {
                        let filled = hasContent || showsStop
                        Image(systemName: showsStop ? "stop.fill" : (hasContent ? "arrow.up" : "mic"))
                            .font(.system(size: 15, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(filled ? Palette.onGold : Palette.inkDim)
                            .frame(width: 32, height: 32)
                            .background(filled ? AnyShapeStyle(Palette.gold) : AnyShapeStyle(Color.clear), in: Circle())
                            .frame(width: 36, height: 46)
                    }
                    .buttonStyle(PressStyle(scale: 0.88))
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityLabel(showsStop ? "Stop the reply" : (hasContent ? (chat.isBusy ? "Add to the queue" : "Send") : "Dictate"))
                }
                .padding(.leading, 16)
                .padding(.trailing, 6)
                .kGlass(RoundedRectangle(cornerRadius: 23, style: .continuous))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .animation(Motion.snappy, value: draft.isEmpty)
        .animation(Motion.snappy, value: showsStop)
        .animation(Motion.snappy, value: chat.staged.isEmpty)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !chat.tray.isEmpty else { return }
        Haptics.tap()
        draft = ""
        withAnimation(Motion.bouncy) { chat.send(text) }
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
