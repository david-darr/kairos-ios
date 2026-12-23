import SwiftUI

// New video's references and styles (Last screens sections 1 and 2, ios-studio-handover.md). A reference is a video
// the desktop reads for its look (POST /api/tab-studio/references, then GET until it ends) or a link, which is kept as
// context and never opened. Nothing here is shown unless the desktop says it has studio_references.

nonisolated struct StudioReferenceDTO: Decodable, Sendable, Hashable {
    nonisolated struct Span: Decodable, Sendable, Hashable { var start: Double?; var end: Double? }
    var referenceId: String
    var status: String
    var progress: Double?
    var analyzedSeconds: Double?
    var duration: Double?
    var analyzedRange: Span?
    var exceedsLimit: Bool?
    var reportId: String?
    var error: String?
    var reused: Bool?
}

/// GET /api/style-references/{report}/traits: what each trait rests on, and numbers and labels about it.
nonisolated struct StudioTraitsDTO: Decodable, Sendable {
    var traits: [String: StudioTraitDTO]
}

nonisolated struct StudioTraitDTO: Decodable, Sendable, Hashable {
    nonisolated struct Summary: Decodable, Sendable, Hashable {
        var colours: [String?]?
        var medianShotSeconds: Double?
        var shotsPerMinute: Double?
        var wordsPerSecond: Double?
        var moves: [String: Double]?
        var kinds: [String: Double]?
        var placement: String?
        var loudnessDbfs: Double?
    }
    var basis: String
    var summary: Summary?
}

/// POST .../select: what the person's own choices kept, and what Kairos cannot match.
nonisolated struct StudioTraitChoiceDTO: Decodable, Sendable {
    var cannotMatch: [String]?
    var locked: [String]?
}

/// GET /api/style-packs: saved styles and the ones built in, each with two colours for its tile.
nonisolated struct StudioPacksDTO: Decodable, Sendable {
    nonisolated struct Pack: Decodable, Sendable, Hashable, Identifiable {
        var id: String
        var name: String?
        var approvedVersion: Int?
        var swatch: [String]?
    }
    var packs: [Pack]?
    var builtIn: [Pack]?
}

extension APIClient {
    func studioStartReference(attachmentID: String) async throws -> StudioReferenceDTO {
        try await post("/api/tab-studio/references", json: ["attachment_id": attachmentID])
    }

    func studioReference(_ id: String) async throws -> StudioReferenceDTO {
        try await get("/api/tab-studio/references/\(id)")
    }

    func studioCancelReference(_ id: String) async throws -> StudioReferenceDTO {
        try await post("/api/tab-studio/references/\(id)/cancel")
    }

    func studioTraits(report: String) async throws -> [String: StudioTraitDTO] {
        let answer: StudioTraitsDTO = try await get("/api/style-references/\(report)/traits")
        return answer.traits
    }

    func studioSelectTraits(report: String, on: [String: Bool]) async throws -> StudioTraitChoiceDTO {
        try await post("/api/style-references/\(report)/select", json: ["on": on])
    }

    func studioPacks() async throws -> StudioPacksDTO {
        try await get("/api/style-packs")
    }
}

/// The style a new video is made in.
nonisolated enum StudioStyle: Hashable, Sendable {
    case auto
    case reference(report: String, name: String)
    case builtIn(id: String, name: String)
    case saved(id: String, version: Int, name: String)

    var words: String {
        switch self {
        case .auto: "Kairos chooses"
        case .reference(_, let name): "From \(name)"
        case .builtIn(_, let name), .saved(_, _, let name): name
        }
    }

    var json: [String: Any] {
        switch self {
        case .auto: ["kind": "auto"]
        case .reference(let report, _): ["kind": "reference", "report_id": report]
        case .builtIn(let id, _): ["kind": "builtin", "pack_id": id]
        case .saved(let id, let version, _): ["kind": "saved", "pack_id": id, "version": version]
        }
    }
}

/// One reference in the list: a video being added or read, or a link.
struct StudioRef: Identifiable, Equatable {
    enum Phase: Equatable {
        case waiting
        case reading(Double)
        case ready
        case cancelled
        case failed(String)

        var isLive: Bool {
            switch self {
            case .waiting, .reading: true
            default: false
            }
        }
    }

    var id = UUID().uuidString
    var link: String?
    var name = ""
    var attachmentID: String?
    var record: StudioReferenceDTO?
    /// How much of the file has reached the desktop, while it is on its way.
    var sending: Double?
    var failure: String?
    var cancelled = false
    /// The traits switched off or on by hand; a trait not named is on.
    var traitsOn: [String: Bool] = [:]
    /// A file another device added to the draft: listed, but this phone did not watch it being read.
    var kept = false

    var isLink: Bool { link != nil }

    var title: String {
        guard let link else { return name }
        var short = link
        for start in ["https://", "http://", "www."] where short.hasPrefix(start) { short.removeFirst(start.count) }
        while short.hasSuffix("/") { short.removeLast() }
        return short
    }

    var phase: Phase {
        if kept || isLink { return .ready }
        if let failure { return .failed(failure) }
        if cancelled { return .cancelled }
        guard let record else { return .waiting }
        switch record.status {
        case "ready": return .ready
        case "cancelled": return .cancelled
        case "failed": return .failed(record.error ?? "Could not read this video")
        case "analyzing": return .reading(min(max(record.progress ?? 0, 0), 1))
        default: return .waiting
        }
    }

    var reportID: String? { record?.reportId }

    /// As the draft keeps it. A video that was not read is left out: the video starts without it. A read one carries its
    /// report, so the video starts with its style, and the "What to take" switches the person moved. They go here and
    /// not on the style, as on the desktop: there a take on the style would win over one changed later.
    func json(traits: Bool) -> [String: Any]? {
        if let link { return ["kind": "link", "url": link] }
        guard phase == .ready, let attachmentID else { return nil }
        var body: [String: Any] = ["kind": "file", "id": attachmentID, "filename": name]
        if let reportID {
            body["report_id"] = reportID
            if traits, !traitsOn.isEmpty { body["take"] = traitsOn }
        }
        return body
    }

    static func clock(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return "\(whole / 60):\(String(format: "%02d", whole % 60))"
    }

    var readingLine: String {
        guard case .reading(let progress) = phase else { return "Waiting to start" }
        var line = "Reading \(Int((progress * 100).rounded()))%"
        if let done = record?.analyzedSeconds, let total = record?.duration, total > 0 {
            line += " · \(Self.clock(done)) of \(Self.clock(total))"
        }
        return line
    }

    /// Only when part of the video is past the limit.
    var rangeLine: String? {
        guard record?.exceedsLimit == true, let range = record?.analyzedRange, let end = range.end, let total = record?.duration else { return nil }
        return "Read \(Self.clock(range.start ?? 0)) to \(Self.clock(end)) of \(Self.clock(total)). The rest is past the limit."
    }
}

/// The references of one new video, and the reading of each.
@Observable final class StudioReferences {
    static let most = 3
    var items: [StudioRef] = []
    /// Why the last thing picked was not added.
    var refusal: String?
    /// The desktop's traits for a finished report, asked once each.
    var traits: [String: [String: StudioTraitDTO]] = [:]
    var choices: [String: StudioTraitChoiceDTO] = [:]
    @ObservationIgnored private var work: [String: Task<Void, Never>] = [:]

    var room: Int { max(0, Self.most - items.count) }
    var reading: StudioRef? { items.first { !$0.isLink && $0.phase.isLive } }
    /// The video a style can be taken from.
    var read: StudioRef? { items.first { !$0.isLink && $0.phase == .ready && $0.record?.reportId != nil } }

    /// The line under "Reference" on New video.
    var summary: String {
        if items.isEmpty { return "No reference" }
        if let reading {
            if case .reading(let progress) = reading.phase { return "Reading \(reading.name), \(Int((progress * 100).rounded()))%" }
            return "Reading \(reading.name)"
        }
        let videos = items.filter { !$0.isLink }, links = items.count - videos.count
        let linked = links == 1 ? "1 link" : "\(links) links"
        if videos.isEmpty { return links == 1 ? items[0].title : linked }
        let named = videos.count == 1 ? videos[0].name : "\(videos.count) videos"
        return links == 0 ? named : "\(named) and \(linked)"
    }

    func json(traits: Bool) -> [[String: Any]] { items.compactMap { $0.json(traits: traits) } }

    /// Whether a saved draft holds what was sent. A desktop from before reports leaves them out, so only the files count there.
    static func same(_ saved: [StudioDraftDTO.Reference], as sent: [[String: Any]]) -> Bool {
        guard saved.count == sent.count else { return false }
        return zip(saved, sent).allSatisfy { saved, sent in
            guard saved.url == sent["url"] as? String, saved.id == sent["id"] as? String else { return false }
            guard let report = saved.reportId else { return true }
            return report == sent["report_id"] as? String && (saved.take ?? [:]) == (sent["take"] as? [String: Bool] ?? [:])
        }
    }

    private func update(_ id: String, _ change: (inout StudioRef) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    func addLink(_ text: String) -> Bool {
        var link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty, room > 0 else { return false }
        if !link.lowercased().hasPrefix("http://") && !link.lowercased().hasPrefix("https://") { link = "https://" + link }
        guard link.count <= 500, !link.contains(where: \.isWhitespace), link.contains(".") else {
            refusal = "That does not look like a link."
            return false
        }
        refusal = nil
        if !items.contains(where: { $0.link == link }) { items.append(StudioRef(link: link)) }
        return true
    }

    /// Send a picked video to the desktop and start reading it.
    func add(_ pick: MediaPick) {
        guard case .ready(let media) = pick else {
            if case .refused(let words) = pick { refusal = words }
            return
        }
        guard media.kind == .video else {
            refusal = "That is not a video. A reference is a video."
            return
        }
        guard room > 0, let client = Connection.shared.client else { return }
        refusal = nil
        let item = StudioRef(name: media.name, sending: 0)
        items.append(item)
        let id = item.id
        work[id] = Task {
            do {
                let file = OutgoingFile(name: media.name, mimeType: ChatFile.mimeType(forName: media.name), data: media.data)
                let sent = try await client.chatUpload(file) { fraction in
                    Task { @MainActor in self.update(id) { $0.sending = fraction } }
                }
                try Task.checkCancellation()
                update(id) {
                    $0.attachmentID = sent.id
                    $0.name = sent.filename ?? media.name
                    $0.sending = nil
                }
                await start(id)
            } catch is CancellationError {
            } catch {
                update(id) { $0.failure = APIError.plain(error); $0.sending = nil }
            }
        }
    }

    private func start(_ id: String) async {
        guard let client = Connection.shared.client, let attachment = items.first(where: { $0.id == id })?.attachmentID else { return }
        do {
            let record = try await client.studioStartReference(attachmentID: attachment)
            update(id) { $0.record = record }
            await follow(id)
        } catch is CancellationError {
        } catch {
            update(id) { $0.failure = APIError.plain(error) }
        }
    }

    /// Ask until the reading ends. A missed answer is asked again; only "no such reference" ends it.
    private func follow(_ id: String) async {
        while !Task.isCancelled, let item = items.first(where: { $0.id == id }), item.phase.isLive,
              let reference = item.record?.referenceId, let client = Connection.shared.client {
            try? await Task.sleep(for: .seconds(1.2))
            if Task.isCancelled { return }
            do {
                let record = try await client.studioReference(reference)
                update(id) { $0.record = record }
            } catch APIError.server(404, let words) {
                update(id) { $0.failure = words }
            } catch {
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func cancel(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard let reference = item.record?.referenceId else {
            // Not at the desktop yet: there is nothing there to cancel.
            remove(id)
            return
        }
        guard let client = Connection.shared.client else { return }
        Task {
            do {
                let record = try await client.studioCancelReference(reference)
                work[id]?.cancel()
                update(id) { $0.record = record }
            } catch {
                refusal = APIError.plain(error)
            }
        }
    }

    /// "Read again" after a cancel, "Try again" after a failure.
    func again(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard item.attachmentID != nil else {
            // It never arrived: pick it again.
            remove(id)
            refusal = "Pick the video again."
            return
        }
        update(id) { $0.failure = nil; $0.cancelled = false; $0.record = nil }
        work[id]?.cancel()
        work[id] = Task { await start(id) }
    }

    func remove(_ id: String) {
        work[id]?.cancel()
        work[id] = nil
        items.removeAll { $0.id == id }
        refusal = nil
    }

    func loadTraits(_ report: String) async {
        guard traits[report] == nil, let client = Connection.shared.client else { return }
        do {
            traits[report] = try await client.studioTraits(report: report)
        } catch {
            refusal = APIError.plain(error)
        }
    }

    /// Switch one trait, and ask what that leaves Kairos unable to match.
    func choose(_ id: String, trait: String, on: Bool) {
        update(id) { $0.traitsOn[trait] = on }
        guard let item = items.first(where: { $0.id == id }), let report = item.record?.reportId,
              let client = Connection.shared.client else { return }
        Task {
            if let choice = try? await client.studioSelectTraits(report: report, on: item.traitsOn) { choices[report] = choice }
        }
    }

    /// The draft as another device left it.
    func keep(_ list: [StudioDraftDTO.Reference]) {
        work.values.forEach { $0.cancel() }
        work = [:]
        items = list.compactMap { item in
            if item.kind == "link", let url = item.url { return StudioRef(link: url) }
            guard let attachment = item.id else { return nil }
            // Read before, on another device: its report and its switches come back with it.
            let record = item.reportId.map { StudioReferenceDTO(referenceId: "", status: "ready", reportId: $0) }
            return StudioRef(name: item.filename ?? "video", attachmentID: attachment, record: record, traitsOn: item.take ?? [:], kept: true)
        }
    }

    func stop() {
        work.values.forEach { $0.cancel() }
    }
}
