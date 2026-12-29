import SwiftUI

/// The signed-in app: four tabs under one floating glass bar.
struct ShellView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var router = AppRouter()
    @State private var chrome = ChromeState()

    private var modelUsagePresented: Bool {
        router.modelUsageOpen && router.tab == .home && !router.barHidden && router.modelUsageCardFrame != nil
    }

    var body: some View {
        @Bindable var router = router
        let regular = sizeClass == .regular
        Group {
            if regular {
                RegularShell()
                    .environment(\.kRegular, true)
            } else {
                phoneShell
            }
        }
        .onChange(of: regular, initial: true) { router.regular = regular }
        .focusedSceneValue(\.shell, ShellActions(router: router, chrome: chrome))
        // Wide layout: You is a page of the shell (list and detail), not a sheet.
        .sheet(item: Binding(
            get: { regular && router.sheet == .you ? nil : router.sheet },
            set: { router.sheet = $0 }
        )) { sheet in
            Group {
                switch sheet {
                case .search: SearchView()
                case .you: YouView()
                }
            }
            .environment(router)
            .environment(chrome)
            .environment(app)
        }
        .fullScreenCover(item: Binding(get: { router.room.map(OpenRoom.init) }, set: { router.room = $0?.id })) { room in
            NavigationStack { RoomScreen(roomID: room.id).callPillOnCover().botsDestinations() }
                .tint(Palette.gold)
                .environment(router)
                .environment(chrome)
        }
        .nativeLinks()
        .pairedAsk()
        .environment(router)
        .environment(chrome)
        .onAppear { DebugScreens.open(app.debugScreen, router: router, chrome: chrome) }
        #if DEBUG
        // "-kDesk http://127.0.0.1:8601": pair with the tests' stand-in desktop (Tools/desk) and open Kip as a person would.
        .task {
            guard let desk = UserDefaults.standard.string(forKey: "kDesk") else { return }
            do { try await Connection.shared.pair(address: desk, code: "123456") } catch { return print("kDesk", error) }
            for _ in 0..<60 {
                if let kip = ChatStore.shared.bots.first(where: \.isKip), !Connection.shared.usesSampleData { return router.push(.bot(kip.id), on: .home) }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        .overlay(alignment: .top) { if SpeedBench.on { SpeedBenchCard() } }
        // "-kMemory YES": the app's memory now and at its highest, for the tap checks.
        .overlay(alignment: .top) { if FootprintBadge.asked { FootprintBadge().allowsHitTesting(false) } }
        #endif
    }

    /// Compact width (every iPhone, a narrow iPad window): the floating bar, exactly as it has always been.
    private var phoneShell: some View {
        ZStack(alignment: .bottom) {
            ForEach(AppTab.allCases) { tab in
                if router.visited.contains(tab) {
                    TabRoot(tab: tab)
                        .opacity(router.tab == tab ? 1 : 0)
                        .scaleEffect(router.tab == tab ? 1 : 0.985)
                        .allowsHitTesting(router.tab == tab && !chrome.jumpOpen && !modelUsagePresented)
                        .accessibilityHidden(router.tab != tab || chrome.jumpOpen || modelUsagePresented)
                        .zIndex(router.tab == tab ? 1 : 0)
                }
            }

            if chrome.jumpOpen {
                Rectangle()
                    .fill(Color.black.opacity(0.45))
                    .ignoresSafeArea()
                    .onTapGesture { chrome.closeJump() }
                    .transition(.opacity)
                    .zIndex(2)
                    .accessibilityLabel("Close")
                    .accessibilityAddTraits(.isButton)
            }

            BottomChrome()
                .offset(y: router.barHidden ? 170 : 0)
                .opacity(router.barHidden ? 0 : 1)
                .allowsHitTesting(!router.barHidden && !modelUsagePresented)
                .accessibilityHidden(modelUsagePresented || router.barHidden)
                .zIndex(3)
        }
        .overlay {
            ModelUsageOverlay(isOpen: modelUsagePresented, cardFrame: router.modelUsageCardFrame) {
                router.modelUsageOpen = false
            }
            .allowsHitTesting(modelUsagePresented)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .animation(Motion.gentle, value: router.tab)
        .animation(Motion.snappy, value: router.barHidden)
        .animation(Motion.gentle, value: chrome.jumpOpen)
        .onChange(of: router.tab) { _, tab in
            if tab != .home { router.modelUsageOpen = false }
        }
        .onChange(of: router.barHidden) { _, hidden in
            if hidden {
                chrome.closeJump()
                router.modelUsageOpen = false
            }
        }
    }
}

private struct OpenRoom: Identifiable { let id: String }

struct TabRoot: View {
    let tab: AppTab
    @Environment(AppRouter.self) private var router
    @Environment(\.kRegular) private var regular

    var body: some View {
        NavigationStack(path: router.path(tab)) {
            Group {
                switch tab {
                case .home:
                    if regular { HomeOverview() } else { HomeView() }
                case .make: MakeView()
                case .library: LibraryView()
                case .desktop: DesktopView()
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .bot(let id): BotChatView(botID: id).kReadable(regular)
                case .chat(let id): ModelChatView(chatID: id).kReadable(regular)
                case .newChat: ModelChatView(chatID: nil).kReadable(regular)
                case .newChatInProject(let id): ModelChatView(chatID: nil, projectID: id).kReadable(regular)
                case .madeChat(let token): ModelChatView(chatID: nil, started: ChatStore.shared.madeChat(token)).kReadable(regular)
                case .project(let id): ProjectScreen(projectID: id).kReadable(regular)
                case .archive(let project): ArchivedScreen(startProject: project).kReadable(regular)
                case .area(let area): AreaScreens.view(for: area)
                case .page(let slug): AddedTabRouteScreen(slug: slug)
                }
            }
        }
        // Screens pushed here know their tab: a chat on a hidden tab never counts its approval card as seen.
        .environment(\.kHostTab, tab)
    }
}

/// A plain page for an area whose own screens are not built yet.
struct AreaView: View {
    let title: String
    let symbol: String
    let about: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(Palette.goldText)
                .frame(width: 84, height: 84)
                .kGlass(Circle())
            Text(title).font(KFont.display(34)).foregroundStyle(Palette.ink)
            if !about.isEmpty {
                Text(about).font(KFont.ui(16)).foregroundStyle(Palette.inkDim).multilineTextAlignment(.center)
            }
            Text("This screen is not built yet.")
                .font(KFont.ui(14, relativeTo: .footnote))
                .foregroundStyle(Palette.inkFaint)
                .padding(.top, 2)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                GlassIconButton(symbol: "chevron.left", label: "Back") { dismiss() }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
        .kScreen()
    }
}

/// Debug builds only: open straight onto one screen so the build can take its picture.
enum DebugScreens {
    static func open(_ name: String?, router: AppRouter, chrome: ChromeState) {
        #if DEBUG
        if let which = UserDefaults.standard.string(forKey: "kLiveWork") { ChatStore.shared.debugLiveWork(which) }
        #endif
        guard let name else { return }
        router.debugScreen = name
        #if DEBUG
        if name == "speed" { return SpeedBench.shared.run(router) }
        #endif
        switch name {
        case "collapsed":
            chrome.held = true
            chrome.collapsed = true
        case "jump": chrome.openJump()
        case "ipad-sidebar-collapsed": router.sidebarCollapsed = true
        case "home-usage": router.modelUsageOpen = true
        case "bot", "botpanel", "botsettings", "call", "botmodel", "bottools": 
            router.push(.bot("kip"), on: .home)
            #if DEBUG
            // As "openlong" below: a made-up reply starts to arrive (real-tap checks).
            let wait = UserDefaults.standard.double(forKey: "kStream")
            if wait > 0 {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(wait))
                    if let thread = ChatStore.shared.botChat("kip").threadID { ChatStore.shared.debugStream(thread, after: 0) }
                }
            }
            #endif
        case "room": router.room = "launch"
        case "botmore": router.push(.bot("kip"), on: .home)
        case "scout", "scoutwork", "kipwork", "scoutmore":
            let id = name.hasPrefix("kip") ? "kip" : "scout"
            if name == "scoutmore" { router.debugScreen = "botmore" }
            router.push(.bot(id), on: .home)
            #if DEBUG
            if name.hasSuffix("work") {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    if let thread = ChatStore.shared.botChat(id).threadID { ChatStore.shared.debugWork(thread) }
                }
            }
            #endif
        case "allbots": router.allBotsShown = true
        case "project": router.push(.project("p-shop"), on: .home)
        case "archived": router.push(.archive(nil), on: .home)
        case "archivedchat": router.push(.chat("k-1"), on: .home)
        case "cleanup": router.push(.chat("c-clean"), on: .home)
        case "setting-cards": router.push(.chat("c-settings"), on: .home)
        case "connector-cards": router.push(.chat("c-connectors"), on: .home)
        case "botinchat", "botinchat-who", "botinchat-add", "botinchat-more", "botinchat-models", "botinchat-why": router.push(.chat("c-garden"), on: .home)
        case "quill", "quill-model", "quill-list", "quill-why": router.push(.bot("quill"), on: .home)
        case "chat": router.push(.chat("c-zip"), on: .home)
        case "sentchips": router.push(.chat("c-chips"), on: .home)
        // Recorded openings: Home first, then the push, so the recording holds every frame of it.
        case "openbot":
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                router.push(.bot("kip"), on: .home)
            }
        case "openshort", "openlong", "openslow", "opencached", "openpasted":
            // "-kPasted c-prose": another of the made-up chats in `PastedChat`.
            let id = ["openshort": "c-zip", "openslow": "c-long-slow", "openpasted": UserDefaults.standard.string(forKey: "kPasted") ?? "c-pasted"][name] ?? "c-long"
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                router.push(.chat(id), on: .home)
                #if DEBUG
                // "-kStream <seconds>": that long after opening, a made-up reply starts to arrive (real-tap checks).
                let wait = UserDefaults.standard.double(forKey: "kStream")
                if wait > 0 { ChatStore.shared.debugStream(id, after: wait) }
                // "-kNews <seconds>": background work finishes and fails.
                let news = UserDefaults.standard.double(forKey: "kNews")
                if news > 0 { try? await Task.sleep(for: .seconds(2)); ChatStore.shared.debugNews(id, after: news) }
                #endif
                #if DEBUG
                // Left with Back, it opens again, three times.
                if name == "openpasted" {
                    FootprintBadge.openings = 1
                    for _ in 0..<3 {
                        repeat { try? await Task.sleep(for: .milliseconds(500)) } while router.paths[.home]?.isEmpty == false
                        try? await Task.sleep(for: .seconds(2))
                        router.push(.chat(id), on: .home)
                        FootprintBadge.openings += 1
                    }
                }
                #endif
                guard name == "opencached" else { return }
                try? await Task.sleep(for: .seconds(2))
                router.paths[.home] = []
                try? await Task.sleep(for: .seconds(1.5))
                router.push(.chat(id), on: .home)
            }
        case "chatlive", "modelsheet", "chatusage", "chatusage-codex", "chatusage-qwen", "tools", "chatmore", "docviewer", "chatfile", "chatfilediff": router.push(.chat("c-bike"), on: .home)
        case "newchat": router.push(.newChat, on: .home)
        case "make": router.select(.make)
        case "library": router.select(.library)
        case "desktop": router.select(.desktop)
        case "you": router.sheet = .you
        case "ipad-mail":
            router.librarySection = .mail
            router.select(.library)
        case "ipad-calendar":
            router.librarySection = .calendar
            router.select(.library)
        // The Files section opens the Vault on a note when it sees this name.
        case "ipad-vault": router.select(.library)
        case "search", "bots": router.sheet = .search
        default: break
        }
    }
}
