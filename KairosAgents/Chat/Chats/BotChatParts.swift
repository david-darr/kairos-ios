import SwiftUI

// The parts only a bot's chat has: its ••• menu (B-More), its quiet status line, Kip's one line of work and his gold
// notices (K-Chat), and the drawer of its other conversations. Everything else is a chat's own part.

nonisolated enum BotDrawerKind: String, Identifiable, Hashable, Sendable {
    case conversations, files, connectors, pause, archive
    var id: String { rawValue }
}

/// A bot's •••: the same glass menu as Chats. Kip is never paused or archived.
struct BotMoreMenu: View {
    let bot: Bot
    /// Kip's page as the round table: his settings are one sheet, and the look is a line in it.
    var table = false
    let fileCount: Int
    let conversations: Int
    let sample: Bool
    let choose: (Choice) -> Void

    enum Choice { case newConversation, conversations, find, files, inbox, routines, access, look, pause, resume, archive }

    private var waiting: Int { BotsStore.shared.needsCount(bot.id) }
    private var routines: Int { BotRoutineCount.of(bot.id) ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            PopupRow(symbol: "square.and.pencil", title: "New conversation") { choose(.newConversation) }
            if conversations > 1 {
                PopupRow(symbol: "bubble.left.and.bubble.right", title: "Conversations", detail: "\(conversations)") { choose(.conversations) }
            }
            PopupRow(symbol: "magnifyingglass", title: "Find in chat") { choose(.find) }
            PopupRow(symbol: "doc.on.doc", title: "Files in this chat", detail: fileCount > 0 ? "\(fileCount)" : nil) { choose(.files) }
            PopupDivider()
            PopupRow(symbol: "tray", title: "Inbox", detail: waiting > 0 ? "\(waiting)" : nil) { choose(.inbox) }
            PopupRow(symbol: "clock", title: "Routines", detail: routines > 0 ? "\(routines)" : nil) { choose(.routines) }
            if table {
                PopupRow(symbol: "slider.horizontal.3", title: "Kip's settings") { choose(.access) }
            } else {
                PopupRow(symbol: "lock.shield", title: "Access") { choose(.access) }
                PopupRow(symbol: "paintbrush", title: "Edit look") { choose(.look) }
            }
            if !bot.isKip {
                PopupDivider()
                if !sample {
                    if bot.status == .offline {
                        PopupRow(symbol: "play", title: "Resume \(bot.name)") { choose(.resume) }
                    } else {
                        PopupRow(symbol: "pause", title: "Pause \(bot.name)") { choose(.pause) }
                    }
                }
                PopupRow(symbol: "archivebox", title: "Archive \(bot.name)", role: .destructive) { choose(.archive) }
            }
        }
        .padding(.vertical, 6)
    }
}

/// How many routines a bot has, once they are read.
@MainActor
enum BotRoutineCount {
    static func of(_ botID: String) -> Int? {
        if Connection.shared.usesSampleData { return BotsStore.shared.routines(for: botID).count }
        let live = BotsRoutinesLive.shared
        guard live.isCurrent, live.routinesLoad == .loaded else { return nil }
        return live.routines(for: botID).count
    }

    /// When one of its routines last ran: "9:12 AM" today, else the day. nil when none has.
    static func lastRun(_ botID: String) -> String? {
        if Connection.shared.usesSampleData {
            let text = BotsStore.shared.routines(for: botID).map(\.lastRun).first { $0.hasPrefix("Last ran ") }
            return text.map { $0.replacingOccurrences(of: "Last ran today at ", with: "").replacingOccurrences(of: "Last ran ", with: "") }
        }
        let live = BotsRoutinesLive.shared
        let runs = live.routines(for: botID).compactMap { live.record($0)?.lastRun?.value }
        return runs.compactMap { $0.finishedAt?.date ?? $0.startedAt?.date }.max().map { ChatFormat.listTime($0) }
    }
}

/// Pause, resume and archive, as the bot's Limits page and the desktop's roster do them.
@MainActor
enum BotSwitch {
    /// The words to say afterwards.
    static func set(_ bot: Bot, on: Bool) async -> String {
        let live = BotsSettingsLive.shared
        await live.loadRecord(bot.id)
        guard let record = live.record(bot.id) else { return "\(bot.name) could not be read from your desktop." }
        let outcome = await live.patch(bot.id, ["enabled": on], revision: record.revision ?? 0,
                                       what: on ? "resuming it" : "pausing it", done: on ? "\(bot.name) is back at work." : "\(bot.name) is paused.")
        await BotsStore.shared.loadRoster()
        await ChatStore.shared.refreshHome()
        return outcome.text
    }

    /// nil when it is archived, else what went wrong.
    static func archive(_ bot: Bot) async -> String? {
        let store = BotsStore.shared
        guard store.liveMode else {
            store.archive(bot.id)
            return nil
        }
        guard let client = Connection.shared.client else { return "Your desktop is not connected." }
        do {
            _ = try await client.agentUpdate(bot.id, fields: ["hidden": true])
            await store.loadRoster()
            await ChatStore.shared.refreshHome()
            return nil
        } catch {
            return error.plainWords
        }
    }
}

/// "Waiting for you", "Scout is thinking": one quiet line, on the left with the replies.
struct BotStatusLine: View {
    let text: String
    let waiting: Bool

    var body: some View {
        HStack(spacing: 8) {
            CalmDot(color: waiting ? Palette.needs : Palette.working, size: 6)
            Text(text).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Kip's work as one line with its step (K-Chat). A tap opens the full list.
struct KipWorkRow: View {
    let steps: [StepLine]
    let notes: String
    @State private var open = false

    var body: some View {
        let current = steps.last(where: { !$0.done }) ?? steps.last
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(Motion.snappy) { open.toggle() } } label: {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.mini).tint(Palette.gold).frame(width: 16)
                    Text(current?.plainLabel(running: true) ?? "Working")
                        .font(KFont.ui(15.5, .medium, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text("Step \(steps.count)")
                        .font(KFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkDim)
                        .monospacedDigit()
                }
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .accessibilityHint(open ? "Hides the steps" : "Shows the steps")
            if open { WorkStrip(steps: steps, notes: notes, running: true).transition(.opacity) }
        }
        .padding(14)
        .kCard(radius: Radius.card)
    }
}

/// A notice of Kip's (K-Chat): gold-edged, its time in gold on top, its words, and what can be done about it.
/// A reminder can be done or moved to tomorrow while the desktop still has it waiting.
struct BotNoticeCard: View {
    let notice: ChatNotice
    let text: String
    let sample: Bool
    /// The desktop has this reminder open and it has rung: its buttons can do something.
    @State private var waiting = false
    @State private var busy = false
    @State private var settled: String?
    @State private var problem: String?

    private var heading: String { [notice.kind, notice.when].compactMap { $0 }.joined(separator: " · ") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            KipNoticeHeading(text: heading)
            MarkdownText(text: text, size: 16)
            if let settled {
                Label(settled, systemImage: "checkmark")
                    .font(KFont.ui(14, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkDim)
                    .transition(.opacity)
            } else if waiting {
                HStack(spacing: 8) {
                    action("Done", filled: true) { try await $0.kipReminderDone($1); return "Done" }
                    action("Remind me tomorrow", filled: false) { try await $0.kipReminderSnooze($1, minutes: 24 * 60); return "Kip will remind you tomorrow" }
                }
                .disabled(busy)
                .opacity(busy ? 0.5 : 1)
            }
            if let join = notice.join {
                Link(destination: join) {
                    Label("Join", systemImage: "video")
                        .font(KFont.ui(15, .medium, relativeTo: .subheadline))
                        .foregroundStyle(ChatsAccent.ink)
                        .padding(.horizontal, 15)
                        .frame(minHeight: 38)
                        .background(ChatsAccent.fill, in: Capsule())
                        .frame(minHeight: 44)
                }
            }
            if let problem { Text(problem).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.danger) }
        }
        .kipNotice()
        .task {
            guard let id = notice.reminderID, settled == nil else { return }
            if sample { waiting = true; return }
            guard let open = try? await Connection.shared.client?.kipReminders() else { return }
            // Answered elsewhere, moved on, or a repeating one (its next time is set already): nothing to press.
            let still = open.contains { $0.id == id && $0.fired == true }
            withAnimation(Motion.snappy) { waiting = still }
        }
    }

    private func action(_ title: String, filled: Bool, _ run: @escaping (APIClient, String) async throws -> String) -> some View {
        Button {
            Haptics.tap()
            guard let id = notice.reminderID else { return }
            busy = true
            problem = nil
            Task {
                defer { busy = false }
                if sample {
                    withAnimation(Motion.snappy) { settled = filled ? "Done" : "Kip will remind you tomorrow" }
                    return
                }
                do {
                    guard let client = Connection.shared.client else { throw APIError.notPaired }
                    let words = try await run(client, id)
                    withAnimation(Motion.snappy) { settled = words }
                } catch {
                    problem = error.plainWords
                }
            }
        } label: {
            Text(title)
                .font(KFont.ui(15, .medium, relativeTo: .subheadline))
                .foregroundStyle(filled ? ChatsAccent.ink : Palette.ink)
                .padding(.horizontal, 15)
                .frame(minHeight: 38)
                .background(filled ? AnyShapeStyle(ChatsAccent.fill) : AnyShapeStyle(Palette.ink.opacity(0.1)), in: Capsule())
                .frame(minHeight: 44)
        }
        .buttonStyle(PressStyle(scale: 0.96))
    }
}

/// The bot's other conversations: the same drawer as Files in this chat. A tap opens one here.
struct BotConversationsDrawer: View {
    let chat: BotChatState
    let open: (String) -> Void

    var body: some View {
        ChatDrawer(title: "Conversations", estimate: 480) {
            VStack(spacing: 0) {
                ForEach(Array(chat.threads.enumerated()), id: \.element.id) { index, thread in
                    if index > 0 { RowLine(inset: 14) }
                    Button { Haptics.tap(); open(thread.id) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(thread.title).font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                                Text(thread.preview.isEmpty ? "No messages yet" : thread.preview)
                                    .font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if thread.id == chat.threadID {
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.goldText)
                                    .accessibilityLabel("Open now")
                            } else {
                                Text(thread.time).font(KFont.ui(12.5, relativeTo: .caption)).foregroundStyle(Palette.inkFaint)
                            }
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
