import SwiftUI

// A bot that picks its model for each job: the card on its Access page, its sheets, the line under a reply, and the
// card of a job that waits.

/// A provider's mark, or the first letter in a ring when it has none.
struct ModelMark: View {
    let mark: String?
    let name: String?
    var size: CGFloat = 21

    var body: some View {
        if let key = ModelLogo.key(mark, name) {
            ModelLogoView(key: key, size: size).foregroundStyle(Palette.ink)
        } else {
            Text(String((name ?? "?").prefix(1)).uppercased())
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(Palette.inkDim, lineWidth: 1))
                .accessibilityHidden(true)
        }
    }
}

// MARK: - The Access page

/// MODEL, and with the switch on, CAN USE · GOOD FOR. Drawn only where the desktop offers it: the page around it reads
/// the list, as nothing here is on screen (and so runs nothing) until there is one.
struct BotModelSection: View {
    let botID: String
    @State private var adding = false
    @State private var editing: BotListModelDTO?
    @State private var connecting = false

    private var store: BotModels { BotModels.of(botID) }
    private var name: String { BotsStore.shared.bot(botID).name }

    var body: some View {
        let store = store
        Group {
            if store.offered, let list = store.list {
                VStack(alignment: .leading, spacing: 18) {
                    if list.connected == false {
                        BotsSection(title: "Model") {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("\(name) needs one to work. Any one will do.").font(KFont.ui(15.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                                SheetButton(title: "Connect a model", symbol: "powerplug", gold: true) { connecting = true }
                            }
                            .padding(14)
                        }
                    } else {
                        model(list)
                        if list.on == true { models(list) }
                    }
                    if let problem = store.problem {
                        Text(problem).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.danger).padding(.horizontal, 4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        #if DEBUG
        .onAppear {
            if ChatsStandIn.opens("model-add") { later { adding = true } }
            if ChatsStandIn.opens("model-good") { later { editing = store.models.dropFirst(2).first } }
            if ChatsStandIn.opens("model-default") { later { editing = store.models.first } }
        }
        #endif
        .sheet(isPresented: $adding) { AddModelSheet(store: store, connect: { adding = false; later { connecting = true } }) }
        .sheet(item: $editing) { GoodForSheet(store: store, key: $0.key) }
        .sheet(isPresented: $connecting, onDismiss: { Task { await store.load(fresh: true) } }) { ConnectModel() }
    }

    /// A sheet cannot open over a closing one.
    private func later(_ run: @escaping () -> Void) {
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            run()
        }
    }

    private func model(_ list: BotModelListDTO) -> some View {
        BotsSection(title: "Model") {
            let first = list.default
            let row = HStack(spacing: 13) {
                ModelMark(mark: first?.mark, name: first?.shownName)
                Text(list.on == true ? "Default model" : "Model").font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Text(first?.shownName ?? "None").font(KFont.ui(15.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).lineLimit(1)
            }
            .padding(.horizontal, 15)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
            if list.on == true {
                Button { Haptics.tap(); editing = first } label: { row }.buttonStyle(PressStyle(scale: 0.985)).disabled(first == nil)
            } else {
                NavigationLink(value: BotsRoute.settings(botID, .model)) { row }.buttonStyle(PressStyle(scale: 0.985))
            }
            RowLine(inset: 0)
            Toggle(isOn: Binding(get: { list.on == true }, set: { on in Haptics.select(); Task { await store.change(on ? "on" : "off") } })) {
                HStack(spacing: 13) {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.inkDim).frame(width: 21)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Pick for each job").font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink)
                        Text(BotModelWords.switchLine(list)).font(KFont.ui(14, relativeTo: .footnote))
                            .foregroundStyle(BotModelWords.allLost(list) ? Palette.danger : Palette.inkDim)
                    }
                }
            }
            .tint(Palette.gold)
            .disabled(!store.busy.isEmpty)
            .padding(.horizontal, 15)
            .frame(minHeight: 60)
            .accessibilityIdentifier("model-pick-switch")
        }
    }

    private func models(_ list: BotModelListDTO) -> some View {
        BotsSection(title: "Can use · good for", footer: store.models.count == 1 ? "Add one more and \(name) can choose." : nil) {
            ForEach(store.models) { model in
                HStack(spacing: 13) {
                    Button { Haptics.tap(); editing = model } label: {
                        HStack(spacing: 13) {
                            ModelMark(mark: model.mark, name: model.shownName)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(model.shownName).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink).lineLimit(1)
                                    if model.isDefault { Text("Default").font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.goldText) }
                                }
                                Text(BotModelWords.rowLine(model)).font(KFont.ui(14, relativeTo: .footnote))
                                    .foregroundStyle(BotModelWords.isLost(model) ? Palette.danger : Palette.inkDim).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.985))
                    if BotModelWords.canFix(model) {
                        ModelChip(title: "Fix", busy: store.busy == "fix:\(model.key)") { Task { await store.fix(model) } }
                            .accessibilityLabel("Fix \(model.shownName)")
                    } else {
                        ModelChip(title: BotModelWords.short(model.goodFor)) { editing = model }
                            .accessibilityLabel("\(model.shownName) is good for \(BotModelWords.short(model.goodFor)) jobs")
                    }
                }
                .padding(.horizontal, 15)
                .frame(minHeight: 60)
                .transition(.opacity)
                RowLine(inset: 0)
            }
            Button { Haptics.tap(); adding = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus").font(.system(size: 14, weight: .medium))
                    Text("Add a model").font(KFont.ui(16.5, .medium))
                    Spacer()
                }
                .foregroundStyle(Palette.goldText)
                .padding(.horizontal, 20)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.985))
            .accessibilityIdentifier("model-add")
        }
    }
}

struct ModelChip: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Text(title)
                .font(KFont.ui(14.5, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
                .opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView().controlSize(.mini).tint(Palette.ink) } }
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(Palette.ink.opacity(0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .disabled(busy)
    }
}

/// The app's own way to connect a model.
struct ConnectModel: View {
    var body: some View { DeskModelsSetupSheet() }
}

struct AddModelSheet: View {
    let store: BotModels
    let connect: () -> Void
    @State private var accounts: [BotAddableDTO.Account]?
    @State private var failed = false

    var body: some View {
        PartSheet(title: "Add a model") {
            if failed {
                DrawerUnavailable(line: "Could not read your models.", action: ("Try again", { Task { await load() } }))
            } else if let accounts {
                // What can be added first, then what is on the list already, as drawn.
                let every = accounts.flatMap { $0.models ?? [] }
                let rows = every.filter { !listed($0) } + every.filter(listed)
                if rows.isEmpty {
                    DrawerUnavailable(line: "No model is connected.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, model in
                            if index > 0 { RowLine(inset: 0) }
                            row(model)
                        }
                    }
                    .kDrawerCard()
                }
                if store.full { note("\(BotsStore.shared.bot(store.botID).name) can have \(store.list?.max ?? 0) models. Remove one to add another.") }
            } else {
                ProgressView().tint(Palette.gold).frame(maxWidth: .infinity).padding(.vertical, 50)
            }
            if let problem = store.problem { note(problem).foregroundStyle(Palette.danger) }
            SheetButton(title: "Connect another", symbol: "powerplug", action: connect)
        }
        .task { await load() }
    }

    private func listed(_ model: BotListModelDTO) -> Bool { store.models.contains { $0.key == model.key } }

    private func note(_ words: String) -> some View {
        Text(words).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ model: BotListModelDTO) -> some View {
        let on = listed(model)
        return Button { Haptics.select(); Task { if await store.add(model) { Haptics.success() } } } label: {
            HStack(spacing: 13) {
                ModelMark(mark: model.mark, name: model.shownName)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.shownName).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(model.account ?? "").font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).lineLimit(1)
                }
                Spacer(minLength: 6)
                if store.busy == "add:\(model.key)" { ProgressView().controlSize(.small).tint(Palette.goldText) }
                else { Image(systemName: on ? "checkmark" : "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.goldText) }
            }
            .padding(.horizontal, 15)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .disabled(on || store.full || !store.busy.isEmpty)
        .accessibilityLabel(on ? "\(model.shownName), on the list" : "Add \(model.shownName)")
    }

    private func load() async {
        failed = false
        do { accounts = try await store.addable() } catch { if !Task.isCancelled { failed = true } }
    }
}

/// What one model is good for, and the way to make it the default or take it off.
struct GoodForSheet: View {
    let store: BotModels
    let key: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let model = store.models.first(where: { $0.key == key }) {
            PartSheet(title: "\(model.shownName) is good for", estimate: 390) {
                VStack(spacing: 0) {
                    ForEach(Array(BotModelWords.goodFor.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { RowLine(inset: 0) }
                        Button { Haptics.select(); Task { await store.setGoodFor(model, item.id) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink)
                                    Text(item.detail).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                                }
                                Spacer(minLength: 6)
                                if model.goodFor == item.id { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.goldText) }
                            }
                            .padding(.horizontal, 15)
                            .frame(minHeight: 58)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle(scale: 0.985))
                        .accessibilityAddTraits(model.goodFor == item.id ? .isSelected : [])
                    }
                }
                .kDrawerCard()
                if let problem = store.problem {
                    Text(problem).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.danger).padding(.horizontal, 4)
                }
                if model.isDefault {
                    Text("Used when nothing else fits. Make another the default to remove it.")
                        .font(KFont.ui(14.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 10) {
                        SheetButton(title: "Remove", danger: true, busy: store.busy == "remove") { Task { if await store.remove(model) { dismiss() } } }
                        SheetButton(title: "Make default", busy: store.busy == "default") { Task { await store.makeDefault(model) } }
                    }
                }
            }
            .disabled(!store.busy.isEmpty)
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }
}

// MARK: - Under a reply

/// "Opus 5.6 · long write-up", under a reply or a routine's run. A press says more.
struct ModelLine: View {
    let pick: BotModelPickDTO
    let why: (() -> Void)?

    var body: some View {
        if let words = BotModelWords.pickLine(pick) {
            Button { Haptics.tap(); why?() } label: {
                HStack(spacing: 8) {
                    ModelMark(mark: pick.mark, name: pick.name, size: 15).opacity(0.75)
                    (Text(words.name).foregroundStyle(Palette.ink) + Text("  · \(words.why)").foregroundStyle(Palette.inkDim))
                        .font(KFont.ui(14.5, relativeTo: .footnote))
                        .lineLimit(1)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .disabled(why == nil)
            .accessibilityLabel("Model: \(words.name), \(words.why)")
            .accessibilityIdentifier("model-line")
        }
    }
}

/// What the "why" sheet is about.
struct ModelWhy: Identifiable {
    let id = UUID()
    var pick: BotModelPickDTO
    var runID: String?
    /// The newest reply can be written again.
    var canRunAgain: Bool
}

struct ModelWhySheet: View {
    let botID: String
    let why: ModelWhy
    let edit: () -> Void
    let runAgain: ((String) -> Void)?
    var canEdit = true
    @Environment(\.dismiss) private var dismiss
    @State private var facts: BotRunFactsDTO.Inner?
    @State private var choosing = false

    var body: some View {
        PartSheet(title: choosing ? "Run again with" : why.pick.name ?? "Model", detail: choosing ? nil : BotModelWords.pickDetail(why.pick), estimate: 400,
                  left: choosing ? ("chevron.left", "Back", { withAnimation(Motion.snappy) { choosing = false } }) : nil) {
            if choosing { models } else { about }
        }
        .task {
            guard let id = why.runID, !id.isEmpty else { return }
            let read: BotRunFactsDTO? = try? await ChatsWire.ask("GET", "/api/runs/\(ChatsWire.part(id))")
            withAnimation(Motion.snappy) { facts = read?.facts }
        }
        .task { await BotModels.of(botID).load() }
        #if DEBUG
        .task { if ChatsStandIn.opens("why-again") { choosing = true } }
        #endif
    }

    @ViewBuilder
    private var about: some View {
        let time = facts.flatMap { one in one.startedAt.flatMap { from in one.endedAt.map { BotModelWords.spell($0 - from) } } }
        let cost = facts?.costUsd.map(BotModelWords.cost)
        let unused = BotModelWords.notUsed(why.pick)
        if time != nil || cost != nil || unused != nil {
            VStack(spacing: 0) {
                if let time { fact("Time", time) }
                if let cost {
                    if time != nil { RowLine(inset: 0) }
                    fact("Cost", cost)
                }
                if let unused {
                    if time != nil || cost != nil { RowLine(inset: 0) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Not used").font(KFont.ui(16, relativeTo: .body)).foregroundStyle(Palette.ink)
                        Text(unused).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 11)
                }
            }
            .kDrawerCard()
        }
        HStack(spacing: 10) {
            if canEdit { SheetButton(title: "Edit list") { dismiss(); edit() } }
            if why.canRunAgain, runAgain != nil { SheetButton(title: "Run again with…") { withAnimation(Motion.snappy) { choosing = true } } }
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(Palette.ink)
            Spacer()
            Text(value).foregroundStyle(Palette.inkDim).monospacedDigit()
        }
        .font(KFont.ui(16, relativeTo: .body))
        .padding(.horizontal, 15)
        .frame(minHeight: 56)
        .accessibilityElement(children: .combine)
    }

    private var models: some View {
        VStack(spacing: 0) {
            ForEach(Array(BotModels.of(botID).models.enumerated()), id: \.element.id) { index, model in
                if index > 0 { RowLine(inset: 0) }
                Button { Haptics.tap(); dismiss(); runAgain?(model.key) } label: {
                    HStack(spacing: 13) {
                        ModelMark(mark: model.mark, name: model.shownName)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.shownName).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink)
                            if !model.works { Text(BotModelWords.rowLine(model)).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 15)
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.985))
                .disabled(!model.works)
                .opacity(model.works ? 1 : 0.55)
            }
        }
        .kDrawerCard()
    }
}

// MARK: - A job that waits

/// The card in a bot's chat while its job waits for one of its models (P-Model-lost, -other, -none).
struct ModelHoldCard: View {
    let hold: BotModelHoldDTO
    let busy: Bool
    let botName: String
    /// In a chat the bot answers in: Kairos can take the message, and it can always be cancelled.
    var inChat = false
    /// A chat's own model picker, for Change model. Elsewhere the bot's page opens.
    var pickModel: (() -> Void)? = nil
    /// Read what the card is about again: a price was saved, or it may be over (the desktop says nothing when it ends).
    var changed: () -> Void = {}
    /// Try again, use this model, or cancel.
    let act: (String, [String: Any]) -> Void

    @State private var others: [BotListModelDTO]?
    @State private var showing = false
    @State private var more = false
    @State private var fixing = false
    @State private var connecting = false
    @State private var step: PricePauseStep?
    /// A kept job waiting for a price on a computer that pauses nothing for one: it starts by itself, so only Cancel stays.
    @State private var informs = false

    private var buttons: [BotModelWords.HoldButton] {
        (inChat ? BotModelWords.chatHoldButtons(hold) : BotModelWords.holdButtons(hold))
            .filter { $0.act != .model || pickModel != nil || hold.botId != nil && PricePauseStep.canChange }
            .filter { !(informs && hold.reason == "price" && ($0.act == .price || $0.act == .model)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showing {
                head("arrow.left.arrow.right", "Use a model not on \(botName)’s list?", others?.isEmpty == true ? "No other model is connected." : "It is added to the list.")
                if let others {
                    if others.isEmpty {
                        wide("Connect a model", gold: true) { connecting = true }
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                            ForEach(more ? others : Array(others.prefix(4))) { model in
                                CardButton(title: model.shownName) { Haptics.tap(); use(model) }
                            }
                        }
                        if others.count > 4, !more { link("More") { more = true } }
                    }
                } else {
                    ProgressView().tint(Palette.gold).frame(maxWidth: .infinity)
                }
                link("Back") { showing = false }
            } else {
                head(BotModelWords.holdSymbol(hold), hold.title ?? "This job is waiting", hold.body ?? "", spinning: hold.state == "going")
                ForEach(buttons, id: \.self) { button in
                    if button.quiet { link(button.title) { press(button.act) } } else {
                        wide(button.title, gold: button.gold, busy: button.act == .fix && fixing ) { press(button.act) }
                    }
                }
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceRaised.opacity(0.5), in: shape)
        .overlay(shape.strokeBorder(hold.state == "going" ? Palette.line : Palette.needs, lineWidth: 1))
        .disabled(busy)
        .opacity(busy ? 0.75 : 1)
        .animation(Motion.snappy, value: showing)
        .animation(Motion.snappy, value: hold)
        .sheet(isPresented: $connecting, onDismiss: { act("retry", [:]) }) { ConnectModel() }
        .pricePause($step, changed: changed)
        .task(id: hold.reason) { if hold.reason == "price" { informs = await PricePause.informsOnly() } }
        .task(id: hold.id) {
            while hold.jobID == nil {
                try? await Task.sleep(for: .seconds(20))
                if Task.isCancelled { return }
                changed()
            }
        }
        #if DEBUG
        .task {
            if ChatsStandIn.opens("hold-other") { press(.another) }
            if ChatsStandIn.opens("add-price") { press(.price) }
        }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("model-hold")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }

    private func head(_ symbol: String, _ title: String, _ line: String, spinning: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Group {
                if spinning { ProgressView().controlSize(.small).tint(Palette.goldText) }
                else { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.goldText) }
            }
            .frame(width: 36, height: 36)
            .background(Palette.ink.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KFont.ui(16.5, .medium)).foregroundStyle(Palette.ink)
                if !line.isEmpty { Text(line).font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 36)
        }
        .accessibilityElement(children: .combine)
    }

    private func wide(_ title: String, gold: Bool, busy: Bool = false, _ run: @escaping () -> Void) -> some View {
        CardButton(title: title, gold: gold, busy: busy) { Haptics.tap(); run() }
    }

    private func link(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            Text(title).font(KFont.ui(15.5, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.goldText)
                .frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private func press(_ what: BotModelWords.HoldAct) {
        switch what {
        case .retry: act("retry", [:])
        case .cancel: act("cancel", [:])
        case .kairos: act("ask-kairos", [:])
        case .connect: connecting = true
        case .back: showing = false
        case .price: step = .price(hold.price, sentence: hold.title ?? "")
        case .model: if let pickModel { pickModel() } else if let bot = hold.botId { step = .model(bot) }
        case .another:
            showing = true
            guard others == nil, let bot = hold.botId else { return }
            Task {
                let read = try? await BotModels.of(bot).addable()
                withAnimation(Motion.snappy) { others = (read ?? []).flatMap { $0.models ?? [] }.filter { $0.listed != true } }
            }
        case .fix:
            guard let fix = hold.fix?.first else { return }
            fixing = true
            Task {
                await BotReconnect.run(kind: fix.kind, endpointID: fix.endpointId, model: BotModelWords.startable(fix), provider: fix.provider)
                fixing = false
                // A sign-in happens on the desktop, which starts the job by itself. Anything else is tried now.
                if ChatsWire.sample || fix.kind == "local" { act("retry", [:]) }
            }
        }
    }

    private func use(_ model: BotListModelDTO) {
        showing = false
        act("use", ["endpoint_id": model.endpointId ?? "", "model": model.model ?? ""])
    }
}

/// In a conversation's model drawer while its bot picks: a model for each job, or always one of the list.
struct BotPicksSection: View {
    let chat: BotChatState

    var body: some View {
        if chat.choice?.on == true {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "It picks").padding(.horizontal, 4)
                BotPickRow(title: "A model for each job", line: "From \(chat.bot.name)’s list", on: chat.choice?.pinned == nil) {
                    chat.applyModel { $0 = ChatSettings(approvals: [], followsBot: true) }
                }
                .kCard(radius: 20)
            }
        }
    }
}

/// A model to choose, or the bot's own pick, with a tick on the one in use.
struct BotPickRow: View {
    /// nil draws the arrows of "it picks".
    var model: BotListModelDTO? = nil
    let title: String
    let line: String
    let on: Bool
    let run: () -> Void

    var body: some View {
        Button { Haptics.select(); run() } label: {
            HStack(spacing: 13) {
                if let model { ModelMark(mark: model.mark, name: model.shownName) } else {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.inkDim).frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink)
                    if !line.isEmpty { Text(line).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim) }
                }
                Spacer(minLength: 6)
                if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.goldText) }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The model of a chat whose bot picks its own: that bot's list and nothing else.
struct ChatBotModelsSheet: View {
    let answerer: ChatAnswerer
    let approval: String
    let changeApproval: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let name = answerer.bot?.shownName ?? "Bot", choice = answerer.choice
        PartSheet(title: "\(name)’s models", estimate: 480) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "It picks").padding(.horizontal, 4)
                BotPickRow(title: "A model for each job", line: "From \(name)’s list", on: choice?.pinned == nil) { choose(nil) }
                    .kDrawerCard()
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Always this one").padding(.horizontal, 4)
                VStack(spacing: 0) {
                    ForEach(Array((choice?.models ?? []).enumerated()), id: \.element.id) { index, model in
                        if index > 0 { RowLine(inset: 0) }
                        BotPickRow(model: model, title: model.shownName, line: BotModelWords.rowLine(model), on: choice?.pinned == model.key) { choose(model) }
                    }
                }
                .kDrawerCard()
            }
            SheetButton(title: "Approve: \(approval)", symbol: "checkmark.shield", action: changeApproval)
        }
        .task { await answerer.refresh() }
    }

    private func choose(_ model: BotListModelDTO?) {
        dismiss()
        Task { await answerer.pick(model) }
    }
}

// MARK: - Routines and the Inbox

/// Which model a routine uses: the bot picks, or always one of its list. Only while its bot picks its models.
struct RoutineModelSection: View {
    let routine: Routine
    let say: (String) -> Void
    let live = BotsRoutinesLive.shared

    var body: some View {
        if DeskFeatures.shared.has(.modelChoice), let record = live.record(routine) {
            let models = (record.models ?? []).compactMap(\.value)
            let picks = "\(BotsStore.shared.bot(routine.botID).name) picks"
            if let hold = record.modelHold?.value {
                InboxHoldCard(hold: hold, botName: BotsStore.shared.bot(routine.botID).name) { Task { await live.refreshRoutines(force: true) } }
            }
            if !models.isEmpty {
                BotsSection {
                    MenuRow(title: "Model", symbol: "cpu", options: [picks] + models.map(\.shownName), selection: Binding(
                        get: { models.first { $0.key == record.model?.string }?.shownName ?? picks },
                        set: { name in live.setModel(routine, models.first { $0.shownName == name }?.key, say: say) }))
                        .disabled(live.waits(routine))
                }
            }
        }
    }
}

/// A waiting job away from its chat: the same card, with its own requests.
struct InboxHoldCard: View {
    let hold: BotModelHoldDTO
    let botName: String
    var changed: () -> Void = {}
    @State private var now: BotModelHoldDTO?
    @State private var busy = false
    @State private var gone = false
    @State private var problem: String?

    var body: some View {
        if !gone {
            VStack(alignment: .leading, spacing: 8) {
                ModelHoldCard(hold: now ?? hold, busy: busy, botName: botName, changed: changed, act: act)
                if let problem { Text(problem).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.danger).padding(.horizontal, 4) }
            }
            .onChange(of: hold) { now = nil }
        }
    }

    private func act(_ tail: String, _ body: [String: Any]) {
        guard !busy else { return }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let answer: BotHolds.Answer = try await ChatsWire.ask("POST", BotHolds.path(hold, tail), json: body)
                withAnimation(Motion.snappy) {
                    now = answer.hold
                    gone = answer.hold == nil
                }
                changed()
            } catch { problem = ChatsWire.refusal(error) ?? "Could not do that. Try again." }
        }
    }
}
