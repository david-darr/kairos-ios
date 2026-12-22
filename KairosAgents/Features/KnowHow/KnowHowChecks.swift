import SwiftUI

#if DEBUG
/// What the page reads, sends and keeps, through the real store on the sample.
@MainActor
enum KnowHowChecks {
    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("decode.card", {
                let json = """
                {"cards":[{"id":"a","title":"T","when_to_use":"w","steps":["s"],"tools":[],"gotchas":[],\
                "source":{"kind":"chat","ref":"x","date":"2026-12-21"},"status":"waiting","bot_id":null,"times_used":2,\
                "last_result":null,"last_used":null,"created_at":1,"updated_at":2,"needs_approval":true,"revision":3,\
                "source_open":false}],"counts":{},"limits":{}}
                """
                let card = try KJSON.decode(KnowHowListDTO.self, from: Data(json.utf8)).cards[0]
                try expect(card.whenToUse == "w" && card.timesUsed == 2 && card.needsApproval == true && card.revision == 3, "fields \(card)")
                return "the desktop's card shape is read"
            }),
            ("words.correction", {
                let stored = "The person corrected an earlier run: keep the shop name"
                let shown = KnowHowWords.shown(stored)
                try expect(shown == "You corrected an earlier run: keep the shop name", shown)
                try expect(KnowHowWords.stored(shown) == stored, "not put back")
                return "shown as You, saved as it was stored"
            }),
            ("draft.body", {
                var draft = KnowHowDraft()
                draft.title = " Name "
                draft.steps = ["one", "  ", "two"]
                try expect(draft.body["steps"] as? [String] == ["one", "two"], "blank steps sent")
                try expect(draft.body["title"] as? String == "Name", "title not trimmed")
                draft.steps = [" "]
                try expect(!draft.canSave, "a card with no step can be saved")
                return "blank lines are dropped; a title and a step are needed"
            }),
            ("filters", {
                let cards = SampleKnowHow.cards
                let counts = KnowHowFilter.allCases.map { filter in cards.filter(filter.holds).count }
                try expect(counts == [8, 2, 5, 1, 1], "counts \(counts)")
                return "All leaves retired out"
            }),
            ("off.hidden", {
                let store = KnowHowStore.shared
                store.use(SampleKnowHow(.missing))
                await store.reload()
                try expect(store.status == nil && store.cards.isEmpty, "a desktop without it still shows it")
                return "404: no status, so no row"
            }),
            ("changed.meanwhile", {
                let store = KnowHowStore.shared
                store.use(SampleKnowHow(.conflict))
                await store.reload()
                guard let card = store.card("k-news") else { throw CheckFailed("no card") }
                var draft = KnowHowDraft(card)
                let base = draft
                draft.steps[0] = "Mine"
                guard case .changed(let now) = await store.save(draft, id: card.id, revision: card.revision) else {
                    throw CheckFailed("the 409 was not noticed")
                }
                let fields = KnowHowWords.changed(from: base, to: KnowHowDraft(now))
                try expect(fields == ["Step 4"], "differs: \(fields)")
                guard case .done(let saved) = await store.save(draft, id: card.id, revision: now.revision) else {
                    throw CheckFailed("Save mine did not save")
                }
                try expect(saved.steps[0] == "Mine", "text lost")
                return "409 read again, Step 4 named, then saved"
            }),
            ("approve.forget", {
                let store = KnowHowStore.shared
                store.use(SampleKnowHow())
                await store.reload()
                try expect(store.status?.waiting == 2, "waiting \(store.status?.waiting ?? -1)")
                guard let card = store.card("k-room") else { throw CheckFailed("no card") }
                _ = await store.act(card, "approve")
                try expect(store.status?.waiting == 1 && store.card("k-room")?.status == "active", "approve")
                _ = await store.forget(card)
                try expect(store.card("k-room") == nil, "still there")
                store.testBackend = nil
                return "the count follows; a forgotten card goes"
            }),
        ])
    }
}

struct KnowHowChecksPage: View {
    var body: some View {
        ChecksPage(title: "Know-how", page: 1, run: KnowHowChecks.run)
    }
}
#endif
