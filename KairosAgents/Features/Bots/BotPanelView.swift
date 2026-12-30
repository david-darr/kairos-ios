import SwiftUI

/// A bot's own page (boards B-Page-inbox, -routines, -access and K-Page): Inbox, Routines and Access, or for Kip Today,
/// Details, Look and Settings. Opened by tapping the bot's face in its chat, as a full-screen cover with its own
/// navigation stack. The face flies into the page and back (BotFaceFlight.swift).
struct BotPanelView: View {
    enum Tab: String, CaseIterable {
        /// `today` shows only while the desktop has Kip's reminders (KipToday.swift).
        case today = "Today", details = "Details", look = "Look", settings = "Settings"
        case inbox = "Inbox", routines = "Routines", access = "Access"
        var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

        static let kips: [Tab] = [.today, .details, .look, .settings]
        static let bots: [Tab] = [.inbox, .routines, .access]

        /// The section that holds what was asked for: Kip's inbox and routines are in Details, his access in Settings.
        func on(kip: Bool) -> Tab {
            switch self {
            case .inbox, .routines: kip ? .details : self
            case .access: kip ? .settings : self
            case .today, .details: kip ? self : .inbox
            case .look, .settings: kip ? self : .access
            }
        }
    }

    let bot: Bot
    let tab: Tab
    /// A page to open on top once the page is there (Edit look).
    var route: BotsRoute? = nil
    /// nil: opened without a face to travel from.
    var flight: FaceFlight? = nil

    var body: some View {
        NavigationStack {
            BotPanelRoot(botID: bot.id, startTab: tab, presented: true, route: route, flight: flight)
                .botsDestinations()
        }
        .tint(Palette.gold)
        .overlay { if let flight { FaceFlightLayer(flight: flight, bot: BotsStore.shared.bot(bot.id)) } }
        // The chat stays under the page, so it can be drawn when the page folds back into its header.
        .presentationBackground(.clear)
    }
}

/// The page's content. Pushed from All bots too, where it has a back arrow instead of a close.
struct BotPanelRoot: View {
    let botID: String
    var startTab: BotPanelView.Tab = .inbox
    var presented = false
    var route: BotsRoute? = nil
    var flight: FaceFlight? = nil

    let store = BotsStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The switch's choice.
    @State private var tab: BotPanelView.Tab = .inbox
    /// The section on screen. It follows the switch one step behind, so the section leaving knows
    /// which way to slide.
    @State private var shown: BotPanelView.Tab = .inbox
    @State private var cameFrom: BotPanelView.Tab = .inbox
    /// Sections already shown and left: their rows appear in place when shown again.
    @State private var seen: Set<BotPanelView.Tab> = []
    @State private var started = false
    @State private var goto: BotsRoute?
    @State private var confirmArchive = false
    /// The Routines section's "Bring it back", kept here so it survives switching sections.
    @State private var removedRoutine: Routine?
    @State private var popups = ChatPopups()
    /// The finger is on the page, and how far it is pulled past its top.
    @State private var pulling = false
    @State private var pulled: CGFloat = 0

    private var kipToday: KipTodayModel { .shared }
    private var kipLive: KipLive { .shared }
    /// Kip's Today has something of its own to show: reminders, his notes or his inbox.
    private var hasToday: Bool { kipToday.available || kipLive.hasToday }

    var body: some View {
        let bot = store.bot(botID)
        ScrollView {
            VStack(spacing: 18) {
                hero(bot)
                GlassSwitch(items: tabs(bot), selection: $tab, minHeight: 44) { $0.rawValue }
                    // As wide as its words, up to the page: at a large text size it scrolls inside its own bar.
                    .fixedSize(horizontal: false, vertical: true)
                if let paused = bot.paused, bot.statusNote != nil { pausedCard(paused) }
                Group {
                    switch shown {
                    case .today: section(.today) { KipTodaySection(botID: botID, model: kipToday) }
                    case .details: section(.details) { detailsSection }
                    case .look: section(.look) { BotLookScreen(botID: botID).environment(\.botsPageEmbedded, true) }
                    case .settings: section(.settings) { accessSection }
                    case .inbox: section(.inbox) { BotInboxSection(botID: botID) }
                    case .routines: section(.routines) { RoutinesList(botID: botID, removedHolder: $removedRoutine) }
                    case .access: section(.access) { accessSection }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
            .kPageColumn()
        }
        .scrollIndicators(.hidden)
        // Pulled down past its top, the page folds toward the chat's header and follows the finger.
        .onScrollGeometryChange(for: CGFloat.self, of: { max(0, -($0.contentOffset.y + $0.contentInsets.top)) }) { _, distance in
            pulled = distance
            if pulling { flight?.pull(distance) }
        }
        .onScrollPhaseChange { old, new in
            pulling = new == .interacting
            if old == .interacting, new != .interacting { flight?.release(pulled) }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header(bot) }
        .background { Ground(glowAt: UnitPoint(x: 0.5, y: 0.12)) }
        .actionNotice(covering: presented)
        .toolbar(.hidden, for: .navigationBar)
        .animation(Motion.snappy, value: shown)
        .task(id: BotsStore.connectionKey) {
            guard store.bot(botID).isKip else { return }
            async let kip: Void = kipLive.loadAll(sample: !store.liveMode)
            await kipToday.load(sample: !store.liveMode)
            await kip
            // Today is his page's first view; a page opened on another section stays there.
            if hasToday, startTab == .inbox, tab == .details {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    shown = .today
                    cameFrom = .today
                    tab = .today
                }
            }
        }
        .onChange(of: tab) { _, new in
            guard new != shown else { return }
            cameFrom = shown
            seen.insert(shown)
            withAnimation(Motion.snappy) { shown = new }
        }
        .navigationDestination(item: $goto) { BotsDestination(route: $0) }
        .sheet(isPresented: $confirmArchive) {
            ConfirmSheet(title: "Archive \(bot.name)?", detail: "It is hidden from your bots. Its routines keep running, and you can bring it back from Archived bots.", confirm: "Archive") {
                store.archive(botID)
                dismiss()
            }
        }
        .botsToast()
        .overlay {
            if router != nil {
                ChatPopupLayer(popups: popups, width: { _ in 252 }, label: { _ in "More" }) { _ in pageMenu(bot) }
            }
        }
        .environment(popups)
        .accessibilityAction(.escape) { close() }
        .onAppear {
            guard !started else { return }
            started = true
            // Kip's page opens on Today when the desktop is known to have it, so nothing moves once it is read.
            let first = bot.isKip && startTab == .inbox && hasToday ? .today : startTab.on(kip: bot.isKip)
            tab = first
            shown = first
            cameFrom = first
            flight?.reduceMotion = reduceMotion
            flight?.open()
            if let route {
                Task {
                    // After the face has landed: two movements at once would fight.
                    while flight?.flying == true { try? await Task.sleep(for: .milliseconds(60)) }
                    goto = route
                }
            }
        }
        .task(id: BotsStore.connectionKey) {
            store.followConnection()
            guard store.liveMode else { return }
            await store.loadDetail(botID)
            await store.loadCards(botID)
            if store.rosterLoad != .loaded { await store.loadRoster() }
        }
        .task(id: BotsRoutinesLive.connectionKey) {
            // The hero counts the routines, whichever section is open.
            BotsRoutinesLive.shared.followConnection()
            if store.liveMode { await BotsRoutinesLive.shared.loadIfNeeded() }
        }
    }

    private func tabs(_ bot: Bot) -> [BotPanelView.Tab] {
        bot.isKip ? BotPanelView.Tab.kips.filter { $0 != .today || hasToday } : BotPanelView.Tab.bots
    }

    private func close() {
        if let flight { flight.close() } else { dismiss() }
    }

    // MARK: Hero

    private func hero(_ bot: Bot) -> some View {
        VStack(spacing: 10) {
            BadgedFace(bot: bot, size: 104)
                .opacity(flight?.flying == true && !reduceMotion ? 0 : 1)
                .overlay {
                    StatusDot(status: bot.status, size: 17).offset(x: 34, y: 36)
                        .opacity(flight?.flying == true && !reduceMotion ? 0 : 1)
                }
                .background(alignment: .bottom) { FaceGlow(bot: bot, width: 104).offset(y: 14) }
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { flight?.hero = $0 }
            Text(bot.name).font(KFont.display(38)).foregroundStyle(Palette.ink).padding(.top, 4)
            Text(jobLine(bot))
                .font(KFont.ui(15, relativeTo: .subheadline))
                .foregroundStyle(Palette.inkDim)
                .multilineTextAlignment(.center)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { pills(bot) }
                VStack(spacing: 8) { pills(bot) }
            }
            .lineLimit(1)
            if store.liveMode {
                BotsLoadNote(state: store.detailLoad[botID] ?? .idle, waiting: "Reading this bot from your desktop.") {
                    Task { await store.loadDetail(botID) }
                }
            }
        }
        .padding(.top, 4)
    }

    /// Why it starts nothing now, on the card a waiting job has, with the same two ways on.
    private func pausedCard(_ paused: BotPausedDTO) -> some View {
        let text = paused.text ?? ""
        let hold = BotModelHoldDTO(kind: "bot", botId: botID, state: "paused", reason: "price", title: paused.label,
                                   body: (text.hasPrefix("Paused: ") ? String(text.dropFirst(8)) : text).capitalizedFirst, price: paused.price)
        return ModelHoldCard(hold: hold, busy: false, botName: store.bot(botID).name,
                             pickModel: { withAnimation(Motion.snappy) { tab = store.bot(botID).isKip ? .settings : .access } },
                             changed: { Task { await store.loadDetail(botID); await store.refreshRoster() } }) { _, _ in }
    }

    /// "Research · works on your desktop".
    private func jobLine(_ bot: Bot) -> String {
        if bot.isKip { return "Your companion · sees your whole Kairos" }
        let place = store.liveMode ? (BotsSettingsLive.shared.record(botID)?.place ?? store.details[botID]?.agent?.place) : store.settings(botID).place.lowercased()
        let words: String? = switch place {
        case "browser": "works in its browser"
        case "computer", "auto": "works on your desktop"
        default: nil
        }
        return [bot.role, words].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private func pills(_ bot: Bot) -> some View {
        if bot.isKip {
            HeroPill(text: bot.status == .online ? bot.statusNote ?? "Here" : bot.statusWord, dot: bot.statusColor, pulsing: bot.status == .working)
            if let count = kipToday.reminders?.count { HeroPill(text: count == 1 ? "1 reminder" : "\(count) reminders") }
            if kipLive.shownCompanion?.fullAccess == true { HeroPill(text: "Full access") }
        } else {
            HeroPill(text: bot.statusWord, dot: bot.statusColor, pulsing: bot.status == .working)
            if let count = BotRoutineCount.of(botID) { HeroPill(text: count == 1 ? "1 routine" : "\(count) routines") }
            if let last = BotRoutineCount.lastRun(botID) { HeroPill(text: "Last run \(last)") }
        }
    }

    // MARK: Sections

    /// One section, sliding in from the side of the switch it sits on. Its rows arrive only the first time.
    private func section<Content: View>(_ item: BotPanelView.Tab, @ViewBuilder _ content: () -> Content) -> some View {
        // Leaving: slide toward the section chosen. Arriving: come from the side of the one left.
        let other = item == tab ? cameFrom : tab
        let edge: Edge = item.order < other.order ? .leading : .trailing
        return content()
            // While the face flies in, the rows are already in place: one movement at a time.
            .environment(\.arrivalsSettled, seen.contains(item) || flight != nil)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: edge)))
    }

    /// Kip's inbox and routines, which every other bot has as sections of their own.
    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 28) {
            BotInboxSection(botID: botID)
            RoutinesList(botID: botID, removedHolder: $removedRoutine)
        }
    }

    /// Access: what it can reach, how far it may go on its own, then every setting.
    private var accessSection: some View {
        VStack(alignment: .leading, spacing: 28) {
            BotModelSection(botID: botID)
            Group {
                AccessSettings(botID: botID)
                ApprovalSettings(botID: botID)
            }
            .environment(\.botsPageEmbedded, true)
            if store.bot(botID).isKip { KipNoteSettings() }
            NavigationLink(value: BotsRoute.allSettings(botID)) {
                NavRow(title: "All settings", symbol: "gearshape")
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .kCard(radius: Radius.card)
        }
        // Again once the desktop has said it has the setting: this page can open before that.
        .task(id: "\(botID) \(DeskFeatures.shared.has(.modelChoice))") { await BotModels.of(botID).load() }
    }

    // MARK: Header

    private func header(_ bot: Bot) -> some View {
        HStack(spacing: 10) {
            GlassIconButton(symbol: presented ? "xmark" : "chevron.left", label: presented ? "Back to the chat" : "Back") { close() }
            Spacer()
            if presented || router != nil {
                GlassIconButton(symbol: "bubble.left", label: "Message \(bot.name)") {
                    if presented { close() } else { router?.push(.bot(botID), on: .home) }
                }
            }
            GlassIconButton(symbol: "ellipsis", label: "Bot menu") {
                Haptics.thud()
                popups.open = .more
            }
            .chatPopupSource(.header)
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background { HeaderFade() }
    }

    private func pageMenu(_ bot: Bot) -> some View {
        VStack(spacing: 0) {
            if store.canPin(botID) {
                PopupRow(symbol: store.isPinned(botID) ? "pin.slash" : "pin", title: store.isPinned(botID) ? "Unpin from Home" : "Pin to Home") {
                    pick { store.togglePin(botID) }
                }
            }
            if bot.isKip, kipLive.hasInbox { PopupRow(symbol: "tray", title: kipLive.inboxUnread > 0 ? "Inbox · \(kipLive.inboxUnread) new" : "Inbox") { pick { goto = .kipInbox } } }
            PopupRow(symbol: "person.3", title: "All bots") { pick { goto = .allBots } }
            if let team = store.team(of: botID) {
                PopupRow(symbol: "person.2", title: team.name) { pick { goto = .team(team.id) } }
            }
            PopupRow(symbol: "chart.bar.doc.horizontal", title: "\(bot.name)'s report") { pick { goto = .report(botID) } }
            if !bot.isKip && !store.liveMode {
                PopupDivider()
                PopupRow(symbol: "plus.square.on.square", title: "Duplicate") { pick { goto = .botPage(store.duplicate(botID)) } }
                PopupRow(symbol: "archivebox", title: "Archive", role: .destructive) { pick { confirmArchive = true } }
            }
        }
        .padding(.vertical, 6)
    }

    private func pick(_ action: () -> Void) {
        popups.open = nil
        action()
    }
}

/// The soft light a face stands in, in its own color (gold for Kip).
struct FaceGlow: View {
    let bot: Bot
    let width: CGFloat

    var body: some View {
        Ellipse()
            .fill(bot.isKip ? Palette.gold : Color(hex: bot.colorHex))
            .frame(width: width * 0.8, height: width * 0.24)
            .blur(radius: width * 0.1)
            .opacity(0.6)
            .accessibilityHidden(true)
    }
}

/// One of the three small pills under a bot's name.
struct HeroPill: View {
    let text: String
    var dot: Color? = nil
    var pulsing = false

    var body: some View {
        HStack(spacing: 7) {
            if let dot { if pulsing { CalmDot(color: dot, size: 7) } else { Circle().fill(dot).frame(width: 7, height: 7) } }
            Text(text).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink)
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 32)
        .background(Palette.ink.opacity(0.07), in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
    }
}
