import SwiftUI

extension EnvironmentValues {
    /// true in the wide layout (an iPad or Mac window, not a phone or a narrow split): sidebar and columns.
    @Entry var kRegular: Bool = false
}

/// The wide layout: a floating glass sidebar, then (on Home) the chat list, then the open page.
/// It is the same app as the phone shell: the same stores, the same pages, the same Night and Light looks.
struct RegularShell: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @Environment(\.windowSize) private var windowSize

    private var collapsed: Bool { router.sidebarCollapsed ?? (windowSize.width < 1100) }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(collapsed: collapsed)
                .frame(width: collapsed ? 76 : 258)
                .padding(.leading, 10)
                .padding(.vertical, 10)

            // The chat list stays alive (and keeps its place) while another area is open.
            HomeView()
                .environment(\.kHostTab, .home)
                .frame(width: router.tab == .home ? 350 : 0)
                .clipped()
                .overlay(alignment: .trailing) { Palette.line.frame(width: 1) }
                .opacity(router.tab == .home ? 1 : 0)
                .allowsHitTesting(router.tab == .home)
                .accessibilityHidden(router.tab != .home)
                .padding(.leading, router.tab == .home ? 10 : 0)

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
                RegularFloating()
                    .zIndex(3)
            }
        }
        .animation(Motion.gentle, value: router.tab)
        .animation(Motion.snappy, value: collapsed)
    }
}

/// The live-work pill and short toasts, at the bottom of the detail column.
private struct RegularFloating: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome

    var body: some View {
        VStack {
            if let toast = chrome.toast {
                ToastPill(text: toast).transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let work = chrome.liveWork, (router.paths[router.tab] ?? []).isEmpty {
                LiveWorkPill(work: work).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // An open chat has its composer at the bottom: float above it.
        .padding(.bottom, (router.paths[router.tab] ?? []).isEmpty ? 18 : 104)
        .animation(Motion.snappy, value: chrome.toast)
        .animation(Motion.snappy, value: router.paths[router.tab]?.isEmpty)
    }
}

// MARK: - Sidebar

private struct SidebarView: View {
    let collapsed: Bool
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome

    private var store: ChatStore { ChatStore.shared }
    private var tabs: TabsStore { TabsStore.shared }
    private var bots: [Bot] {
        HomeFaces.pinned(store: store, bots: BotsStore.shared, withAllBots: false).compactMap {
            if case .bot(let bot) = $0 { bot } else { nil }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            top
            actionButton.padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row(symbol: "magnifyingglass", title: "Search", selected: false, hint: "⌘K") { router.sheet = .search }
                    ForEach(Array(AppTab.allCases.enumerated()), id: \.element) { index, tab in
                        row(symbol: tab.symbol, title: tab.title, selected: isSelected(tab), hint: "⌘\(index + 1)") {
                            router.select(tab)
                        }
                    }

                    sectionLabel("Bots")
                    ForEach(bots) { bot in
                        row(face: bot, title: bot.name, selected: router.openBotID == bot.id,
                            dot: BotsStore.shared.needsCount(bot.id) > 0) {
                            router.push(.bot(bot.id), on: .home)
                        }
                    }
                    row(symbol: "square.grid.2x2", title: "All bots", selected: false) {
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
            }
            .scrollIndicators(.hidden)

            footer
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .kGlass(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    /// The area row is lit unless a bot or one of your tabs is what the detail column shows.
    private func isSelected(_ tab: AppTab) -> Bool {
        guard router.tab == tab else { return false }
        guard tab == .home, let first = router.paths[.home]?.first else { return true }
        switch first {
        case .bot, .page: return false
        default: return true
        }
    }

    private func isOpenPage(_ slug: String) -> Bool {
        router.tab == .home && router.paths[.home]?.first == .page(slug)
    }

    // MARK: Pieces

    private var top: some View {
        HStack(spacing: 10) {
            Mascot(size: 34)
            if !collapsed {
                Text("Kairos").font(KFont.display(26)).foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
        .padding(.horizontal, collapsed ? 0 : 6)
        .padding(.bottom, 2)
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
                    .font(.system(size: 17, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                if !collapsed {
                    Text(router.actionLabel)
                        .font(KFont.ui(15, .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(Palette.onGold)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(
                LinearGradient(colors: [Palette.goldHi, Palette.goldDeep], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
        }
        .buttonStyle(PressStyle(scale: 0.96))
        .accessibilityLabel(router.actionLabel)
    }

    private var footer: some View {
        VStack(spacing: 2) {
            Palette.line.frame(height: 1).padding(.vertical, 6)
            row(icon: AnyView(Text(initial)
                .font(KFont.ui(12, .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 24, height: 24)
                .background(Palette.surface2, in: Circle())
                .overlay(Circle().strokeBorder(Palette.gold, lineWidth: 1.5))),
                title: "You", selected: false, hint: "⌘,") { router.sheet = .you }
            row(symbol: collapsed ? "sidebar.right" : "sidebar.left", title: collapsed ? "Expand" : "Collapse", selected: false) {
                router.sidebarCollapsed = !collapsed
            }
            .accessibilityIdentifier("kairos-sidebar-toggle")
        }
    }

    private var initial: String {
        let name = Connection.shared.desktop?.username ?? ""
        return store.isSample || name.isEmpty ? "Y" : String(name.prefix(1)).uppercased()
    }

    private func sectionLabel(_ text: String) -> some View {
        Group {
            if collapsed {
                Palette.line.frame(height: 1).padding(.vertical, 8).padding(.horizontal, 12)
            } else {
                SectionLabel(text: text).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
            }
        }
    }

    // MARK: Rows

    private func row(symbol: String, title: String, selected: Bool, hint: String? = nil, action: @escaping () -> Void) -> some View {
        row(icon: AnyView(Image(systemName: symbol)
            .symbolVariant(selected ? .fill : .none)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(selected ? Palette.goldText : Palette.inkDim)
            .frame(width: 24, height: 24)),
            title: title, selected: selected, hint: hint, action: action)
    }

    private func row(face bot: Bot, title: String, selected: Bool, dot: Bool, action: @escaping () -> Void) -> some View {
        row(icon: AnyView(BotFace(bot: bot, size: 26)), title: title, selected: selected, dot: dot, action: action)
    }

    private func row(icon: AnyView, title: String, selected: Bool, hint: String? = nil, dot: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            HStack(spacing: 11) {
                icon.frame(width: 28)
                if !collapsed {
                    Text(title)
                        .font(KFont.ui(15.5, selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Palette.ink : Palette.inkDim)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if dot { Circle().fill(Palette.gold).frame(width: 8, height: 8).accessibilityLabel("Needs you") }
                    if let hint {
                        Text(hint)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.inkFaint)
                    }
                }
            }
            .padding(.horizontal, collapsed ? 0 : 10)
            .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
            .frame(height: 44)
            .background {
                if selected { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(0.12)) }
            }
            .overlay(alignment: .topTrailing) {
                if collapsed && dot { Circle().fill(Palette.gold).frame(width: 8, height: 8).offset(x: -10, y: 8) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Home on a wide window

/// What the detail column shows on Home when no chat is open: cards in a grid.
struct HomeOverview: View {
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome

    private var store: ChatStore { ChatStore.shared }
    private let columns = [GridItem(.adaptive(minimum: 270), spacing: 14, alignment: .top)]

    private var needs: Int { BotsStore.shared.needsTotal ?? store.glance.needsYou }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 14) {
                needsCard.arrives(0)
                runningCard.arrives(1)
                if !store.glance.usage.isEmpty { usageCard.arrives(2) }
                if let event = store.glance.nextEvent { eventCard(event).arrives(3) }
                botsCard.arrives(4)
                if store.homeLoaded && !store.projects.isEmpty { projectsCard.arrives(5) }
                recentCard.arrives(6)
            }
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

    // MARK: Cards

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: title)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .kCard()
    }

    private var needsCard: some View {
        card("Needs you") {
            HStack(spacing: 10) {
                Text("\(needs)").font(KFont.display(44)).foregroundStyle(needs > 0 ? Palette.goldText : Palette.ink)
                Text(needs == 0 ? "Nothing is waiting for you." : HomeFaceWords.needYou(needs))
                    .font(KFont.ui(15, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
            }
        }
    }

    private var runningCard: some View {
        card("Running") {
            HStack(spacing: 10) {
                Text("\(store.glance.running)").font(KFont.display(44)).foregroundStyle(Palette.ink)
                if store.glance.running > 0 { PulsingDot(color: Palette.working, size: 8) }
                Text(store.glance.running == 0 ? "No work is running." : "running now")
                    .font(KFont.ui(15, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
            }
        }
    }

    private var usageCard: some View {
        card("Model usage") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(store.glance.usage) { item in
                    HStack(spacing: 10) {
                        UsageRing(percent: item.percent)
                        Text(item.provider).font(KFont.ui(15)).foregroundStyle(Palette.ink)
                        Spacer()
                        Text("\(item.percent)%").font(KFont.ui(15)).foregroundStyle(Palette.inkFaint)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(item.provider) \(item.percent) percent")
                }
            }
        }
    }

    private func eventCard(_ event: String) -> some View {
        Button { router.open(.calendar) } label: {
            card("Next up") {
                HStack(spacing: 10) {
                    Image(systemName: "calendar").font(.system(size: 18, weight: .medium)).foregroundStyle(Palette.goldText)
                    Text(event).font(KFont.ui(16.5, .medium)).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
                }
            }
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityHint("Opens Calendar")
    }

    private var botsCard: some View {
        card("Bots") {
            let faces = bots
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ForEach(faces) { bot in
                        Button {
                            Haptics.tap()
                            router.push(.bot(bot.id), on: .home)
                        } label: {
                            VStack(spacing: 6) {
                                BotFace(bot: bot, size: 58, showStatus: true)
                                    .overlay(alignment: .topTrailing) {
                                        let count = BotsStore.shared.needsCount(bot.id)
                                        if count > 0 { CountBadge(count: count).offset(x: 4, y: -2) }
                                    }
                                Text(bot.name).font(KFont.ui(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink).lineLimit(1)
                            }
                            .frame(width: 66)
                        }
                        .buttonStyle(PressStyle(scale: 0.92))
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var bots: [Bot] {
        HomeFaces.pinned(store: store, bots: BotsStore.shared, withAllBots: false).compactMap {
            if case .bot(let bot) = $0 { bot } else { nil }
        }
    }

    private var projectsCard: some View {
        card("Projects") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(store.projects.prefix(4)) { project in
                    Button {
                        router.push(.project(project.id), on: .home)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "folder").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.goldText)
                            Text(project.name).font(KFont.ui(15.5)).foregroundStyle(Palette.ink).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.inkFaint)
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.98))
                }
            }
        }
    }

    private var recentCard: some View {
        card("Recent chats") {
            VStack(spacing: 0) {
                ForEach(store.chats.prefix(4)) { conversation in
                    Button { router.open(conversation) } label: {
                        ConversationRow(conversation: conversation)
                    }
                    .buttonStyle(PressStyle(scale: 0.985))
                }
                if store.chats.isEmpty {
                    Text("Your next conversation starts here.")
                        .font(KFont.ui(15, relativeTo: .subheadline))
                        .foregroundStyle(Palette.inkDim)
                }
            }
        }
    }
}
