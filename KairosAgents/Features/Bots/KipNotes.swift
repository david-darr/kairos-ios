import SwiftUI

// Kip's daily notes with their three answers (on his page's Today), and the daily note switches and what he may read
// (on its Settings). What they show comes from KipLive.swift.

// MARK: - Words

enum KipWords {
    /// What a handled suggestion says in place of its buttons.
    static func settled(_ status: String) -> String {
        switch status {
        case "started": "Kip is on it"
        case "snoozed": "Left for now"
        case "dismissed": "Kip will not suggest this kind again"
        default: "Handled"
        }
    }

    static func kind(_ kind: String) -> (title: String, symbol: String) {
        switch kind {
        case "mail": return ("Mail", "envelope")
        case "calendar": return ("Calendar", "calendar")
        case "files": return ("Files", "folder")
        default: return ("Contacts", "person.2")
        }
    }

    static func provider(_ provider: String?) -> String {
        switch provider {
        case "google": "Google"
        case "microsoft": "Microsoft"
        case "imap": "Mailbox"
        case "local": "On your desktop"
        default: "Account"
        }
    }

    static let kinds = ["mail", "calendar", "files", "contacts"]
}

// MARK: - On Today

/// Kip's notes: what he suggests, each with Do it, Not now and Don't suggest this. Nothing shows before he left one.
struct KipNotesSection: View {
    let live = KipLive.shared

    var body: some View {
        if !live.todaysNotes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "NOTES FROM KIP").padding(.leading, 4)
                ForEach(live.todaysNotes) { KipNoteCard(note: $0) }
            }
        }
        if case .failed = live.notesLoad {
            BotsLoadNote(state: live.notesLoad, waiting: "") { Task { await live.loadNotes() } }
        }
    }
}

// MARK: - On Settings

struct KipNoteSettings: View {
    let live = KipLive.shared
    let store = BotsStore.shared

    var body: some View {
        if live.shownCompanion != nil {
            dailySection
            accessSection
        }
    }

    @ViewBuilder
    private var dailySection: some View {
        if let daily = live.shownDaily {
            BotsSection(title: "Daily notes", footer: dailyFooter(daily)) {
                ToggleRow(title: "Leave me notes", detail: "A morning note, and a nudge when something comes up.", symbol: "note.text",
                          isOn: Binding(get: { live.shownDaily?.enabled ?? false }, set: { live.setDaily("enabled", $0, say: store.say) }))
                    .disabled(live.isBusy("daily"))
                if daily.enabled == true {
                    RowLine(inset: 54)
                    ToggleRow(title: "Morning note", detail: daily.morningTime.map { "At \($0)" }, symbol: "sunrise",
                              isOn: Binding(get: { live.shownDaily?.morningOn ?? false }, set: { live.setDaily("morning_on", $0, say: store.say) }))
                        .disabled(live.isBusy("daily"))
                }
            }
        } else {
            BotsLoadNote(state: live.dailyLoad, waiting: "Reading the daily note settings.") {
                Task { await live.loadDaily() }
            }
        }
    }

    private func dailyFooter(_ daily: KipDailyDTO) -> String? {
        guard daily.enabled == true, daily.morningOn == true else { return nil }
        if let zone = daily.zone, !zone.isEmpty, zone != TimeZone.current.identifier {
            return "The morning time is in \(zone), as your desktop keeps it. Change it under Routines."
        }
        return "Change the morning time under Routines."
    }

    // MARK: What Kip can read

    private var accessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "What Kip can read").padding(.horizontal, 4)
            BotsLoadNote(state: live.accessLoad, waiting: "Reading Kip's accounts from your desktop.") {
                Task { await live.loadAccess() }
            }
            if live.accessLoad == .loaded && live.shownAccess.isEmpty {
                EmptyNote(text: "No accounts are connected. Connect Google or Microsoft in Kairos on your desktop.", symbol: "person.crop.circle.badge.plus")
                    .kCard(radius: Radius.card)
            }
            ForEach(live.shownAccess, id: \.rowKey) { row in
                KipAccessCard(row: row)
            }
            if !live.shownAccess.isEmpty {
                Text("You can turn a switch off here. To let Kip read more, turn it on in Kairos on your desktop.")
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
                    .padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension KipAccessAccountDTO {
    /// Two providers may use the same id.
    nonisolated var rowKey: String { "\(provider ?? "")|\(id)" }
}

// MARK: - A note

/// One daily note: its suggestions, each with the desktop's own buttons until it is handled.
struct KipNoteCard: View {
    let note: KipNote
    /// In his chat it has the gold edge of his other notices; on his page it is a card among cards.
    var gold = false
    let live = KipLive.shared
    let store = BotsStore.shared

    var body: some View {
        if gold {
            rows.kipNotice()
        } else {
            rows.padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kCard(radius: Radius.card, raised: true)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(note.title).font(KFont.ui(17, .semibold)).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Text(BotKnowFormat.day(note.day)).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
            }
            ForEach(Array(note.items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { RowLine(inset: 0) }
                suggestion(item)
            }
        }
    }

    private func suggestion(_ item: KipNoteItem) -> some View {
        let waiting = live.isBusy(KipLive.noteKey(note, item))
        return VStack(alignment: .leading, spacing: 6) {
            Text(item.what).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !item.sourceTitle.isEmpty {
                Text(item.sourceTitle).font(KFont.ui(14, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                    .lineLimit(2)
            }
            if !item.why.isEmpty {
                Text(item.why).font(KFont.ui(14, relativeTo: .subheadline)).foregroundStyle(Palette.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.actions.isEmpty {
                StateTag(text: KipWords.settled(item.status), color: item.status == "started" ? Palette.working : Palette.inkFaint)
                    .padding(.top, 2)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(item.actions) { action in
                        PillButton(title: action.label, look: action.id == "do-it" ? .filled : .plain) {
                            Haptics.tap()
                            live.answer(note, item, action: action.id, say: store.say)
                        }
                    }
                }
                .disabled(waiting)
                .opacity(waiting ? 0.5 : 1)
                .padding(.top, 4)
            }
        }
    }
}

// MARK: - An account

/// One connected account: what Kip reads in it. A switch that is on can be turned off; nothing is turned on here.
private struct KipAccessCard: View {
    let row: KipAccessAccountDTO
    let live = KipLive.shared
    let store = BotsStore.shared

    var body: some View {
        let waiting = live.isBusy(KipLive.accessKey(row))
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text((row.address ?? "").isEmpty ? KipWords.provider(row.provider) : (row.address ?? ""))
                    .font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                Text(KipWords.provider(row.provider)).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                if let error = row.error, !error.isEmpty {
                    Text(error).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
            ForEach(shownKinds, id: \.self) { kind in
                RowLine(inset: 54)
                kindRow(kind, waiting: waiting)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kCard(radius: Radius.card)
    }

    /// The kinds this account has anything to say about: granted, switched on, or named as unavailable.
    private var shownKinds: [String] {
        KipWords.kinds.filter { row.read?[$0] == true || row.switches?[$0] == true || row.unavailable?[$0] != nil }
    }

    @ViewBuilder
    private func kindRow(_ kind: String, waiting: Bool) -> some View {
        let words = KipWords.kind(kind)
        let granted = row.read?[kind] == true
        let on = row.switches?[kind] == true
        if let reason = row.unavailable?[kind] {
            stateRow(words, value: "Unavailable", detail: reason)
        } else if granted && on {
            ToggleRow(title: words.title, detail: "Kip reads this.", symbol: words.symbol,
                      isOn: Binding(get: { true }, set: { value in
                          if !value { live.turnOff(row, kind: kind, say: store.say) }
                      }))
                .disabled(waiting)
        } else if on {
            stateRow(words, value: "Not granted", detail: "This account has not given Kairos this permission.")
        } else {
            stateRow(words, value: "Off", detail: nil)
        }
    }

    private func stateRow(_ words: (title: String, symbol: String), value: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: words.symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.inkFaint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(words.title).font(KFont.ui(16)).foregroundStyle(Palette.ink)
                if let detail {
                    Text(detail).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(value).font(KFont.ui(15)).foregroundStyle(Palette.inkFaint)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}
