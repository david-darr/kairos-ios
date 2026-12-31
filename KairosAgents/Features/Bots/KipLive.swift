import SwiftUI

/// What Kip's page reads beside his reminders (KipToday.swift): who Kip is right now (GET /api/front-desk/companion), its daily
/// notes (the "proactive" cards in Kip's conversation) with their three answers, the daily note switches
/// (GET, PATCH /api/front-desk/daily) and what Kip may read in each account (GET, PATCH /api/front-desk/access).
/// Unpaired, it holds made-up notes and accounts, changed here only.
///
/// The phone never widens what Kip can read: a read switch can only be turned off here.
@Observable
final class KipLive {
    static let shared = KipLive()

    private(set) var companion: KipCompanionDTO?
    private(set) var companionLoad: BotsLiveLoad = .idle
    /// The desktop answered that this account has no Kip of its own (403 or 404).
    private(set) var missing = false
    private(set) var notes: [KipNote] = []
    private(set) var notesLoad: BotsLiveLoad = .idle
    private(set) var daily: KipDailyDTO?
    private(set) var dailyLoad: BotsLiveLoad = .idle
    private(set) var access: [KipAccessAccountDTO] = []
    private(set) var accessLoad: BotsLiveLoad = .idle
    /// Every notice in Kip's Inbox. nil until read, or for good on a desktop without it.
    private var notices: [KipInboxNotice]?
    private(set) var inboxLoad: BotsLiveLoad = .idle
    private var drafts: [KipDraftDTO] = []
    /// Changes on their way: "note|<key>|<item>", "daily", "access|<provider>|<account>".
    private(set) var busy: Set<String> = []

    /// Which desktop and account everything above was read for. Watched by the screens: before the first read it is another
    /// one, `isCurrent` says no, and a screen that asked only that would never hear that the rest has arrived.
    private var account = "sample"

    /// How many of Kip's newest messages are searched for notes.
    static let notesWindow = 200

    var paired: Bool { !Connection.shared.usesSampleData }

    /// What is held belongs to the desktop and account on screen now, or is the sample's.
    var isCurrent: Bool { paired ? account == BotsStore.accountKey : account == Self.sampleKey }
    private static let sampleKey = "made-up"

    /// The Today tab has Kip's notes to show, even on a desktop without reminders.
    var hasToday: Bool { !shownNotes.isEmpty || hasInbox || !openDrafts.isEmpty }

    var shownCompanion: KipCompanionDTO? { isCurrent ? companion : nil }
    var shownNotes: [KipNote] { isCurrent ? notes : [] }
    var shownDaily: KipDailyDTO? { isCurrent ? daily : nil }
    var shownAccess: [KipAccessAccountDTO] { isCurrent ? access : [] }

    /// The notes worth showing: every one still waiting for an answer, or else the newest.
    var todaysNotes: [KipNote] {
        let open = shownNotes.filter(\.hasOpen)
        return open.isEmpty ? Array(shownNotes.prefix(1)) : open
    }

    func isBusy(_ key: String) -> Bool { busy.contains(key) }

    /// Forget everything read for another desktop or account.
    private func follow() {
        let key = paired ? BotsStore.accountKey : Self.sampleKey
        guard key != account else { return }
        account = key
        companion = nil
        companionLoad = .idle
        missing = false
        notes = []
        notesLoad = .idle
        daily = nil
        dailyLoad = .idle
        access = []
        accessLoad = .idle
        busy = []
        notices = nil
        inboxLoad = .idle
        drafts = []
    }

    private func client() throws -> APIClient {
        guard let client = Connection.shared.client else { throw APIError.notPaired }
        return client
    }

    #if DEBUG
    /// The made-up notes, notices and drafts again, as at first (KipChecks).
    func debugReset() {
        account = Self.sampleKey
        useSample()
    }
    #endif

    private func same(_ key: String) -> Bool { paired && account == key && BotsStore.accountKey == key }

    private static func noKip(_ error: Error) -> Bool {
        if case APIError.server(let status, _) = error { return status == 403 || status == 404 }
        return false
    }

    // MARK: Reading

    /// Kip's name, state and counts. Enough for the entry card.
    func loadCompanion() async {
        follow()
        guard paired else { return }
        let key = account
        if companion == nil { companionLoad = .loading }
        do {
            let fresh = try await client().kipCompanion()
            guard same(key) else { return }
            companion = fresh
            KipPageModel.shared.heard(fresh)
            KipFigureStore.heard(KipFigureStore.drawn(fresh.figure?.string, chosen: fresh.figureChosen?.bool,
                                                    style: UserDefaults.standard.string(forKey: KipFigureStore.styleKey)))
            missing = false
            companionLoad = .loaded
        } catch {
            guard same(key) else { return }
            if Self.noKip(error) {
                companion = nil
                KipFigureStore.heard(nil)
                missing = true
                companionLoad = .loaded
            } else if companion == nil {
                companionLoad = .failed(APIError.plain(error))
            }
        }
    }

    /// Everything Kip's page shows.
    func loadAll(sample: Bool = false) async {
        if sample {
            follow()
            if companion == nil { useSample() }
            return
        }
        await loadCompanion()
        guard isCurrent, !missing, companion != nil else { return }
        async let first: Void = loadNotes()
        async let second: Void = loadDaily()
        async let third: Void = loadInbox()
        async let fourth: Void = loadDrafts()
        await loadAccess()
        _ = await (first, second, third, fourth)
    }

    private func useSample() {
        companion = KipCompanionDTO(status: "idle", fullAccess: true)
        let buttons = [KipNoteAction(id: "do-it", label: "Do it"), KipNoteAction(id: "not-now", label: "Not now"),
                       KipNoteAction(id: "dont-suggest", label: "Don't suggest this")]
        notes = [KipNote(id: "kip-note:sample:1", title: "Two things for today", kind: "morning", day: Date().formatted(.iso8601.year().month().day()), posted: Date(), items: [
            KipNoteItem(id: "1", what: "Prepare a reply about the ride on Saturday", why: "They asked a direct question and the ride is in two days.",
                        sourceTitle: "Ride on Saturday?", status: "open", actions: buttons),
            KipNoteItem(id: "2", what: "Gather the notes for your team meeting", why: "It starts tomorrow at 9:00 and has no agenda yet.",
                        sourceTitle: "Team meeting", status: "open", actions: buttons)])]
        daily = KipDailyDTO(enabled: true, morningOn: true, morningTime: "08:00", zone: TimeZone.current.identifier)
        let all = ["mail": true, "calendar": true, "files": true, "contacts": true]
        access = [KipAccessAccountDTO(id: "a", address: "me@example.com", provider: "google", switches: ["mail": true, "calendar": true, "files": false], read: all),
                  KipAccessAccountDTO(id: "calendar", address: "Kairos Calendar", provider: "local", switches: ["calendar": true], read: ["calendar": true])]
        notices = [
            KipInboxNotice(key: "n1", kind: "needs", label: "Needs you", title: "Two rides overlap on Saturday", detail: "The group ride and the repair cafe both start at 10:00.", timeLabel: "Today 8:05", unread: true),
            KipInboxNotice(key: "n2", kind: "reminder", label: "Reminder", title: "Send the report", detail: "You asked for this yesterday.", timeLabel: "Today 7:30", unread: true, reminderId: "a"),
            KipInboxNotice(key: "n3", kind: "idea", label: "An idea", title: "Prepare a packing list for the trip", detail: "The trip is in three days.", timeLabel: "Yesterday", unread: false),
            KipInboxNotice(key: "n4", kind: "morning", label: "Your morning note", title: "Good morning", timeLabel: "Yesterday", unread: false)]
        drafts = [KipDraftDTO(id: "d1", to: "sam@example.com", subject: "Re: Ride on Saturday?", body: "Hi Sam,\n\nSaturday at 10 works for me. I will bring the spare tubes.\n\nSee you there", sourceRow: "mail-1", status: "draft")]
        inboxLoad = .loaded
        (companionLoad, notesLoad, dailyLoad, accessLoad) = (.loaded, .loaded, .loaded, .loaded)
    }

    /// The sample's own answer to a button: what a desktop would send back.
    private func sampleAnswer(_ note: KipNote, _ item: KipNoteItem, action: String) {
        guard let row = notes.firstIndex(where: { $0.id == note.id }), let at = notes[row].items.firstIndex(where: { $0.id == item.id }) else { return }
        withAnimation(Motion.snappy) {
            notes[row].items[at].actions = []
            notes[row].items[at].status = ["do-it": "started", "not-now": "snoozed"][action] ?? "dismissed"
        }
    }

    static func said(_ action: String) -> String {
        switch action {
        case "do-it": "Kip is on it."
        case "not-now": "Left for now."
        default: "Kip will stop suggesting this kind."
        }
    }

    /// For an open note in his chat: what was answered since, here or on the desktop. One read, however many notes ask.
    func notesForChat() async {
        guard paired else { return await loadAll(sample: true) }
        follow()
        guard notesLoad != .loading else { return }
        if companion == nil { await loadCompanion() }
        await loadNotes()
    }

    func loadNotes() async {
        guard isCurrent, let thread = companion?.mainThreadId, !thread.isEmpty else { return }
        let key = account
        if notes.isEmpty { notesLoad = .loading }
        do {
            let page = try await client().botChatMessages(thread, limit: Self.notesWindow)
            guard same(key) else { return }
            notes = KipWire.notes(in: page.messages ?? [])
            notesLoad = .loaded
        } catch {
            guard same(key) else { return }
            notesLoad = .failed(APIError.plain(error))
        }
    }

    func loadDaily() async {
        guard isCurrent else { return }
        let key = account
        if daily == nil { dailyLoad = .loading }
        do {
            let fresh = try await client().kipDaily()
            guard same(key) else { return }
            daily = fresh
            dailyLoad = .loaded
        } catch {
            guard same(key) else { return }
            if daily == nil { dailyLoad = .failed(APIError.plain(error)) }
        }
    }

    func loadAccess() async {
        guard isCurrent else { return }
        let key = account
        if access.isEmpty { accessLoad = .loading }
        do {
            let fresh = try await client().kipAccess()
            guard same(key) else { return }
            access = fresh.accounts
            accessLoad = .loaded
        } catch {
            guard same(key) else { return }
            if access.isEmpty { accessLoad = .failed(APIError.plain(error)) }
        }
    }

    // MARK: The Inbox and the drafts

    var hasInbox: Bool { isCurrent && notices != nil }
    var inboxUnread: Int { isCurrent ? (notices ?? []).filter { $0.unread == true }.count : 0 }

    func inbox(_ filter: String) -> [KipInboxNotice] {
        guard isCurrent else { return [] }
        let kind = ["needs": "needs", "reminders": "reminder", "ideas": "idea"][filter]
        return (notices ?? []).filter { kind == nil || $0.kind == kind }
    }

    func loadInbox() async {
        guard paired else { return await loadAll(sample: true) }
        follow()
        let key = account
        if notices == nil { inboxLoad = .loading }
        do {
            let fresh = try await client().kipInbox("all")
            guard same(key) else { return }
            notices = fresh?.notices
            inboxLoad = .loaded
        } catch {
            guard same(key) else { return }
            inboxLoad = .failed(APIError.plain(error))
        }
    }

    func read(_ notice: KipInboxNotice) {
        mark(notice.key, unread: false)
        guard paired else { return }
        Task { try? await client().kipInboxRead([notice.key]) }
    }

    func readAll(say: @escaping (String) -> Void) {
        let before = notices
        withAnimation(Motion.snappy) { notices = notices.map(KipInboxNotice.allRead) }
        guard paired else { return }
        let key = account
        Task {
            do { try await client().kipInboxRead(nil) } catch {
                guard same(key) else { return }
                notices = before
                say(APIError.plain(error))
            }
        }
    }

    private func mark(_ key: String, unread: Bool) {
        guard let index = notices?.firstIndex(where: { $0.key == key }) else { return }
        withAnimation(Motion.snappy) { notices?[index].unread = unread }
    }

    enum NoticeAnswer { case done, later, hide }

    /// Done with, put off for three hours (as on the desktop), or hidden for good. It leaves the list once the desktop has it.
    func settle(_ notice: KipInboxNotice, _ answer: NoticeAnswer, say: @escaping (String) -> Void) {
        let busyKey = "notice|" + notice.key
        guard isCurrent, !busy.contains(busyKey) else { return }
        let key = account
        busy.insert(busyKey)
        Task {
            defer { if account == key { busy.remove(busyKey) } }
            do {
                if paired {
                    let client = try client()
                    switch answer {
                    case .done: try await client.kipInboxDone(notice)
                    case .later: try await client.kipInboxSnooze(notice.key, minutes: 180)
                    case .hide: try await client.kipInboxHide(notice.key)
                    }
                }
                guard isCurrent, account == key else { return }
                withAnimation(Motion.snappy) { notices?.removeAll { $0.key == notice.key } }
                if answer == .later { say("Kip will bring this back later.") }
            } catch {
                guard isCurrent, account == key else { return }
                say(APIError.plain(error))
                await loadInbox()
            }
        }
    }

    var openDrafts: [KipDraftDTO] { isCurrent ? drafts.filter { $0.status == "draft" } : [] }
    func draft(for row: String) -> KipDraftDTO? { isCurrent ? drafts.first { $0.sourceRow == row } : nil }

    func loadDrafts() async {
        guard paired else { return await loadAll(sample: true) }
        follow()
        let key = account
        guard let fresh = try? await client().kipDrafts(), same(key) else { return }
        drafts = fresh
    }

    /// Asks Kip to write the reply. nil once he has it, else why not.
    func askForDraft(row: String) async -> String? {
        guard paired else { return nil }
        do {
            try await client().kipDraftAsk(row: row)
            return nil
        } catch {
            return APIError.plain(error)
        }
    }

    /// Send it, or throw it away. nil once done, else why not.
    func finish(_ draft: KipDraftDTO, send: Bool) async -> String? {
        let busyKey = "draft|" + draft.id
        guard !busy.contains(busyKey) else { return nil }
        busy.insert(busyKey)
        defer { busy.remove(busyKey) }
        do {
            if paired {
                if send { try await client().kipDraftSend(draft.id) } else { try await client().kipDraftDiscard(draft.id) }
            }
            withAnimation(Motion.snappy) {
                if send, let index = drafts.firstIndex(where: { $0.id == draft.id }) { drafts[index].status = "sent" } else { drafts.removeAll { $0.id == draft.id } }
            }
            return nil
        } catch {
            await loadDrafts()
            return APIError.plain(error)
        }
    }

    // MARK: Changing

    static func noteKey(_ note: KipNote, _ item: KipNoteItem) -> String { "note|\(note.id)|\(item.id)" }

    /// Answer one suggestion: "do-it", "not-now" or "dont-suggest". The note on screen changes only to what
    /// the desktop answers.
    func answer(_ note: KipNote, _ item: KipNoteItem, action: String, say: @escaping (String) -> Void) {
        let busyKey = Self.noteKey(note, item)
        guard isCurrent, !busy.contains(busyKey) else { return }
        guard paired else {
            sampleAnswer(note, item, action: action)
            return say(Self.said(action))
        }
        let key = account
        busy.insert(busyKey)
        Task {
            do {
                let answer = try await client().kipNoteAnswer(noteKey: note.id, itemId: item.id, action: action)
                guard same(key) else { return }
                busy.remove(busyKey)
                if let fresh = KipWire.note(key: note.id, data: answer.card, posted: note.posted),
                   let index = notes.firstIndex(where: { $0.id == note.id }) {
                    withAnimation(Motion.snappy) { notes[index] = fresh }
                } else {
                    await loadNotes()
                }
                say(Self.said(action))
                await loadCompanion()
            } catch {
                guard same(key) else { return }
                busy.remove(busyKey)
                say(APIError.plain(error))
                // The desktop may have settled it already (answered on the desktop, or its source is gone).
                await loadNotes()
            }
        }
    }

    /// Turn the daily notes or the morning note on or off.
    func setDaily(_ field: String, _ on: Bool, say: @escaping (String) -> Void) {
        guard isCurrent, daily != nil, !busy.contains("daily") else { return }
        guard paired else {
            withAnimation(Motion.snappy) { if field == "enabled" { daily?.enabled = on } else { daily?.morningOn = on } }
            return
        }
        let key = account
        busy.insert("daily")
        Task {
            do {
                let saved = try await client().kipDailySet([field: on])
                guard same(key) else { return }
                busy.remove("daily")
                withAnimation(Motion.snappy) { daily = saved }
            } catch {
                guard same(key) else { return }
                busy.remove("daily")
                say(APIError.plain(error))
                await loadDaily()
            }
        }
    }

    static func accessKey(_ row: KipAccessAccountDTO) -> String { "access|\(row.provider ?? "")|\(row.id)" }

    /// Stop Kip reading one kind in one account. Turning it back on is done on the desktop.
    func turnOff(_ row: KipAccessAccountDTO, kind: String, say: @escaping (String) -> Void) {
        let busyKey = Self.accessKey(row)
        guard isCurrent, let provider = row.provider, !busy.contains(busyKey) else { return }
        guard paired else {
            if let index = access.firstIndex(where: { $0.id == row.id }) { withAnimation(Motion.snappy) { access[index].switches?[kind] = false } }
            return
        }
        let key = account
        busy.insert(busyKey)
        Task {
            do {
                let saved = try await client().kipAccessSet(provider: provider, accountId: row.id, kind: kind, on: false)
                guard same(key) else { return }
                busy.remove(busyKey)
                if let index = access.firstIndex(where: { $0.id == row.id && $0.provider == provider }) {
                    var changed = access[index]
                    changed.switches = saved.switches ?? changed.switches
                    withAnimation(Motion.snappy) { access[index] = changed }
                } else {
                    await loadAccess()
                }
            } catch {
                guard same(key) else { return }
                busy.remove(busyKey)
                say(APIError.plain(error))
                await loadAccess()
            }
        }
    }
}
