import Foundation

// The desktop's Recently deleted for makes (routes/content_trash_routes.py over core/content_trash.py), as the phone
// reads it. Library > Makes on the desktop (Makes unit D) uses the same routes.
//
// - GET /api/content-trash?area=makes lists the person's own deleted makes and designs, newest first, each with the
//   days left before the desktop removes it for good (30 days after it was deleted, by its daily sweep).
// - Deleting and restoring are two steps. POST /api/content-trash/ask names the item and answers a one-time code
//   bound to this account, this person, the action and the item; POST /api/content-trash/act with the phone's own
//   token carries it out. A code alone does nothing, and it is spent by its first use.
// - A make or a design can be deleted (moved here) or restored. Its owner can also delete one here forever, now
//   (2026-12-02): POST /api/content-trash/forever/ask {kind, id} answers a code for the same /act. Only the owner's own
//   rows say can_purge true. A desktop without that route answers 404 Not Found: the phone then stops offering it.

// MARK: - Answers

/// One deleted make or design (content_trash._public).
nonisolated struct MakeTrashItemDTO: Decodable, Sendable {
    var kind: String
    var id: String
    var name: JSONValue?
    var deletedAt: JSONValue?
    var daysLeft: JSONValue?
    var purgeAt: JSONValue?
    /// The person's own row, which Delete forever may remove (absent on a desktop without Delete forever).
    var canPurge: JSONValue? = nil
}

/// GET /api/content-trash?area=makes: {items, retention_days}.
nonisolated struct MakeTrashListDTO: Decodable, Sendable {
    var items: [MakeDesignMaybe<MakeTrashItemDTO>]?
    var retentionDays: JSONValue?
}

/// POST /api/content-trash/ask: what would happen, and the one-time code when it can go ahead.
nonisolated struct MakeTrashAskDTO: Decodable, Sendable {
    var action: JSONValue?
    var kind: JSONValue?
    var id: JSONValue?
    var name: JSONValue?
    var nonce: String?
}

/// POST /api/content-trash/act: a delete answers the trashed record, a restore answers {name, message, ...}.
nonisolated struct MakeTrashActDTO: Decodable, Sendable {
    var kind: JSONValue?
    var id: JSONValue?
    var name: JSONValue?
    var message: JSONValue?
    var daysLeft: JSONValue?
}

// MARK: - Wire helpers

nonisolated enum MakeTrashWire {
    /// The kinds this list holds. The desktop's own list may hold others on an older Kairos; they are left out.
    static let kinds: Set<String> = ["make", "design"]
    /// How long the desktop keeps a deleted make when it does not say (content_trash.RETENTION_DAYS).
    static let retentionDays = 30
    static let needsNewer = "Your desktop needs a newer Kairos for Recently deleted makes."

    /// A make or design id as the desktop makes them: 12 lowercase hex characters (the ask refuses anything else).
    static func isItemID(_ id: String) -> Bool {
        id.count == 12 && id.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 97 && scalar.value <= 102)
        }
    }

    static func time(_ value: JSONValue?) -> Date? {
        guard let seconds = value?.double else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// The ask's body. Only a delete or a restore of a make or design is ever asked for from here.
    static func askBody(action: String, kind: String, id: String) throws -> [String: Any] {
        guard action == "delete" || action == "restore", kinds.contains(kind), isItemID(id) else {
            throw APIError.unreadable("trash request")
        }
        return ["action": action, "kind": kind, "id": id]
    }

    /// The body of a Delete forever ask: one make or design, by its id.
    static func foreverBody(kind: String, id: String) throws -> [String: Any] {
        guard kinds.contains(kind), isItemID(id) else { throw APIError.unreadable("delete forever request") }
        return ["kind": kind, "id": id]
    }

    /// The desktop has no Delete forever route (an older Kairos): FastAPI's own 404 Not Found, or 405 for a path it
    /// knows only by another method. A 404 with the desktop's own words (the item is gone) is a real answer.
    static func routeMissing(_ error: Error) -> Bool {
        guard case .server(let status, let detail) = error as? APIError else { return false }
        if status == 405 { return true }
        return status == 404 && (detail.isEmpty || detail == "Not Found" || detail.hasPrefix("Your desktop does not have that"))
    }

    /// An older desktop that has no make kinds in its trash answers 422 with a pydantic message, or 404 for a route
    /// it does not have: say what to do, not what the server said.
    static func plainer(_ error: Error) -> Error {
        guard case .server(let status, let detail) = error as? APIError else { return error }
        if status == 422, detail.hasPrefix("Input should") { return APIError.server(status: 422, detail: needsNewer) }
        if status == 404, detail.isEmpty || detail == "Not Found" || detail.hasPrefix("Your desktop does not have that") {
            return APIError.server(status: 404, detail: needsNewer)
        }
        if status == 409 { return APIError.server(status: 409, detail: "That request expired before it was used. Try again.") }
        return error
    }
}

// MARK: - Calls

extension APIClient {

    /// GET /api/content-trash?area=makes: the person's own deleted makes and designs.
    func makeTrashList() async throws -> MakeTrashListDTO {
        do {
            return try await get("/api/content-trash", query: ["area": "makes"])
        } catch {
            throw MakeTrashWire.plainer(error)
        }
    }

    /// Delete (move to Recently deleted) or restore one make or design: the ask, then the act with its one-time code.
    /// The ask changes nothing; the act does it once, as this phone's person.
    func makeTrash(_ action: String, kind: String, id: String) async throws -> MakeTrashActDTO {
        let body = try MakeTrashWire.askBody(action: action, kind: kind, id: id)
        do {
            let asked: MakeTrashAskDTO = try await post("/api/content-trash/ask", json: body)
            guard let nonce = asked.nonce, !nonce.isEmpty else { throw APIError.unreadable("trash code") }
            return try await post("/api/content-trash/act", json: ["nonce": nonce])
        } catch {
            throw MakeTrashWire.plainer(error)
        }
    }
}

/// The desktop has no Delete forever yet. Nothing went wrong and nothing was deleted.
nonisolated struct MakeTrashForeverMissing: Error, Equatable, Sendable {}

extension APIClient {

    /// Delete one of the person's own makes or designs in Recently deleted forever: the ask, then the act with its code.
    /// Throws MakeTrashForeverMissing when the desktop has no such route.
    func makeTrashForever(kind: String, id: String) async throws -> MakeTrashActDTO {
        let body = try MakeTrashWire.foreverBody(kind: kind, id: id)
        let asked: MakeTrashAskDTO
        do {
            asked = try await post("/api/content-trash/forever/ask", json: body)
        } catch {
            if MakeTrashWire.routeMissing(error) { throw MakeTrashForeverMissing() }
            throw MakeTrashWire.plainer(error)
        }
        guard let nonce = asked.nonce, !nonce.isEmpty else { throw APIError.unreadable("trash code") }
        do {
            return try await post("/api/content-trash/act", json: ["nonce": nonce])
        } catch {
            throw MakeTrashWire.plainer(error)
        }
    }
}

// MARK: - Samples

/// A sample answer for every Recently deleted route, shaped like the desktop's own (made-up content).
nonisolated enum MakeTrashSamples {

    static let list = #"""
    {"items": [
      {"kind": "design", "id": "7c3e9a1f0b42", "name": "Spring sale poster", "deleted_at": 1793000000.5,
       "deleted_by": "alex", "days_left": 29, "purge_at": 1795592000.5, "owner": "alex", "can_purge": true},
      {"kind": "make", "id": "a19f04c2e7d3", "name": "Price list", "deleted_at": 1792700000,
       "deleted_by": "alex", "days_left": 26, "purge_at": 1795292000, "owner": "sam", "can_purge": false},
      {"kind": "character", "id": "0a1b2c3d4e5f", "name": "Pip", "deleted_at": 1792600000, "days_left": 25, "purge_at": 1795192000},
      {"kind": "make", "name": "A row with no id"},
      "not a row"
    ], "retention_days": 30}
    """#

    static let empty = #"{"items": [], "retention_days": 30}"#

    static let ask = #"""
    {"action": "restore", "kind": "design", "id": "7c3e9a1f0b42", "name": "Spring sale poster",
     "nonce": "mAdeUpOneTimeCodeForTheSampleOnly1234"}
    """#

    static let deleted = #"""
    {"kind": "design", "id": "3f2a9c1b7d04", "name": "Booking page", "deleted_at": 1793000500.0, "deleted_by": "alex",
     "days_left": 30, "purge_at": 1795592500.0, "owner": "alex"}
    """#

    static let restored = #"""
    {"kind": "make", "id": "a19f04c2e7d3", "name": "Price list", "renamed": false, "renamed_from": null,
     "restored_with": [], "missing": [], "message": "Restored the make Price list."}
    """#

    static let foreverAsk = #"""
    {"action": "forever", "kind": "make", "id": "a19f04c2e7d3", "name": "Price list",
     "nonce": "mAdeUpOneTimeCodeForTheSampleOnly5678"}
    """#

    static let foreverDone = #"""
    {"kind": "make", "id": "a19f04c2e7d3", "name": "Price list", "deleted_at": 1792700000, "deleted_by": "alex",
     "days_left": 26, "purge_at": 1795292000, "owner": "alex", "message": "Deleted the make Price list forever."}
    """#

    static let notFound = #"{"detail": "Not Found"}"#

    static let expired = #"{"detail": "This has expired. Reload Studio and try again."}"#

    static let oldDesktop = #"{"detail": [{"type": "literal_error", "loc": ["body", "kind"], "msg": "Input should be 'character' or 'style_pack'"}]}"#

    static let checks: [DecodeCheck] = [
        DecodeCheck("maketrash.list") {
            let read = try KJSON.decode(MakeTrashListDTO.self, from: MakeTrashSamples.list)
            let rows = (read.items ?? []).compactMap(\.value)
            let kept = rows.filter { MakeTrashWire.kinds.contains($0.kind) }
            guard read.items?.count == 5, rows.count == 3, kept.count == 2, kept[0].id == "7c3e9a1f0b42",
                  kept[0].name?.string == "Spring sale poster", kept[0].daysLeft?.int == 29,
                  MakeTrashWire.time(kept[0].deletedAt) != nil, MakeTrashWire.time(kept[1].purgeAt) != nil,
                  kept[1].kind == "make", read.retentionDays?.int == 30 else {
                throw SampleMismatch("list fields")
            }
            let none = try KJSON.decode(MakeTrashListDTO.self, from: MakeTrashSamples.empty)
            guard none.items?.isEmpty == true else { throw SampleMismatch("empty list") }
            return "2 makes, 1 other kind left out, 2 skipped"
        },
        DecodeCheck("maketrash.ask-act") {
            let ask = try KJSON.decode(MakeTrashAskDTO.self, from: MakeTrashSamples.ask)
            let gone = try KJSON.decode(MakeTrashActDTO.self, from: MakeTrashSamples.deleted)
            let back = try KJSON.decode(MakeTrashActDTO.self, from: MakeTrashSamples.restored)
            guard ask.nonce?.isEmpty == false, ask.name?.string == "Spring sale poster", ask.action?.string == "restore",
                  gone.daysLeft?.int == 30, gone.name?.string == "Booking page",
                  back.message?.string == "Restored the make Price list.", back.kind?.string == "make" else {
                throw SampleMismatch("ask or act fields")
            }
            return "code, delete answer, restore answer"
        },
        DecodeCheck("maketrash.wire") {
            let expired = try KJSON.decode(APIErrorBody.self, from: MakeTrashSamples.expired)
            let old = try KJSON.decode(APIErrorBody.self, from: MakeTrashSamples.oldDesktop)
            let oldWords = APIError.plain(MakeTrashWire.plainer(APIError.server(status: 422, detail: old.text)))
            let missing = APIError.plain(MakeTrashWire.plainer(APIError.server(status: 404, detail: "Not Found")))
            let notOwned = APIError.plain(MakeTrashWire.plainer(APIError.server(status: 404, detail: "No such item.")))
            let spent = APIError.plain(MakeTrashWire.plainer(APIError.server(status: 409, detail: expired.text)))
            let body = try MakeTrashWire.askBody(action: "delete", kind: "design", id: "3f2a9c1b7d04")
            guard oldWords == MakeTrashWire.needsNewer, missing == MakeTrashWire.needsNewer, notOwned == "No such item.",
                  !spent.contains("Studio"), body["kind"] as? String == "design", JSONSerialization.isValidJSONObject(body),
                  (try? MakeTrashWire.askBody(action: "purge", kind: "design", id: "3f2a9c1b7d04")) == nil,
                  (try? MakeTrashWire.askBody(action: "delete", kind: "character", id: "3f2a9c1b7d04")) == nil,
                  (try? MakeTrashWire.askBody(action: "delete", kind: "make", id: "../x")) == nil,
                  MakeTrashWire.isItemID("a19f04c2e7d3"), !MakeTrashWire.isItemID("A19F04C2E7D3"),
                  !MakeTrashWire.isItemID("a19f04c2e7d") else {
                throw SampleMismatch("error words or ask body")
            }
            return "older desktop, missing item, spent code, 3 refused asks"
        },
        DecodeCheck("maketrash.forever") {
            let read = try KJSON.decode(MakeTrashListDTO.self, from: MakeTrashSamples.list)
            let rows = (read.items ?? []).compactMap(\.value).filter { MakeTrashWire.kinds.contains($0.kind) }
            let ask = try KJSON.decode(MakeTrashAskDTO.self, from: MakeTrashSamples.foreverAsk)
            let done = try KJSON.decode(MakeTrashActDTO.self, from: MakeTrashSamples.foreverDone)
            let missing = try KJSON.decode(APIErrorBody.self, from: MakeTrashSamples.notFound)
            let body = try MakeTrashWire.foreverBody(kind: "design", id: "7c3e9a1f0b42")
            guard rows.count == 2, rows[0].canPurge?.bool == true, rows[1].canPurge?.bool == false,
                  ask.action?.string == "forever", ask.nonce?.isEmpty == false,
                  done.message?.string == "Deleted the make Price list forever.",
                  MakeTrashWire.routeMissing(APIError.server(status: 404, detail: missing.text)),
                  MakeTrashWire.routeMissing(APIError.server(status: 405, detail: "Method Not Allowed")),
                  !MakeTrashWire.routeMissing(APIError.server(status: 404, detail: "No such item in Recently deleted.")),
                  !MakeTrashWire.routeMissing(APIError.offline("gone")),
                  body.count == 2, body["id"] as? String == "7c3e9a1f0b42", JSONSerialization.isValidJSONObject(body),
                  (try? MakeTrashWire.foreverBody(kind: "character", id: "7c3e9a1f0b42")) == nil,
                  (try? MakeTrashWire.foreverBody(kind: "make", id: "../x")) == nil else {
                throw SampleMismatch("delete forever fields")
            }
            return "own row, other row, code, answer, missing route, 2 refused bodies"
        },
    ]
}
