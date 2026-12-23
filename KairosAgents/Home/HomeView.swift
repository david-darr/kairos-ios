import SwiftUI

/// Home feels like Messages. On the phone (version D of the 2.4.0 design): the "Home" title with the next event
/// under it, always in view; one glass pill of usage rings beside "n need you"; Kip, All bots and the pinned bots
/// and teams as big round faces; the projects as a row of chips; then every chat, starred first.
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
    /// The row swiped open, and the chats ticked while picking (nil: not picking).
    @State private var swiped: String?
    @State private var picked: Set<String>?
    @State private var deletingPicked = false
    private var picking: Bool { picked != nil }
    private var archive: ChatArchive { ChatArchive.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let banner = bannerText {
                    connectionBanner(banner).arrives(0)
                }
                // Wide layout: this column keeps the usage card; the other glances are tiles on Home, beside it.
                if !picking, regular ? showsUsageCard : showsUsageCard || needsYou > 0 {
                    glanceRow.arrives(0)
                }

                if !regular, !picking {
                    PinnedFacesGrid(faces: HomeFaces.pinned(store: store, bots: BotsStore.shared, withAllBots: true)) { face in
                        switch face {
                        case .bot(let bot): FaceDeparture.shared.leave("home", bot.id, home: true) { router.push(.bot(bot.id), on: .home) }
                        case .allBots: router.allBotsShown = true
                        case .team(let team): openTeam = team
                        }
                    }
                    .padding(.top, 2)
                    .animation(Motion.snappy, value: store.pinnedIDs)
                    .animation(Motion.snappy, value: store.pinnedTeamIDs)
                }

                if store.homeLoaded, !picking {
                    if regular {
                        RegularProjects(projects: store.projects, selectedID: openProjectID) { router.push(.project($0.id), on: .home) }
                            .arrives(3)
                    } else {
                        ProjectsRow(projects: store.projects) { router.push(.project($0.id), on: .home) }
                            // The board's 10 to the first chat, with the chips' 5 below their 34 points of 44.
                            .padding(.bottom, -13)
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
                                chatRow(conversation) {
                                    RegularChatRow(conversation: conversation,
                                                   tag: conversation.projectID.flatMap { store.project($0)?.name },
                                                   selected: openChatID == conversation.id)
                                }
                                .arrives(min(index, 12) + 4)
                            }
                        }
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(store.chats.enumerated()), id: \.element.id) { index, conversation in
                            chatRow(conversation) {
                                ConversationRow(conversation: conversation, tag: conversation.projectID.flatMap { store.project($0)?.name })
                            }
                            .arrives(min(index, 12) + 4)
                        }
                    }
                }

                if archive.total > 0, store.homeLoaded, !picking {
                    ArchivedCountRow(count: archive.total) { router.push(.archive(nil), on: .home) }
                        .padding(.horizontal, regular ? 8 : 0)
                        .padding(.top, -12)
                }

                if store.isSample && store.homeLoaded && !picking {
                    Button { showConnection = true } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "desktopcomputer").font(.system(size: 13, weight: .medium))
                            Text("This is sample data. Pair your desktop to see your own.")
                                .font(KFont.ui(13.5, relativeTo: .footnote))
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
            if let picked {
                PickHeader(count: picked.count, all: picked.count == store.chats.count, chooseAll: {
                    withAnimation(Motion.snappy) { self.picked = picked.count == store.chats.count ? [] : Set(store.chats.map(\.id)) }
                }, done: stopPicking)
            } else if regular {
                // Wide layout: the gold button in the sidebar is the one New chat, so nothing is repeated here.
                TabHeader(title: "Chats") { EmptyView() }
            } else {
                phoneHeader
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let picked {
                PickFoot(count: picked.count, projects: store.projects, archive: archive.on ? { archivePicked(picked) } : nil,
                         move: { move(picked, to: $0) }, delete: { deletingPicked = true })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .kScreen()
        .onChange(of: picking, initial: true) { router.choosing = picking }
        #if DEBUG
        .task(id: store.homeLoaded) {
            guard store.homeLoaded else { return }
            if ChatsStandIn.opens("home-select") { picked = Set(store.chats.dropFirst().prefix(3).map(\.id)) }
            if ChatsStandIn.opens("home-swiped") { swiped = store.chats.dropFirst().first?.id }
            if ChatsStandIn.opens("home-notice"), let one = store.chats.dropFirst().first { await archive.archive([one.id], title: one.title) }
        }
        #endif
        .onDisappear { router.choosing = false }
        .onChange(of: router.tab) { stopPicking() }
        .confirmationDialog("Delete \(ArchiveWords.chats(picked?.count ?? 0))?", isPresented: $deletingPicked, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deletePicked() }
            Button("Keep them", role: .cancel) {}
        } message: {
            Text("The chats and their messages are removed from your desktop. This cannot be undone.")
        }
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

    // MARK: Header

    /// The phone's header: "Home" with the next event under it (pinned, so it never scrolls away), Search and You.
    private var phoneHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Home")
                    .font(KFont.ui(32, .semibold, relativeTo: .largeTitle))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                if let event = store.glance.nextEvent {
                    Button { router.open(.calendar) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Palette.goldText)
                            Text("Next: \(event)")
                                .font(KFont.ui(13.5, relativeTo: .footnote))
                                .foregroundStyle(Palette.inkDim)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .frame(minHeight: 20)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Next event: \(event)")
                    .accessibilityHint("Opens Calendar")
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            GlassIconButton(symbol: "magnifyingglass", label: "Search") { router.sheet = .search }
            Button { router.sheet = .you } label: {
                Text(initial)
                    .font(KFont.ui(16, .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
                    .background(Palette.glassTintStrong, in: Circle())
                    .overlay(Circle().strokeBorder(Palette.gold, lineWidth: 2))
            }
            .buttonStyle(PressStyle(scale: 0.9))
            .accessibilityLabel("You, settings and accounts")
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .animation(Motion.gentle, value: store.glance.nextEvent)
        .background { HeaderFade() }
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
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kCard(radius: 12, raised: true)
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
            if archive.on {
                Button("Select", systemImage: "checklist") { withAnimation(Motion.snappy) { picked = [conversation.id] } }
                Divider()
                if archive.waiting(conversation.id) == nil {
                    Button("Archive", systemImage: "archivebox") { Task { await archive.archive([conversation.id], title: conversation.title) } }
                } else {
                    Button("Do not archive", systemImage: "arrow.uturn.backward") { Task { await archive.keep(conversation.id) } }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = conversation }
        } else {
            Button("Open", systemImage: "bubble.left") { router.open(conversation) }
        }
    }

    /// One chat: tap to open, hold for its menu, swipe for Archive and Delete. While picking, a tap ticks it.
    private func chatRow(_ conversation: Conversation, @ViewBuilder label: () -> some View) -> some View {
        ArchiveSwipeRow(id: conversation.id, open: $swiped, enabled: archive.on && !picking, tap: {
            if picked != nil {
                Haptics.select()
                if picked?.remove(conversation.id) == nil { picked?.insert(conversation.id) }
            } else {
                router.open(conversation)
            }
        }, archive: { Task { await archive.archive([conversation.id], title: conversation.title) } }, delete: { deleting = conversation }) {
            HStack(spacing: 6) {
                if let picked { PickTick(on: picked.contains(conversation.id)) }
                label()
            }
        }
        .contextMenu { if !picking { menu(for: conversation) } }
        .accessibilityAddTraits(picked?.contains(conversation.id) == true ? .isSelected : [])
    }

    private func stopPicking() {
        guard picking else { return }
        withAnimation(Motion.snappy) { picked = nil }
    }

    private func archivePicked(_ ids: Set<String>) {
        let ordered = store.chats.map(\.id).filter { ids.contains($0) }
        stopPicking()
        Task { await archive.archive(ordered, title: ordered.count == 1 ? store.chats.first { $0.id == ordered[0] }?.title : nil) }
    }

    private func move(_ ids: Set<String>, to project: ChatProject?) {
        stopPicking()
        Task {
            var problem: String?
            for id in ids { if let said = await store.move(chat: id, toProject: project?.id) { problem = said } }
            chrome.say(problem ?? project.map { "Moved to \($0.name)" } ?? "Taken out of the project")
        }
    }

    private func deletePicked() {
        let ids = picked ?? []
        stopPicking()
        Task {
            var problem: String?
            for id in ids {
                let state = store.modelChat(id)
                if await !state.delete() { problem = state.notice ?? "Could not delete that chat." }
            }
            chrome.say(problem ?? (ids.count == 1 ? "Chat deleted" : "\(ids.count) chats deleted"))
        }
    }

    // MARK: Glance

    private var showsUsageCard: Bool {
        // The compact reading omits providers with no quota window, including those needing sign-in.
        !store.glance.usage.isEmpty || (!store.isSample && store.homeLoaded)
    }

    /// The bots' own counts once their roster is read, so the pill and the faces' badges agree.
    private var needsYou: Int { BotsStore.shared.needsTotal ?? store.glance.needsYou }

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
            // The phone: one pill of rings and "n need you". Never a sideways scroll: the rings that do not fit
            // fold into "+n", and at very large text "n need you" moves under the rings.
            PhoneGlanceRow(ringCount: showsUsageCard ? max(1, store.glance.usage.count) : 0,
                           hasNeeds: needsYou > 0) { shown in
                phoneUsagePill(shown: shown)
            } needs: {
                needsPill
            }
            .font(KFont.ui(13.5, relativeTo: .footnote))
            .animation(reduceMotion ? nil : Motion.bouncy, value: router.modelUsageOpen)
        }
    }

    /// The phone's usage pill: one ring per account (only the first `shown`, then "+n").
    private func phoneUsagePill(shown: Int) -> some View {
        Button {
            Haptics.thud()
            router.modelUsageOpen = true
        } label: {
            HStack(spacing: 6) { ringItems(shown: shown) }
                .padding(.horizontal, 6)
                .frame(height: 40)
                .kGlass(Capsule())
                // The rings go in the first quarter of the opening; on close the pill is back as the glass folds in.
                .opacity(router.modelUsageOpen ? 0 : 1)
                .animation(router.modelUsageOpen ? .easeOut(duration: 0.12) : Motion.gentle.delay(reduceMotion ? 0 : 0.24),
                           value: router.modelUsageOpen)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                    router.modelUsageCardFrame = frame.isEmpty ? nil : frame
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: reduceMotion ? 1 : 0.95))
        .accessibilityLabel("Model usage")
        .accessibilityValue(Text(usageReading))
        .accessibilityHint("Opens usage details")
        .accessibilityFocused($usageFocused)
    }

    /// Every account with its percent, for VoiceOver: "Claude · Personal 79 percent used, …".
    private var usageReading: String {
        store.glance.usage.map { "\($0.label) \($0.percent) percent used" }.joined(separator: ", ")
    }

    @ViewBuilder
    private func ringItems(shown: Int) -> some View {
        let usage = store.glance.usage
        if usage.isEmpty {
            Image(systemName: "chart.bar")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 28, height: 28)
        } else {
            let rings = shown >= usage.count ? usage.count : max(0, shown - 1)
            ForEach(usage.prefix(rings)) { item in
                UsageRing(percent: item.percent, size: 28, lineWidth: 2.4) {
                    ModelMarkGlyph(item: item)
                }
            }
            if rings < usage.count {
                Text("+\(usage.count - rings)")
                    .font(KFont.ui(12, .medium, relativeTo: .caption))
                    .foregroundStyle(Palette.inkDim)
                    .frame(minWidth: 28, minHeight: 28)
            }
        }
    }

    private var needsPill: some View {
        HStack(spacing: 10) {
            Circle().fill(Palette.gold).frame(width: 8, height: 8)
            Text(HomeFaceWords.needYou(needsYou))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 40)
        .kGlass(Capsule())
        // As the + does when Jump to opens: it shrinks to half and fades while the usage panel is open.
        .scaleEffect(router.modelUsageOpen && !reduceMotion ? 0.5 : 1)
        .opacity(router.modelUsageOpen ? 0 : 1)
        .accessibilityElement(children: .combine)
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
        .accessibilityValue(Text(usageReading))
        .accessibilityHint("Opens usage details")
        .accessibilityFocused($usageFocused)
    }

    /// iPad: one pill when it fits, and otherwise a rounded card whose accounts wrap onto as many lines as they need.
    private var usageShape: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { usageItems }
                .glancePill()
            FlowLayout(spacing: 10) { usageItems }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .kGlass(RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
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

    /// iPad in a narrow window: needs you and running (the wide layout shows them as Home tiles; the next event is
    /// in the header).
    private var hasOtherGlances: Bool {
        guard !regular else { return false }
        return !store.isSample && (needsYou > 0 || store.glance.running > 0)
    }

    @ViewBuilder
    private var otherGlances: some View {
        if !regular && !store.isSample && needsYou > 0 {
            HStack(spacing: 7) {
                Circle().fill(Palette.gold).frame(width: 8, height: 8)
                Text(HomeFaceWords.needYou(needsYou)).foregroundStyle(Palette.ink)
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

/// The phone's glance row: the usage pill sized to the rings that fit beside "n need you". It reads its own width,
/// so a small phone, a large one and large text each get as many rings as fit, and nothing scrolls or overlaps.
private struct PhoneGlanceRow<Usage: View, Needs: View>: View {
    /// How many rings the pill would show with room for all (0: no usage pill).
    let ringCount: Int
    let hasNeeds: Bool
    @ViewBuilder let usage: (Int) -> Usage
    @ViewBuilder let needs: () -> Needs

    @State private var width: CGFloat = 0
    @State private var needsWidth: CGFloat = 0

    /// One ring is 28 points and the gap after it 6; the pill adds 6 a side, and 8 sits between the pills.
    private func fitting(in room: CGFloat) -> Int {
        let slots = Int(((room - 12 + 6) / 34).rounded(.down))
        return max(1, min(ringCount, slots))
    }

    var body: some View {
        let beside = width - (hasNeeds ? needsWidth + 8 : 0)
        let stacked = hasNeeds && ringCount > 0 && width > 0 && beside < 12 + 34 * CGFloat(min(2, ringCount))
        let shown = width == 0 ? ringCount : fitting(in: stacked ? width : beside)
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 8) {
                    usage(shown)
                    needs().fixedSize()
                }
            } else {
                HStack(spacing: 8) {
                    if ringCount > 0 { usage(shown).fixedSize() }
                    if hasNeeds { needs().fixedSize() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .background(alignment: .leading) {
            // The needs pill measured on its own, at its natural size, whatever the row shows.
            if hasNeeds {
                needs()
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { needsWidth = $0 }
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A provider's mark inside its usage ring, in its own colour where it has one.
private struct ModelMarkGlyph: View {
    let item: GlanceUsage

    var body: some View {
        if let mark = item.modelMark {
            Image(mark)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 13, height: 13)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        } else {
            Text(String(item.provider.prefix(1)).uppercased())
                .font(KFont.ui(12, .semibold, relativeTo: .caption))
                .foregroundStyle(Palette.ink)
                .accessibilityHidden(true)
        }
    }

    private var tint: Color { ModelLogo.tint(item.modelMark.map { String($0.dropFirst("model-".count)) }) }
}

private extension View {
    func glancePill() -> some View {
        padding(.horizontal, 13)
            .frame(height: 36)
            .kGlass(Capsule())
    }
}

/// How much of a provider's 5-hour limit is used, as a ring: gold, red past 80. Home's pill draws it at 28 points
/// with the provider's mark inside; the iPad card at 14 on its own.
struct UsageRing<Inside: View>: View {
    let percent: Int
    var size: CGFloat = 14
    var lineWidth: CGFloat = 2.5
    @ViewBuilder var inside: Inside

    var body: some View {
        ZStack {
            Circle().stroke(Palette.ink.opacity(0.15), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(100, max(0, percent))) / 100)
                .stroke(percent > 80 ? Palette.danger : Palette.gold, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            inside
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension UsageRing where Inside == EmptyView {
    init(percent: Int, size: CGFloat = 14, lineWidth: CGFloat = 2.5) {
        self.init(percent: percent, size: size, lineWidth: lineWidth) { EmptyView() }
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
    @Environment(\.dynamicTypeSize) private var textSize

    /// The model answering in this chat. Where a bot answers, its face says so and its own model does the work.
    private var model: ChatRowModel? { bot == nil && ChatRowBot.of(conversation) == nil ? conversation.model : nil }
    private var waiting: Bool { ChatArchive.shared.waiting(conversation.id) != nil }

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
                    if let model, !waiting, !textSize.isAccessibilitySize {
                        ChatRowModelName(model: model).font(KFont.ui(13, relativeTo: .footnote))
                    }
                    ChatRowTime(conversation: conversation)
                        .font(KFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(conversation.unread ? Palette.goldText : Palette.inkFaint)
                }
                HStack(spacing: 6) {
                    if conversation.working { CalmDot(color: Palette.working, size: 6) }
                    if let tag, ChatArchive.shared.waiting(conversation.id) == nil {
                        Text(tag)
                            .font(KFont.ui(12, .medium, relativeTo: .caption))
                            .foregroundStyle(Palette.inkDim)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Palette.ink.opacity(0.07), in: Capsule())
                            .fixedSize()
                    }
                    ChatRowLine(conversation: conversation)
                        .font(KFont.ui(14.5, relativeTo: .subheadline))
                        .foregroundStyle(conversation.unread ? Palette.ink.opacity(0.9) : Palette.inkFaint)
                        .lineLimit(1)
                }
                // At the largest text sizes the name takes a line of its own, so the title keeps its width.
                if let model, !waiting, textSize.isAccessibilitySize {
                    ChatRowModelName(model: model, widest: .infinity).font(KFont.ui(13, relativeTo: .footnote))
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
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1).padding(.leading, 78) }
    }

    @ViewBuilder
    private var avatar: some View {
        if let bot = bot ?? ChatRowBot.of(conversation) {
            BotFace(bot: bot, size: 58)
        } else {
            ChatRowMark(model: conversation.model)
                .frame(width: 58, height: 58)
        }
    }
}
