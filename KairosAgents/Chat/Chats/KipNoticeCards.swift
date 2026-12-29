import SwiftUI

// The rest of Kip's notices as they stand in his chat (board K-Chat): an idea with Start and Hide, and his daily note
// with its own answers. Reminders and meetings are BotNoticeCard; the morning brief is KipBriefCard.

/// An idea Kip had: POST /api/front-desk/suggestions/{id}/start or /hide.
nonisolated struct KipIdea: Hashable, Sendable {
    var id: String
    var title: String
    var detail: String
    /// Where it came from: "From your calendar".
    var source: String
    /// "open", "started" or "hidden".
    var status: String

    init?(_ data: JSONValue?, status: String?) {
        guard let data, let id = KipWire.field(data, "suggestion_id")?.string, !id.isEmpty,
              let title = data["title"]?.string, !title.isEmpty else { return nil }
        self.id = id
        self.title = title
        detail = data["detail"]?.string ?? ""
        source = KipWire.field(data, "source_label")?.string ?? ""
        self.status = status ?? "open"
    }

    static func settled(_ status: String) -> String? {
        switch status {
        case "open": nil
        case "started": "Started"
        default: "Hidden"
        }
    }
}

extension APIClient {
    func kipIdea(_ id: String, start: Bool) async throws {
        try await call("POST", "/api/front-desk/suggestions/" + KipWire.segment(id) + (start ? "/start" : "/hide"), json: [:])
    }
}

/// The gold line on top of every notice of Kip's: "REMINDER · 3:00 PM".
struct KipNoticeHeading: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Palette.gold).frame(width: 7, height: 7)
            Text(text.uppercased()).font(KFont.ui(12.5, .semibold, relativeTo: .caption)).tracking(1.2).foregroundStyle(Palette.goldText)
        }
    }
}

extension View {
    /// The gold-edged card of a notice.
    func kipNotice() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.gold.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.needs.opacity(0.55), lineWidth: 1))
    }
}

struct KipIdeaCard: View {
    let idea: KipIdea
    let sample: Bool
    @State private var answered: String?
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            KipNoticeHeading(text: "Kip could help")
            Text(idea.title).font(KFont.ui(16.5, .semibold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !idea.detail.isEmpty {
                Text(idea.detail).font(KFont.ui(15.5)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !idea.source.isEmpty {
                Text(idea.source).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
            }
            if let words = KipIdea.settled(answered ?? idea.status) {
                Label(words, systemImage: words == "Started" ? "checkmark" : "eye.slash")
                    .font(KFont.ui(14, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkDim)
                    .transition(.opacity)
            } else {
                HStack(spacing: 8) {
                    PillButton(title: "Start", look: .filled) { answer(start: true) }
                    PillButton(title: "Hide", look: .plain) { answer(start: false) }
                }
                .disabled(busy)
                .opacity(busy ? 0.5 : 1)
            }
            if let problem { Text(problem).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.danger) }
        }
        .kipNotice()
    }

    private func answer(start: Bool) {
        guard !busy else { return }
        Haptics.tap()
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                if !sample {
                    guard let client = Connection.shared.client else { throw APIError.notPaired }
                    try await client.kipIdea(idea.id, start: start)
                }
                withAnimation(Motion.snappy) { answered = start ? "started" : "hidden" }
            } catch {
                problem = error.plainWords
            }
        }
    }
}

/// Kip's daily note where he left it. Answered here or on his page, it is one note: both show the same state.
struct KipChatNote: View {
    let note: KipNote
    let live = KipLive.shared

    var body: some View {
        KipNoteCard(note: live.shownNotes.first { $0.id == note.id } ?? note, gold: true)
            .task { if note.hasOpen { await live.notesForChat() } }
    }
}
