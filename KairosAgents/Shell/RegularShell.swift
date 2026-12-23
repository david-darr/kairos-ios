import SwiftUI

extension EnvironmentValues {
    /// true in the wide layout (an iPad or Mac window, not a phone or a narrow split): sidebar and columns.
    @Entry var kRegular: Bool = false
    /// true on the page that fills a detail column on its own (nothing to go back to): it hides its Back button.
    @Entry var kPaneRoot: Bool = false
}

/// Sizes of the wide layout. One place, so the columns keep one rhythm.
enum RegularMetrics {
    static let sidebar: CGFloat = 264
    static let rail: CGFloat = 68
    static let list: CGFloat = 340
    /// The widest a column of reading or settings gets before it is centred instead of stretched.
    static let readable: CGFloat = 780
    static let row: CGFloat = 44
    static let rowRadius: CGFloat = 12
}

/// The wide layout: a floating glass sidebar, then (on Home and You) a list column, then the open page.
/// It is the same app as the phone shell: the same stores, the same pages, the same Night and Light looks.
/// One ground and one glow sit behind every column (see `Ground`), so headers and blur line up across them.
struct RegularShell: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @Environment(\.windowSize) private var windowSize

    private var collapsed: Bool { router.sidebarCollapsed ?? (windowSize.width < 1100) }
    private var you: Bool { router.sheet == .you }
    private var home: Bool { router.tab == .home }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(collapsed: collapsed)
                .frame(width: collapsed ? RegularMetrics.rail : RegularMetrics.sidebar)
                .padding(.leading, 10)
                .padding(.vertical, 10)

            ZStack {
                HStack(spacing: 0) {
                    // The chat list stays alive (and keeps its place) while another area is open.
                    HomeView()
                        .environment(\.kHostTab, .home)
                        .frame(width: RegularMetrics.list)
                        .frame(width: home ? RegularMetrics.list : 0, alignment: .leading)
                        .opacity(home ? 1 : 0)
                        .allowsHitTesting(home)
                        .accessibilityHidden(!home)
                    if home { ColumnDivider() }

                    ZStack(alignment: .bottom) {
                        ForEach(AppTab.allCases) { tab in
                            if router.visited.contains(tab) {
                                TabRoot(tab: tab)
                                    .opacity(router.tab == tab ? 1 : 0)
                                    .allowsHitTesting(router.tab == tab)
                                    .accessibilityHidden(router.tab != tab)
                                    .zIndex(router.tab == tab ? 1 : 0)
                            }
                        }
                        if home && router.allBotsShown {
                            RegularAllBots()
                                .transition(.opacity)
                                .zIndex(2)
                        }
                        RegularToasts()
                            .zIndex(3)
                    }
                }
                .opacity(you ? 0 : 1)
                .allowsHitTesting(!you)
                .accessibilityHidden(you)

                if you {
                    RegularYou()
                        .transition(.opacity)
                }
            }
            .padding(.leading, 10)
        }
        .overlay {
            ModelUsageOverlay(isOpen: usagePresented, cardFrame: router.modelUsageCardFrame) {
                router.modelUsageOpen = false
            }
            .allowsHitTesting(usagePresented)
        }
        .onChange(of: router.tab) { _, tab in
            if tab != .home { router.modelUsageOpen = false }
        }
        .onChange(of: you) { _, open in
            if open { router.modelUsageOpen = false }
        }
        .animation(Motion.gentle, value: router.tab)
        .animation(Motion.gentle, value: you)
        .animation(Motion.gentle, value: router.allBotsShown)
        .animation(Motion.snappy, value: collapsed)
    }

    /// The usage panel grows from the usage card at the top of the chat list.
    private var usagePresented: Bool {
        router.modelUsageOpen && home && !you && router.modelUsageCardFrame != nil
    }
}

/// The hairline between two columns: from the window's top edge to its bottom edge.
struct ColumnDivider: View {
    var body: some View {
        Palette.line
            .frame(width: 1)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension View {
    /// What a page scrolls, as a readable column in the middle of a wide page. Its header keeps the page's corners. A phone
    /// is narrower than the column, so nothing changes there.
    @ViewBuilder
    func kPageColumn(_ on: Bool = true) -> some View {
        if on { frame(maxWidth: RegularMetrics.readable).frame(maxWidth: .infinity) } else { self }
    }

    /// In the wide layout, a page of reading (a chat, a note, a settings page) keeps a readable column in the
    /// middle of its detail column instead of stretching. The same ground runs behind the margins.
    @ViewBuilder
    func kReadable(_ on: Bool, width: CGFloat = RegularMetrics.readable) -> some View {
        if on {
            frame(maxWidth: width)
                .frame(maxWidth: .infinity)
                .background {
                    // The margins carry the same soft header wash as the page between them, so the top of
                    // the column reads as one band.
                    Ground().overlay(alignment: .top) {
                        Color.clear.frame(height: 64).background { HeaderFade() }
                    }
                }
        } else {
            self
        }
    }
}

/// Short toasts, at the bottom of the detail column. (Running work is a row in the sidebar, so it never
/// covers the page.)
private struct RegularToasts: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome

    var body: some View {
        VStack {
            if let notice = ActionNotices.shared.now { ActionNoticePill(notice: notice).id(notice.id) }
            if let toast = chrome.toast {
                ToastPill(text: toast).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // An open chat has its composer at the bottom: float above it.
        .padding(.bottom, (router.paths[router.tab] ?? []).isEmpty ? 18 : 104)
        .animation(Motion.snappy, value: chrome.toast)
    }
}

/// All bots in the detail column. It is pushed onto its own stack so the page's Back button closes it.
private struct RegularAllBots: View {
    private struct Root: Hashable {}

    @Environment(AppRouter.self) private var router
    @State private var path = NavigationPath([Root()])

    var body: some View {
        NavigationStack(path: $path) {
            Color.clear
                .kScreen()
                .navigationDestination(for: Root.self) { _ in AllBotsScreen() }
                .botsDestinations()
        }
        .tint(Palette.gold)
        .onChange(of: path.isEmpty) {
            if path.isEmpty { router.allBotsShown = false }
        }
    }
}

// MARK: - Sidebar

/// The sidebar's brand row keeps clear of the window controls: it moves over beside them when the sidebar is open,
/// and drops below them in the icon rail, which is too narrow to move over.
private struct BrandClearance: ViewModifier {
    let collapsed: Bool

    func body(content: Content) -> some View {
        if collapsed {
            content.kClearBelowWindowControls()
        } else {
            content.kClearOfWindowControls()
        }
    }
}

private struct SidebarView: View {
    let collapsed: Bool
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome

    private var store: ChatStore { ChatStore.shared }
    private var tabs: TabsStore { TabsStore.shared }
    private var you: Bool { router.sheet == .you }
    private var bots: [Bot] {
        HomeFaces.pinned(store: store, bots: BotsStore.shared, withAllBots: false).compactMap {
            if case .bot(let bot) = $0 { bot } else { nil }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            brand
            actionButton
                .padding(.top, 14)
                .padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 2) {
                    search
                        .padding(.bottom, collapsed ? 0 : 8)
                    ForEach(AppTab.allCases) { tab in
                        row(symbol: tab.symbol, title: tab.title, selected: isSelected(tab)) {
                            router.select(tab)
                        }
                    }

                    sectionLabel("Bots")
                    ForEach(bots) { bot in
                        row(icon: AnyView(BotFace(bot: bot, size: 26)), title: bot.name,
                            selected: !you && router.openBotID == bot.id && !router.allBotsShown,
                            dot: BotsStore.shared.needsCount(bot.id) > 0) {
                            router.push(.bot(bot.id), on: .home)
                        }
                    }
                    row(symbol: "square.grid.2x2", title: "All bots", selected: !you && router.tab == .home && router.allBotsShown) {
                        router.select(.home)
                        router.allBotsShown = true
                    }

                    if YouAccessLive.isPaired {
                        if !tabs.labels.isEmpty { sectionLabel("Your tabs") }
                        ForEach(tabs.labels) { tab in
                            row(icon: AnyView(PhoneTabIcon(tab: tab, size: 20)), title: tab.name, selected: isOpenPage(tab.slug)) {
                                router.push(.page(tab.slug), on: .home)
                            }
                            .disabled(tabs.offline)
                            .opacity(tabs.offline ? 0.45 : 1)
                        }
                    } else if !SampleData.addedTabs.isEmpty {
                        sectionLabel("Your tabs")
                        ForEach(SampleData.addedTabs) { tab in
                            row(symbol: tab.symbol, title: tab.title, selected: isOpenPage(tab.id)) {
                                router.push(.page(tab.id), on: .home)
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)

            footer
        }
        .padding(.horizontal, collapsed ? 12 : 10)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .kGlass(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    /// The area row is lit unless You, a bot, All bots or one of your tabs is what the window shows.
    private func isSelected(_ tab: AppTab) -> Bool {
        guard !you, router.tab == tab else { return false }
        guard tab == .home else { return true }
        if router.allBotsShown { return false }
        guard let first = router.paths[.home]?.first else { return true }
        switch first {
        case .bot, .page: return false
        default: return true
        }
    }

    private func isOpenPage(_ slug: String) -> Bool {
        !you && router.tab == .home && !router.allBotsShown && router.paths[.home]?.first == .page(slug)
    }

    // MARK: Pieces

    private var brand: some View {
        HStack(spacing: 10) {
            Mascot(size: 32)
            if !collapsed {
                Text("Kairos").font(KFont.display(26)).foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
        .frame(height: 40)
        .modifier(BrandClearance(collapsed: collapsed))
        .padding(.horizontal, collapsed ? 0 : 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kairos")
    }

    private var actionButton: some View {
        Button {
            Haptics.tap()
            router.performAction(chrome)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: router.actionSymbol)
                    .font(.system(size: 16, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                if !collapsed {
                    Text(router.actionLabel)
                        .font(KFont.ui(15, .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(Palette.onGold)
            .padding(.horizontal, collapsed ? 0 : 14)
            .frame(maxWidth: .infinity)
            .frame(height: RegularMetrics.row)
            .background(
                LinearGradient(colors: [Palette.goldHi, Palette.goldDeep], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.96))
        .accessibilityLabel(router.actionLabel)
    }

    /// Search looks like a field when there is room for one, and is a plain icon in the rail.
    @ViewBuilder private var search: some View {
        if collapsed {
            row(symbol: "magnifyingglass", title: "Search", selected: false) { router.sheet = .search }
        } else {
            Button {
                Haptics.select()
                router.sheet = .search
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                    Text("Search").font(KFont.ui(15.5))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Palette.inkFaint)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(Palette.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: RegularMetrics.rowRadius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: RegularMetrics.rowRadius, style: .continuous))
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .accessibilityLabel("Search")
        }
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let work = chrome.liveWork { workRow(work) }
            Palette.line.frame(height: 1)
            if collapsed {
                VStack(spacing: 2) {
                    youRow
                    toggle
                }
            } else {
                HStack(spacing: 4) {
                    youRow
                    toggle
                }
            }
        }
        .padding(.top, 8)
        .animation(Motion.snappy, value: chrome.liveWork)
    }

    private var youRow: some View {
        row(icon: AnyView(Text(initial)
            .font(KFont.ui(12, .semibold))
            .foregroundStyle(Palette.ink)
            .frame(width: 26, height: 26)
            .background(Palette.surface2, in: Circle())
            .overlay(Circle().strokeBorder(Palette.gold, lineWidth: 1.5))),
            title: "You", selected: you) { router.sheet = .you }
    }

    private var toggle: some View {
        Button {
            Haptics.select()
            router.sidebarCollapsed = !collapsed
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Palette.inkDim)
                .frame(width: RegularMetrics.row, height: RegularMetrics.row)
                .contentShape(RoundedRectangle(cornerRadius: RegularMetrics.rowRadius, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .accessibilityLabel(collapsed ? "Show the sidebar" : "Hide the sidebar")
        .accessibilityIdentifier("kairos-sidebar-toggle")
    }

    /// What is running now. It lives here, not over the page, so it never covers a card or a composer.
    private func workRow(_ work: LiveWork) -> some View {
        Button {
            Haptics.tap()
            router.open(work, chrome: chrome)
        } label: {
            if collapsed {
                LiveWorkMark(work: work, size: 28)
                    .frame(width: RegularMetrics.row, height: RegularMetrics.row)
                    .overlay(alignment: .topTrailing) {
                        PulsingDot(color: Palette.working, size: 7).padding(6)
                    }
                    .contentShape(Rectangle())
            } else {
                HStack(spacing: 10) {
                    LiveWorkMark(work: work, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(work.text)
                            .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if work.others > 0 {
                            Text(work.others == 1 ? "and 1 more running" : "and \(work.others) more running")
                                .font(KFont.ui(12, relativeTo: .caption))
                                .foregroundStyle(Palette.inkFaint)
                        }
                    }
                    Spacer(minLength: 4)
                    PulsingDot(color: Palette.working, size: 7).padding(.trailing, 4)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kCard(radius: 16)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .accessibilityLabel(work.spoken)
    }

    private var initial: String {
        let name = Connection.shared.desktop?.username ?? ""
        return store.isSample || name.isEmpty ? "Y" : String(name.prefix(1)).uppercased()
    }

    /// Every section costs the same: 22 points above its label, 6 below. In the rail it is a short line.
    @ViewBuilder
    private func sectionLabel(_ text: String) -> some View {
        if collapsed {
            Palette.line.frame(width: 28, height: 1).padding(.vertical, 9)
        } else {
            SectionLabel(text: text)
                .padding(.horizontal, 12)
                .padding(.top, 20)
                .padding(.bottom, 4)
        }
    }

    // MARK: Rows

    private func row(symbol: String, title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        row(icon: AnyView(Image(systemName: symbol)
            .symbolVariant(selected ? .fill : .none)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(selected ? Palette.goldText : Palette.inkDim)),
            title: title, selected: selected, action: action)
    }

    private func row(icon: AnyView, title: String, selected: Bool, dot: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            HStack(spacing: 12) {
                icon.frame(width: 26, height: 26)
                if !collapsed {
                    Text(title)
                        .font(KFont.ui(15.5, selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Palette.ink : Palette.inkDim)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if dot {
                        Circle().fill(Palette.gold).frame(width: 8, height: 8)
                            .padding(.trailing, 4)
                            .accessibilityLabel("Needs you")
                    }
                }
            }
            .padding(.horizontal, collapsed ? 0 : 10)
            .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
            .frame(height: RegularMetrics.row)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: RegularMetrics.rowRadius, style: .continuous).fill(Palette.ink.opacity(0.12))
                }
            }
            .overlay(alignment: .topTrailing) {
                if collapsed && dot {
                    Circle().fill(Palette.gold).frame(width: 8, height: 8).padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: RegularMetrics.rowRadius, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - The chat list column

/// One chat in the list column: the title and time, a full line of preview, then the project and the
/// working dot on a line of their own. The open chat is lit, the way the sidebar lights its row.
struct RegularChatRow: View {
    let conversation: Conversation
    var tag: String? = nil
    var selected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let bot = ChatRowBot.of(conversation) {
                    // A chat a bot answers keeps the bot's face here too, as on the phone.
                    BotFace(bot: bot, size: 18)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(bot.name)
                } else if let model = conversation.model, let logo = model.logo {
                    ModelLogoView(key: logo, size: 13)
                        .foregroundStyle(ModelLogo.tint(logo))
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                        .saysModel(model)
                }
                if conversation.starred {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.goldText)
                        .accessibilityLabel("Starred")
                }
                Text(conversation.title)
                    .font(KFont.ui(15.5, conversation.unread || selected ? .semibold : .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                ChatRowTime(conversation: conversation)
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(conversation.unread ? Palette.goldText : Palette.inkFaint)
                if conversation.unread {
                    Circle().fill(Palette.gold).frame(width: 8, height: 8)
                        .accessibilityLabel("Waiting for you")
                }
            }
            if !conversation.preview.isEmpty {
                ChatRowLine(conversation: conversation)
                    .font(KFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(conversation.unread ? Palette.ink.opacity(0.9) : Palette.inkFaint)
                    .lineLimit(1)
            }
            if conversation.working || tag != nil {
                HStack(spacing: 7) {
                    if conversation.working {
                        PulsingDot(color: Palette.working, size: 6).frame(width: 10)
                    }
                    if let tag {
                        Text(tag)
                            .font(KFont.ui(12, .medium, relativeTo: .caption))
                            .foregroundStyle(Palette.inkDim)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .background(Palette.ink.opacity(0.08), in: Capsule())
                    }
                }
                .padding(.top, 3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(0.12))
            }
        }
        .overlay(alignment: .bottom) {
            if !selected { Palette.line.frame(height: 1).padding(.horizontal, 12) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// The chat projects in the list column: compact rows with a count, then New project.
struct RegularProjects: View {
    let projects: [ChatProject]
    let selectedID: String?
    let open: (ChatProject) -> Void

    @State private var creating = false
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionLabel(text: "Projects")
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            ForEach(projects) { project in
                let count = store.chats(inProject: project.id).count
                Button {
                    Haptics.tap()
                    open(project)
                } label: {
                    line(symbol: "folder", title: project.name, value: "\(count)", selected: project.id == selectedID)
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .accessibilityLabel("\(project.name), \(count == 1 ? "1 chat" : "\(count) chats")")
            }
            Button {
                Haptics.tap()
                creating = true
            } label: {
                line(symbol: "plus", title: "New project", value: nil, selected: false, faint: true)
            }
            .buttonStyle(PressStyle(scale: 0.98))
        }
        .sheet(isPresented: $creating) {
            NewProjectSheet { open($0) }
        }
    }

    private func line(symbol: String, title: String, value: String?, selected: Bool, faint: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(faint ? Palette.inkDim : Palette.goldText)
                .frame(width: 24)
            Text(title)
                .font(KFont.ui(15.5, selected ? .semibold : .regular))
                .foregroundStyle(faint ? Palette.inkDim : Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let value {
                Text(value).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: RegularMetrics.rowRadius, style: .continuous).fill(Palette.ink.opacity(0.12))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: RegularMetrics.rowRadius, style: .continuous))
    }
}

// MARK: - Home on a wide window

/// What the detail column shows on Home when no chat is open: four glance tiles, then the bots and projects.
/// (The chats themselves are the list column beside it, so they are not repeated here.)
struct HomeOverview: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome

    private var store: ChatStore { ChatStore.shared }
    private let cards = [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)]

    private var needs: Int { BotsStore.shared.needsTotal ?? store.glance.needsYou }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                tileRows
                LazyVGrid(columns: cards, spacing: 12) {
                    botsCard.arrives(4)
                    if store.homeLoaded && !store.projects.isEmpty { projectsCard.arrives(5) }
                }
            }
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            TabHeader(title: "Home") { EmptyView() }
        }
        .kScreen()
    }

    // MARK: Tiles

    private var tileViews: [AnyView] {
        var views: [AnyView] = [AnyView(needsTile), AnyView(runningTile)]
        if !store.glance.usage.isEmpty { views.append(AnyView(usageTile)) }
        if let event = store.glance.nextEvent { views.append(AnyView(eventTile(event))) }
        return views
    }

    /// One row when all the tiles fit, otherwise rows of two. Tiles in a row share one height.
    private var tileRows: some View {
        let views = tileViews
        return ViewThatFits(in: .horizontal) {
            tileRow(views, from: 0, count: views.count)
            VStack(spacing: 12) {
                ForEach(Array(stride(from: 0, to: views.count, by: 2)), id: \.self) { start in
                    tileRow(views, from: start, count: min(2, views.count - start))
                }
            }
        }
    }

    private func tileRow(_ views: [AnyView], from start: Int, count: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(start..<(start + count), id: \.self) { index in
                views[index].frame(minWidth: 150).arrives(index)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tile<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: title)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 124, maxHeight: .infinity, alignment: .topLeading)
        .kCard()
    }

    private func figure(_ value: Int, gold: Bool, detail: String, working: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)")
                .font(KFont.display(40))
                .foregroundStyle(gold ? Palette.goldText : Palette.ink)
                .contentTransition(.numericText())
            HStack(spacing: 7) {
                if working { PulsingDot(color: Palette.working, size: 7).frame(width: 10) }
                Text(detail)
                    .font(KFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkDim)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var needsTile: some View {
        tile("Needs you") {
            figure(needs, gold: needs > 0, detail: needs == 0 ? "Nothing is waiting." : "waiting for you")
        }
    }

    private var runningTile: some View {
        let running = store.glance.running
        return tile("Running") {
            figure(running, gold: false, detail: running == 0 ? "No work is running." : "running now", working: running > 0)
        }
    }

    private var usageCard: some View {
        tile("Model usage") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(store.glance.usage) { item in
                    HStack(spacing: 8) {
                        UsageRing(percent: item.percent)
                        // The phone's rule: the model's logo, and the account's name only when the model
                        // has several accounts. A model with no logo shows its name.
                        if let mark = item.modelMark {
                            Image(mark)
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 16, height: 16)
                                .foregroundStyle(Palette.ink)
                                .accessibilityHidden(true)
                            if let account = item.shownAccount {
                                Text(account).font(KFont.ui(15)).foregroundStyle(Palette.ink).fixedSize()
                            }
                        } else {
                            Text(item.label).font(KFont.ui(15)).foregroundStyle(Palette.ink).fixedSize()
                        }
                        Spacer(minLength: 6)
                        Text("\(item.percent)%").font(KFont.ui(15)).foregroundStyle(Palette.inkFaint).fixedSize()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.label) \(item.percent) percent used")
                }
            }
            .padding(.top, 2)
        }
    }

    /// The usage tile opens the same usage panel as the card at the top of the chat list.
    private var usageTile: some View {
        Button {
            Haptics.thud()
            router.modelUsageOpen = true
        } label: {
            usageCard.contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityHint("Opens usage details")
    }

    private func eventTile(_ event: String) -> some View {
        Button { router.open(.calendar) } label: {
            tile("Next up") {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "calendar").font(.system(size: 20, weight: .medium)).foregroundStyle(Palette.goldText)
                    Text(event)
                        .font(KFont.ui(16, .medium))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityHint("Opens Calendar")
    }

    // MARK: Cards

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(text: title)
            content()
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .kCard()
    }

    private var bots: [Bot] {
        HomeFaces.pinned(store: store, bots: BotsStore.shared, withAllBots: false).compactMap {
            if case .bot(let bot) = $0 { bot } else { nil }
        }
    }

    private var botsCard: some View {
        card("Bots") {
            VStack(spacing: 0) {
                let faces = bots
                ForEach(Array(faces.enumerated()), id: \.element.id) { index, bot in
                    Button {
                        Haptics.tap()
                        router.push(.bot(bot.id), on: .home)
                    } label: {
                        HStack(spacing: 12) {
                            BotFace(bot: bot, size: 40, showStatus: true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(bot.name).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                                if !bot.role.isEmpty {
                                    Text(bot.role).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 6)
                            let count = BotsStore.shared.needsCount(bot.id)
                            if count > 0 { CountBadge(count: count) }
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.inkFaint)
                        }
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) {
                            if index > 0 { Palette.line.frame(height: 1).padding(.leading, 52) }
                        }
                    }
                    .buttonStyle(PressStyle(scale: 0.985))
                }
                Button {
                    Haptics.tap()
                    router.select(.home)
                    router.allBotsShown = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Palette.goldText)
                            .frame(width: 40)
                        Text("All bots").font(KFont.ui(15.5)).foregroundStyle(Palette.ink)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.inkFaint)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                    .overlay(alignment: .top) { Palette.line.frame(height: 1).padding(.leading, 52) }
                }
                .buttonStyle(PressStyle(scale: 0.985))
            }
        }
    }

    private var projectsCard: some View {
        card("Projects") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(store.projects.prefix(5).enumerated()), id: \.element.id) { index, project in
                    let count = store.chats(inProject: project.id).count
                    Button {
                        router.push(.project(project.id), on: .home)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Palette.goldText)
                                .frame(width: 40)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(project.name).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                                Text(count == 1 ? "1 chat" : "\(count) chats")
                                    .font(KFont.ui(13.5, relativeTo: .footnote))
                                    .foregroundStyle(Palette.inkFaint)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.inkFaint)
                        }
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) {
                            if index > 0 { Palette.line.frame(height: 1).padding(.leading, 52) }
                        }
                    }
                    .buttonStyle(PressStyle(scale: 0.985))
                }
            }
        }
    }
}

// MARK: - You on a wide window

extension EnvironmentValues {
    /// Set in the wide layout's settings list: a row opens its page in the detail column instead of pushing.
    @Entry var youOpen: ((YouRoute) -> Void)? = nil
    /// The settings page showing in the detail column, so its row is lit.
    @Entry var youSelected: YouRoute? = nil
}

/// You in the wide layout: the settings list in the list column, the chosen page beside it.
/// It is a page of the shell, not a sheet. Every page is pushed onto the detail's stack, so each page's own
/// Back button works; the first page hides it (see `SettingsPage`).
struct RegularYou: View {
    @Environment(AppRouter.self) private var router
    @State private var path: [YouRoute] = [.account]
    private let store = YouStore.shared

    var body: some View {
        HStack(spacing: 0) {
            NavigationStack {
                YouHome()
                    .youDestinations()
            }
            .environment(\.youOpen, { route in open(route) })
            .environment(\.youSelected, path.first)
            .frame(width: RegularMetrics.list)

            ColumnDivider()

            NavigationStack(path: $path) {
                placeholder
                    .navigationDestination(for: YouRoute.self) { route in
                        YouScreens.view(for: route)
                            .environment(\.kPaneRoot, path.count == 1 && route == path.first)
                    }
            }
            .kReadable(true)
        }
        .onAppear(perform: takePending)
        .onChange(of: store.pendingRoute) { takePending() }
    }

    private func open(_ route: YouRoute) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { path = [route] }
    }

    private func takePending() {
        guard let route = store.pendingRoute else { return }
        store.pendingRoute = nil
        open(route)
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Mascot(size: 72)
            Text("Pick a setting on the left.")
                .font(KFont.ui(16))
                .foregroundStyle(Palette.inkDim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kScreen()
    }
}
