import SwiftUI

/// Settings › Know-how (boards Phone-page-*, spec section 5): search, filter, the cards waiting for an OK and the ones in
/// use, and the states the desktop's page has (off, nothing yet, nothing found, failed, no helper model).
struct KnowHowScreen: View {
    /// Debug pictures open a card, the editor, or a question at once.
    var open: KnowHowOpen? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.kPaneRoot) private var paneRoot
    @Bindable private var store = KnowHowStore.shared
    @State private var sheet: KnowHowOpen?
    @State private var more = false
    @State private var forgettingAll = false
    @State private var shared: KnowHowExport?
    @State private var problem: String?
    @State private var opened = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 48)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .overlay(alignment: .bottom) {
            if let text = store.said ?? problem {
                ToastPill(text: text)
                    .padding(.bottom, 18)
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(3))
                        if !Task.isCancelled { store.said = nil; problem = nil }
                    }
            }
        }
        .kScreen()
        .task(id: store.query) {
            // A pause in typing before asking the desktop.
            if !store.query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            await store.reload()
            if !opened, store.load == .loaded {
                opened = true
                sheet = open.flatMap { $0 == .more || $0 == .forgetAll ? nil : $0 }
                more = open == .more
                forgettingAll = open == .forgetAll
            }
        }
        .sheet(item: $sheet) { what in KnowHowCardSheet(open: what) }
        .sheet(isPresented: $more) {
            KnowHowMore(export: { more = false; export() }, forgetAll: { more = false; forgettingAll = true })
        }
        .sheet(isPresented: $forgettingAll) {
            KnowHowQuestion(title: "Forget everything?",
                            detail: "All \(store.cards.count) cards are deleted, retired ones too. Kairos won’t learn the same ones again. You can’t undo this.",
                            other: "Export first", confirm: "Forget \(store.cards.count) cards",
                            otherAction: { export() },
                            action: { Task { problem = await store.forgetAll() } })
        }
        .sheet(item: $shared) { file in KnowHowShare(url: file.url) }
    }

    private var on: Bool { store.status?.on == true }

    private var header: some View {
        ZStack {
            Text("Know-how")
                .font(KFont.ui(16, .semibold))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .kGlass(Capsule())
                .accessibilityAddTraits(.isHeader)
            HStack {
                if !paneRoot { GlassIconButton(symbol: "chevron.left", label: "Back") { dismiss() } }
                Spacer()
                if on {
                    HStack(spacing: 0) {
                        headerButton("plus", "Write a card") { sheet = .write }
                        headerButton("ellipsis", "More") { more = true }
                    }
                    .kGlass(Capsule(), interactive: true)
                }
            }
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background { HeaderFade() }
    }

    private func headerButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel(label)
    }

    private func export() {
        Task {
            let file = await store.exportFile()
            shared = file.url.map { KnowHowExport(url: $0) }
            problem = file.problem
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.load {
        case .loading:
            ProgressView().tint(Palette.gold).frame(maxWidth: .infinity).padding(.top, 140)
        case .failed(let reason):
            KnowHowEmpty(title: "Know-how could not be read", line: reason, action: "Try again") { Task { await store.reload() } }
        case .loaded:
            if store.status == nil {
                KnowHowEmpty(title: "Not on this desktop", line: "Know-how needs a newer Kairos on your computer.")
            } else if !on {
                KnowHowEmpty(title: "Know-how is off",
                             line: "Turn it on and Kairos writes a short card when work goes well, then uses it the next time you ask for something like it.",
                             action: "Turn on", note: "You can read, change or forget any card. Learning uses a little of your helper model.") {
                    Task { problem = await store.turnOn() }
                }
            } else if store.cards.isEmpty && store.query.isEmpty {
                if store.status?.helper == false { noHelper }
                KnowHowEmpty(mark: true, title: "Nothing learned yet", line: "Kairos writes these down as it works.")
            } else {
                if store.status?.helper == false { noHelper }
                SearchField(prompt: "Search know-how", text: $store.query)
                filters
                if store.shown.isEmpty {
                    if store.query.isEmpty {
                        KnowHowEmpty(title: "Nothing here", line: "No card is \(store.filter.rawValue.lowercased()).")
                    } else {
                        KnowHowEmpty(title: "Nothing found", line: "No card matches “\(store.query)”.", action: "Clear") { store.query = "" }
                    }
                } else {
                    groups
                }
            }
        }
    }

    private var noHelper: some View {
        VStack(alignment: .leading, spacing: 8) {
            KnowHowCallout(tone: .gold, title: "Nothing new is being learned",
                           line: "Learning needs a helper model. You can still use and write cards.")
            NavigationLink(value: YouRoute.botKeys) {
                Text("Choose a model")
                    .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(ChatsAccent.ink)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(ChatsAccent.fill, in: Capsule())
            }
            .buttonStyle(PressStyle())
        }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(KnowHowFilter.allCases, id: \.self) { filter in
                    let chosen = store.filter == filter
                    // While searching, the counts are for the matches. Only Waiting carries one on the board.
                    let count = filter == .waiting ? store.count(filter) : 0
                    Button {
                        Haptics.select()
                        withAnimation(Motion.snappy) { store.filter = filter }
                    } label: {
                        Text(count > 0 ? "\(filter.rawValue) \(count)" : filter.rawValue)
                            .font(KFont.ui(14.5, chosen ? .semibold : .medium, relativeTo: .subheadline))
                            .foregroundStyle(chosen ? Palette.ink : Palette.inkDim)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 40)
                            .background(chosen ? Palette.ink.opacity(0.1) : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle(scale: 0.95))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(4)
        }
        .scrollIndicators(.hidden)
        .kCard(radius: 24)
    }

    @ViewBuilder
    private var groups: some View {
        let waiting = store.shown.filter { $0.status == "waiting" }
        let rest = store.shown.filter { $0.status != "waiting" }
        if !waiting.isEmpty {
            SectionLabel(text: "Waiting for your OK").padding(.leading, 6).padding(.top, 4)
            list(waiting, gold: true)
        }
        if !rest.isEmpty {
            SectionLabel(text: store.filter == .retired ? "Retired" : "In use").padding(.leading, 6).padding(.top, 4)
            list(rest, gold: false)
        }
    }

    private func list(_ cards: [KnowHowCardDTO], gold: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                KnowHowRow(card: card) { sheet = .card(card.id) }
                if index < cards.count - 1 { Palette.line.frame(height: 1) }
            }
        }
        .background(gold ? Palette.gold.opacity(0.12) : .clear)
        .kCard(radius: 16)
        .overlay {
            if gold { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.gold.opacity(0.55), lineWidth: 1) }
        }
    }
}

/// What a sheet over the page shows.
nonisolated enum KnowHowOpen: Identifiable, Hashable, Sendable {
    case card(String)
    case edit(String)
    /// The editor, saved at once against an old copy (debug picture of "changed meanwhile").
    case conflict(String)
    case forget(String)
    case write, more, forgetAll
    var id: String { "\(self)" }
}

nonisolated struct KnowHowExport: Identifiable, Hashable, Sendable {
    let url: URL
    var id: URL { url }
}

/// The face of whoever learned a card: Kip for a chat, the bot's own face, a clock for a routine, a pencil for you.
struct KnowHowFace: View {
    let card: KnowHowCardDTO
    var size: CGFloat = 32

    private var bot: Bot? { card.botId.flatMap { id in ChatStore.shared.bots.first { $0.id == id } ?? SampleData.allBots.first { $0.id == id } } }

    var body: some View {
        Group {
            switch card.source.kind {
            case "routine", "person":
                Image(systemName: card.source.kind == "routine" ? "clock" : "pencil")
                    .font(.system(size: size * 0.44, weight: .medium))
                    .foregroundStyle(Palette.inkDim)
                    .frame(width: size, height: size)
                    .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            case "bot":
                BotFace(bot: bot ?? SampleData.kip, size: size)
            default:
                BotFace(bot: SampleData.kip, size: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func botName(_ card: KnowHowCardDTO) -> String? {
        card.botId.flatMap { id in (ChatStore.shared.bots.first { $0.id == id } ?? SampleData.allBots.first { $0.id == id })?.name }
    }
}

private struct KnowHowRow: View {
    let card: KnowHowCardDTO
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                KnowHowFace(card: card).opacity(card.status == "retired" ? 0.6 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                        .font(KFont.ui(16, .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                    line
                        .font(KFont.ui(13.5, relativeTo: .footnote))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if card.status == "waiting" {
                    Text("Review")
                        .font(KFont.ui(14.5, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(ChatsAccent.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(ChatsAccent.fill, in: Capsule())
                } else if card.lastResult == "worked" && card.status == "active" {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.success)
                        .accessibilityLabel("Worked last time")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.99))
    }

    @ViewBuilder
    private var line: some View {
        let who = KnowHowWords.who(card, botName: KnowHowFace.botName(card))
        if card.status == "waiting" {
            Text(card.needsApproval == true ? "Read outside content" : who).foregroundStyle(Palette.inkFaint)
        } else if card.status == "private" {
            Label("Only \(KnowHowFace.botName(card) ?? "its bot")", systemImage: "lock").foregroundStyle(Palette.ink)
        } else if card.lastResult == "failed" {
            Label("Failed last time", systemImage: "exclamationmark.circle").foregroundStyle(Palette.danger)
        } else if card.lastResult == "corrected" {
            Label("Corrected last time", systemImage: "pencil").foregroundStyle(Palette.ink)
        } else {
            Text("\(who) · \(KnowHowWords.used(card.timesUsed ?? 0))").foregroundStyle(Palette.inkFaint)
        }
    }
}

private struct KnowHowEmpty: View {
    var mark = false
    let title: String
    let line: String
    var action: String? = nil
    var note: String? = nil
    var run: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            if mark { BotFace(bot: SampleData.kip, size: 56).accessibilityHidden(true) }
            Text(title).font(KFont.ui(20, .semibold, relativeTo: .title3)).foregroundStyle(Palette.ink)
            Text(line)
                .font(KFont.ui(15, relativeTo: .subheadline))
                .foregroundStyle(Palette.inkDim)
                .multilineTextAlignment(.center)
            if let action {
                PillButton(title: action, look: .main, action: run)
            }
            if let note {
                Text(note)
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 110)
        .padding(.horizontal, 24)
    }
}

struct KnowHowCallout: View {
    nonisolated enum Tone: Sendable { case gold, red, plain }
    var tone: Tone = .gold
    let title: String
    let line: String
    var action: String? = nil
    var run: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(KFont.ui(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
            Text(line).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                Button(action, action: run)
                    .font(KFont.ui(14, .semibold, relativeTo: .footnote))
                    .foregroundStyle(Palette.goldText)
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(edge, lineWidth: 1))
    }

    private var fill: Color {
        switch tone {
        case .gold: Palette.gold.opacity(0.12)
        case .red: Palette.danger.opacity(0.12)
        case .plain: Palette.ink.opacity(0.05)
        }
    }
    private var edge: Color {
        switch tone {
        case .gold: Palette.gold.opacity(0.55)
        case .red: Palette.danger.opacity(0.55)
        case .plain: Palette.line
        }
    }
}
