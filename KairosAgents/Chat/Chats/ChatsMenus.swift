import SwiftUI
import UIKit

// The ••• and + menus, the usage drawer, and the drawers ••• opens (spec section 3, "•••, + and the model").

/// What a popup over the chat is showing. One at a time.
nonisolated enum ChatPopupKind: Hashable, Sendable { case usage, more, plus, model, sections }

/// The drawers (bottom sheets) of a chat.
nonisolated enum ChatDrawerKind: String, Identifiable, Hashable, Sendable {
    case files, workspace, project, summary, compact, delete, connectors, bot, pickBot, botModels
    var id: String { rawValue }
}

// MARK: - •••

/// The ••• menu: New chat, Rename, Find in chat | Files in this chat (count), Workspace, Send to project |
/// Chat summary, Compact this chat | Delete, in red.
struct ChatMoreMenu: View {
    let fileCount: Int
    let canAct: Bool
    /// Who answers here ("Kairos" or a bot's name), where that can be changed; nil draws no row.
    var answers: String? = nil
    /// Archive, or Restore in an archived chat; nil draws no row.
    var archived: Bool? = nil
    let choose: (Choice) -> Void

    enum Choice { case newChat, rename, find, files, workspace, project, summary, compact, delete, bot, archive }

    var body: some View {
        VStack(spacing: 0) {
            PopupRow(symbol: "square.and.pencil", title: "New chat") { choose(.newChat) }
            PopupRow(symbol: "pencil", title: "Rename") { choose(.rename) }.disabled(!canAct)
            PopupRow(symbol: "magnifyingglass", title: "Find in chat") { choose(.find) }
            PopupDivider()
            if let answers { PopupRow(symbol: "person.2", title: "Bot", detail: answers) { choose(.bot) } }
            PopupRow(symbol: "doc.on.doc", title: "Files in this chat", detail: fileCount > 0 ? "\(fileCount)" : nil) { choose(.files) }
            PopupRow(symbol: "folder", title: "Workspace") { choose(.workspace) }.disabled(!canAct)
            PopupRow(symbol: "arrow.up.right.square", title: "Send to project") { choose(.project) }.disabled(!canAct)
            PopupDivider()
            PopupRow(symbol: "text.alignleft", title: "Chat summary") { choose(.summary) }.disabled(!canAct)
            PopupRow(symbol: "rectangle.compress.vertical", title: "Compact this chat") { choose(.compact) }.disabled(!canAct)
            PopupDivider()
            if let archived {
                PopupRow(symbol: archived ? "arrow.uturn.backward" : "archivebox", title: archived ? "Restore" : "Archive") { choose(.archive) }
            }
            PopupRow(symbol: "trash", title: "Delete", role: .destructive) { choose(.delete) }.disabled(!canAct)
        }
        .padding(.vertical, 6)
    }
}

// MARK: - +

/// The + menu: Camera, Photos, Files, a line, Connectors. 52 pt rows, labels at 18. No tool tiles.
struct ChatPlusMenu: View {
    /// A room has no connectors of its own.
    var connectors = true
    let choose: (Choice) -> Void
    enum Choice { case camera, photos, files, connectors }

    var body: some View {
        VStack(spacing: 0) {
            PopupRow(symbol: "camera", title: "Camera", height: 52) { choose(.camera) }
            PopupRow(symbol: "photo.on.rectangle", title: "Photos", height: 52) { choose(.photos) }
            PopupRow(symbol: "paperclip", title: "Files", height: 52) { choose(.files) }
            if connectors {
                PopupDivider()
                PopupRow(symbol: "square.grid.2x2", title: "Connectors", height: 52) { choose(.connectors) }
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Usage

/// The usage drawer from the header's ring: the same row as Home's Model usage, for this chat's model only. Centred,
/// equal space above and below it.
struct ChatUsagePanel: View {
    let reading: ChatUsageReading?
    let modelLine: String
    let loading: Bool

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                ChatUsageRing(percent: reading?.week?.percent, size: 48, line: 3.5, showsNumber: false)
                ChatUsageRing(percent: reading?.ring, size: 36, line: 3.5, showsNumber: false)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(modelLine)
                    .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                if let reading, !reading.isEmpty {
                    ForEach(reading.lines, id: \.label) { window in
                        Text(line(window.label, window.percent, window.reset))
                            .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                } else {
                    Text(loading ? "Reading usage…" : "No usage reading for this model.")
                        .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(height: 92)
        .accessibilityElement(children: .combine)
    }

    private func line(_ name: String, _ value: Double?, _ reset: Date?) -> String {
        var out = "\(name) · " + (value.map { "\(Int($0.rounded()))% used" } ?? "no reading")
        if let reset { out += " · resets " + reset.formatted(.relative(presentation: .named)) }
        return out
    }
}

// MARK: - Connectors

/// Connectors (from +): one card listing the account's connectors with their logos, names and state, Reconnect on any
/// that need it, then "Add or manage connectors", which opens Settings › Connectors.
struct ConnectorsDrawer: View {
    /// The chat whose connectors are switched; nil before its first message (then the list only shows).
    let sessionID: String?
    let manage: () -> Void
    @State private var items: [ChatConnector]?
    @State private var groups: ConnectorGroupsDTO?
    /// The chat's list: nil means every ordinary connector (enabled_integration_ids).
    @State private var chatIDs: [String]?
    @State private var saving = false
    @State private var reconnecting: String?
    @State private var problem: String?
    @State private var told: String?

    var body: some View {
        ChatDrawer(title: "Connectors", estimate: 460) {
            if let items, !items.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Palette.line.frame(height: 1).padding(.leading, 62) }
                        row(item)
                    }
                }
                .kDrawerCard()
            } else if items != nil {
                DrawerUnavailable(line: "No connectors yet.")
            } else if let problem {
                DrawerUnavailable(line: problem, action: ("Try again", { Task { await load() } }))
            } else {
                ProgressView().tint(Palette.gold).frame(maxWidth: .infinity).padding(.vertical, 30)
            }
            if let told {
                Text(told).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
            }
            Button(action: manage) {
                HStack {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(Palette.inkDim)
                    Text("Add or manage connectors").font(KFont.ui(16.5)).foregroundStyle(Palette.ink)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.inkFaint)
                }
                .padding(.horizontal, 16)
                .frame(height: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .kDrawerCard()
        }
        .task { await load() }
    }

    private func row(_ item: ChatConnector) -> some View {
        HStack(spacing: 12) {
            ConnectorMark(name: item.name, mark: item.mark, color: item.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                Text(item.line).font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(item.needsSignIn ? Palette.danger : Palette.inkFaint)
            }
            Spacer(minLength: 8)
            if let onHere = item.onHere, item.toggles, !item.needsSignIn {
                Toggle(isOn: Binding(get: { onHere }, set: { turn(item, on: $0) })) { EmptyView() }
                    .labelsHidden()
                    .tint(Palette.gold)
                    .disabled(saving)
                    .accessibilityLabel("\(item.name) in this chat")
            }
            if item.needsSignIn {
                Button {
                    reconnect(item)
                } label: {
                    if reconnecting == item.id { ProgressView().controlSize(.small).tint(Palette.goldText) } else { Text("Reconnect") }
                }
                .disabled(reconnecting != nil)
                    .font(KFont.ui(14, .semibold, relativeTo: .footnote))
                    .foregroundStyle(Palette.goldText)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Palette.gold.opacity(0.14), in: Capsule())
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func load() async {
        problem = nil
        guard let client = Connection.shared.client else {
            problem = "Connect to your desktop to see your connectors."
            return
        }
        do {
            let read = try await client.connectorGroups()
            groups = read
            if let sessionID {
                chatIDs = try await client.chatSession(sessionID).enabledIntegrationIds
                items = ChatConnector.list(read, chatIDs: .some(chatIDs))
            } else {
                items = ChatConnector.list(read)
            }
        } catch {
            problem = error.plainWords
        }
    }

    /// Reconnect: the desktop makes the provider's sign-in link and the phone opens it in Safari. Its last step returns
    /// to the desktop's own address, which a phone cannot reach yet, so the line says where to finish if it stops there.
    /// A desktop without the route keeps the plain line.
    private func reconnect(_ item: ChatConnector) {
        guard let accountID = item.reconnectID, let client = Connection.shared.client else {
            told = ChatsGaps.reconnect
            return
        }
        reconnecting = item.id
        Task {
            defer { reconnecting = nil }
            do {
                guard let answer = try await client.connectorReconnect(accountID: accountID) else {
                    told = ChatsGaps.reconnect
                    return
                }
                if answer.signedIn == true {
                    told = "\(item.name) is signed in."
                    await load()
                } else if let link = answer.signInUrl, let url = URL(string: link), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                    await UIApplication.shared.open(url)
                    told = "Sign in to \(item.name) in Safari. If the last step does not finish, finish on your computer in Settings › Connectors."
                } else {
                    told = ChatsGaps.reconnect
                }
            } catch {
                told = error.plainWords
            }
        }
    }

    /// POST /api/sessions/{id}/integrations with the new list. The desktop refuses while a reply is running.
    private func turn(_ item: ChatConnector, on: Bool) {
        guard let sessionID, let client = Connection.shared.client, let groups, let all = items else { return }
        let next = ChatConnector.turning(item, on: on, chatIDs: chatIDs, all: all)
        let before = chatIDs
        chatIDs = next
        items = ChatConnector.list(groups, chatIDs: .some(next))
        Haptics.select()
        saving = true
        Task {
            defer { saving = false }
            do {
                try await client.chatSetIntegrations(sessionID, ids: next)
                told = nil
            } catch {
                chatIDs = before
                items = ChatConnector.list(groups, chatIDs: .some(before))
                told = error.plainWords
            }
        }
    }
}

/// A connector's logo on a white 34 pt tile with 10 pt corners, so dark marks read in every look.
/// A product with no bundled logo shows its first letter in its brand colour.
struct ConnectorMark: View {
    let name: String
    let mark: String?
    let color: String?

    var body: some View {
        let logo = BrandLogo.of(mark, name)
        let brand = (logo?.color ?? color.flatMap(Self.hex)).map { Color(hex: $0) } ?? Color(hex: 0x6B6257)
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white)
            if let logo {
                Image(logo.asset).renderingMode(.template).resizable().scaledToFit()
                    .foregroundStyle(brand).padding(7)
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(brand)
            }
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }

    nonisolated static func hex(_ text: String) -> UInt32? {
        let digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard digits.count == 6 else { return nil }
        return UInt32(digits, radix: 16)
    }
}

// MARK: - Send to project

/// Send to project: only the projects (name and chat count) and New project. No explanation line (David).
struct SendToProjectDrawer: View {
    let chat: ModelChatState
    let done: (String?) -> Void
    @State private var naming = false
    @State private var newName = ""
    @State private var working = false

    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        ChatDrawer(title: "Send to project", estimate: 420) {
            VStack(spacing: 0) {
                ForEach(Array(store.projects.enumerated()), id: \.element.id) { index, project in
                    if index > 0 { Palette.line.frame(height: 1).padding(.leading, 52) }
                    Button { move(to: project.id) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder.fill").foregroundStyle(Palette.goldText).frame(width: 24)
                            Text(project.name).font(KFont.ui(16.5)).foregroundStyle(Palette.ink).lineLimit(1)
                            Spacer()
                            Text(chatCount(project.id)).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.98))
                }
                if !store.projects.isEmpty { Palette.line.frame(height: 1).padding(.leading, 52) }
                if naming {
                    HStack(spacing: 10) {
                        TextField("Project name", text: $newName)
                            .font(KFont.ui(16.5))
                            .submitLabel(.done)
                            .onSubmit(makeProject)
                        Button("Make", action: makeProject)
                            .font(KFont.ui(15, .semibold))
                            .foregroundStyle(Palette.goldText)
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || working)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                } else {
                    Button { naming = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus").foregroundStyle(Palette.inkDim).frame(width: 24)
                            Text("New project").font(KFont.ui(16.5)).foregroundStyle(Palette.ink)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.98))
                }
            }
            .kDrawerCard()
            .disabled(working)
        }
    }

    private func chatCount(_ projectID: String) -> String {
        let count = store.conversations.filter { $0.projectID == projectID }.count
        return count == 1 ? "1 chat" : "\(count) chats"
    }

    private func move(to projectID: String) {
        guard let id = chat.id else { return }
        working = true
        Task {
            let problem = await store.move(chat: id, toProject: projectID)
            working = false
            done(problem)
        }
    }

    private func makeProject() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        working = true
        Task {
            do {
                let made = try await store.createProject(name: name, instructions: "")
                working = false
                move(to: made.id)
            } catch {
                working = false
                done(error.plainWords)
            }
        }
    }
}

// MARK: - Summary

/// Chat summary: one paragraph, then Decided and Still open (as the desktop writes them), then Copy and Ask a follow-up.
struct SummaryDrawer: View {
    let chat: ModelChatState
    let followUp: () -> Void
    @State private var text: String?
    @State private var problem: String?
    @State private var working = true

    var body: some View {
        ChatDrawer(title: "Chat summary", estimate: 420) {
            if working {
                HStack(spacing: 10) {
                    ProgressView().tint(Palette.gold)
                    Text("Writing the summary").font(KFont.ui(15.5)).foregroundStyle(Palette.inkDim)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            } else if let text {
                MarkdownText(text: text, size: 16)
                    .padding(16)
                    .kDrawerCard()
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = text
                        Haptics.success()
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(KFont.ui(15.5, .medium))
                            .foregroundStyle(Palette.ink)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Palette.ink.opacity(0.08), in: Capsule())
                    }
                    Button(action: followUp) {
                        Text("Ask a follow-up")
                            .font(KFont.ui(15.5, .semibold))
                            .foregroundStyle(ChatsAccent.ink)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(ChatsAccent.fill, in: Capsule())
                    }
                }
                .buttonStyle(PressStyle(scale: 0.97))
            } else {
                DrawerUnavailable(line: problem ?? "The summary could not be made.", action: ("Try again", { load(refresh: false) }))
            }
        }
        .task { if text == nil { load(refresh: false) } }
    }

    private func load(refresh: Bool) {
        working = true
        Task {
            do {
                text = try await chat.summary(refresh: refresh)
                problem = nil
            } catch {
                text = nil
                problem = error.plainWords
            }
            working = false
        }
    }
}

// MARK: - Compact

/// Compact this chat: one line on what happens, the meter for now, and Compact.
/// The board also draws "After about 22%": no route estimates that, so the drawer says it in words instead.
struct CompactDrawer: View {
    let chat: ModelChatState
    let done: (Bool) -> Void
    @State private var working = false
    /// GET .../context/compact-estimate; nil while unread or on a desktop without it.
    @State private var estimate: CompactEstimateDTO?

    private var now: Double? {
        if let estimate, estimate.available == true, let percent = estimate.percentNow { return percent }
        return chat.contextPercent
    }

    var body: some View {
        ChatDrawer(title: "Compact this chat", estimate: 340) {
            Text("Kairos replaces the older messages with a summary, so the chat has room again. Recent messages stay as they are.")
                .font(KFont.ui(15.5, relativeTo: .subheadline))
                .foregroundStyle(Palette.inkDim)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Now").font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink)
                    Spacer()
                    Text(now.map { "\(Int($0.rounded()))% of context" } ?? "Not reported")
                        .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).monospacedDigit()
                }
                meter(now ?? 0)
                if let estimate, estimate.available == true, let after = estimate.percentAfter {
                    HStack {
                        Text("After").font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink)
                        Spacer()
                        Text("about \(Int(after.rounded()))%")
                            .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.goldText).monospacedDigit()
                    }
                    .padding(.top, 4)
                    meter(after)
                    if estimate.canCompact == false {
                        Text("There is not enough new conversation to fold yet.")
                            .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                    }
                } else {
                    Text("After: much less, about the size of the summary.")
                        .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
            }
            .padding(16)
            .kDrawerCard()
            Button {
                working = true
                Task {
                    let ok = await chat.compact()
                    working = false
                    done(ok)
                }
            } label: {
                HStack(spacing: 8) {
                    if working { ProgressView().tint(ChatsAccent.ink) }
                    Text(working ? "Compacting" : "Compact")
                }
                .font(KFont.ui(16.5, .semibold))
                .foregroundStyle(ChatsAccent.ink)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(ChatsAccent.fill, in: Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .disabled(working || estimate?.canCompact == false)
        }
        .task {
            guard let id = chat.id, !chat.isSample, let client = Connection.shared.client else { return }
            estimate = try? await client.compactEstimate(sessionID: id)
        }
    }

    private func meter(_ percent: Double) -> some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.ink.opacity(0.1))
                Capsule().fill(Palette.gold).frame(width: box.size.width * min(1, max(0, percent / 100)))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

// MARK: - Delete

/// Delete: a drawer titled with the chat's name, one line on what goes and that it cannot be undone, then Delete chat
/// (red) and Cancel.
struct DeleteDrawer: View {
    let title: String
    let delete: () -> Void
    let cancel: () -> Void

    var body: some View {
        ChatDrawer(title: "Delete “\(title)”?", estimate: 280) {
            Text("The chat, its messages and the files made in it go from your desktop. This can't be undone.")
                .font(KFont.ui(15.5, relativeTo: .subheadline))
                .foregroundStyle(Palette.inkDim)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Button(role: .destructive, action: delete) {
                Text("Delete chat")
                    .font(KFont.ui(16.5, .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Palette.hangUp, in: Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            QuietButton(title: "Cancel", action: cancel)
        }
    }
}

// MARK: - Files in this chat

/// Files in this chat: "Made in this chat" and "You added", each a card of rows with a 44 pt thumbnail (the file type
/// in gold on a tile), the name, and its kind and size. Tapping a row opens the viewer at that file.
/// The board also shows each file's time: ChatFile carries none, so the line has kind and size only.
struct FilesDrawer: View {
    let files: [ChatFile]
    /// The chat, to read when each file came and who made it (GET /api/chat/files); nil before the first message.
    var sessionID: String? = nil
    /// The rest the desktop holds for this chat, once read: when each came and who made it.
    var library = ChatLibrary.More()
    var read: () async -> Void = {}
    let open: (ChatFile) -> Void
    /// By the file's link: when it came, and "sent", "model" or "generated".
    @State private var known: [String: (time: Date?, origin: String?)] = [:]

    var body: some View {
        let made = files.filter(isMade)
        let added = files.filter { !isMade($0) }
        ChatDrawer(title: "Files in this chat", estimate: 520) {
            if files.isEmpty {
                DrawerUnavailable(line: "This chat has no files yet.")
            }
            if !made.isEmpty { group("Made in this chat", made) }
            if !added.isEmpty { group("You added", added) }
        }
        .task { await read() }
        .task { await readTimes() }
    }

    private func isMade(_ file: ChatFile) -> Bool {
        if let origin = known[file.id]?.origin ?? library.origins[file.id] { return origin != "sent" }
        return file.id.hasPrefix("/generated-files/") || file.id.hasPrefix("/generated-images/")
    }

    private func line(_ file: ChatFile) -> String {
        var parts = [FileTypeTile.line(file)]
        if file.missing { parts = ["No longer on your desktop"] }
        if let time = known[file.id]?.time ?? library.times[file.id] { parts.append(FilesDrawer.when(time)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "3:40 PM" today, "Yesterday", then "Dec 12".
    static func when(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func readTimes() async {
        guard let sessionID, let client = Connection.shared.client,
              let rows = try? await client.chatFiles(sessionId: sessionID) else { return }
        var found: [String: (time: Date?, origin: String?)] = [:]
        for row in rows {
            guard let url = row.url else { continue }
            found[url] = (row.createdAt.map { Date(timeIntervalSince1970: $0) }, row.origin)
        }
        known = found
    }

    private func group(_ title: String, _ items: [ChatFile]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: title)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, file in
                    if index > 0 { Palette.line.frame(height: 1).padding(.leading, 72) }
                    Button { open(file) } label: {
                        HStack(spacing: 12) {
                            FileTypeTile(file: file, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name).font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                                Text(line(file)).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.98))
                }
            }
            .kDrawerCard()
        }
    }
}

/// A file's type in gold on a tile (CSV, SVG, PY, PDF), or the picture itself for a photo already on the phone.
struct FileTypeTile: View {
    let file: ChatFile
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.gold.opacity(0.14))
            if file.kind == .image, let data = file.local ?? file.poster, let picture = UIImage(data: data) {
                Image(uiImage: picture).resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Text(file.ext.isEmpty ? "FILE" : String(file.ext.prefix(4)))
                    .font(KFont.ui(size * 0.27, .semibold, relativeTo: .caption2))
                    .foregroundStyle(Palette.goldText)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    nonisolated static func line(_ file: ChatFile) -> String {
        var parts = [ChatLibrary.word(file) ?? file.label(at: 0).components(separatedBy: " ").first ?? "File"]
        if let size = file.size { parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        return parts.joined(separator: " · ")
    }
}
