import SwiftUI

// A bot that answers in an ordinary chat: the sheets, the line in the chat, a reply's head and the bar over the prompt.

// MARK: - The one sheet look of the additions

/// A drawer with its title in the middle, a round close button, and room for one button on the left.
struct PartSheet<Content: View>: View {
    let title: String
    var detail: String? = nil
    var estimate: CGFloat = 480
    var left: (symbol: String, label: String, run: () -> Void)? = nil
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 6) {
                    ZStack {
                        Text(title)
                            .font(KFont.ui(19.5, .semibold, relativeTo: .title3))
                            .foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 52)
                            .accessibilityAddTraits(.isHeader)
                        HStack {
                            if let left { GlassIconButton(symbol: left.symbol, label: left.label) { Haptics.tap(); left.run() }.modifier(LightSheetEdge(shape: Circle())) }
                            Spacer()
                            GlassIconButton(symbol: "xmark", label: "Close") { dismiss() }.modifier(LightSheetEdge(shape: Circle()))
                        }
                    }
                    if let detail {
                        Text(detail).font(KFont.ui(16, relativeTo: .body)).foregroundStyle(Palette.inkDim).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 28)
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in withAnimation(Motion.snappy) { height = new } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .kDrawer([.height(height > 0 ? height : estimate)])
    }
}

/// A wide pill at the foot of a sheet.
struct SheetButton: View {
    let title: String
    var symbol: String? = nil
    var gold = false
    var danger = false
    var busy = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 9) {
                if let symbol { Image(systemName: symbol).font(.system(size: 14, weight: .medium)) }
                Text(title).font(KFont.ui(16.5, .medium)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .opacity(busy ? 0 : 1)
            .overlay { if busy { ProgressView().controlSize(.small).tint(gold ? ChatsAccent.ink : Palette.ink) } }
            .foregroundStyle(gold ? ChatsAccent.ink : danger ? Palette.danger : Palette.ink)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background { if gold { Capsule().fill(ChatsAccent.fill) } }
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .modifier(GlassUnlessGold(gold: gold))
        .disabled(busy)
    }
}

private struct GlassUnlessGold: ViewModifier {
    let gold: Bool
    func body(content: Content) -> some View {
        if gold { content } else { content.kGlass(Capsule(), interactive: true).modifier(LightSheetEdge(shape: Capsule())) }
    }
}

/// On parchment a short sheet is glass too, and glass on glass does not show: its buttons get a fill and a thin edge.
private struct LightSheetEdge<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background { if scheme == .light { shape.fill(Palette.surfaceRaised) } }
            .overlay { if scheme == .light { shape.strokeBorder(Palette.line, lineWidth: 1).allowsHitTesting(false) } }
    }
}

// MARK: - Faces

/// Kairos itself, where a bot's face would be.
struct KairosFace: View {
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(Palette.kipBody)
            .overlay {
                HStack(spacing: size * 0.11) {
                    ForEach(0..<2, id: \.self) { _ in Capsule().fill(Palette.kipEye).frame(width: size * 0.1, height: size * 0.26) }
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A bot's face, or Kairos's.
struct AnswerFace: View {
    let face: ChatBotFace?
    var size: CGFloat = 40

    var body: some View {
        if let face { BotFace(bot: face.bot, size: size) } else { KairosFace(size: size * 0.84).frame(width: size, height: size) }
    }
}

// MARK: - In the chat

/// "Pia answers from here", between two thin rules. Undo is on the newest one, while the desktop can still take it back.
struct AnswererLine: View {
    let line: ChatAnswererLineDTO
    let face: ChatBotFace?
    let undo: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            rule
            HStack(spacing: 7) {
                AnswerFace(face: line.bot == nil ? nil : face ?? line.bot, size: 20)
                Text(ChatBotWords.line(line)).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                if let undo {
                    Button { Haptics.tap(); undo() } label: {
                        Text("Undo").font(KFont.ui(14, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.goldText)
                            .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .padding(.vertical, -12)
                    .accessibilityIdentifier("answerer-undo")
                }
            }
            .fixedSize()
            rule
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private var rule: some View { Palette.line.frame(height: 1).frame(maxWidth: .infinity) }
}

/// The bot's face and name over a reply it wrote.
struct AnsweredHead: View {
    let by: ChatAnsweredByDTO
    let face: ChatBotFace?

    var body: some View {
        HStack(spacing: 8) {
            AnswerFace(face: by.id.map { face ?? ChatBotFace(id: $0, name: by.name, job: by.job) }, size: 26)
            Text(face?.shownName ?? by.name ?? (by.id == nil ? "Kairos" : "Bot")).font(KFont.ui(15.5, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The one bar over the prompt of a chat a bot answers in.
struct AnswererBar: View {
    let bar: ChatBotWords.Bar
    let press: (ChatBotWords.Act) -> Void

    var body: some View {
        AboveBar(symbol: bar.symbol, text: bar.text, failed: bar.failed) {
            HStack(spacing: 7) {
                ForEach(bar.buttons, id: \.self) { button in
                    BarButton(title: button.title, look: button.look) { press(button.act) }
                }
            }
        }
        .accessibilityIdentifier("answerer-bar")
    }
}

// MARK: - Who answers here

/// Choose who answers: Kairos first, then the bots; a bot shows what it brings and what the chat gives before it is added.
struct WhoAnswersSheet: View {
    let answerer: ChatAnswerer
    /// Open on the list even when a bot answers (Switch bot, Choose a bot).
    var startOnList = false
    let openBot: (String) -> Void

    private enum Page: Hashable { case current, list, add(ChatBotFace) }

    @Environment(\.dismiss) private var dismiss
    @State private var page: Page?
    @State private var bots: [ChatBotFace]?
    @State private var failed = false
    @State private var query = ""
    @State private var making = false

    private var shown: Page { page ?? (answerer.bot != nil && !startOnList ? .current : .list) }

    var body: some View {
        Group {
            switch shown {
            case .current:
                if let bot = answerer.bot {
                    PartSheet(title: "\(bot.shownName) answers here", estimate: 640, left: ("arrow.up.right.square", "Open \(bot.shownName) in Bots", { dismiss(); openBot(bot.id) })) {
                        BotAccessPart(answerer: answerer, face: bot)
                        HStack(spacing: 10) {
                            SheetButton(title: "Remove", busy: answerer.saving) { choose(nil) }
                            SheetButton(title: "Switch bot", symbol: "arrow.left.arrow.right") { go(.list) }
                        }
                    }
                } else {
                    PartSheet(title: "Who answers here") { EmptyView() }
                }
            case .add(let bot):
                PartSheet(title: "Add \(bot.shownName) to this chat?", estimate: 640, left: ("chevron.left", "Back", { go(.list) })) {
                    BotAccessPart(answerer: answerer, face: bot)
                    SheetButton(title: "Add \(bot.shownName)", gold: true, busy: answerer.saving) { choose(bot) }
                        .accessibilityIdentifier("answerer-add")
                }
            case .list:
                PartSheet(title: "Who answers here") { list }
            }
        }
        .task { await load() }
        .fullScreenCover(isPresented: $making, onDismiss: { Task { await load() } }) {
            NavigationStack { BotMakerScreen().botsDestinations() }.tint(Palette.gold)
        }
    }

    @ViewBuilder
    private var list: some View {
        if failed {
            DrawerUnavailable(line: "Could not read your bots.", action: ("Try again", { Task { await load() } }))
        } else if let bots {
            if bots.count >= ChatBotWords.findFrom {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.inkDim)
                    TextField("Find a bot", text: $query).font(KFont.ui(16)).foregroundStyle(Palette.ink).autocorrectionDisabled()
                }
                .padding(.horizontal, 15)
                .frame(height: 44)
                .kGlass(Capsule())
            }
            let found = ChatBotWords.find(bots, query)
            VStack(spacing: 0) {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    row(nil, "Kairos", "The model you choose", on: answerer.bot == nil)
                    if !found.isEmpty { RowLine(inset: 0) }
                }
                ForEach(Array(found.enumerated()), id: \.element.id) { index, bot in
                    if index > 0 { RowLine(inset: 0) }
                    row(bot, bot.shownName, bot.job ?? "", on: answerer.bot?.id == bot.id)
                }
            }
            .kDrawerCard()
            if bots.isEmpty {
                Text("No bots yet.").font(KFont.ui(15.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).frame(maxWidth: .infinity)
            } else if found.isEmpty {
                Text("No bot by that name.").font(KFont.ui(15.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).frame(maxWidth: .infinity)
            }
            SheetButton(title: "Make a bot", symbol: "plus", gold: bots.isEmpty) { making = true }
        } else {
            ProgressView().tint(Palette.gold).frame(maxWidth: .infinity).padding(.vertical, 50)
        }
    }

    private func row(_ face: ChatBotFace?, _ name: String, _ job: String, on: Bool) -> some View {
        Button {
            Haptics.select()
            if on { if face != nil { go(.current) } else { dismiss() } }
            else if let face { go(.add(face)) } else { choose(nil) }
        } label: {
            HStack(spacing: 13) {
                AnswerFace(face: face, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink)
                    if !job.isEmpty { Text(job).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).lineLimit(1) }
                }
                Spacer(minLength: 6)
                if face?.status == "off" { Text("Off").font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim) }
                if face?.status == "no_model" { Text("No model").font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim) }
                if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.goldText) }
            }
            .padding(.horizontal, 15)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .disabled(answerer.saving)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("answerer-\(face?.id ?? "kairos")")
    }

    private func go(_ next: Page) { withAnimation(Motion.snappy) { page = next } }

    private func choose(_ face: ChatBotFace?) {
        Task {
            // Done or not, the chat says it: the line in it, or the bar over the prompt.
            await answerer.choose(face)
            dismiss()
        }
    }

    private func load() async {
        failed = false
        do {
            let read: ChatBotsDTO = try await ChatsWire.ask("GET", "/api/chat-bot/bots")
            withAnimation(bots == nil ? nil : Motion.snappy) { bots = read.bots ?? [] }
            #if DEBUG
            if ChatsStandIn.opens("bot-add"), let one = bots?.dropFirst().first { page = .add(one) }
            #endif
        } catch { if bots == nil, !Task.isCancelled { failed = true } }
    }
}

/// The face, its job and model, what it brings and what the chat gives it.
private struct BotAccessPart: View {
    let answerer: ChatAnswerer
    let face: ChatBotFace
    @State private var access: ChatBotAccessDTO?
    @State private var failed = false
    /// The desktop shows it on its own screen only.
    @State private var kept = ChatsWire.keeps(.access)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 8) {
                BotFace(bot: face.bot, size: 66)
                Text(ChatBotWords.jobAndModel(access?.bot?.job ?? face.job, access?.model?.name ?? face.model))
                    .font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
            }
            .frame(maxWidth: .infinity)
            if failed {
                DrawerUnavailable(line: "Could not read its access.", action: ("Try again", { Task { await load() } }))
            } else if kept {
                HintLine(text: ChatBotWords.accessOnDesktop(face.shownName), symbol: "desktopcomputer").padding(.horizontal, 4)
            } else {
                SectionLabel(text: "\(face.shownName) brings").padding(.leading, 4)
                rows(access.map(ChatBotWords.brings) ?? ChatBotWords.brings(ChatBotAccessDTO()))
                SectionLabel(text: "This chat gives").padding(.leading, 4).padding(.top, 4)
                rows(access.map(ChatBotWords.gives) ?? ChatBotWords.gives(ChatBotAccessDTO()))
                if let line = access.flatMap(ChatBotWords.notShared) {
                    Text(line).font(KFont.ui(14.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.bottom, 4)
        .task { await load() }
    }

    private func rows(_ items: [ChatBotWords.Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                if index > 0 { RowLine(inset: 0) }
                HStack(alignment: .firstTextBaseline, spacing: 11) {
                    Image(systemName: item.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.inkDim).frame(width: 20)
                    Text(item.name).font(KFont.ui(15.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).frame(width: 104, alignment: .leading)
                    Text(item.value).font(KFont.ui(15.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
                        .redacted(reason: access == nil ? .placeholder : [])
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
            }
        }
        .kDrawerCard()
    }

    private func load() async {
        guard let chatID = answerer.chatID else { return }
        failed = false
        do {
            access = try await ChatsWire.askUnlessKept(.access, "/api/chat-bot/chats/\(ChatsWire.part(chatID))/access", query: ["bot_id": face.id])
            kept = access == nil
        } catch { if !Task.isCancelled { failed = true } }
    }
}

// MARK: - Chats with a bot

/// Its own conversations, then your chats it answers in.
struct ChatsWithBotSheet: View {
    let chat: BotChatState
    let open: (String) -> Void
    let openChat: (String) -> Void
    @State private var mine: [ChatBotChatsDTO.Chat] = []
    /// The desktop shows them on its own screen only.
    @State private var kept = ChatsWire.keeps(.chats)

    var body: some View {
        PartSheet(title: "Chats with \(chat.bot.name)") {
            SectionLabel(text: "With \(chat.bot.name)").padding(.leading, 4)
            VStack(spacing: 0) {
                ForEach(Array(chat.threads.enumerated()), id: \.element.id) { index, thread in
                    if index > 0 { RowLine(inset: 0) }
                    row("bubble.left", thread.title, thread.time, thread.id == chat.threadID ? "checkmark" : nil) { open(thread.id) }
                }
            }
            .kDrawerCard()
            if !mine.isEmpty {
                SectionLabel(text: "In your chats").padding(.leading, 4).padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(Array(mine.enumerated()), id: \.element.id) { index, one in
                        if index > 0 { RowLine(inset: 0) }
                        row("folder", one.title ?? "Chat", one.project ?? ChatFormat.listTime(one.updatedAt.map { Date(timeIntervalSince1970: $0) }), "arrow.up.right.square") { openChat(one.id) }
                    }
                }
                .kDrawerCard()
            } else if kept {
                HintLine(text: ChatBotWords.chatsOnDesktop(chat.bot.name), symbol: "desktopcomputer").padding(.horizontal, 4).padding(.top, 4)
            }
        }
        .task {
            do {
                let read: ChatBotChatsDTO? = try await ChatsWire.askUnlessKept(.chats, "/api/chat-bot/bots/\(ChatsWire.part(chat.botID))/chats")
                withAnimation(Motion.snappy) { mine = read?.chats ?? []; kept = read == nil }
            } catch {}
        }
    }

    private func row(_ symbol: String, _ title: String, _ line: String, _ mark: String?, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.inkDim).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink).lineLimit(1)
                    if !line.isEmpty { Text(line).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim) }
                }
                Spacer(minLength: 6)
                if let mark {
                    Image(systemName: mark).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(mark == "checkmark" ? Palette.goldText : Palette.inkDim)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
    }
}
