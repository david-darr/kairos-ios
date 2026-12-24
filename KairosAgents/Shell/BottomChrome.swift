import SwiftUI

/// The floating glass tab bar (bottom left), the gold action circle (bottom right),
/// and what floats above them: the live-work pill and short toasts.
/// Hold the bar and it grows into the Jump to panel.
struct BottomChrome: View {
    var previewPin: PhoneTabLabel? = nil
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome
    @Namespace private var ns

    private var expanded: Bool { chrome.jumpOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice = ActionNotices.shared.now, !expanded, !router.barHidden {
                ActionNoticePill(notice: notice).id(notice.id)
            }
            if let toast = chrome.toast {
                ToastPill(text: toast)
                    .frame(maxWidth: .infinity)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let work = chrome.liveWork, !expanded, !chrome.collapsed, ActionNotices.shared.now == nil {
                LiveWorkPill(work: work)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            GlassEffectContainer(spacing: 16) {
                HStack(alignment: .bottom, spacing: 12) {
                    bar
                    if !expanded {
                        Spacer(minLength: 0)
                        actionCircle
                            .transition(.scale(scale: 0.5).combined(with: .opacity))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .animation(Motion.bouncy, value: expanded)
        .animation(Motion.snappy, value: chrome.collapsed)
        .animation(Motion.snappy, value: chrome.toast)
        .animation(Motion.snappy, value: router.pinned)
        .animation(Motion.snappy, value: router.pinnedTab)
        .animation(Motion.snappy, value: router.tab)
    }

    // MARK: The bar

    private var bar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if expanded {
                JumpChromePanel()
                    .transition(.opacity.combined(with: .scale(scale: Motion.chromePanelScale, anchor: .bottomLeading)))
            }
            HStack(spacing: 2) {
                ForEach(AppTab.allCases) { tab in
                    if !chrome.collapsed || tab == router.tab { tabIcon(tab) }
                }
                if !chrome.collapsed {
                    ForEach(router.pinned) { area in pinnedIcon(area) }
                    if let tab = previewPin ?? router.pinnedTab { pinnedTabIcon(tab) }
                }
            }
        }
        .padding(6)
        .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
        .kGlass(RoundedRectangle(cornerRadius: expanded ? Radius.chromePanel : 28, style: .continuous), interactive: !expanded)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.38).onEnded { _ in
                guard !expanded else { return }
                Haptics.thud()
                chrome.openJump()
            }
        )
        .dropDestination(for: String.self) { items, _ in
            if let tab = TabsStore.shared.labels.first(where: { items.contains("kairos-tab:" + $0.slug) }) {
                router.pin(tab)
            } else if let area = items.compactMap(JumpArea.init(rawValue:)).first {
                router.pin(area)
            } else {
                return false
            }
            Haptics.success()
            chrome.closeJump()
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Main")
        .accessibilityAction(named: "Show every area") {
            if !expanded { chrome.openJump() }
        }
        .accessibilityAction(.escape) { chrome.closeJump() }
    }

    private func tabIcon(_ tab: AppTab) -> some View {
        let selected = router.tab == tab
        return Image(systemName: tab.symbol)
            .symbolVariant(selected ? .fill : .none)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(selected ? Palette.ink : Palette.inkDim)
            .frame(width: 52, height: 44)
            .background {
                if selected && !chrome.collapsed {
                    Capsule().fill(Palette.ink.opacity(0.15)).matchedGeometryEffect(id: "selected", in: ns)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                Haptics.select()
                if chrome.collapsed {
                    chrome.collapsed = false
                } else {
                    router.select(tab)
                    chrome.closeJump()
                }
            }
            .accessibilityLabel(tab.title)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func pinnedIcon(_ area: JumpArea) -> some View {
        Image(systemName: area.symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(Palette.goldText)
            .frame(width: 48, height: 44)
            .contentShape(Rectangle())
            .onTapGesture {
                Haptics.select()
                chrome.closeJump()
                router.open(area)
            }
            .contextMenu {
                Button("Remove from the bar", systemImage: "minus.circle") { router.unpin(area) }
            }
            .transition(.scale(scale: 0.4).combined(with: .opacity))
            .accessibilityLabel(area.title)
            .accessibilityAddTraits(.isButton)
    }

    private func pinnedTabIcon(_ tab: PhoneTabLabel) -> some View {
        Button {
            Haptics.select()
            chrome.closeJump()
            router.push(.page(tab.slug))
        } label: {
            PhoneTabIcon(tab: tab, size: 20)
                .frame(width: 48, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(TabsStore.shared.offline)
        .opacity(TabsStore.shared.offline ? 0.45 : 1)
        .contextMenu {
            Button("Remove from the bar", systemImage: "minus.circle") { router.unpinCustomTab() }
        }
        .transition(.scale(scale: 0.4).combined(with: .opacity))
        .accessibilityLabel(tab.name)
    }

    // MARK: The gold circle

    private var actionCircle: some View {
        Button {
            Haptics.tap()
            switch router.tab {
            case .home: router.push(.newChat, on: .home)
            case .make: chrome.say("Describe it in the box above")
            case .library, .desktop: chrome.addTick += 1
            }
        } label: {
            Image(systemName: router.actionSymbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Palette.onGold)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 56, height: 56)
                .background(
                    LinearGradient(colors: [Palette.goldHi, Palette.goldDeep], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Circle()
                )
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .glassEffect(Glass.regular.tint(Palette.gold.opacity(0.5)).interactive(), in: Circle())
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
        .accessibilityLabel(router.actionLabel)
    }
}

struct BottomChromePanel<Content: View>: View {
    let title: String
    let close: () -> Void
    var swipeToClose = false
    @ViewBuilder var content: Content
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title)
                    .font(KFont.ui(20, .semibold, relativeTo: .title3))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Palette.inkDim)
                        .frame(width: 32, height: 32)
                        .background(Palette.ink.opacity(0.1), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Close")
            }
            .contentShape(Rectangle())
            .simultaneousGesture(PanelDismissSwipe(close: close), including: swipeToClose ? .all : .subviews)
            content
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .task { titleFocused = true }
    }
}

struct PanelDismissSwipe: Gesture {
    let close: () -> Void

    var body: some Gesture {
        DragGesture(minimumDistance: 12).onEnded { value in
            let distance = abs(value.translation.height)
            if distance > 48 && distance > abs(value.translation.width) { close() }
        }
    }
}

struct JumpChromePanel: View {
    var previewTabs: [PhoneTabLabel]? = nil
    @Environment(ChromeState.self) private var chrome

    var body: some View {
        BottomChromePanel(title: "Jump to", close: chrome.closeJump) {
            JumpPanel(previewTabs: previewTabs)
        }
    }
}

/// Every area in one grid. Tap to go there; drag one onto the bar to keep it there.
struct JumpPanel: View {
    var previewTabs: [PhoneTabLabel]? = nil
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
    private let tabs = TabsStore.shared
    private var labels: [PhoneTabLabel] { previewTabs ?? tabs.labels }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if YouAccessLive.isPaired || previewTabs != nil {
                if !labels.isEmpty || tabs.waiting || tabs.offline {
                    SectionLabel(text: "Your tabs")
                    if tabs.offline || tabs.waiting {
                        Text(tabs.offline ? TabPageState.offline.line : "Reading your tabs from your desktop.")
                            .font(KFont.ui(13, relativeTo: .footnote))
                            .foregroundStyle(Palette.inkFaint)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(labels) { tab in liveTab(tab) }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            } else if !SampleData.addedTabs.isEmpty {
                SectionLabel(text: "Added tabs")
                ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(SampleData.addedTabs) { tab in
                        Button {
                            chrome.closeJump()
                            router.push(.page(tab.id))
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: tab.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.goldText)
                                Text(tab.title).font(KFont.ui(14, .medium, relativeTo: .footnote)).foregroundStyle(Palette.ink).lineLimit(1).fixedSize()
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(Palette.ink.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                }
                .scrollIndicators(.hidden)
            }

            SectionLabel(text: "Everything")
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(JumpArea.allCases.enumerated()), id: \.element) { index, area in
                    Button {
                        Haptics.select()
                        chrome.closeJump()
                        router.open(area)
                    } label: {
                        VStack(spacing: 7) {
                            Image(systemName: area.symbol)
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(Palette.ink)
                                .frame(width: 52, height: 52)
                                .background(Palette.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                            Text(area.title)
                                .font(KFont.ui(12.5, relativeTo: .caption))
                                .foregroundStyle(Palette.inkDim)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.92))
                    .draggable(area.rawValue)
                    .contextMenu {
                        Button("Keep on the bar", systemImage: "pin") {
                            router.pin(area)
                            chrome.closeJump()
                        }
                    }
                    .arrives(index)
                }
            }

            Text("Drag one onto the bar to keep it there.")
                .font(KFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Palette.inkFaint)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func liveTab(_ tab: PhoneTabLabel) -> some View {
        Button {
            chrome.closeJump()
            router.push(.page(tab.slug))
        } label: {
            HStack(spacing: 7) {
                PhoneTabIcon(tab: tab, size: 16)
                Text(tab.name)
                    .font(KFont.ui(14, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Palette.ink.opacity(0.08), in: Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(tabs.offline)
        .opacity(tabs.offline ? 0.45 : 1)
        .draggable("kairos-tab:" + tab.slug)
        .contextMenu {
            Button("Keep on the bar", systemImage: "pin") {
                router.pin(tab)
                chrome.closeJump()
            }
        }
    }
}

/// What is running right now. Tap it to go to that work.
struct LiveWorkPill: View {
    let work: LiveWork
    @Environment(AppRouter.self) private var router
    @Environment(ChromeState.self) private var chrome

    var body: some View {
        Button {
            Haptics.tap()
            router.open(work, chrome: chrome)
        } label: {
            HStack(spacing: 9) {
                LiveWorkMark(work: work, size: 34)
                Text(work.text).font(KFont.ui(14, .medium, relativeTo: .footnote)).foregroundStyle(Palette.ink).lineLimit(1)
                if work.others > 0 {
                    Text("+\(work.others)").font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
                PulsingDot(color: Palette.working)
                    .padding(.leading, 2)
            }
            .padding(.leading, 5)
            .padding(.trailing, 14)
            .frame(height: 40)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .kGlass(Capsule(), interactive: true)
        .accessibilityLabel(work.spoken)
        .accessibilityIdentifier("live-work")
    }
}

/// Who is at work: a bot's face, or the logo of the model answering in a chat.
struct LiveWorkMark: View {
    let work: LiveWork
    let size: CGFloat

    var body: some View {
        if let botID = work.botID {
            BotFace(bot: ChatStore.shared.bot(botID), size: size)
        } else {
            ChatRowMark(model: work.model, size: size - 4).frame(width: size, height: size)
        }
    }
}

extension LiveWork {
    /// What VoiceOver reads on the pill.
    var spoken: String {
        let more = others > 0 ? ", and \(others) more running" : ""
        return "\(text)\(more). Open"
    }
}

extension AppRouter {
    /// Open what the pill names: that chat, that conversation of that bot, or the room the bot is working in.
    func open(_ work: LiveWork, chrome: ChromeState?) {
        guard let id = work.chatID else { return show(.bot(work.botID ?? "kip")) }
        open(chat: id, place: work.place, chrome: chrome)
    }

    /// Open a conversation where it belongs.
    func open(chat id: String, place known: ChatPlace, chrome: ChromeState?) {
        let store = ChatStore.shared
        Task {
            switch await store.place(of: id, known: known) {
            case .chat: show(.chat(id))
            case .bot(let botID):
                store.botChat(botID).show(thread: id)
                show(.bot(botID))
            case .room(let room, bot: _): self.room = room
            case .gone: chrome?.say("That chat was deleted.")
            }
        }
    }

    /// Go to this page on Home, without a second copy of it when it is already the one open there.
    private func show(_ route: Route) {
        guard paths[.home]?.last == route else { return push(route, on: .home) }
        allBotsShown = false
        select(.home)
    }
}

struct ToastPill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(KFont.ui(14, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .kGlass(Capsule(), tint: Palette.glassTintStrong)
            .accessibilityAddTraits(.isStaticText)
    }
}
