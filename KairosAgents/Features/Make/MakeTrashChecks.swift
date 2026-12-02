#if DEBUG
import SwiftUI

// Debug only: the checks for Recently deleted makes (this project has no test target). The debug page
// `make.trash-checks` runs them on a store of their own, so the app's own samples are never touched. The decoders for
// the desktop's answers run with the others on `chat.decoders` (MakeTrashSamples.checks).

enum MakeTrashChecks {
    /// A fixed "now": 1 Dec 2026, 12:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_796_126_400)

    static func makeStore() -> (MakeTrashLive, DesignStore) {
        let designs = DesignStore()
        designs.designs = []
        let store = MakeTrashLive(designs: designs)
        store.clock = { now }
        store.accountKey = { "sample" }
        store.follow()
        return (store, designs)
    }

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("words.left", {
                try expect(MakeTrashWords.left(0) == "Goes for good today", "0 days read \(MakeTrashWords.left(0))")
                try expect(MakeTrashWords.left(1) == "1 day left", "1 day read \(MakeTrashWords.left(1))")
                try expect(MakeTrashWords.left(29) == "29 days left", "29 days read \(MakeTrashWords.left(29))")
                return "today, 1 day, 29 days"
            }),
            ("words.ago", {
                try expect(MakeTrashWords.ago(now.addingTimeInterval(-20), now: now) == "just now", "20 s")
                try expect(MakeTrashWords.ago(now.addingTimeInterval(-600), now: now) == "10 min ago", "10 min")
                try expect(MakeTrashWords.ago(now.addingTimeInterval(-3 * 3600), now: now) == "3 h ago", "3 h")
                try expect(MakeTrashWords.ago(now.addingTimeInterval(-86400 - 60), now: now) == "1 day ago", "1 day")
                try expect(MakeTrashWords.ago(now.addingTimeInterval(-5 * 86400), now: now) == "5 days ago", "5 days")
                return "just now, minutes, hours, days"
            }),
            ("words.row", {
                let item = MakeTrashItem(kind: "design", itemID: "7c3e9a1f0b42", name: "Spring sale poster",
                                         deletedAt: now.addingTimeInterval(-7200), daysLeft: 30, purgeAt: now.addingTimeInterval(30 * 86400))
                let when = MakeTrashWords.when(item, now: now)
                let spoken = MakeTrashWords.spoken(item, now: now)
                try expect(when == "Deleted 2 h ago · 30 days left", "row read \(when)")
                try expect(MakeTrashWords.goes(item)?.hasPrefix("Removed for good on ") == true, "no removal date")
                try expect(spoken.hasPrefix("Design, Spring sale poster, Deleted 2 h ago"), "VoiceOver read \(spoken)")
                return when
            }),
            ("items.from-desktop", {
                let read = try KJSON.decode(MakeTrashListDTO.self, from: MakeTrashSamples.list)
                let items = (read.items ?? []).compactMap(\.value).compactMap { MakeTrashItem($0, retention: 30) }
                try expect(items.count == 2, "\(items.count) items kept, wanted 2 (a character is not a make)")
                try expect(items[0].isDesign && items[0].daysLeft == 29 && items[0].purgeAt != nil, "design row")
                try expect(items[1].kind == "make" && items[1].kindWord == "Make", "make row")
                let bare = MakeTrashItemDTO(kind: "make", id: "a19f04c2e7d3", name: .string("  "), deletedAt: .number(1_796_000_000),
                                            daysLeft: nil, purgeAt: nil)
                let filled = MakeTrashItem(bare, retention: 30)
                try expect(filled?.name == "Untitled", "a blank name read \(filled?.name ?? "nil")")
                try expect(filled?.purgeAt == Date(timeIntervalSince1970: 1_796_000_000 + 30 * 86400), "removal date from the delete")
                return "2 kept, other kinds left out, blank name and missing date filled"
            }),
            ("sample.list", {
                let (store, _) = makeStore()
                try expect(store.isSample && store.load == .loaded, "sample not loaded")
                try expect(store.items.map(\.name) == ["Spring sale poster", "Price list", "Opening hours page"], "order \(store.items.map(\.name))")
                try expect(store.items.map(\.daysLeft) == [30, 26, 3], "days left \(store.items.map(\.daysLeft))")
                return "3 samples, newest first, 30, 26 and 3 days left"
            }),
            ("sample.delete-restore", {
                let (store, designs) = makeStore()
                let doc = DesignSample.makeDoc(title: "Shop window", boards: [DesignSample.blankPhone()], tokens: .standard,
                                               chat: nil, author: "You", summary: "You started the design", fresh: false)
                store.sampleDeleted(doc)
                guard let first = store.items.first else { throw CheckFailed("nothing in the list after a delete") }
                try expect(first.itemID == doc.id && first.isDesign && first.daysLeft == 30, "the deleted design is not first with 30 days")
                let outcome = await store.restore(first)
                try expect(outcome == .done("Restored the design Shop window."), "restore answered \(outcome)")
                try expect(!store.items.contains { $0.id == first.id }, "still in the list after restore")
                try expect(designs.design(doc.id)?.boards.count == doc.boards.count, "the same design did not come back")
                let again = await store.restore(first)
                if case .failed = again {} else { throw CheckFailed("a second restore answered \(again)") }
                return "moved in with 30 days, restored whole, a second restore refused"
            }),
            ("sample.restore-make", {
                let (store, designs) = makeStore()
                guard let make = store.items.first(where: { $0.kind == "make" }) else { throw CheckFailed("no sample make") }
                let outcome = await store.restore(make)
                try expect(outcome == .done("Restored the make Price list."), "restore answered \(outcome)")
                try expect(designs.designs.isEmpty, "a make came back as a design")
                guard let poster = store.items.first(where: \.isDesign) else { throw CheckFailed("no sample design") }
                _ = await store.restore(poster)
                try expect(designs.designs.first?.title == "Spring sale poster", "the sample design did not come back")
                return "a make leaves the list, a sample design comes back to Designs"
            }),
            ("live.not-reached", {
                let (store, _) = makeStore()
                store.accountKey = { "desk.example.com|alex" }
                store.follow()
                try expect(!store.isSample && store.items.isEmpty && store.load == .idle, "a new desktop kept the samples")
                let read = await store.reload()
                try expect(!read, "a read with no paired desktop answered true")
                if case .failed(let words) = store.load {
                    try expect(words.hasPrefix("Recently deleted could not be read."), "words were \(words)")
                    return words
                }
                throw CheckFailed("load is \(store.load)")
            }),
        ])
    }
}
#endif
