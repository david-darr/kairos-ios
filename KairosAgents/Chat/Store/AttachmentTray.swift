import Foundation
import Observation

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
    /// One plain sentence for the chat's toast (a refusal, a file that could not go).
    @ObservationIgnored var onNotice: (String) -> Void = { _ in }

    @ObservationIgnored private let upload: Upload
    /// The bytes of each file not sent yet, so a failed upload can be tried again.
    @ObservationIgnored private var files: [String: OutgoingFile] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    init(upload: @escaping Upload) {
        self.upload = upload
    }

    var isEmpty: Bool { items.isEmpty }
    var isUploading: Bool { items.contains { $0.phase == .uploading } }
    var hasFailed: Bool { items.contains(where: \.isFailed) }

    /// Stage a picked file and start its upload. False (and a notice) when the message cannot take it.
    @discardableResult
    func add(_ media: PreparedMedia) -> Bool {
        if let refusal = AttachmentRules.refusal(name: media.name, size: media.data.count, kind: media.kind, staged: items) {
            onNotice(refusal)
            return false
        }
        let id = "staged-" + UUID().uuidString
        // Pictures and videos keep their bytes on the phone, so they show (and play) before the desktop has them.
        let keep = media.kind == .image || media.kind == .video
        let file = ChatFile(id: id, name: media.name, kind: media.kind, size: media.data.count,
                            local: keep ? media.data : nil, poster: media.poster)
        items.append(StagedAttachment(id: id, file: file, remoteID: nil, phase: .uploading))
        files[id] = OutgoingFile(name: media.name, mimeType: ChatFile.mimeType(forName: media.name), data: media.data)
        start(id)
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
        items.removeAll { $0.id == item.id }
    }

    /// What the next message carries, and the tray empties. nil (with a notice) while a file is still uploading
    /// or one failed: nothing is sent without a file the person picked.
    func takeForSend() -> [StagedAttachment]? {
        if isUploading {
            onNotice("Wait for the files to finish uploading.")
            return nil
        }
        if hasFailed {
            onNotice("A file did not upload. Try it again or remove it.")
            return nil
        }
        let taken = items
        items = []
        files = [:]
        tasks = [:]
        return taken
    }

    private func start(_ id: String) {
        guard let file = files[id] else { return }
        tasks[id]?.cancel()
        let upload = upload
        tasks[id] = Task { [weak self] in
            do {
                let remote = try await upload(file) { fraction in
                    Task { @MainActor [weak self] in self?.moved(id, fraction) }
                }
                guard !Task.isCancelled, let self, let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.items[index].remoteID = remote
                self.items[index].progress = 1
                self.items[index].phase = .ready
                self.tasks[id] = nil
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), let self,
                      let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                let words = error.plainWords
                self.items[index].phase = .failed(words)
                self.tasks[id] = nil
                self.onNotice("\(file.name) did not upload. \(words)")
            }
        }
    }

    private func moved(_ id: String, _ fraction: Double) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].phase == .uploading else { return }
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
