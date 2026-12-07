import SwiftUI

// Kip the companion on the phone: its face and state, its daily notes with their three answers, the daily
// note switches and what it may read. Everything comes from the paired desktop (KipLive.swift).

// MARK: - Kip's face

/// The one place Kip's face is drawn for the companion screens. Kip's look is not final: when a new look is
/// chosen, change this view and nothing else here. Today it is the app-wide Kip (`BotFace`, `Design/Mascot.swift`).
struct KipFaceView: View {
    var size: CGFloat = 56
    /// "paused", "needs", "working" or "idle" from the desktop; nil draws Kip as the app has it.
    var state: String? = nil
    var showStatus = false
    var blinks = false

    var body: some View {
        BotFace(bot: bot, size: size, showStatus: showStatus, blinks: blinks)
    }

    private var bot: Bot {
        var kip = ChatStore.shared.kip ?? SampleData.kip
        switch state {
        case "paused": kip.status = .offline
        case "needs": kip.status = .needsYou
        case "working": kip.status = .working
        case "idle": kip.status = .online
        default: break
        }
        return kip
    }
}

// MARK: - Words

enum KipWords {
    /// The name on screen: the person's own name for Kip, or the desktop's stand-in before they chose one.
    static func name(_ companion: KipCompanionDTO?) -> String {
        if let name = companion?.displayName, !name.isEmpty { return name }
        if let name = companion?.name, !name.isEmpty { return name }
        return "Kip"
    }

    /// One line on what Kip is doing, in the desktop's own order: paused, working, needs you, then its last check.
    static func status(_ companion: KipCompanionDTO, now: Date = Date()) -> String {
        switch companion.status {
        case "paused": return "Paused"
        case "working": return "Working on something for you"
        case "needs":
            let count = companion.needsCount ?? 0
            return count == 1 ? "One thing needs you" : (count > 1 ? "\(count) things need you" : "Some things need you")
        default: break
        }
        if (companion.unread ?? 0) > 0 { return "Left you a note" }
        guard let checked = companion.lastCheckAt?.date else { return "Here when you need it" }
        return Calendar.current.isDate(checked, inSameDayAs: now) ? "Checked your day \(BotKnowFormat.ago(checked, now: now))" : "Not checked today"
    }

    static func statusColor(_ companion: KipCompanionDTO) -> Color {
        switch companion.status {
        case "paused": Palette.inkFaint
        case "working": Palette.working
        case "needs": Palette.goldText
        default: Palette.success
        }
    }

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

// MARK: - The entry on All bots

/// Kip at the top of All bots: its face, name and what it is doing. Opens Kip's page.
/// Drawn only when paired and the desktop has a Kip for this account.
struct KipEntryCard: View {
    let live = KipLive.shared

    var body: some View {
        Group {
            if let companion = live.shownCompanion {
                NavigationLink(value: BotsRoute.kip) {
                    HStack(spacing: 14) {
                        KipFaceView(size: 56, state: companion.status, blinks: true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(KipWords.name(companion))
                                .font(KFont.display(26))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            StateTag(text: KipWords.status(companion), color: KipWords.statusColor(companion), pulsing: companion.status == "working")
                        }
                        Spacer(minLength: 8)
                        if live.openNotes > 0 { CountBadge(count: live.openNotes) }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.inkFaint)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .kCard(radius: Radius.card, raised: true)
                .accessibilityLabel("\(KipWords.name(companion)). \(KipWords.status(companion))")
            }
        }
        .task(id: BotsStore.connectionKey) { await live.loadCompanion() }
    }
}

/// The row on Kip's panel (opened from its chat) that leads to Kip's page.
struct KipPageRow: View {
    var body: some View {
        NavigationLink(value: BotsRoute.kip) {
            NavRow(title: "Notes and what Kip can read", symbol: "sun.max", badge: KipLive.shared.openNotes)
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .kCard(radius: Radius.card)
    }
}

// MARK: - Kip's page

struct KipScreen: View {
    let live = KipLive.shared
    let store = BotsStore.shared
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        BotsPage("Kip", live: true) {
            if !live.paired {
                hero(nil)
                HintLine(text: "Connect to your desktop to see Kip's notes and what it can read.", symbol: "info.circle")
                    .padding(.horizontal, 4)
            } else if live.missing {
                hero(nil)
                HintLine(text: "Kip belongs to another account on this desktop, or is not set up yet.", symbol: "info.circle")
                    .padding(.horizontal, 4)
            } else if let companion = live.shownCompanion {
                hero(companion)
                messageButton(companion)
                notesSection
                dailySection
                accessSection
                if let id = companion.botId {
                    NavigationLink(value: BotsRoute.botPage(id)) {
                        NavRow(title: "Inbox, routines and settings", symbol: "gearshape")
                    }
                    .buttonStyle(PressStyle(scale: 0.98))
                    .kCard(radius: Radius.card)
                }
            } else {
                hero(nil)
                BotsLoadNote(state: live.isCurrent ? live.companionLoad : .loading, waiting: "Reading Kip from your desktop.") {
                    Task { await live.loadAll() }
                }
            }
        }
        .refreshable { await live.loadAll() }
        .task(id: BotsStore.connectionKey) {
            store.followConnection()
            await live.loadAll()
        }
    }

    // MARK: Face and state

    private func hero(_ companion: KipCompanionDTO?) -> some View {
        VStack(spacing: 8) {
            KipFaceView(size: 124, state: companion?.status, blinks: true)
            Text(KipWords.name(companion))
                .font(KFont.display(40))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let companion {
                if let subtitle = companion.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(KFont.ui(14, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                }
                StateTag(text: KipWords.status(companion), color: KipWords.statusColor(companion), pulsing: companion.status == "working")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func messageButton(_ companion: KipCompanionDTO) -> some View {
        if let router, let id = companion.botId {
            GoldButton(title: "Message \(KipWords.name(companion))") {
                Haptics.tap()
                router.push(.bot(id), on: .home)
            }
        }
    }

    // MARK: Notes

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Notes from Kip").padding(.horizontal, 4)
            BotsLoadNote(state: live.notesLoad, waiting: "Reading Kip's notes from your desktop.") {
                Task { await live.loadNotes() }
            }
            if live.notesLoad == .loaded && live.shownNotes.isEmpty {
                EmptyNote(text: "No notes yet. Kip leaves one when something in your day needs you.", symbol: "sun.max")
                    .kCard(radius: Radius.card)
            }
            ForEach(Array(live.shownNotes.enumerated()), id: \.element.id) { index, note in
                KipNoteCard(note: note).arrives(index)
            }
        }
    }

    // MARK: Daily notes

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
private struct KipNoteCard: View {
    let note: KipNote
    let live = KipLive.shared
    let store = BotsStore.shared

    var body: some View {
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
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kCard(radius: Radius.card, raised: true)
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
