import SwiftUI

/// Every bot: search, pins, teams, reorder and the bot menu. The desktop hides the menu
/// behind right-click; here each row has a visible menu button and a long press.
struct AllBotsScreen: View {
    var startEditing = false
    let store = BotsStore.shared
    @Environment(AppRouter.self) private var router: AppRouter?
    @State private var search = ""
    @State private var searching = false
    @FocusState private var searchTyping: Bool
    @State private var editing = false
    @State private var goto: BotsRoute?
    @State private var archiving: Bot?
    @State private var deleting: Bot?
    @State private var undoBot: String?
    @State private var creating: DraftBox?
    @State private var newRoom = false
    @State private var started = false

    var body: some View {
        BotsPage("All bots", subtitle: subtitle, live: true, serifTitle: true, trailing: { headerButtons }) {
            if searching { searchField.transition(.move(edge: .top).combined(with: .opacity)) }
            if store.liveMode, store.rosterLoad != .loaded {
                BotsLoadNote(state: store.rosterLoad, waiting: "Reading your bots from your desktop.") {
                    Task { await store.loadRoster() }
                }
            } else if search.count >= 2 {
                results
            } else if editing {
                reorderList
            } else {
                pinnedRow
                offerCard
                skillAsks
                needsYou
                ForEach(store.teams) { team in
                    section(team.name, team.members.compactMap { id in store.bots.first { $0.id == id } }, team: team)
                }
                section("Other bots", store.bots.filter { store.team(of: $0.id) == nil }, team: nil)
                if store.liveMode && BotRoomLiveStore.shared.active {
                    // Paired: the desktop's rooms (BotsRoomsLive.swift). Not paired, nothing here changes.
                    BotRoomLiveList { id in goto = .room(id) }
                }
                if !store.liveMode || !store.bots.contains(where: { !$0.isKip }) {
                    NavigationLink(value: BotsRoute.maker) {
                        NavRow(title: "Make a bot", symbol: "plus.circle").kCard(radius: Radius.card)
                    }
                    .buttonStyle(PressStyle(scale: 0.98))
                }
            }
            if let undoBot {
                HStack {
                    Text("\(store.bot(undoBot).name) is archived").font(KFont.ui(15)).foregroundStyle(Palette.ink)
                    Spacer()
                    PillButton(title: "Undo", look: .filled) {
                        withAnimation(Motion.snappy) { store.restore(undoBot); self.undoBot = nil }
                    }
                }
                .padding(12)
                .kGlass(RoundedRectangle(cornerRadius: Radius.group, style: .continuous))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationDestination(item: $goto) { BotsDestination(route: $0) }
        .sheet(item: $archiving) { bot in
            ConfirmSheet(title: "Archive \(bot.name)?", detail: "It is hidden. Its routines keep running.", confirm: "Archive") {
                withAnimation(Motion.snappy) { store.archive(bot.id); undoBot = bot.id }
                Task {
                    try? await Task.sleep(for: Motion.undoWindow)
                    withAnimation(Motion.gentle) { if undoBot == bot.id { undoBot = nil } }
                }
            }
        }
        .sheet(item: $deleting) { bot in
            ConfirmSheet(title: "Delete \(bot.name)?", detail: "This removes its routines and notes. Its conversations stay in Chats.", confirm: "Delete bot") {
                withAnimation(Motion.snappy) {
                    store.archive(bot.id)
                    store.deleteArchived(bot.id)
                }
            }
        }
        .sheet(item: $creating) { box in
            BotCreateSheet(start: box.draft) { id in open(id) }
        }
        .sheet(isPresented: $newRoom) { NewRoomSheet { id in goto = .room(id) } }
        .onAppear {
            guard !started else { return }
            started = true
            editing = startEditing && !store.liveMode
        }
        .task(id: BotsStore.connectionKey) {
            store.followConnection()
            if store.liveMode { editing = false }
            await store.loadRoster()
            guard store.liveMode else { return }
            BotsInboxLive.shared.follow()
            await BotsInboxLive.shared.loadInbox()
            await BotSkills.shared.loadOffer()
        }
        // What each waiting bot asks, so its card can be answered here.
        .task(id: "\(BotsStore.connectionKey)|\(needing.map(\.id).joined(separator: ","))") {
            guard store.liveMode else { return }
            for bot in needing.prefix(12) where store.cardsLoad[bot.id] == nil { await store.loadCards(bot.id) }
        }
        .onDisappear { if goto == nil { BotSkills.shared.leftPage() } }
    }

    private var subtitle: String {
        if store.liveMode && store.rosterLoad != .loaded { return "Your desktop" }
        let count = store.bots.count == 1 ? "1 bot" : "\(store.bots.count) bots"
        let working = store.bots.filter { $0.status == .working }.count
        return working > 0 ? "\(count) · \(working) working" : count
    }

    // MARK: Header

    private var headerButtons: some View {
        HStack(spacing: 8) {
            GlassIconButton(symbol: "magnifyingglass", label: searching ? "Close search" : "Search bots") {
                withAnimation(Motion.snappy) {
                    searching.toggle()
                    if !searching { search = "" }
                }
                searchTyping = searching
            }
            if !store.liveMode { editButton }
            if store.liveMode { newBotButton }
            moreMenu
        }
    }

    /// Paired: a new bot, made on the desktop.
    private var newBotButton: some View {
        Button {
            Haptics.tap()
            goto = .maker
        } label: {
            Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.ink)
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .kGlass(Circle(), interactive: true)
        .accessibilityLabel("New bot")
    }

    private var editButton: some View {
            Button {
                Haptics.tap()
                withAnimation(Motion.snappy) { editing.toggle() }
            } label: {
                Image(systemName: editing ? "checkmark" : "arrow.up.arrow.down").font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .kGlass(Circle(), interactive: true)
            .accessibilityLabel(editing ? "Done reordering" : "Reorder bots")
    }

    /// Paired, the menu only opens other pages, so it is "More"; in the sample it also makes things.
    private var moreMenu: some View {
            Menu {
                if !store.liveMode {
                    Button { creating = DraftBox(draft: NewBotDraft()) } label: { Label("New bot", systemImage: "plus") }
                    Button { goto = .readyMade } label: { Label("Ready-made bots", systemImage: "sparkles") }
                    Button { newRoom = true } label: { Label("New room", systemImage: "number") }
                    Divider()
                }
                Button { goto = .teamMap } label: { Label("Team map", systemImage: "map") }
                Button { goto = .automations } label: { Label("Automations", systemImage: "clock.arrow.circlepath") }
                Button { goto = .departments } label: { Label("Departments", systemImage: "building.2") }
                if !store.archived.isEmpty && !store.liveMode {
                    Button { goto = .archived } label: { Label("Archived (\(store.archived.count))", systemImage: "archivebox") }
                }
            } label: {
                Image(systemName: store.liveMode ? "ellipsis" : "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .kGlass(Circle(), interactive: true)
            .accessibilityLabel(store.liveMode ? "More" : "New and more")
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.inkFaint)
            TextField(store.liveMode ? "Search bots" : "Search bots and conversations", text: $search).font(KFont.ui(16)).foregroundStyle(Palette.ink)
                .autocorrectionDisabled()
                .focused($searchTyping)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.inkFaint).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .frame(minHeight: 48)
        .kCard(radius: Radius.field)
    }

    // MARK: Sections

    private var results: some View {
        let bots = store.bots.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.role.localizedCaseInsensitiveContains(search) }
        let chats = store.liveMode ? [] : store.bots.flatMap { bot in store.settings(bot.id).conversations.filter { $0.title.localizedCaseInsensitiveContains(search) }.map { (bot, $0) } }
        return VStack(alignment: .leading, spacing: 14) {
            if bots.isEmpty && chats.isEmpty {
                EmptyNote(text: "Nothing found.", symbol: "magnifyingglass").kCard(radius: Radius.card)
            }
            if !bots.isEmpty { section("Bots found", bots, team: nil) }
            if !chats.isEmpty {
                BotsSection(title: "Conversations found") {
                    ForEach(Array(chats.prefix(50).enumerated()), id: \.offset) { index, item in
                        if index > 0 { RowLine(inset: 62) }
                        Button { open(item.0.id) } label: {
                            HStack(spacing: 12) {
                                BotFace(bot: item.0, size: 36)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.1.title).font(KFont.ui(16)).foregroundStyle(Palette.ink)
                                    Text("\(item.0.name) · \(item.1.updated)").font(KFont.ui(12.5)).foregroundStyle(Palette.inkFaint)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 14).frame(minHeight: 56).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle(scale: 0.98))
                    }
                }
            }
        }
    }

    private var pinnedRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.movablePins.isEmpty {
                HintLine(text: "Pin a bot from its menu to keep it here and on Home.")
            }
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ForEach(store.pinned, id: \.self) { id in
                        let bot = store.bot(id)
                        Button { open(id, from: "all-pin") } label: {
                            VStack(spacing: 12) {
                                BadgedFace(bot: bot, size: 70, showStatus: true)
                                    .faceDeparts("all-pin", id)
                                    .background(alignment: .bottom) { FaceGlow(bot: bot, width: 70).offset(y: 10) }
                                Text(bot.name).font(KFont.ui(13.5)).foregroundStyle(Palette.ink)
                            }
                            .frame(width: 78)
                        }
                        .buttonStyle(PressStyle(scale: 0.92))
                        .contextMenu { menuItems(bot) }
                        .accessibilityLabel("\(bot.name), \(bot.statusWord)")
                    }
                    ForEach(store.teams.filter { ChatStore.shared.isPinned(team: $0.id) }) { team in
                        Button { Haptics.tap(); goto = .team(team.id) } label: {
                            VStack(spacing: 12) {
                                TeamFace(team: team, size: 70)
                                Text(team.name).font(KFont.ui(13.5)).foregroundStyle(Palette.ink).lineLimit(1)
                            }
                            .frame(width: 78)
                        }
                        .buttonStyle(PressStyle(scale: 0.92))
                        .contextMenu { teamPinButton(team) }
                        .accessibilityLabel("\(team.name), a team")
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    /// Bots that need the person for something other than a skill, whose ask has its own card above.
    private var needing: [Bot] {
        store.bots.filter { bot in
            let asks = BotSkills.shared.asks(bot.id).filter { $0.bucket == "needs-you" }.count
            let count = store.needsCount(bot.id)
            return count > asks || (bot.status == .needsYou && asks == 0)
        }
        .sorted { store.needsCount($0.id) > store.needsCount($1.id) }
    }

    /// Only the bots that need the person: asking, or holding something to answer. Working bots are not here.
    @ViewBuilder
    private var needsYou: some View {
        // Under the skill cards the rest shares their heading.
        let title = BotSkills.shared.asks().isEmpty ? "Needs you" : ""
        let asks = needing.map { bot in
            (bot: bot, cards: store.needs.filter { $0.botID == bot.id && $0.settled == nil },
             rows: store.liveMode ? BotsInboxLive.shared.needsRows(bot.id).filter { $0.skill == nil } : [])
        }
        // What each bot asks, answered here with the same cards as on its page. A bot whose ask is not read yet, or
        // that says only that it needs you, keeps its row.
        let answerable = asks.filter { !$0.cards.isEmpty || !$0.rows.isEmpty }
        let others = asks.filter { $0.cards.isEmpty && $0.rows.isEmpty }.map(\.bot)
        if !answerable.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if !title.isEmpty { SectionLabel(text: title).padding(.horizontal, 4) }
                ForEach(answerable, id: \.bot.id) { ask in
                    ForEach(ask.cards, id: \.viewKey) { NeedsCardView(card: $0) }
                    ForEach(ask.rows, id: \.id) { InboxRowCard(row: $0) }
                }
            }
        }
        if !others.isEmpty { section(answerable.isEmpty ? title : "", others, team: nil) }
    }

    @ViewBuilder
    private var skillAsks: some View {
        let rows = BotSkills.shared.asks()
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Needs you").padding(.horizontal, 4)
                ForEach(rows, id: \.id) { BotSkillAskCard(row: $0) }
            }
        }
    }

    /// The offer to turn learning on: only when nothing needs the person.
    @ViewBuilder
    private var offerCard: some View {
        let needs = needing.count + BotSkills.shared.asks().filter { $0.bucket == "needs-you" }.count
        let state = BotSkills.shared.offerState(needs: needs)
        if !state.isEmpty { LearningOfferCard(state: state) }
    }

    private func section(_ title: String, _ bots: [Bot], team: BotTeam?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { HStack {
                SectionLabel(text: title)
                if let team {
                    NavigationLink(value: BotsRoute.team(team.id)) {
                        Text(team.paused ? "Paused" : "Team page").font(KFont.ui(13, .medium)).foregroundStyle(Palette.goldText)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 4)
            .contextMenu { if let team { teamPinButton(team) } } }
            VStack(spacing: 0) {
                if bots.isEmpty { EmptyNote(text: "No bots here.", symbol: "person") }
                ForEach(Array(bots.enumerated()), id: \.element.id) { index, bot in
                    if index > 0 { RowLine(inset: 74) }
                    row(bot).arrives(index)
                }
            }
            .kCard(radius: Radius.card)
        }
    }

    private func row(_ bot: Bot) -> some View {
        let conversation = ChatStore.shared.botConversations[bot.id]
        let line = conversation?.preview.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let unread = conversation?.unread ?? false
        return HStack(spacing: 12) {
            Button { open(bot.id, from: "all-row") } label: {
                HStack(spacing: 12) {
                    BotFace(bot: bot, size: 48, showStatus: true)
                        .faceDeparts("all-row", bot.id)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(bot.name).font(KFont.ui(16.5, .medium)).foregroundStyle(Palette.ink)
                            if store.chiefs.contains(bot.id) {
                                Image(systemName: "crown.fill").font(.system(size: 11)).foregroundStyle(Palette.goldText).accessibilityLabel("Chief of Staff")
                            }
                            if store.isPinned(bot.id) {
                                Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Palette.inkFaint).accessibilityLabel("Pinned")
                            }
                        }
                        // Its job and the newest message with it, as Home's chats show it.
                        // An idle bot that cannot start says why in their place.
                        let note = bot.status == .online ? bot.statusNote : nil
                        Text(note ?? (line.isEmpty ? bot.role : "\(bot.role) · \(line)"))
                            .font(KFont.ui(13.5, unread || note != nil ? .medium : .regular))
                            .foregroundStyle(note != nil ? bot.statusColor : unread ? Palette.ink.opacity(0.9) : Palette.inkDim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    // Working or asleep says so; otherwise when they last talked.
                    let when = conversation?.time ?? ""
                    let quiet = bot.status == .online && !when.isEmpty
                    Text(quiet ? when : bot.status == .online && bot.statusNote != nil ? "" : bot.statusWord)
                        .font(KFont.ui(13.5, relativeTo: .footnote))
                        .foregroundStyle(quiet ? Palette.inkFaint : bot.statusColor)
                        .lineLimit(1).fixedSize()
                    if unread {
                        Circle().fill(Palette.gold).frame(width: 10, height: 10)
                            .accessibilityLabel("Unread")
                    }
                    if store.needsCount(bot.id) > 0 { CountBadge(count: store.needsCount(bot.id)) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .contextMenu { menuItems(bot) }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 68)
    }

    @ViewBuilder
    private func menuItems(_ bot: Bot) -> some View {
        Button { open(bot.id) } label: { Label("Open", systemImage: "bubble.left") }
        Button { goto = .botPage(bot.id) } label: { Label("Inbox and settings", systemImage: "tray") }
        if store.canPin(bot.id) {
            Button { store.togglePin(bot.id) } label: {
                Label(store.isPinned(bot.id) ? "Unpin from Home" : "Pin to Home", systemImage: store.isPinned(bot.id) ? "pin.slash" : "pin")
            }
        }
        if !store.liveMode { sampleMenuItems(bot) }
    }

    /// Menu items that only change the sample roster. Hidden while the phone shows the desktop's bots.
    @ViewBuilder
    private func sampleMenuItems(_ bot: Bot) -> some View {
        Button {
            var s = store.settings(bot.id)
            s.conversations.insert(BotConversation(title: "New conversation", updated: "now"), at: 1)
            store.save(bot.id, s)
            store.say("New conversation with \(bot.name)")
        } label: { Label("New conversation", systemImage: "square.and.pencil") }
        Button { goto = .settings(bot.id, .conversations) } label: { Label("New folder", systemImage: "folder.badge.plus") }
        if let team = store.team(of: bot.id) {
            Button { toggleChief(bot, team) } label: {
                Label(store.chiefs.contains(bot.id) ? "Remove chief" : "Make chief", systemImage: "crown")
            }
        } else {
            Button {} label: { Label("Make chief: choose a team first", systemImage: "crown") }.disabled(true)
        }
        if !bot.isKip {
            Button {
                let id = store.duplicate(bot.id)
                goto = .botPage(id)
            } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Button {
                store.presets.append(bot.name)
                store.say("Saved. Find it under Starting role in a new bot.")
            } label: { Label("Save as preset", systemImage: "square.on.square") }
            Divider()
            Button { archiving = bot } label: { Label("Archive", systemImage: "archivebox") }
            Button(role: .destructive) { deleting = bot } label: { Label("Delete", systemImage: "trash") }
        }
    }

    /// A team's Home pin, kept on this phone (the desktop has no pin for a team). This page is where Home's
    /// All bots tile leads, so a team is pinned to Home from here.
    private func teamPinButton(_ team: BotTeam) -> some View {
        let home = ChatStore.shared
        let pinned = home.isPinned(team: team.id)
        return Button {
            Haptics.select()
            withAnimation(Motion.snappy) { home.togglePin(team: team.id) }
            store.say(pinned ? "\(team.name) is unpinned" : "\(team.name) is pinned")
        } label: {
            Label(pinned ? "Unpin from Home" : "Pin to Home", systemImage: pinned ? "pin.slash" : "pin")
        }
    }

    // MARK: Reorder

    private var reorderList: some View {
        VStack(alignment: .leading, spacing: 14) {
            HintLine(text: "Move pinned bots and the list up or down. The order is kept.", symbol: "arrow.up.arrow.down")
            let pins = store.movablePins
            if !pins.isEmpty {
                BotsSection(title: "Pinned") {
                    ForEach(Array(pins.enumerated()), id: \.element) { index, id in
                        if index > 0 { RowLine(inset: 62) }
                        reorderRow(store.bot(id), index: index, count: pins.count) { from, to in
                            // Home's pins: the new order shows on Home too.
                            withAnimation(Motion.snappy) { ChatStore.shared.swapPins(pins[from], pins[to]) }
                        }
                    }
                }
            }
            BotsSection(title: "All bots") {
                ForEach(Array(store.bots.enumerated()), id: \.element.id) { index, bot in
                    if index > 0 { RowLine(inset: 62) }
                    reorderRow(bot, index: index, count: store.bots.count) { from, to in
                        withAnimation(Motion.snappy) { store.bots.swapAt(from, to) }
                    }
                }
            }
        }
    }

    private func reorderRow(_ bot: Bot, index: Int, count: Int, swap: @escaping (Int, Int) -> Void) -> some View {
        HStack(spacing: 12) {
            BotFace(bot: bot, size: 36)
            Text(bot.name).font(KFont.ui(16)).foregroundStyle(Palette.ink)
            Spacer()
            moveButton("chevron.up", "Move \(bot.name) up", enabled: index > 0) { Haptics.select(); swap(index, index - 1) }
            moveButton("chevron.down", "Move \(bot.name) down", enabled: index < count - 1) { Haptics.select(); swap(index, index + 1) }
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 56)
    }

    private func moveButton(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        RoundIconButton(symbol: symbol, label: label, action: action)
            .disabled(!enabled)
    }

    // MARK: Actions

    /// `from`: which of the bot's faces was tapped, so the chat opens from it.
    private func open(_ id: String, from place: String = "") {
        Haptics.tap()
        if let router {
            // Opened from Home's All bots tile, this page is a cover over Home: pushing on Home closes it.
            FaceDeparture.shared.leave(place, id, home: false) { router.push(.bot(id), on: .home) }
        } else {
            goto = .botPage(id)
        }
    }

    private func toggleChief(_ bot: Bot, _ team: BotTeam) {
        guard let index = store.teamIndex(team.id) else { return }
        if store.chiefs.contains(bot.id) {
            store.chiefs.remove(bot.id)
            store.teams[index].chief = nil
            store.say("\(bot.name) is no longer chief")
        } else {
            if let old = team.chief { store.chiefs.remove(old) }
            store.chiefs.insert(bot.id)
            store.teams[index].chief = bot.id
            store.say("\(bot.name) is Chief of Staff for \(team.name)")
        }
    }
}
