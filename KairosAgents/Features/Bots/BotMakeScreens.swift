import SwiftUI

/// Make a bot while paired: describe it, start blank, or start from a role, a preset or a ready-made bot, all read
/// from the desktop.
struct BotMakeLiveScreen: View {
    var openCreate: DraftBox? = nil
    let store = BotsStore.shared
    let make = BotMakeLive.shared
    @Environment(AppRouter.self) private var router: AppRouter?
    @State private var creating: DraftBox?
    @State private var deleting: BotMakeStartDTO?
    @State private var goto: BotsRoute?
    @State private var guide = false
    @State private var words = ""
    @State private var problem: String?
    @State private var started = false

    var body: some View {
        BotsPage("Make a bot", live: true) {
            if make.tooOld {
                EmptyNote(text: "Making a bot here needs a newer Kairos on your desktop. Update it, then come back.", symbol: "desktopcomputer")
                    .kCard(radius: Radius.card)
            } else if make.load != .loaded {
                BotsLoadNote(state: make.load == .idle ? .loading : make.load, waiting: "Reading what a new bot can start from.") {
                    Task { await make.read() }
                }
            } else {
                starts
            }
        }
        .navigationDestination(item: $goto) { BotsDestination(route: $0) }
        .navigationDestination(isPresented: $guide) { ModelGuideScreen() }
        .sheet(item: $creating) { box in
            BotCreateSheet(start: box.draft, advanced: box.advanced, live: true) { id in open(id) }
        }
        .sheet(isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            ConfirmSheet(title: "Delete the \(deleting?.name ?? "") preset?", detail: "Bots already made from it are not changed.", confirm: "Delete preset") {
                guard let id = deleting?.id else { return }
                Task { if let text = await make.deletePreset(id) { store.say(text) } }
            }
        }
        .task(id: BotsStore.connectionKey) {
            if !started { started = true; creating = openCreate }
            guard make.active else { return }
            await make.read()
        }
    }

    @ViewBuilder private var starts: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Every bot is a Kip with a job.").font(KFont.display(30)).foregroundStyle(Palette.ink)
            Text("Start blank, or from a bot that already knows the work.").font(KFont.ui(15)).foregroundStyle(Palette.inkDim)
        }

        if make.canDescribe { describe }

        HStack(spacing: 10) {
            BotMakeStartCard(title: "Start blank", detail: "Name, job and look", symbol: "plus") { creating = DraftBox(draft: make.blank()) }
            BotMakeStartCard(title: "Every option", detail: "Soul, model, routines", symbol: "slider.horizontal.3") {
                creating = DraftBox(draft: make.blank(), advanced: true)
            }
        }

        BotsSection(title: "Starting roles") {
            ForEach(Array(BotMakeWire.starters.enumerated()), id: \.offset) { index, start in
                if index > 0 { RowLine(inset: 70) }
                startRow(start)
            }
        }

        BotsLoadNote(state: make.readyLoad) { Task { await make.read() } }
        if !make.ready.isEmpty { readyRow }

        BotsLoadNote(state: make.presetsLoad) { Task { await make.read() } }
        if !make.presets.isEmpty {
            BotsSection(title: "Your presets") {
                ForEach(Array(make.presets.enumerated()), id: \.offset) { index, preset in
                    if index > 0 { RowLine(inset: 70) }
                    HStack(spacing: 0) {
                        startRow(preset)
                        Button { deleting = preset } label: {
                            Image(systemName: "trash").foregroundStyle(Palette.danger).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Delete the \(preset.name ?? "") preset")
                        .padding(.trailing, 4)
                    }
                }
            }
        }
    }

    private var describe: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldCard(title: "Describe the bot you want", text: $words, placeholder: "A bot that checks my inbox each morning", limit: 2_000, lines: 1...5)
                .disabled(make.describing)
            PillButton(title: make.describing ? "Drafting" : "Draft it", symbol: "sparkles", look: .filled, wide: true) { draft() }
                .disabled(!canDraft)
                .opacity(canDraft ? 1 : 0.5)
            if let problem {
                HintLine(text: problem, symbol: "exclamationmark.triangle", color: Palette.danger).padding(.horizontal, 4)
            } else {
                HintLine(text: make.noModels ? "Connect a model first." : "You get a draft to edit. Nothing is made until you press Create.", symbol: "info.circle")
                    .padding(.horizontal, 4)
            }
        }
    }

    private func startRow(_ start: BotMakeStartDTO) -> some View {
        let draft = make.draft(start, .preset)
        return Button {
            Haptics.tap()
            creating = DraftBox(draft: draft)
        } label: {
            HStack(spacing: 12) {
                Mascot(shape: draft.shape, colorHex: draft.colorHex, accessory: draft.accessory, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(start.name ?? "").font(KFont.ui(16)).foregroundStyle(Palette.ink)
                    if let role = start.role, !role.isEmpty {
                        Text(role).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(minHeight: 58).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
    }

    private var readyRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(text: "Ready-made bots")
                NavigationLink(value: BotsRoute.readyMade) {
                    Text("See all").font(KFont.ui(14, .medium)).foregroundStyle(Palette.goldText).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 4)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Array(make.ready.enumerated()), id: \.offset) { index, ready in
                        let draft = make.draft(ready, .ready)
                        Button {
                            Haptics.tap()
                            creating = DraftBox(draft: draft)
                        } label: {
                            VStack(spacing: 6) {
                                Mascot(shape: draft.shape, colorHex: draft.colorHex, accessory: draft.accessory, size: 72, stage: Palette.surfaceSolid)
                                Text(ready.name ?? "").font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink)
                                Text(ready.role ?? "").font(KFont.ui(12.5)).foregroundStyle(Palette.inkFaint).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .padding(.horizontal, 8)
                            .frame(width: 132, height: 168)
                            .kCard(radius: Radius.group)
                        }
                        .buttonStyle(PressStyle(scale: 0.95))
                        .arrives(index)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    /// With no model connected the button stays on: it opens the guide.
    private var canDraft: Bool {
        !make.describing && (make.noModels || !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func draft() {
        guard !make.noModels else { guide = true; return }
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard BotMakeWire.length(text) <= 2_000 else { problem = "A description is 2,000 characters at most."; return }
        problem = nil
        Haptics.tap()
        Task {
            switch await make.describe(text) {
            case .draft(let draft):
                Haptics.success()
                creating = DraftBox(draft: draft, advanced: true)
            case .refused(let text):
                Haptics.thud()
                problem = text
            case .busy:
                break
            }
        }
    }

    private func open(_ id: String) {
        if let router { router.push(.bot(id), on: .home) } else { goto = .botPage(id) }
    }
}

struct BotMakeStartCard: View {
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.onGold)
                    .frame(width: 40, height: 40).background(Palette.gold, in: Circle())
                Text(title).font(KFont.ui(16.5, .semibold)).foregroundStyle(Palette.ink)
                Text(detail).font(KFont.ui(13)).foregroundStyle(Palette.inkFaint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .kCard(radius: Radius.group, raised: true)
        }
        .buttonStyle(PressStyle(scale: 0.96))
    }
}

/// The desktop's ready-made bots, by category.
struct BotReadyLiveScreen: View {
    let make = BotMakeLive.shared
    @Environment(AppRouter.self) private var router: AppRouter?
    @State private var category = "all"
    @State private var creating: DraftBox?
    @State private var goto: BotsRoute?

    var body: some View {
        let shown = make.ready.filter { category == "all" || $0.category == category }
        BotsPage("Ready-made bots", subtitle: make.ready.count == 1 ? "1 bot" : "\(make.ready.count) bots", live: true) {
            BotsLoadNote(state: make.load == .loaded ? make.readyLoad : make.load) { Task { await make.read() } }
            if !make.categories.isEmpty {
                ChipPicker(items: ["all"] + make.categories.map(\.id), isOn: { $0 == category },
                           title: { id in make.categories.first { $0.id == id }?.label ?? (id == "all" ? "All" : id) }) { category = $0 }
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { index, ready in
                card(ready).arrives(index)
            }
        }
        .navigationDestination(item: $goto) { BotsDestination(route: $0) }
        .sheet(item: $creating) { box in
            BotCreateSheet(start: box.draft, live: true) { id in
                if let router { router.push(.bot(id), on: .home) } else { goto = .botPage(id) }
            }
        }
        .task(id: BotsStore.connectionKey) { if make.readyLoad != .loaded { await make.read() } }
    }

    private func card(_ ready: BotMakeStartDTO) -> some View {
        let draft = make.draft(ready, .ready)
        let routines = BotSetWire.items(ready.routines).items.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Mascot(shape: draft.shape, colorHex: draft.colorHex, accessory: draft.accessory, size: 70, stage: Palette.surfaceSolid)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ready.name ?? "").font(KFont.ui(18, .semibold)).foregroundStyle(Palette.ink)
                    Text(ready.role ?? "").font(KFont.ui(14)).foregroundStyle(Palette.inkDim)
                }
            }
            if let blurb = ready.blurb, !blurb.isEmpty { Text(blurb).font(KFont.ui(15)).foregroundStyle(Palette.ink) }
            if let ask = ready.tryAsking, !ask.isEmpty {
                Text("Try asking: \"\(ask)\"").font(KFont.ui(14)).foregroundStyle(Palette.inkDim)
            }
            if routines > 0 {
                Label(routines == 1 ? "Suggests a routine, off until you turn it on" : "Suggests \(routines) routines, off until you turn them on", systemImage: "clock")
                    .font(KFont.ui(13)).foregroundStyle(Palette.inkFaint)
            }
            PillButton(title: "Add \(ready.name ?? "bot")", symbol: "plus", look: .filled, wide: true) { creating = DraftBox(draft: draft) }
        }
        .padding(16)
        .kCard(radius: Radius.group)
    }
}

// MARK: - The form's parts that the desktop fills

/// Model: the desktop's connections, then the versions and effort levels the chosen one offers.
struct BotMakeModelPart: View {
    @Binding var draft: NewBotDraft
    var live = BotsSettingsLive.shared

    var body: some View {
        let choice = live.choices.first { $0.id == draft.modelID }
        BotsLoadNote(state: live.choicesLoad) { Task { await live.loadChoices() } }
        if BotMakeLive.shared.noModels {
            BotsSection {
                NavigationLink { ModelGuideScreen() } label: {
                    NavRow(title: "Connect a model", symbol: "cpu", detail: "This desktop has none yet, so a bot could not answer.")
                }
                .buttonStyle(PressStyle(scale: 0.98))
            }
        }
        BotsSection(title: "Connection") {
            BotSetChoiceRow(title: "Kairos default", detail: "The first Claude connection on your desktop.", on: draft.modelID == nil) { pick(nil) }
            ForEach(live.choices) { option in
                RowLine()
                BotSetChoiceRow(title: name(option), detail: option.model, on: option.id == draft.modelID) { pick(option.id) }
            }
        }
        if let choice {
            let catalog = live.catalogs[choice.id] ?? []
            if ["claude_cli", "codex_cli", "antigravity_cli", "api"].contains(choice.kind ?? ""), !catalog.isEmpty {
                BotsSection(title: "Model") {
                    BotSetChoiceRow(title: "Connection default", detail: choice.model, on: draft.modelVersion == nil) { version(nil) }
                    ForEach(catalog) { entry in
                        RowLine()
                        BotSetChoiceRow(title: entry.displayName ?? entry.id, detail: entry.description, on: entry.id == draft.modelVersion) { version(entry.id) }
                    }
                }
            }
            let model = draft.modelVersion ?? choice.model ?? ""
            let efforts = (catalog.first { $0.id == model }?.supportedEfforts ?? []).compactMap(\.effort).filter { !$0.isEmpty }
            if !efforts.isEmpty {
                SectionLabel(text: "Effort").padding(.horizontal, 4)
                GoldSegmented(items: ["default"] + efforts, selection: Binding(
                    get: { draft.modelEffort ?? "default" },
                    set: { draft.modelEffort = $0 == "default" ? nil : $0; draft.modelTouched = true }
                ), title: { $0 == "default" ? "Default" : BotSetWords.effort($0) })
            }
        }
    }

    private func name(_ choice: ModelChoiceDTO) -> String {
        if let name = choice.name, !name.isEmpty { return name }
        return choice.model ?? choice.id
    }

    private func pick(_ id: String?) {
        guard id != draft.modelID else { return }
        withAnimation(Motion.snappy) {
            draft.modelID = id
            draft.modelVersion = nil
            draft.modelEffort = nil
            draft.modelTouched = true
        }
        if let id, live.catalogs[id] == nil { Task { await live.loadCatalog(id) } }
    }

    private func version(_ id: String?) {
        withAnimation(Motion.snappy) {
            draft.modelVersion = id
            draft.modelEffort = nil
            draft.modelTouched = true
        }
    }
}

/// Access: the approval level, the two habits, and the desktop's tool servers.
struct BotMakeAccessPart: View {
    @Binding var draft: NewBotDraft
    let askFull: () -> Void
    let make = BotMakeLive.shared

    var body: some View {
        BotsSection(title: "Approval") {
            ForEach(Array(ApprovalLevel.allCases.enumerated()), id: \.element) { index, level in
                if index > 0 { RowLine() }
                BotSetChoiceRow(title: level.longTitle, detail: level.hint, on: draft.approval == level) {
                    guard level != draft.approval else { return }
                    if level == .full { askFull() } else { withAnimation(Motion.snappy) { draft.approval = level } }
                }
            }
        }
        BotsSection(title: "Habits") {
            ToggleRow(title: "Stay signed in", detail: "Keep the sites it logs into between runs.", symbol: "person.badge.key", isOn: $draft.staySignedIn)
            RowLine(inset: 54)
            ToggleRow(title: "Keep its own notes tidy", detail: "It reviews and cleans up what it remembers.", symbol: "sparkles", isOn: $draft.tidyNotes)
        }
        BotsLoadNote(state: make.serversLoad) { Task { await make.read() } }
        if !make.servers.isEmpty {
            BotsSection(title: "Tool servers") {
                ToggleRow(title: "Every connected tool server", symbol: "server.rack", isOn: Binding(
                    get: { draft.toolServers == nil },
                    set: { draft.toolServers = $0 ? nil : Set(make.servers.map(\.id)) }
                ))
                if let picked = draft.toolServers {
                    ForEach(make.servers) { server in
                        RowLine(inset: 54)
                        ToggleRow(title: server.name, isOn: Binding(
                            get: { picked.contains(server.id) },
                            set: { on in if on { draft.toolServers?.insert(server.id) } else { draft.toolServers?.remove(server.id) } }
                        ))
                    }
                }
            }
        }
    }
}

/// Delivery: the app, or one of the desktop's connected channels.
struct BotMakeDeliveryPart: View {
    @Binding var draft: NewBotDraft
    var live = BotsSettingsLive.shared

    var body: some View {
        let channels = live.channels.filter { $0.configured != false }
        BotsLoadNote(state: live.channelsLoad) { Task { await live.loadChannels() } }
        BotsSection(title: "Reports go to", footer: "Where its reports and questions reach you.") {
            BotSetChoiceRow(title: "In the app only", on: draft.channel.isEmpty) { draft.channel = "" }
            ForEach(channels, id: \.id) { channel in
                RowLine()
                BotSetChoiceRow(title: channel.label ?? channel.id, on: draft.channel == channel.id) { draft.channel = channel.id }
            }
        }
    }
}
