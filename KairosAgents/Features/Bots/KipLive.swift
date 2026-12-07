import SwiftUI

/// The paired desktop behind Kip's own page: who Kip is right now (GET /api/front-desk/companion), its daily
/// notes (the "proactive" cards in Kip's conversation) with their three answers, the daily note switches
/// (GET, PATCH /api/front-desk/daily) and what Kip may read in each account (GET, PATCH /api/front-desk/access).
/// Unpaired, nothing here runs and the page says so: there is no sample Kip data.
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
    /// Changes on their way: "note|<key>|<item>", "daily", "access|<provider>|<account>".
    private(set) var busy: Set<String> = []

    /// Which desktop and account everything above was read for.
    @ObservationIgnored private var account = "sample"

    /// How many of Kip's newest messages are searched for notes.
    static let notesWindow = 200

    var paired: Bool { !Connection.shared.usesSampleData }

    /// Paired, and what is held belongs to the desktop and account on screen now.
    var isCurrent: Bool { paired && account == BotsStore.accountKey }

    var shownCompanion: KipCompanionDTO? { isCurrent ? companion : nil }
    var shownNotes: [KipNote] { isCurrent ? notes : [] }
    var shownDaily: KipDailyDTO? { isCurrent ? daily : nil }
    var shownAccess: [KipAccessAccountDTO] { isCurrent ? access : [] }

    /// Notes with a suggestion still waiting for an answer.
    var openNotes: Int { shownNotes.filter(\.hasOpen).count }

    func isBusy(_ key: String) -> Bool { busy.contains(key) }

    /// Forget everything read for another desktop or account.
    private func follow() {
        let key = BotsStore.accountKey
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
    }

    private func client() throws -> APIClient {
        guard let client = Connection.shared.client else { throw APIError.notPaired }
        return client
    }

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
            missing = false
            companionLoad = .loaded
        } catch {
            guard same(key) else { return }
            if Self.noKip(error) {
                companion = nil
                missing = true
                companionLoad = .loaded
            } else if companion == nil {
                companionLoad = .failed(APIError.plain(error))
            }
        }
    }

    /// Everything Kip's page shows.
    func loadAll() async {
        await loadCompanion()
        guard isCurrent, !missing, companion != nil else { return }
        await loadNotes()
        await loadDaily()
        await loadAccess()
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

    // MARK: Changing

    static func noteKey(_ note: KipNote, _ item: KipNoteItem) -> String { "note|\(note.id)|\(item.id)" }

    /// Answer one suggestion: "do-it", "not-now" or "dont-suggest". The note on screen changes only to what
    /// the desktop answers.
    func answer(_ note: KipNote, _ item: KipNoteItem, action: String, say: @escaping (String) -> Void) {
        let busyKey = Self.noteKey(note, item)
        guard isCurrent, !busy.contains(busyKey) else { return }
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
                switch action {
                case "do-it": say("Kip is on it.")
                case "not-now": say("Left for now.")
                default: say("Kip will stop suggesting this kind.")
                }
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
