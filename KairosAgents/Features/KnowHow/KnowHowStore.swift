import Foundation
import Observation

/// Where the cards come from: the paired desktop, or the sample.
@MainActor
protocol KnowHowBackend {
    /// nil when the desktop has no know-how (404).
    func status() async throws -> KnowHowStatusDTO?
    func setStatus(on: Bool?, learn: Bool?) async throws -> KnowHowStatusDTO
    func cards(query: String) async throws -> [KnowHowCardDTO]
    func card(_ id: String) async throws -> KnowHowCardDTO
    func add(_ draft: KnowHowDraft) async throws -> KnowHowCardDTO
    func edit(_ id: String, _ draft: KnowHowDraft, revision: Int) async throws -> KnowHowCardDTO
    /// "approve", "retire" or "restore".
    func act(_ id: String, _ action: String) async throws -> KnowHowCardDTO
    func forget(_ id: String) async throws
    func forgetAll() async throws
    func export() async throws -> Data
}

struct LiveKnowHow: KnowHowBackend {
    let client: APIClient

    func status() async throws -> KnowHowStatusDTO? {
        try await APIClient.unlessMissing { try await client.get("/api/know-how/status") }
    }
    func setStatus(on: Bool?, learn: Bool?) async throws -> KnowHowStatusDTO {
        var body: [String: Any] = [:]
        body["on"] = on
        body["learn"] = learn
        return try await client.request("PUT", "/api/know-how/status", json: body)
    }
    func cards(query: String) async throws -> [KnowHowCardDTO] {
        let list: KnowHowListDTO = try await client.get("/api/know-how", query: ["q": query.isEmpty ? nil : query])
        return list.cards
    }
    func card(_ id: String) async throws -> KnowHowCardDTO { try await client.get("/api/know-how/\(id)") }
    func add(_ draft: KnowHowDraft) async throws -> KnowHowCardDTO { try await client.post("/api/know-how", json: draft.body) }
    func edit(_ id: String, _ draft: KnowHowDraft, revision: Int) async throws -> KnowHowCardDTO {
        var body = draft.body
        body["expected_revision"] = revision
        return try await client.request("PUT", "/api/know-how/\(id)", json: body)
    }
    func act(_ id: String, _ action: String) async throws -> KnowHowCardDTO {
        try await client.post("/api/know-how/\(id)/\(action)")
    }
    func forget(_ id: String) async throws { try await client.call("DELETE", "/api/know-how/\(id)") }
    func forgetAll() async throws { try await client.call("DELETE", "/api/know-how") }
    func export() async throws -> Data { try await client.send(client.urlRequest("GET", "/api/know-how/export")) }
}

@MainActor @Observable
final class KnowHowStore {
    static let shared = KnowHowStore()

    enum Load: Equatable { case loading, loaded, failed(String) }

    /// nil until a status read answers, and when the desktop has no know-how: the Settings row is then hidden.
    private(set) var status: KnowHowStatusDTO?
    private(set) var cards: [KnowHowCardDTO] = []
    private(set) var load: Load = .loading
    var query = ""
    var filter: KnowHowFilter = .all
    /// One line about the last action, shown as a toast.
    var said: String?

    /// Set by debug pictures and checks; nil uses the desktop or the sample.
    @ObservationIgnored var testBackend: KnowHowBackend?
    @ObservationIgnored private let sample = SampleKnowHow()
    @ObservationIgnored private var account: String?

    var backend: KnowHowBackend {
        if let testBackend { return testBackend }
        if !Connection.shared.usesSampleData, let client = Connection.shared.client { return LiveKnowHow(client: client) }
        return sample
    }

    /// Cards read from one account are never shown under another.
    private func sameAccount() {
        guard account != ChatThumbAccount.key else { return }
        account = ChatThumbAccount.key
        status = nil
        cards = []
        load = .loading
        query = ""
        filter = .all
    }

    private func current(_ key: String?) -> Bool { key == ChatThumbAccount.key }

    func refreshStatus() async {
        sameAccount()
        let key = account
        do {
            let fresh = try await backend.status()
            guard current(key) else { return }
            status = fresh
        } catch {
            // Not reached: what was known stays.
        }
    }

    func reload() async {
        sameAccount()
        let key = account
        let words = query
        if cards.isEmpty { load = .loading }
        do {
            let fresh = try await backend.status()
            guard current(key) else { return }
            status = fresh
            guard fresh?.on == true else { load = .loaded; cards = []; return }
            let list = try await backend.cards(query: words)
            guard current(key), words == query else { return }
            cards = list
            load = .loaded
        } catch {
            guard current(key) else { return }
            load = .failed(APIError.plain(error))
        }
    }

    var shown: [KnowHowCardDTO] { cards.filter(filter.holds) }
    func count(_ filter: KnowHowFilter) -> Int { cards.filter(filter.holds).count }
    func card(_ id: String) -> KnowHowCardDTO? { cards.first { $0.id == id } }

    private func put(_ card: KnowHowCardDTO) {
        if let index = cards.firstIndex(where: { $0.id == card.id }) { cards[index] = card } else { cards.insert(card, at: 0) }
    }

    private func recount() async {
        let key = account
        if let fresh = try? await backend.status(), current(key) { status = fresh }
    }

    func turnOn() async -> String? {
        if let failed = await change({ status = try await backend.setStatus(on: true, learn: nil) }) { return failed }
        await reload()
        return nil
    }

    /// A debug picture starts from its own sample.
    func use(_ fixture: KnowHowBackend) {
        testBackend = fixture
        status = nil
        cards = []
        load = .loading
    }
    func setLearn(_ learn: Bool) async -> String? { await change { status = try await backend.setStatus(on: nil, learn: learn) } }

    /// The plain words of what went wrong, or nil.
    private func change(_ work: () async throws -> Void) async -> String? {
        do {
            try await work()
            return nil
        } catch {
            return APIError.plain(error)
        }
    }

    /// Approve, retire or restore. Approval may answer with the card it was added to.
    func act(_ card: KnowHowCardDTO, _ action: String) async -> (card: KnowHowCardDTO?, problem: String?) {
        do {
            let fresh = try await backend.act(card.id, action)
            if fresh.id != card.id {
                cards.removeAll { $0.id == card.id }
                said = "Approved, and added to a card you already had"
            }
            put(fresh)
            await recount()
            return (fresh, nil)
        } catch {
            await reload()
            return (nil, APIError.plain(error))
        }
    }

    enum Saved { case done(KnowHowCardDTO), changed(KnowHowCardDTO), failed(String) }

    /// A new card (no `id`), or an edit against the revision the person started from.
    func save(_ draft: KnowHowDraft, id: String?, revision: Int) async -> Saved {
        do {
            let fresh: KnowHowCardDTO
            if let id { fresh = try await backend.edit(id, draft, revision: revision) } else { fresh = try await backend.add(draft) }
            put(fresh)
            return .done(fresh)
        } catch APIError.server(let code, let detail) where code == 409 && id != nil {
            guard let id, let now = try? await backend.card(id) else { return .failed(detail) }
            put(now)
            return .changed(now)
        } catch {
            return .failed(APIError.plain(error))
        }
    }

    func forget(_ card: KnowHowCardDTO) async -> String? {
        await change {
            try await backend.forget(card.id)
            cards.removeAll { $0.id == card.id }
            await recount()
        }
    }

    func forgetAll() async -> String? {
        await change {
            try await backend.forgetAll()
            cards = []
            await recount()
        }
    }

    /// The export, written to a file to share.
    func exportFile() async -> (url: URL?, problem: String?) {
        do {
            let data = try await backend.export()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("kairos-know-how.json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return (url, nil)
        } catch {
            return (nil, APIError.plain(error))
        }
    }
}
