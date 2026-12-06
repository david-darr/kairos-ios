import SwiftUI

/// Home feels like Messages: a slim glance row; Kip, All bots and the pinned bots and teams as big
/// round faces; the chat projects; then every model chat, starred first. Every bot is in All bots.
/// Everything here comes from `ChatStore`: sample data until a desktop is paired, the desktop after.
struct HomeView: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @Environment(\.scenePhase) private var scenePhase
    /// Wide window: this is the chat list column beside the open page, and the faces live in the sidebar.
    @Environment(\.kRegular) private var regular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var usageFocused: Bool

    private var store: ChatStore { ChatStore.shared }
    private var connection: Connection { Connection.shared }

    @State private var showConnection = false
    @State private var renaming: Conversation?
    @State private var renameText = ""
    @State private var deleting: Conversation?
    @State private var openTeam: BotTeam?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let banner = bannerText {
                    connectionBanner(banner).arrives(0)
                }
                // Wide layout: this column keeps the usage card; the other glances are tiles on Home, beside it.
                if regular ? showsUsageCard : showsUsageCard || !store.glance.isEmpty || (!store.isSample && (BotsStore.shared.needsTotal ?? 0) > 0) {
                    glanceRow.arrives(0)
                }

                if !regular {
                    PinnedFacesGrid(faces: HomeFaces.pinned(store: store, bots: BotsStore.shared, withAllBots: true)) { face in
                        switch face {
                        case .bot(let bot): router.push(.bot(bot.id), on: .home)
                        case .allBots: router.allBotsShown = true
                        case .team(let team): openTeam = team
                        }
                    }
                    .padding(.top, 2)
                    .animation(Motion.snappy, value: store.pinnedIDs)
                    .animation(Motion.snappy, value: store.pinnedTeamIDs)
                }

                if store.homeLoaded {
                    if regular {
                        RegularProjects(projects: store.projects, selectedID: openProjectID) { router.push(.project($0.id), on: .home) }
                            .arrives(3)
                    } else {
                        ProjectsRow(projects: store.projects) { router.push(.project($0.id), on: .home) }
                            .arrives(3)
                    }
                }

                if store.chats.isEmpty {
                    emptyState
                } else if regular {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel(text: "Recent").padding(.horizontal, 12)
                        LazyVStack(spacing: 0) {
                            ForEach(Array(store.chats.enumerated()), id: \.element.id) { index, conversation in
                                Button {
                                    router.open(conversation)
                                } label: {
                                    RegularChatRow(conversation: conversation,
                                                   tag: conversation.projectID.flatMap { store.project($0)?.name },
                                                   selected: openChatID == conversation.id)
                                }
                                .buttonStyle(PressStyle(scale: 0.985))
                                .contextMenu { menu(for: conversation) }
                                .arrives(min(index, 12) + 4)
                            }
                        }
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(store.chats.enumerated()), id: \.element.id) { index, conversation in
                            Button {
                                router.open(conversation)
                            } label: {
                                ConversationRow(conversation: conversation, tag: conversation.projectID.flatMap { store.project($0)?.name })
                            }
                            .buttonStyle(PressStyle(scale: 0.985))
                            .contextMenu { menu(for: conversation) }
                            .arrives(min(index, 12) + 4)
                        }
                    }
                }

                if store.isSample && store.homeLoaded {
                    Button { showConnection = true } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "desktopcomputer").font(.system(size: 13, weight: .medium))
                            Text("This is sample data. Pair your desktop to see your own.")
                                .font(KFont.ui(13.5, relativeTo: .footnote))
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(Palette.inkFaint)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, regular ? 12 : 0)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: regular ? .leading : .center)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, regular ? 8 : 16)
            .padding(.top, 4)
            // No animation is tied to the chat rows. This list reloads on every status poll, and an animation bound to
            // the whole array made a working chat's row cross-fade and bounce each time. A person's own moves
            // (star, project, delete) animate where they are made (ChatStore).
            .animation(Motion.snappy, value: bannerText)
        }
        .scrollIndicators(.hidden)
        .shrinksBar(chrome)
        .refreshable {
            if !store.isSample { await connection.checkSession() }
            await store.refreshHome()
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            TabHeader(title: regular ? "Chats" : "Home") {
                // Wide layout: the gold button in the sidebar is the one New chat, so nothing is repeated here.
                if !regular {
                GlassIconButton(symbol: "magnifyingglass", label: "Search") { router.sheet = .search }
                Button { router.sheet = .you } label: {
                    Text(initial)
                        .font(KFont.ui(16, .semibold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 44, height: 44)
                        .background(Palette.surface2, in: Circle())
                        .overlay(Circle().strokeBorder(Palette.gold, lineWidth: 2))
                }
                .buttonStyle(PressStyle(scale: 0.9))
                .accessibilityLabel("You, settings and accounts")
                }
            }
        }
        .kScreen()
        .sheet(isPresented: $showConnection) {
            NavigationStack { ConnectionScreen() }
                .kSheet()
        }
        .fullScreenCover(item: $openTeam) { team in
            NavigationStack { TeamScreen(teamID: team.id).botsDestinations() }
                .tint(Palette.gold)
        }
        // Wide layout: All bots opens in the detail column (see `RegularShell`), not over the whole window.
        .fullScreenCover(isPresented: Binding(get: { !regular && router.allBotsShown }, set: { router.allBotsShown = $0 })) {
            NavigationStack { AllBotsScreen().botsDestinations() }
                .tint(Palette.gold)
                .environment(router)
                .environment(chrome)
        }
        .alert("Rename chat", isPresented: renamingShown) {
            TextField("Title", text: $renameText)
            Button("Save") {
                if let chat = renaming { store.modelChat(chat.id).rename(renameText) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete this chat?", isPresented: deletingShown, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let chat = deleting else { return }
                deleting = nil
                Task {
                    let state = store.modelChat(chat.id)
                    if await state.delete() {
                        chrome.say("Chat deleted")
                    } else if let why = state.notice {
                        chrome.say(why)
                    }
                }
            }
            Button("Keep it", role: .cancel) { deleting = nil }
        } message: {
            Text("The chat and its messages are removed from your desktop. This cannot be undone.")
        }
        .task {
            connection.start()
            if !store.homeLoaded { await store.refreshHome() }
            chrome.liveWork = store.liveWork
            await HomeFaces.loadTeams()
            // The slim poll: only while Home is on screen.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                if Task.isCancelled { break }
                await store.poll()
                // The bots' needs-you counts, so the faces, the chat header and the pill stay current.
                await BotsStore.shared.refreshNeeds()
            }
        }
        .onChange(of: store.liveWork) { chrome.liveWork = store.liveWork }
        .onChange(of: store.generation) {
            // Paired or unpaired: what was open belongs to the other data.
            router.modelUsageOpen = false
            router.paths[.home] = []
            router.allBotsShown = false
            chrome.liveWork = store.liveWork
            Task {
                await store.refreshHome()
                await HomeFaces.loadTeams()
            }
        }
        .onChange(of: router.modelUsageOpen) { _, open in
            usageFocused = !open && showsUsageCard && router.tab == .home && !router.barHidden
        }
        .onChange(of: showsUsageCard) { _, shown in
            if !shown {
                router.modelUsageOpen = false
                router.modelUsageCardFrame = nil
            }
        }
        .onChange(of: scenePhase) {
            guard scenePhase == .active else { return }
            connection.wake()
            Task {
                await store.refreshHome()
                await BotsStore.shared.refreshNeeds()
            }
        }
    }

    /// Wide layout: the chat or project open in the detail column, so its row in this list is lit.
    private var openChatID: String? {
        guard router.tab == .home, case .chat(let id)? = router.paths[.home]?.first else { return nil }
        return id
    }

    private var openProjectID: String? {
        guard router.tab == .home, case .project(let id)? = router.paths[.home]?.first else { return nil }
        return id
    }

    private var renamingShown: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var deletingShown: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var initial: String {
        let name = connection.desktop?.username ?? ""
        return store.isSample || name.isEmpty ? "Y" : String(name.prefix(1)).uppercased()
    }

    // MARK: Connection

    /// One line when the desktop is not simply connected, or Home could not be read.
    private var bannerText: String? {
        if store.isSample { return nil }
        switch connection.state {
        case .connecting: return store.homeLoaded ? nil : "Connecting to your desktop"
        case .offline(let reason): return reason
        case .signedOut: return "This \(Device.noun) is no longer paired. Tap to pair it again."
        case .connected: return store.homeError
        case .sample: return nil
        }
    }

    private func connectionBanner(_ text: String) -> some View {
        Button { showConnection = true } label: {
            HStack(spacing: 10) {
                if connection.state == .connecting {
                    PulsingDot(color: Palette.working, size: 7).frame(width: 14)
                } else {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.goldText)
                }
                Text(text)
                    .font(KFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.inkFaint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kCard(radius: 18, raised: true)
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .accessibilityHint("Opens your desktop connection")
    }

    @ViewBuilder
    private var emptyState: some View {
        if !store.isSample && !store.homeLoaded && store.homeError == nil {
            VStack(spacing: 0) {
                ForEach(0..<5, id: \.self) { _ in SkeletonRow() }
            }
            .accessibilityLabel("Loading your conversations")
        } else if store.homeLoaded {
            VStack(spacing: 8) {
                Text("Your next conversation starts here.")
                    .font(KFont.ui(16))
                    .foregroundStyle(Palette.inkDim)
                Text("Tap + to start a chat, or tap Kip above.")
                    .font(KFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        }
    }

    @ViewBuilder
    private func menu(for conversation: Conversation) -> some View {
        if case .model = conversation.kind {
            Button("Open", systemImage: "bubble.left") { router.open(conversation) }
            Button("Rename", systemImage: "pencil") {
                renameText = conversation.title
                renaming = conversation
            }
            Button(conversation.starred ? "Remove star" : "Star", systemImage: conversation.starred ? "star.slash" : "star") {
                let chat = store.modelChat(conversation.id)
                Task {
                    await chat.load()
                    chat.toggleStar()
                }
            }
            ProjectMenu(conversation: conversation)
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = conversation }
        } else {
            Button("Open", systemImage: "bubble.left") { router.open(conversation) }
        }
    }

    // MARK: Glance

    private var showsUsageCard: Bool {
        // The compact reading omits providers with no quota window, including those needing sign-in.
        !store.glance.usage.isEmpty || (!store.isSample && store.homeLoaded)
    }

    @ViewBuilder
    private var glanceRow: some View {
        if Device.isPad {
            // iPad: the usage card fits the column at any width (its accounts wrap onto a second line), so it never
            // scrolls sideways. Any other glances (a narrow window) scroll in their own row under it.
            VStack(alignment: .leading, spacing: 8) {
                if showsUsageCard { usageCard }
                if hasOtherGlances {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) { otherGlances }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
            }
            .font(KFont.ui(13.5, relativeTo: .footnote))
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if showsUsageCard { usageCard }
                    otherGlances
                }
                .font(KFont.ui(13.5, relativeTo: .footnote))
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private var usageCard: some View {
        Button {
            Haptics.thud()
            router.modelUsageOpen = true
        } label: {
            usageShape
                .opacity(router.modelUsageOpen ? 0 : 1)
                .animation(Motion.gentle, value: router.modelUsageOpen)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                    router.modelUsageCardFrame = frame.isEmpty ? nil : frame
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: reduceMotion ? 1 : 0.95))
        .accessibilityLabel("Model usage")
        .accessibilityValue(Text(store.glance.usage.map { "\($0.label) \($0.percent) percent used" }.joined(separator: ", ")))
        .accessibilityHint("Opens usage details")
        .accessibilityFocused($usageFocused)
    }

    /// One pill on the phone. On iPad the same pill when it fits, and otherwise a rounded card whose accounts
    /// wrap onto as many lines as they need.
    @ViewBuilder
    private var usageShape: some View {
        if Device.isPad {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { usageItems }
                    .glancePill()
                FlowLayout(spacing: 10) { usageItems }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .kGlass(RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            }
        } else {
            HStack(spacing: 10) { usageItems }
                .glancePill()
        }
    }

    @ViewBuilder
    private var usageItems: some View {
        if store.glance.usage.isEmpty {
            Label("Model usage", systemImage: "chart.bar")
                .foregroundStyle(Palette.ink)
        }
        ForEach(store.glance.usage) { item in
            HStack(spacing: 6) {
                UsageRing(percent: item.percent)
                if let mark = item.modelMark {
                    Image(mark)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 14, height: 14)
                        .foregroundStyle(Palette.ink)
                        .accessibilityHidden(true)
                    if let account = item.shownAccount {
                        Text(account).foregroundStyle(Palette.ink)
                    }
                } else {
                    Text(item.label).foregroundStyle(Palette.ink)
                }
                Text("\(item.percent)%").foregroundStyle(Palette.inkFaint)
            }
        }
    }

    /// Next event, needs you and running: the phone layout only (the wide layout shows them as Home tiles).
    private var hasOtherGlances: Bool {
        guard !regular else { return false }
        let needs = BotsStore.shared.needsTotal ?? store.glance.needsYou
        return store.glance.nextEvent != nil || (!store.isSample && (needs > 0 || store.glance.running > 0))
    }

    @ViewBuilder
    private var otherGlances: some View {
        if !regular, let event = store.glance.nextEvent {
            Button { router.open(.calendar) } label: {
                HStack(spacing: 7) {
                    Image(systemName: "calendar").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.goldText)
                    Text(event).foregroundStyle(Palette.ink)
                }
                .glancePill()
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Next event: \(event). Opens Calendar")
        }

        // The bots' own counts once their roster is read, so the pill and the faces' badges agree.
        let needs = BotsStore.shared.needsTotal ?? store.glance.needsYou
        if !regular && !store.isSample && needs > 0 {
            HStack(spacing: 7) {
                Circle().fill(Palette.gold).frame(width: 8, height: 8)
                Text(HomeFaceWords.needYou(needs)).foregroundStyle(Palette.ink)
            }
            .glancePill()
        }
        if !regular && !store.isSample && store.glance.running > 0 {
            HStack(spacing: 7) {
                CalmDot(color: Palette.working, size: 6).frame(width: 10)
                Text("\(store.glance.running) running").foregroundStyle(Palette.ink)
            }
            .glancePill()
        }
    }
}

private extension View {
    func glancePill() -> some View {
        padding(.horizontal, 13)
            .frame(height: 36)
            .kGlass(Capsule())
    }
}

struct UsageRing: View {
    let percent: Int

    var body: some View {
        ZStack {
            Circle().stroke(Palette.ink.opacity(0.15), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: CGFloat(min(100, max(0, percent))) / 100)
                .stroke(percent > 80 ? Palette.danger : Palette.gold, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

/// A grey stand-in for a conversation row while the first read is on its way.
private struct SkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(Palette.surfaceRaised).frame(width: 46, height: 46).frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Palette.surfaceRaised).frame(width: 130, height: 12)
                Capsule().fill(Palette.surface).frame(width: 210, height: 10)
            }
            Spacer()
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
    }
}

struct ConversationRow: View {
    let conversation: Conversation
    /// The bot's face for a bot conversation. nil draws the model mark.
    var bot: Bot? = nil
    /// A small label before the preview: the chat's project.
    var tag: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    if conversation.starred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.goldText)
                            .accessibilityLabel("Starred")
                    }
                    Text(conversation.title)
                        .font(KFont.ui(16.5, conversation.unread ? .semibold : .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(conversation.time)
                        .font(KFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(conversation.unread ? Palette.goldText : Palette.inkFaint)
                }
                HStack(spacing: 6) {
                    if conversation.working { CalmDot(color: Palette.working, size: 6) }
                    if let tag {
                        Text(tag)
                            .font(KFont.ui(12, .medium, relativeTo: .caption))
                            .foregroundStyle(Palette.inkDim)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Palette.ink.opacity(0.07), in: Capsule())
                            .fixedSize()
                    }
                    Text(conversation.preview.isEmpty ? " " : conversation.preview)
                        .font(KFont.ui(14.5, relativeTo: .subheadline))
                        .foregroundStyle(conversation.unread ? Palette.ink.opacity(0.9) : Palette.inkFaint)
                        .lineLimit(1)
                }
            }
            if conversation.unread {
                Circle().fill(Palette.gold).frame(width: 10, height: 10)
                    .accessibilityLabel("Waiting for you")
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1).padding(.leading, 74) }
    }

    @ViewBuilder
    private var avatar: some View {
        if let bot {
            BotFace(bot: bot, size: 58)
        } else {
            Image(systemName: "sparkle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Palette.inkDim)
                .frame(width: 46, height: 46)
                .background(Palette.surfaceRaised, in: Circle())
                .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1))
                .frame(width: 58, height: 58)
        }
    }
}
