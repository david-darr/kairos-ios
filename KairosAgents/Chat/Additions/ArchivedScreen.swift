import SwiftUI

/// The archived chats: search, by month, each one press from being back (P-Archive-list and its states).
struct ArchivedScreen: View {
    /// The project the screen opens on, or nil for all of them.
    let startProject: String?

    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var list: ArchiveListDTO?
    @State private var failed = false
    @State private var query = ""
    @State private var project: String?
    @State private var started = false
    @State private var deleting: ArchivedChatDTO?
    @State private var popups = ChatPopups()
    @State private var asked = 0
    @FocusState private var typing: Bool

    private var archive: ChatArchive { ChatArchive.shared }
    private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var items: [ArchivedChatDTO] { list?.items ?? [] }
    /// Nothing archived anywhere: no search field, no list.
    private var bare: Bool { failed && list == nil || (list != nil && (list?.total ?? 0) == 0) }
    private var projectName: String? { project.flatMap { id in list?.projects?.first { $0.id == id }?.name ?? ChatStore.shared.project(id)?.name } }

    private struct Ask: Equatable { var query: String; var project: String?; var changes: Int }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 90)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await load() }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .kScreen(glowAt: UnitPoint(x: 0.8, y: -0.05))
        .overlay { popup }
        .environment(popups)
        .actionNotice()
        .confirmationDialog("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let item = deleting { delete(item) } }
            Button("Keep it", role: .cancel) { deleting = nil }
        } message: {
            Text("The chat and its messages are removed from your desktop. This cannot be undone.")
        }
        .onAppear {
            guard !started else { return }
            started = true
            project = startProject
        }
        .task(id: Ask(query: words, project: project, changes: archive.changes)) {
            if list != nil, !words.isEmpty { try? await Task.sleep(for: .milliseconds(220)) }
            if !Task.isCancelled { await load() }
        }
        .onChange(of: ChatStore.shared.generation) { dismiss() }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 10) {
            ZStack {
                Text(projectName.map { "Archived in \($0)" } ?? "Archived")
                    .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .kGlass(Capsule())
                    .padding(.horizontal, 56)
                HStack {
                    GlassIconButton(symbol: "chevron.left", label: "Back") { dismiss() }
                    Spacer()
                    Button { Haptics.thud(); popups.open = .more } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressStyle(scale: 0.9))
                    .kGlass(Circle(), interactive: true)
                    .chatPopupSource(.header)
                    .disabled((list?.projects ?? []).isEmpty)
                    .accessibilityLabel("Show one project")
                }
            }
            if !bare { searchField }
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background { HeaderFade() }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.inkDim)
            TextField("", text: $query, prompt: Text("Search archived").foregroundStyle(Palette.inkFaint))
                .font(KFont.ui(16.5))
                .foregroundStyle(Palette.ink)
                .focused($typing)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("archived-search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .padding(.trailing, -12)
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 17)
        .frame(height: 46)
        .kGlass(Capsule())
        .onTapGesture { typing = true }
    }

    private var popup: some View {
        ChatPopupLayer(popups: popups, width: { _ in 264 }, label: { _ in "Projects" }) { _ in
            VStack(spacing: 0) {
                PopupRow(symbol: project == nil ? "checkmark" : "tray.full", title: "Every project") { choose(nil) }
                PopupDivider()
                ForEach(list?.projects ?? []) { one in
                    PopupRow(symbol: project == one.id ? "checkmark" : "folder", title: one.name ?? "Project", detail: one.count.map(String.init)) { choose(one.id) }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func choose(_ id: String?) {
        Haptics.select()
        popups.open = nil
        project = id
    }

    // MARK: What it shows

    @ViewBuilder
    private var content: some View {
        if list == nil, failed {
            state("exclamationmark.circle", "Could not read the archive", "Your chats are safe.", "Try again") { Task { await load() } }
        } else if list == nil {
            ForEach(0..<6, id: \.self) { ArchivedSkeleton(at: $0) }.accessibilityHidden(true)
            Text("Reading the archive").font(.system(size: 1)).opacity(0.01)
        } else if bare {
            state("archivebox", "Nothing is archived", "Hold a chat to archive it.")
        } else if items.isEmpty {
            if !words.isEmpty {
                state("magnifyingglass", "Nothing found", "Not in your archived chats.", "Search all chats") { router.sheet = .search }
            } else {
                state("folder", "Nothing is archived", "Not in this project.", "Every project") { project = nil }
            }
        } else if !words.isEmpty {
            ForEach(items, content: row)
        } else {
            ForEach(ArchiveWords.months(items)) { month in
                SectionLabel(text: month.label).padding(.leading, 4).padding(.top, month.id == ArchiveWords.months(items).first?.id ? 2 : 18).padding(.bottom, 2)
                ForEach(month.items, content: row)
            }
        }
    }

    private func row(_ item: ArchivedChatDTO) -> some View {
        ArchivedRow(item: item, open: { router.push(.chat(item.id)) }, restore: { restore(item) })
            .contextMenu {
                Button("Open", systemImage: "bubble.left") { router.push(.chat(item.id)) }
                Button("Restore", systemImage: "arrow.uturn.backward") { restore(item) }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = item }
            }
            .transition(.opacity.combined(with: .move(edge: .leading)))
    }

    private func state(_ symbol: String, _ title: String, _ line: String, _ button: String? = nil, _ run: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 66, height: 66)
                .kGlass(Circle())
                .padding(.bottom, 16)
            Text(title).font(KFont.ui(19, .semibold, relativeTo: .title3)).foregroundStyle(Palette.ink).multilineTextAlignment(.center)
            Text(line).font(KFont.ui(16)).foregroundStyle(Palette.inkDim).multilineTextAlignment(.center).padding(.top, 6)
            if let button { GlassWordButton(title: button) { Haptics.tap(); run() }.padding(.top, 18) }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 130)
    }

    // MARK: Reading and acting

    private func load() async {
        asked += 1
        let mine = asked
        do {
            let read: ArchiveListDTO = try await ChatsWire.ask("GET", "/api/chat-archive", query: ["q": words.isEmpty ? nil : words, "project": project])
            guard mine == asked else { return }
            withAnimation(Motion.snappy) { list = read; failed = false }
        } catch {
            guard mine == asked, !Task.isCancelled else { return }
            if list == nil { failed = true } else { ActionNotices.shared.show("Could not read the archive.", action: "Try again", failed: true) { Task { await load() } } }
        }
    }

    private func restore(_ item: ArchivedChatDTO) {
        Haptics.tap()
        Task { await archive.restore([item.id], title: item.name) }
    }

    private func delete(_ item: ArchivedChatDTO) {
        deleting = nil
        Task {
            let state = ChatStore.shared.modelChat(item.id)
            if await state.delete() {
                ActionNotices.shared.show("Chat deleted", symbol: "trash", seconds: 4)
                await archive.changed()
            } else {
                ActionNotices.shared.show(state.notice ?? "Could not delete that chat.", failed: true)
            }
        }
    }
}

struct ArchivedRow: View {
    let item: ArchivedChatDTO
    let open: () -> Void
    let restore: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    private var model: ChatRowModel? { item.modelEndpointId.flatMap { ChatStore.shared.rowModel(endpointID: $0) } }

    var body: some View {
        HStack(spacing: 4) {
            Button { Haptics.tap(); open() } label: {
                HStack(spacing: 12) {
                    mark
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.name).font(KFont.ui(16.5, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                            Spacer(minLength: 0)
                            if let model, item.bot == nil, !textSize.isAccessibilitySize { ChatRowModelName(model: model).font(KFont.ui(13, relativeTo: .footnote)) }
                        }
                        HStack(spacing: 7) {
                            if let project = item.project, !project.isEmpty { ProjectTag(name: project) }
                            Text(ArchiveWords.rowLine(item)).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).lineLimit(1)
                        }
                        if let model, item.bot == nil, textSize.isAccessibilitySize {
                            ChatRowModelName(model: model, widest: .infinity).font(KFont.ui(13, relativeTo: .footnote))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.985))
            Button(action: restore) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Palette.goldText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.9))
            .accessibilityLabel("Restore \(item.name)")
        }
        .padding(.leading, 2)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1).padding(.leading, 60) }
    }

    @ViewBuilder
    private var mark: some View {
        if let bot = item.bot {
            BotFace(bot: bot.bot, size: 46)
        } else {
            ChatRowMark(model: model)
        }
    }
}

struct ProjectTag: View {
    let name: String

    var body: some View {
        Text(name)
            .font(KFont.ui(12, .medium, relativeTo: .caption))
            .foregroundStyle(Palette.inkDim)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Palette.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .fixedSize()
    }
}

private struct ArchivedSkeleton: View {
    let at: Int

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(Palette.ink.opacity(0.06)).frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 9) {
                Capsule().fill(Palette.ink.opacity(0.2)).frame(width: [170, 210, 140, 190, 160, 200][at % 6], height: 11)
                Capsule().fill(Palette.ink.opacity(0.08)).frame(width: [102, 126, 84, 114, 96, 120][at % 6], height: 9)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Inside an archived chat

/// Over the prompt of an archived chat: when it went, and Restore.
struct ArchivedChatBar: View {
    let at: Double
    let restore: () async -> Void
    @State private var busy = false

    var body: some View {
        AboveBar(symbol: "archivebox", text: "Archived \(ArchiveWords.longDate(at))") {
            BarButton(title: "Restore", busy: busy) {
                busy = true
                Task { await restore(); busy = false }
            }
        }
    }
}

/// The capsule over the prompt: an icon, a line, and what can be done.
struct AboveBar<Buttons: View>: View {
    let symbol: String
    let text: String
    var failed = false
    @ViewBuilder var buttons: Buttons

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { line; Spacer(minLength: 4); buttons }
            VStack(alignment: .leading, spacing: 2) {
                line.padding(.top, 8)
                HStack(spacing: 8) { Spacer(minLength: 0); buttons }.padding(.bottom, 7)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 7)
        .frame(minHeight: 52)
        .kGlass(RoundedRectangle(cornerRadius: 26, style: .continuous), tint: Palette.glassTintStrong)
        .padding(.horizontal, 14)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }

    private var line: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(failed ? Palette.danger : Palette.inkDim)
                .frame(width: 18).accessibilityHidden(true)
            Text(text).font(KFont.ui(15.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct BarButton: View {
    let title: String
    var look: ChatBotWords.Button.Look = .glass
    var busy = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Text(title)
                .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                .foregroundStyle(look == .gold ? ChatsAccent.ink : look == .link ? Palette.goldText : Palette.ink)
                .lineLimit(1)
                .fixedSize()
                .opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView().controlSize(.small).tint(Palette.ink) } }
                .padding(.horizontal, look == .link ? 10 : 15)
                .frame(minHeight: 38)
                .background { if look == .gold { Capsule().fill(ChatsAccent.fill) } else if look == .glass { Capsule().fill(Palette.ink.opacity(0.07)).overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1)) } }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .disabled(busy)
    }
}

/// Search's last group: the archived chats that match what is typed.
struct ArchivedFound: View {
    let query: String
    @Binding var found: Int
    let open: (String) -> Void
    @State private var chats: [ArchivedChatDTO] = []

    private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !chats.isEmpty, !words.isEmpty {
                SectionLabel(text: "Archived").padding(.top, 16).padding(.bottom, 4)
                ForEach(chats) { chat in
                    Button { Haptics.select(); open(chat.id) } label: {
                        HStack(spacing: 13) {
                            Image(systemName: "archivebox")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Palette.inkDim)
                                .frame(width: 40, height: 40)
                                .background(Palette.ink.opacity(0.08), in: Circle())
                                .frame(width: 50, height: 50)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(chat.name).font(KFont.ui(16.5, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                                Text([chat.project, chat.archivedAt.map { ArchiveWords.longDate($0) }].compactMap { $0 }.joined(separator: " · "))
                                    .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.985))
                    .accessibilityIdentifier("search-archived-\(chat.id)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: words) {
            guard ChatArchive.shared.on, !words.isEmpty else { return set([]) }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let read: ArchiveListDTO? = try? await ChatsWire.ask("GET", "/api/chat-archive", query: ["q": words])
            if !Task.isCancelled { set(Array((read?.items ?? []).prefix(8))) }
        }
    }

    private func set(_ next: [ArchivedChatDTO]) {
        chats = next
        found = next.count
    }
}
