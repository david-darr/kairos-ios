import SwiftUI

// Kip's Inbox (every notice in one list, as on the desktop's kipMore.js), his saved reply drafts, and the morning brief as
// it stands in his chat.
//
// - GET /api/front-desk/notices?filter=, POST /notices/read, /notices/{key}/snooze, /notices/{key}/hide
//   (services/kip_notices.py; 404 while the desktop has kip_notices off: the row that opens the Inbox is not drawn).
// - GET /api/front-desk/drafts, POST /drafts/{id}/send, DELETE /drafts/{id} (services/front_desk_drafts.py).
// - POST /api/front-desk/brief/rows/{id}/draft asks Kip to write one.

// MARK: - From the desktop

nonisolated struct KipInboxDTO: Decodable, Sendable {
    var filter: String?
    var notices: [KipInboxNotice]
    var counts: [String: Int]?
    var unread: Int?
}

nonisolated struct KipInboxNotice: Decodable, Hashable, Sendable, Identifiable {
    var key: String
    /// "needs", "update", "reminder", "idea" or "morning".
    var kind: String
    var label: String?
    var title: String?
    var detail: String?
    var timeLabel: String?
    var unread: Bool?
    var reminderId: String?
    /// A step that waits for the person's answer (kip_notices.py: _waiting), not one of Kip's own cards. It cannot be
    /// hidden, and it leaves the list once it is answered in the Bots Inbox on the desktop.
    var waiting: Bool?

    var id: String { key }

    /// Where a waiting step is answered: this page has no buttons for it.
    var answerNote: String? { waiting == true ? "This is waiting for your answer. Answer it on your desktop, in Inbox under Bots." : nil }

    /// Mark everything read, as the desktop does it: a waiting step stays unread until it is opened.
    static func allRead(_ notices: [KipInboxNotice]) -> [KipInboxNotice] {
        notices.map { notice in
            var notice = notice
            if notice.waiting != true { notice.unread = false }
            return notice
        }
    }

    var symbol: String {
        switch kind {
        case "needs": "exclamationmark.bubble"
        case "reminder": "bell"
        case "idea": "lightbulb"
        case "morning": "sun.max"
        default: "tray"
        }
    }
}

/// A reply Kip wrote and saved. Nothing is sent before the person says so.
nonisolated struct KipDraftDTO: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var to: String?
    var subject: String?
    var body: String?
    /// The brief row it answers.
    var sourceRow: String?
    /// "draft" or "sent".
    var status: String?
}

nonisolated struct KipDraftsDTO: Decodable, Sendable { var drafts: [KipDraftDTO] }

/// The morning brief's card (front_desk_brief.py): what Kip says, then each thing with its reason and one button.
nonisolated struct KipBrief: Hashable, Sendable {
    nonisolated struct Row: Hashable, Sendable, Identifiable {
        var id: String
        var text: String
        var note: String
        /// "draft", "open_url" or "open_thread".
        var action: String?
        var label: String
        var target: String
    }
    nonisolated struct Section: Hashable, Sendable, Identifiable {
        var id: String
        var label: String
        var rows: [Row]
    }

    var lead: String
    var date: String?
    var sections: [Section]

    init?(_ data: JSONValue?) {
        guard let data else { return nil }
        func words(_ key: String, _ from: JSONValue? = nil) -> String { KipWire.field(from ?? data, key)?.string ?? "" }
        lead = [words("greeting"), words("morning_line")].filter { !$0.isEmpty }.joined(separator: " ")
        date = words("date_label").isEmpty ? nil : words("date_label")
        let order = ["needs", "day", "mail", "ideas"]
        sections = (KipWire.field(data, "sections")?.array ?? []).compactMap { section in
            let id = words("id", section)
            // Routine runs are not something to read in a chat: Kip's page lists them.
            guard order.contains(id) else { return nil }
            let rows: [Row] = (KipWire.field(section, "rows")?.array ?? []).prefix(6).compactMap { row in
                guard !words("text", row).isEmpty else { return nil }
                let action = (KipWire.field(row, "actions")?.array ?? []).first { ["draft", "open_url", "open_thread"].contains(words("kind", $0)) }
                let kind = action.map { words("kind", $0) }
                let label = action.map { words("label", $0) } ?? ""
                return Row(id: words("id", row), text: words("text", row), note: words("note", row), action: kind,
                           label: label.isEmpty ? (kind == "draft" ? "Draft a reply" : "Open") : label, target: action.map { words("arg", $0) } ?? "")
            }
            return rows.isEmpty ? nil : Section(id: id, label: words("label", section), rows: rows)
        }
        .sorted { (order.firstIndex(of: $0.id) ?? 9) < (order.firstIndex(of: $1.id) ?? 9) }
        if lead.isEmpty && sections.isEmpty { return nil }
        if lead.isEmpty { lead = "Here is where things stand." }
    }
}

extension APIClient {
    func kipInbox(_ filter: String) async throws -> KipInboxDTO? {
        try await APIClient.unlessMissing { try await get("/api/front-desk/notices", query: ["filter": filter]) }
    }

    /// Read these notices, or every one with no keys.
    func kipInboxRead(_ keys: [String]?) async throws {
        try await call("POST", "/api/front-desk/notices/read", json: keys.map { ["keys": $0] } ?? [:])
    }

    func kipInboxSnooze(_ key: String, minutes: Int) async throws {
        try await call("POST", "/api/front-desk/notices/" + KipWire.segment(key) + "/snooze", json: ["minutes": minutes])
    }

    func kipInboxHide(_ key: String) async throws {
        try await call("POST", "/api/front-desk/notices/" + KipWire.segment(key) + "/hide", json: [:])
    }

    /// Done on a notice: its reminder first, then the notice. The desktop answers 404 for a reminder that is no longer
    /// open (kip_reminders.py: _change), because it was finished on its card or on Today; the notice still goes.
    func kipInboxDone(_ notice: KipInboxNotice) async throws {
        if let id = notice.reminderId {
            _ = try await APIClient.unlessMissing { try await kipReminderDone(id) }
        }
        try await kipInboxHide(notice.key)
    }

    func kipDrafts() async throws -> [KipDraftDTO] {
        let answer: KipDraftsDTO = try await get("/api/front-desk/drafts")
        return answer.drafts
    }

    func kipDraftAsk(row: String) async throws {
        try await call("POST", "/api/front-desk/brief/rows/" + KipWire.segment(row) + "/draft", json: [:])
    }

    func kipDraftSend(_ id: String) async throws {
        try await call("POST", "/api/front-desk/drafts/" + KipWire.segment(id) + "/send", json: [:])
    }

    func kipDraftDiscard(_ id: String) async throws {
        try await call("DELETE", "/api/front-desk/drafts/" + KipWire.segment(id), json: nil)
    }
}

// MARK: - The Inbox

struct KipInboxScreen: View {
    let live = KipLive.shared
    let store = BotsStore.shared
    @State private var filter = "all"
    /// The notice open for its detail and buttons.
    @State private var open: String?

    private static let filters = [("all", "All"), ("needs", "Needs you"), ("reminders", "Reminders"), ("ideas", "Ideas")]

    var body: some View {
        BotsPage("Inbox", subtitle: "Kip", live: true) {
            if live.inboxUnread > 0 {
                GlassIconButton(symbol: "checkmark", label: "Mark everything read") { live.readAll(say: store.say) }
            }
        } content: {
            ChipPicker(items: Self.filters.map(\.0), isOn: { $0 == filter }, title: { id in Self.filters.first { $0.0 == id }?.1 ?? id }) { filter = $0; open = nil }
            BotsLoadNote(state: live.inboxLoad, waiting: "Reading Kip's Inbox from your desktop.") { Task { await live.loadInbox() } }
            let shown = live.inbox(filter)
            if live.inboxLoad == .loaded, shown.isEmpty {
                EmptyNote(text: filter == "all" ? "No notices yet." : "None here.", symbol: "tray").kCard(radius: Radius.card)
            }
            if !shown.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, notice in
                        if index > 0 { RowLine(inset: 62) }
                        row(notice)
                    }
                }
                .kCard(radius: Radius.card)
            }
        }
        .refreshable { await live.loadInbox() }
        .task(id: BotsStore.connectionKey) { await live.loadInbox() }
    }

    private func row(_ notice: KipInboxNotice) -> some View {
        let isOpen = open == notice.key
        let new = notice.unread == true
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                Haptics.select()
                withAnimation(Motion.snappy) { open = isOpen ? nil : notice.key }
                if new { live.read(notice) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: notice.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(new ? Palette.onGold : Palette.goldText)
                        .frame(width: 34, height: 34)
                        .background(new ? AnyShapeStyle(Palette.gold) : AnyShapeStyle(Palette.ink.opacity(0.07)), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(notice.title ?? notice.label ?? "").font(KFont.ui(15.5, new ? .semibold : .regular)).foregroundStyle(Palette.ink)
                            .lineLimit(isOpen ? nil : 2).multilineTextAlignment(.leading)
                        Text([notice.label, notice.timeLabel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .accessibilityLabel([notice.title, notice.label, notice.timeLabel, new ? "Unread" : nil].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(isOpen ? "Closes it" : "Opens it")
            if isOpen {
                VStack(alignment: .leading, spacing: 10) {
                    if let detail = notice.detail, !detail.isEmpty {
                        Text(detail).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).fixedSize(horizontal: false, vertical: true)
                    }
                    if let note = notice.answerNote {
                        Text(note).font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).fixedSize(horizontal: false, vertical: true)
                    }
                    FlowLayout(spacing: 8) {
                        if notice.reminderId != nil { PillButton(title: "Done", look: .filled) { live.settle(notice, .done, say: store.say) } }
                        PillButton(title: "Not now") { live.settle(notice, .later, say: store.say) }
                        if notice.kind == "idea" { PillButton(title: "Hide") { live.settle(notice, .hide, say: store.say) } }
                    }
                    .disabled(live.isBusy("notice|" + notice.key))
                }
                .padding(.leading, 46)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// On Kip's Today: the way to his Inbox, and the replies he wrote that wait to be read.
struct KipInboxRows: View {
    let live = KipLive.shared
    @State private var reading: KipDraftDTO?

    var body: some View {
        if live.hasInbox {
            NavigationLink(value: BotsRoute.kipInbox) { NavRow(title: "Inbox", symbol: "tray", badge: live.inboxUnread) }
                .buttonStyle(PressStyle(scale: 0.98))
                .kCard(radius: 22)
        }
        if !live.openDrafts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Replies Kip wrote").padding(.leading, 4)
                VStack(spacing: 0) {
                    ForEach(Array(live.openDrafts.enumerated()), id: \.element.id) { index, draft in
                        if index > 0 { RowLine(inset: 14) }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(draft.subject ?? "A reply").font(KFont.ui(15.5)).foregroundStyle(Palette.ink).lineLimit(1)
                                Text("To \(draft.to ?? "")").font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            PillButton(title: "Open draft") { reading = draft }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                    }
                }
                .kCard(radius: 22)
            }
            .sheet(item: $reading) { KipDraftDrawer(draft: $0) }
        }
    }
}

// MARK: - A draft

/// A reply Kip wrote: who it goes to and every word of it, then Send (asked once more), Copy and Discard.
struct KipDraftDrawer: View {
    let draft: KipDraftDTO
    let live = KipLive.shared
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    @State private var problem: String?

    var body: some View {
        ChatDrawer(title: "Kip's draft", estimate: 460) {
            VStack(alignment: .leading, spacing: 12) {
                line("To", draft.to)
                line("Subject", draft.subject)
                Palette.line.frame(height: 1)
                Text(draft.body ?? "").font(KFont.ui(16)).foregroundStyle(Palette.ink).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kDrawerCard()
            if let problem { Text(problem).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.danger) }
            let busy = live.isBusy("draft|" + draft.id)
            HStack(spacing: 8) {
                PillButton(title: "Send", look: .main, wide: true) { asking = true }
                PillButton(title: "Copy") {
                    UIPasteboard.general.string = draft.body
                    Haptics.tap()
                }
                PillButton(title: "Discard", look: .danger) { act(send: false) }
            }
            .disabled(busy)
            .opacity(busy ? 0.5 : 1)
        }
        .alert("Send this reply?", isPresented: $asking) {
            Button("Cancel", role: .cancel) {}
            Button("Send") { act(send: true) }
        } message: {
            Text("It goes to \(draft.to ?? "them") from your email account.")
        }
    }

    private func line(_ label: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).frame(width: 54, alignment: .leading)
            Text(value ?? "").font(KFont.ui(15, .medium)).foregroundStyle(Palette.ink).textSelection(.enabled)
        }
    }

    private func act(send: Bool) {
        problem = nil
        Task {
            if let why = await live.finish(draft, send: send) { problem = why } else { dismiss() }
        }
    }
}

// MARK: - The brief in Kip's chat

/// Kip's morning brief: gold-edged like his other notices, what he says, then each thing with at most one button.
struct KipBriefCard: View {
    let brief: KipBrief
    /// A turn of Kip's is running: when it ends, a reply he was asked to draft is there to open.
    let working: Bool
    let live = KipLive.shared
    @Environment(\.openURL) private var openURL
    @Environment(AppRouter.self) private var router: AppRouter?
    @State private var reading: KipDraftDTO?
    @State private var asked: Set<String> = []
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Palette.gold).frame(width: 7, height: 7)
                Text(["Morning brief", brief.date].compactMap { $0 }.joined(separator: " · ").uppercased())
                    .font(KFont.ui(12.5, .semibold, relativeTo: .caption)).tracking(1.2).foregroundStyle(Palette.goldText)
            }
            Text(brief.lead).font(KFont.ui(16)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            ForEach(brief.sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    Text(section.label).font(KFont.ui(13.5, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    ForEach(section.rows) { row($0) }
                }
            }
            if let problem { Text(problem).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.danger) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.gold.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.needs.opacity(0.55), lineWidth: 1))
        .sheet(item: $reading) { KipDraftDrawer(draft: $0) }
        .task(id: working) { if !working { await live.loadDrafts() } }
    }

    private func row(_ row: KipBrief.Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.text).font(KFont.ui(15.5)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            if !row.note.isEmpty {
                Text(row.note).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).fixedSize(horizontal: false, vertical: true)
            }
            switch row.action {
            case "draft":
                if let draft = live.draft(for: row.id) {
                    if draft.status == "sent" {
                        Label("Sent", systemImage: "checkmark").font(KFont.ui(14, .medium, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    } else {
                        PillButton(title: "Open draft", look: .main) { reading = draft }
                    }
                } else if asked.contains(row.id), working {
                    Text("Kip is writing it").font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                } else {
                    PillButton(title: row.label) { ask(row) }.disabled(working)
                }
            case "open_url":
                if let url = URL(string: row.target), ["http", "https"].contains(url.scheme) { PillButton(title: row.label) { openURL(url) } }
            case "open_thread":
                if let router, !row.target.isEmpty {
                    PillButton(title: row.label) { router.open(LiveWork(text: "", others: 0, chatID: row.target), chrome: nil) }
                }
            default: EmptyView()
            }
        }
    }

    private func ask(_ row: KipBrief.Row) {
        Haptics.tap()
        problem = nil
        asked.insert(row.id)
        Task {
            if let why = await live.askForDraft(row: row.id) {
                asked.remove(row.id)
                problem = why
            }
        }
    }
}
