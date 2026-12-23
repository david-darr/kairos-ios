import Foundation
import Observation
import os

/// One picked photo, video or file, ready to upload: its bytes as the desktop will get them.
nonisolated struct PreparedMedia: Hashable, Sendable {
    var name: String
    var data: Data
    var kind: ChatFile.Kind
    /// A still of a video, for the composer chip and the tile in the conversation.
    var poster: Data? = nil
}

/// What the desktop takes in one message, checked on the phone first so a refusal is said before anything uploads.
/// The numbers are the desktop's own: routes/chat_routes.py (25 MB a file), routes/bot_chat_routes.py (10 files),
/// services/chat_service.py: validate_image_attachments (4 pictures, 15 MB of pictures), and the desktop composer
/// (static/js/botsChatAttachments.js: pictures up to 10 MB).
nonisolated enum AttachmentRules {
    static let maxFiles = 10
    static let fileLimit = 25 * 1024 * 1024
    static let imageLimit = 10 * 1024 * 1024
    static let imagesPerMessage = 4
    static let imagesTotal = 15 * 1024 * 1024

    /// Why this file cannot join the message, in one plain sentence, or nil when it can.
    /// `staged` is what the message already carries; a file that failed to upload does not count.
    static func refusal(name: String, size: Int, kind: ChatFile.Kind, staged: [StagedAttachment]) -> String? {
        let carried = staged.filter { !$0.isFailed }
        if size <= 0 { return "\(name) is empty." }
        if carried.count >= maxFiles { return "A message can carry up to \(maxFiles) files." }
        switch kind {
        case .video:
            if size > fileLimit {
                return "\(name) is \(ChatFile.sizeText(size)). Videos can be up to 25 MB. Trim it in Photos, or record a shorter one."
            }
        case .image:
            if size > imageLimit { return "\(name) is \(ChatFile.sizeText(size)). Pictures can be up to 10 MB." }
            let pictures = carried.filter { $0.file.kind == .image }
            if pictures.count >= imagesPerMessage { return "A message can carry up to \(imagesPerMessage) pictures." }
            let total = pictures.reduce(0) { $0 + ($1.file.size ?? 0) } + size
            if total > imagesTotal { return "Pictures in one message can add up to 15 MB. Send the rest in the next message." }
        default:
            if size > fileLimit { return "\(name) is \(ChatFile.sizeText(size)). Files can be up to 25 MB." }
        }
        return nil
    }

    /// A video too large to send, said before any of it is read. `called` names it ("This video", a file's name).
    static func videoTooLarge(_ called: String, size: Int) -> String {
        "\(called) is \(ChatFile.sizeText(size)). Videos can be up to 25 MB. Trim it in Photos, or record a shorter one."
    }

    /// `name`, or the same name with a number before its extension ("Invoice 2.pdf") when the message or the chat
    /// already has a file called that. The desktop keeps each message's files by name in one folder per chat
    /// (core/attachments.py: resolve_for_turn), so two files with one name would overwrite each other there.
    /// Names are compared without case: the desktop may run on a disk that ignores it.
    static func uniqueName(_ name: String, taken: Set<String>) -> String {
        let used = Set(taken.map { $0.lowercased() })
        guard used.contains(name.lowercased()) else { return name }
        let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 }
        let base = dot.map { String(name[..<$0]) } ?? name
        let ext = dot.map { String(name[$0...]) } ?? ""
        var number = 2
        while used.contains("\(base) \(number)\(ext)".lowercased()) { number += 1 }
        return "\(base) \(number)\(ext)"
    }

    /// The picture types the desktop shows and hands to a model as a picture, by their first bytes
    /// (core/attachments.py: image_mime). Answers the file extension, or nil for anything else (HEIC, TIFF).
    static func pictureType(_ data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "png" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if head.count >= 12, head.starts(with: Array("RIFF".utf8)), Array(head[8..<12]) == Array("WEBP".utf8) { return "webp" }
        if head.starts(with: Array("GIF87a".utf8)) || head.starts(with: Array("GIF89a".utf8)) { return "gif" }
        return nil
    }
}

/// The files picked for a chat's next message: each one uploads to the desktop as soon as it is picked, with its
/// progress, and a failed one waits to be tried again or removed. A message can only go once every file is up.
@Observable
final class AttachmentTray {
    typealias Upload = (OutgoingFile, @escaping @Sendable (Double) -> Void) async throws -> String

    private(set) var items: [StagedAttachment] = []
    /// Picked items still being made ready (a photo redrawn, a video copied out of Photos). They count as part of
    /// the next message: it waits for them.
    private(set) var preparing = 0
    /// One plain sentence for the chat's toast (a refusal, a file that could not go).
    @ObservationIgnored var onNotice: (String) -> Void = { _ in }
    /// The names of the files the chat already holds, so a new one never takes the same name.
    @ObservationIgnored var knownNames: () -> [String] = { [] }

    @ObservationIgnored private let upload: Upload
    /// The bytes of each file not sent yet, so a failed upload can be tried again.
    @ObservationIgnored private var files: [String: OutgoingFile] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /// Each file's current upload attempt: progress from an earlier attempt is ignored.
    @ObservationIgnored private var attempts: [String: Int] = [:]
    /// Names sent from this tray, so a later file in the same chat never reuses one.
    @ObservationIgnored private var sentNames: Set<String> = []

    init(upload: @escaping Upload) {
        self.upload = upload
    }

    /// Nothing picked and nothing on its way.
    var isEmpty: Bool { items.isEmpty && preparing == 0 }
    var isUploading: Bool { items.contains { $0.phase == .uploading } }
    var hasFailed: Bool { items.contains(where: \.isFailed) }
    /// How many more files the next message can take, counting those still being made ready.
    var room: Int { max(0, AttachmentRules.maxFiles - items.filter { !$0.isFailed }.count - preparing) }
    /// Why nothing more can be picked now, or nil when something can.
    var fullRefusal: String? { room == 0 ? "A message can carry up to \(AttachmentRules.maxFiles) files." : nil }

    /// `count` picked items are being made ready.
    func beginPreparing(_ count: Int) {
        preparing += max(0, count)
    }

    /// One picked item is ready (or was refused).
    func endPreparing() {
        preparing = max(0, preparing - 1)
    }

    /// Stage a picked file and start its upload. False (and a notice) when the message cannot take it.
    @discardableResult
    func add(_ media: PreparedMedia) -> Bool {
        if let refusal = stage(media) {
            onNotice(refusal)
            return false
        }
        return true
    }

    /// Stage a picked file and start its upload, or answer why the message cannot take it (nothing is said).
    func stage(_ media: PreparedMedia) -> String? {
        if let refusal = AttachmentRules.refusal(name: media.name, size: media.data.count, kind: media.kind, staged: items) {
            return refusal
        }
        let taken = Set(items.map(\.file.name)).union(sentNames).union(knownNames())
        let name = AttachmentRules.uniqueName(media.name, taken: taken)
        let id = "staged-" + UUID().uuidString
        // Pictures and videos keep their bytes on the phone, so they show (and play) before the desktop has them.
        let keep = media.kind == .image || media.kind == .video
        let file = ChatFile(id: id, name: name, kind: media.kind, size: media.data.count,
                            local: keep ? media.data : nil, poster: media.poster)
        items.append(StagedAttachment(id: id, file: file, remoteID: nil, phase: .uploading))
        files[id] = OutgoingFile(name: name, mimeType: ChatFile.mimeType(forName: name), data: media.data)
        start(id)
        return nil
    }

    /// A picture that is already on the desktop (one marked in the viewer): it goes with the next message as it is.
    @discardableResult
    func addReady(name: String, picture: Data?, remoteID: String) -> Bool {
        if let fullRefusal {
            onNotice(fullRefusal)
            return false
        }
        let id = "staged-" + UUID().uuidString
        let file = ChatFile(id: id, name: name, kind: .image, size: picture?.count, local: picture)
        items.append(StagedAttachment(id: id, file: file, remoteID: remoteID, phase: .ready, progress: 1))
        return true
    }

    /// Upload a file that failed, again.
    func retry(_ item: StagedAttachment) {
        guard item.isFailed, files[item.id] != nil, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].phase = .uploading
        items[index].progress = 0
        start(item.id)
    }

    func remove(_ item: StagedAttachment) {
        tasks.removeValue(forKey: item.id)?.cancel()
        files[item.id] = nil
        attempts[item.id] = nil
        items.removeAll { $0.id == item.id }
    }

    /// What the next message carries, and the tray empties. nil (with a notice) while a file is still uploading,
    /// being made ready, or failed: nothing is sent without a file the person picked.
    func takeForSend() -> [StagedAttachment]? {
        if preparing > 0 {
            onNotice("Wait for the photos and videos to finish getting ready.")
            return nil
        }
        if isUploading {
            onNotice("Wait for the files to finish uploading.")
            return nil
        }
        if hasFailed {
            onNotice("A file did not upload. Try it again or remove it.")
            return nil
        }
        if items.count > AttachmentRules.maxFiles {
            onNotice("A message can carry up to \(AttachmentRules.maxFiles) files. Remove some, then send.")
            return nil
        }
        let taken = items
        items = []
        files = [:]
        tasks = [:]
        attempts = [:]
        sentNames.formUnion(taken.map(\.file.name))
        return taken
    }

    /// A message the desktop did not take: its files go back in front of anything picked since. They are already
    /// on the desktop, which keeps them, so they go again with the next send without uploading again.
    func restore(_ taken: [StagedAttachment]) {
        let back = taken.filter { item in !items.contains { $0.id == item.id } }
        guard !back.isEmpty else { return }
        items = back + items
    }

    private func start(_ id: String) {
        guard let file = files[id] else { return }
        tasks[id]?.cancel()
        let attempt = (attempts[id] ?? 0) + 1
        attempts[id] = attempt
        let upload = upload
        // URLSession reports every chunk; only a step of a percent or more reaches the screen.
        let gate = ProgressGate()
        tasks[id] = Task { [weak self] in
            do {
                let remote = try await upload(file) { fraction in
                    guard gate.passes(fraction) else { return }
                    Task { @MainActor [weak self] in self?.moved(id, attempt: attempt, fraction) }
                }
                guard !Task.isCancelled, let self, self.attempts[id] == attempt,
                      let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.items[index].remoteID = remote
                self.items[index].progress = 1
                self.items[index].phase = .ready
                self.tasks[id] = nil
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), let self, self.attempts[id] == attempt,
                      let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                let words = error.plainWords
                self.items[index].phase = .failed(words)
                self.tasks[id] = nil
                self.onNotice("\(file.name) did not upload. \(words)")
            }
        }
    }

    private func moved(_ id: String, attempt: Int, _ fraction: Double) {
        // A tick from an attempt that was cancelled or replaced never moves the ring of the one running now.
        guard attempts[id] == attempt, let index = items.firstIndex(where: { $0.id == id }),
              items[index].phase == .uploading else { return }
        // Never back, and never "done" before the desktop answered.
        items[index].progress = max(items[index].progress, min(0.97, fraction))
    }

    #if DEBUG
    /// Debug pictures: a file in a given state, without an upload.
    func debugInsert(_ item: StagedAttachment) {
        items.append(item)
        if let data = item.file.local {
            files[item.id] = OutgoingFile(name: item.file.name, mimeType: ChatFile.mimeType(forName: item.file.name), data: data)
        }
    }
    #endif
}

/// Lets an upload's progress through only when it moved a percent or more, so a 25 MB video does not start a
/// main-actor task for every chunk. URLSession calls it on its own queue.
nonisolated final class ProgressGate: Sendable {
    private let last = OSAllocatedUnfairLock(initialState: -1.0)

    func passes(_ fraction: Double) -> Bool {
        last.withLock { value in
            guard fraction >= value + 0.01 else { return false }
            value = fraction
            return true
        }
    }
}
