import SwiftUI

// Recently deleted for makes: the designs and chat makes the person deleted, each with when it was deleted and when
// it goes for good, and Restore. Paired, it is the desktop's own list (Net/MakeTrashAPI.swift, the same routes as
// Library > Makes on the desktop); unpaired, it is made-up samples plus the sample designs deleted on this phone.
//
// Deleting a design moves it here, never erases it. Nothing here removes an item for good sooner: the desktop does
// that itself 30 days after the delete, and its routes offer no earlier removal for makes, so this screen offers
// none either.

// MARK: - Models

nonisolated struct MakeTrashItem: Identifiable, Hashable, Sendable {
    /// "make" or "design".
    let kind: String
    let itemID: String
    var name: String
    var deletedAt: Date?
    var daysLeft: Int
    var purgeAt: Date?

    var id: String { kind + "-" + itemID }
    var isDesign: Bool { kind == "design" }
    var kindWord: String { isDesign ? "Design" : "Make" }

    init(kind: String, itemID: String, name: String, deletedAt: Date?, daysLeft: Int, purgeAt: Date?) {
        self.kind = kind
        self.itemID = itemID
        self.name = name
        self.deletedAt = deletedAt
        self.daysLeft = daysLeft
        self.purgeAt = purgeAt
    }

    /// Nil for a kind this list does not hold.
    init?(_ dto: MakeTrashItemDTO, retention: Int) {
        guard MakeTrashWire.kinds.contains(dto.kind), !dto.id.isEmpty else { return nil }
        kind = dto.kind
        itemID = dto.id
        let title = dto.name?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = title.isEmpty ? (dto.kind == "design" ? "Untitled design" : "Untitled") : title
        deletedAt = MakeTrashWire.time(dto.deletedAt)
        purgeAt = MakeTrashWire.time(dto.purgeAt)
            ?? deletedAt.map { $0.addingTimeInterval(Double(retention) * 86400) }
        daysLeft = max(0, dto.daysLeft?.int ?? 0)
    }
}

/// The words on a row, kept apart so the checks page can read them.
nonisolated enum MakeTrashWords {
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) h ago" }
        let days = Int(seconds / 86400)
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }

    static func left(_ days: Int) -> String {
        switch days {
        case ...0: "Goes for good today"
        case 1: "1 day left"
        default: "\(days) days left"
        }
    }

    /// "Deleted 2 h ago · 29 days left".
    static func when(_ item: MakeTrashItem, now: Date) -> String {
        let deleted = item.deletedAt.map { "Deleted " + ago($0, now: now) } ?? "Deleted"
        return deleted + " · " + left(item.daysLeft)
    }

    /// "Removed for good on 30 Dec 2026", or nil when the desktop did not say.
    static func goes(_ item: MakeTrashItem) -> String? {
        item.purgeAt.map { "Removed for good on " + $0.formatted(date: .abbreviated, time: .omitted) }
    }

    static func spoken(_ item: MakeTrashItem, now: Date) -> String {
        [item.kindWord, item.name, when(item, now: now), goes(item)].compactMap { $0 }.joined(separator: ", ")
    }
}

/// How a restore ended.
nonisolated enum MakeTrashOutcome: Equatable, Sendable {
    case done(String)
    /// Not sent: this item is already being restored.
    case busy
    /// The desktop refused it, so it certainly did not happen.
    case failed(String)
    /// The answer never arrived and the list could not show it happened.
    case unconfirmed(String)
}

// MARK: - Store

@Observable
final class MakeTrashLive {
    static let shared = MakeTrashLive()

    private(set) var account = ""
    private(set) var items: [MakeTrashItem] = []
    private(set) var retention = MakeTrashWire.retentionDays
    private(set) var load: MakeDesignLoad = .idle
    /// Items with a restore on its way.
    private(set) var busy: Set<String> = []

    /// Where a restored sample design goes back to.
    let designs: DesignStore
    /// Sample designs deleted on this phone, kept whole so a restore puts back exactly what was deleted.
    @ObservationIgnored private var sampleDocs: [String: DesignDoc] = [:]
    @ObservationIgnored private var serial = 0
    /// What "now" is, so the checks can fix it.
    @ObservationIgnored var clock: () -> Date = { Date.now }
    /// The account key in use; the checks pin it to the sample.
    @ObservationIgnored var accountKey: () -> String = { MakeDesignLive.accountKey }

    init(designs: DesignStore = .shared) {
        self.designs = designs
    }

    var isSample: Bool { account == "sample" }

    /// Nothing read from another desktop or account may stay. Unpaired, the samples show.
    func follow() {
        let now = accountKey()
        guard now != account else { return }
        serial += 1
        account = now
        busy = []
        sampleDocs = [:]
        if now == "sample" {
            items = MakeTrashSample.items(now: clock())
            retention = MakeTrashWire.retentionDays
            load = .loaded
        } else {
            items = []
            retention = MakeTrashWire.retentionDays
            load = .idle
        }
    }

    private func stillLive(_ account: String) -> Bool {
        account != "sample" && self.account == account && accountKey() == account
    }

    /// The desktop refused the request, so it certainly did not act on it.
    private static func wasRefused(_ error: Error) -> Bool {
        guard let api = error as? APIError else { return false }
        switch api {
        case .notPaired, .badAddress, .unauthorized: return true
        case .server(let status, _): return (400..<500).contains(status)
        case .offline, .unreadable: return false
        }
    }

    // MARK: Reading

    /// Read the desktop's list. Answers true only when this read is what the screen now shows.
    @discardableResult
    func reload() async -> Bool {
        follow()
        guard !isSample else { return true }
        let account = account
        serial += 1
        let mine = serial
        if load != .loaded { load = .loading }
        do {
            guard let client = Connection.shared.client else { throw APIError.notPaired }
            let read = try await client.makeTrashList()
            guard stillLive(account), mine == serial else { return false }
            let days = read.retentionDays?.int ?? MakeTrashWire.retentionDays
            retention = days > 0 ? days : MakeTrashWire.retentionDays
            items = (read.items ?? []).compactMap(\.value).compactMap { MakeTrashItem($0, retention: retention) }
                .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
            load = .loaded
            return true
        } catch {
            if error is CancellationError || Task.isCancelled { return false }
            Connection.shared.note(error)
            guard stillLive(account), mine == serial else { return false }
            if load != .loaded { load = .failed("Recently deleted could not be read. " + error.plainWords) }
            return false
        }
    }

    // MARK: Changing

    /// Put one item back where it was.
    func restore(_ item: MakeTrashItem) async -> MakeTrashOutcome {
        follow()
        guard !busy.contains(item.id) else { return .busy }
        if isSample { return restoreSample(item) }
        let account = account
        busy.insert(item.id)
        defer { if self.account == account { busy.remove(item.id) } }
        let restoredWords = "Restored the \(item.isDesign ? "design" : "make") \(item.name)."
        do {
            guard let client = Connection.shared.client else { throw APIError.notPaired }
            let answer = try await client.makeTrash("restore", kind: item.kind, id: item.itemID)
            guard stillLive(account) else { return .done(restoredWords) }
            withAnimation(Motion.snappy) { items.removeAll { $0.id == item.id } }
            await afterRestore(item)
            return .done(answer.message?.string ?? restoredWords)
        } catch {
            Connection.shared.note(error)
            guard stillLive(account) else {
                return Self.wasRefused(error) ? .failed("Your paired desktop changed. Try again.")
                    : .unconfirmed("Your paired desktop changed before this was confirmed. Check Recently deleted on the first desktop.")
            }
            if Self.wasRefused(error) {
                await reload()
                return .failed("\(item.name) was not restored. " + error.plainWords)
            }
            // The restore may have happened before the answer was lost: the list says whether the item is still here.
            let read = await reload()
            guard stillLive(account) else { return .unconfirmed("Your paired desktop changed before this was confirmed.") }
            if read, !items.contains(where: { $0.id == item.id }) {
                await afterRestore(item)
                return .done(restoredWords)
            }
            if read {
                return .unconfirmed("Your desktop did not confirm this, and \(item.name) is still in Recently deleted. Try again.")
            }
            return .unconfirmed("Your desktop did not confirm this, and Recently deleted could not be read to check. Read it again before trying again.")
        }
    }

    private func afterRestore(_ item: MakeTrashItem) async {
        if item.isDesign { await MakeDesignLive.shared.loadList() }
    }

    private func restoreSample(_ item: MakeTrashItem) -> MakeTrashOutcome {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else {
            return .failed("\(item.name) is no longer in Recently deleted.")
        }
        withAnimation(Motion.snappy) { _ = items.remove(at: index) }
        if item.isDesign {
            if let doc = sampleDocs.removeValue(forKey: item.itemID) {
                designs.add(doc)
            } else {
                var doc = DesignSample.makeDoc(title: item.name, boards: [DesignSample.blankPhone()], tokens: .standard,
                                               chat: nil, author: "You", summary: "You started the design", fresh: false)
                doc.edited = clock()
                designs.add(doc)
            }
        }
        return .done("Restored the \(item.isDesign ? "design" : "make") \(item.name).")
    }

    /// A sample design deleted on this phone: it moves here with the full retention ahead of it.
    func sampleDeleted(_ doc: DesignDoc) {
        follow()
        guard isSample else { return }
        let now = clock()
        sampleDocs[doc.id] = doc
        let item = MakeTrashItem(kind: "design", itemID: doc.id, name: doc.title, deletedAt: now, daysLeft: retention,
                                 purgeAt: now.addingTimeInterval(Double(retention) * 86400))
        withAnimation(Motion.snappy) {
            items.removeAll { $0.id == item.id }
            items.insert(item, at: 0)
        }
    }
}

/// Made-up deleted makes for the unpaired phone: a bike shop's poster and price list.
nonisolated enum MakeTrashSample {
    static func items(now: Date) -> [MakeTrashItem] {
        func item(_ kind: String, _ id: String, _ name: String, hoursAgo: Double) -> MakeTrashItem {
            let deleted = now.addingTimeInterval(-hoursAgo * 3600)
            let purge = deleted.addingTimeInterval(Double(MakeTrashWire.retentionDays) * 86400)
            let left = Int((purge.timeIntervalSince(now) / 86400).rounded(.up))
            return MakeTrashItem(kind: kind, itemID: id, name: name, deletedAt: deleted, daysLeft: max(0, left), purgeAt: purge)
        }
        return [
            item("design", "7c3e9a1f0b42", "Spring sale poster", hoursAgo: 3),
            item("make", "a19f04c2e7d3", "Price list", hoursAgo: 4 * 24 + 2),
            item("make", "5e2d8b7c1a90", "Opening hours page", hoursAgo: 27 * 24 + 5),
        ]
    }
}

// MARK: - The screen

struct MakeTrashScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MakeToast.self) private var toast
    @State private var notice: String?

    private var live: MakeTrashLive { MakeTrashLive.shared }

    private var subtitle: String? {
        guard live.load == .loaded else { return nil }
        return live.items.count == 1 ? "1 item" : "\(live.items.count) items"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Designs and makes you delete wait here for \(live.retention) days, then go for good. Restore one to put it back.")
                    .font(KFont.ui(15, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
                    .fixedSize(horizontal: false, vertical: true)
                if let notice { MakeDesignLine(text: notice, action: "OK") { self.notice = nil } }
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .refreshable { await live.reload() }
        .safeAreaInset(edge: .top, spacing: 0) {
            MakeHeader(title: "Recently deleted", subtitle: subtitle, back: { dismiss() })
        }
        .task(id: MakeDesignLive.connectionKey) { await live.reload() }
        .kScreen()
    }

    @ViewBuilder
    private var content: some View {
        if !live.items.isEmpty {
            VStack(spacing: 10) {
                ForEach(Array(live.items.enumerated()), id: \.element.id) { index, item in
                    row(item).arrives(index)
                }
            }
            HintLine(text: "Nothing here can be removed sooner. Kairos on your desktop removes each one for good when its days run out.")
        } else {
            switch live.load {
            case .failed(let words):
                MakeDesignLine(text: words, action: "Try again") { Task { await live.reload() } }
            case .loaded:
                VStack(alignment: .leading, spacing: 10) {
                    Text("Nothing deleted").font(KFont.ui(17, .semibold)).foregroundStyle(Palette.ink)
                    EmptyLine(text: "Designs and makes you delete stay here for \(live.retention) days, then go for good.")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .kCard(radius: 22)
            default:
                MakeDesignLine(text: "Reading Recently deleted from your desktop...", working: true)
            }
        }
    }

    private func row(_ item: MakeTrashItem) -> some View {
        let now = Date.now
        let restoring = live.busy.contains(item.id)
        return HStack(spacing: 12) {
            Image(systemName: item.isDesign ? "square.on.square" : "doc.text")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Palette.inkDim)
                .frame(width: 44, height: 44)
                .background(Palette.ink.opacity(0.08), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                StatePill(text: item.kindWord)
                Text(item.name)
                    .font(KFont.ui(16, .semibold, relativeTo: .body))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                Text(MakeTrashWords.when(item, now: now))
                    .font(KFont.ui(13, relativeTo: .footnote))
                    .foregroundStyle(item.daysLeft <= 3 ? Palette.goldText : Palette.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
                if let goes = MakeTrashWords.goes(item) {
                    Text(goes)
                        .font(KFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MakeTrashWords.spoken(item, now: now))
            MakePillButton(title: restoring ? "Restoring" : "Restore", symbol: "arrow.uturn.backward") { restore(item) }
                .disabled(restoring)
                .opacity(restoring ? 0.5 : 1)
                .accessibilityLabel("Restore \(item.name)")
        }
        .padding(12)
        .kCard(radius: 20)
    }

    private func restore(_ item: MakeTrashItem) {
        Task {
            switch await live.restore(item) {
            case .done(let words):
                Haptics.success()
                toast.say(words)
            case .busy:
                toast.say("\(item.name) is already being restored.")
            case .failed(let words), .unconfirmed(let words):
                notice = words
            }
        }
    }
}

/// The way into Recently deleted from a list's header: a round glass button.
struct MakeTrashLink: View {
    var body: some View {
        NavigationLink(value: MakeRoute.trash) {
            Image(systemName: "trash")
                .font(.system(size: 44 * 0.38, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .kGlass(Circle(), interactive: true)
        .accessibilityLabel("Recently deleted")
    }
}
