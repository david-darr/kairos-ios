#if DEBUG
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Debug only: pictures of photos and videos in a chat, and the checks that stand in for unit tests (this project has
// no test target): the attachment rules, how a picked picture is made ready, and the upload tray.

// MARK: - A pass or fail list

nonisolated struct CheckOutcome: Identifiable, Sendable {
    let id: String
    let passed: Bool
    let detail: String
}

/// A list of checks, failures first, like the decoders' list. A long list is shown a page at a time, so each
/// screenshot holds every row of its page; the header always counts the whole list.
struct ChecksPage: View {
    let title: String
    /// Which page of rows this shows, from 1.
    var page = 1
    let run: () async -> [CheckOutcome]
    /// Rows a page holds: as many as fit on one iPhone screen with two-line details.
    static let perPage = 9
    @State private var outcomes: [CheckOutcome] = []
    @State private var done = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                let failed = outcomes.filter { !$0.passed }
                HStack(spacing: 10) {
                    Image(systemName: !done ? "hourglass" : (failed.isEmpty ? "checkmark.seal.fill" : "xmark.seal.fill"))
                        .font(.system(size: 26))
                        .foregroundStyle(!done ? Palette.inkDim : (failed.isEmpty ? Palette.success : Palette.danger))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(done ? "\(outcomes.count - failed.count) of \(outcomes.count) pass" : "Running")
                            .font(KFont.ui(20, .semibold, relativeTo: .title3))
                            .foregroundStyle(Palette.ink)
                        Text(done ? "\(title) · page \(page) of \(ChecksPage.pages(outcomes.count))" : title)
                            .font(KFont.ui(13.5, relativeTo: .footnote))
                            .foregroundStyle(Palette.inkFaint)
                    }
                }
                .padding(.top, 6)
                ForEach(ChecksPage.rows(failed + outcomes.filter(\.passed), page: page)) { outcome in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: outcome.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(outcome.passed ? Palette.success : Palette.danger)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(outcome.id)
                                .font(KFont.ui(13, .medium, relativeTo: .footnote))
                                .foregroundStyle(Palette.ink)
                            Text(outcome.detail)
                                .font(KFont.ui(11.5, relativeTo: .caption2))
                                .foregroundStyle(outcome.passed ? Palette.inkFaint : Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .kCard(radius: 12)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .kScreen()
        .task {
            guard !done else { return }
            outcomes = await run()
            done = true
        }
    }
}

extension ChecksPage {
    static func pages(_ count: Int) -> Int { max(1, (count + perPage - 1) / perPage) }

    /// The rows of one page, from 1.
    static func rows(_ all: [CheckOutcome], page: Int) -> [CheckOutcome] {
        let start = (max(1, page) - 1) * perPage
        guard start < all.count else { return [] }
        return Array(all[start..<min(all.count, start + perPage)])
    }
}

/// One check: a name, and what was seen. Throws `CheckFailed` with what went wrong.
nonisolated struct CheckFailed: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func expect(_ condition: Bool, _ problem: @autoclosure () -> String) throws {
    if !condition { throw CheckFailed(problem()) }
}

/// Runs each check and records it as passed (with its detail) or failed (with the problem).
func runChecks(_ checks: [(String, () async throws -> String)]) async -> [CheckOutcome] {
    var result: [CheckOutcome] = []
    for (id, check) in checks {
        do {
            result.append(CheckOutcome(id: id, passed: true, detail: try await check()))
        } catch {
            result.append(CheckOutcome(id: id, passed: false, detail: String(describing: error)))
        }
    }
    return result
}

/// Wait until `condition` holds, up to `seconds`. Answers whether it did.
func waitUntil(_ seconds: Double = 3, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() {
        if Date() > deadline { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

// MARK: - Sample media

enum ChatMediaSamples {
    /// A made-up picture: an evening sky over hills, drawn, never a real photo.
    static func picture(top: Color, bottom: Color, sun: Color, width: CGFloat = 640, height: CGFloat = 480) -> Data {
        let scene = ZStack {
            LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
            Circle().fill(sun).frame(width: width * 0.22).offset(x: width * 0.18, y: -height * 0.12)
            Ellipse().fill(Color(hex: 0x3E5A4A)).frame(width: width * 1.2, height: height * 0.6).offset(x: -width * 0.25, y: height * 0.38)
            Ellipse().fill(Color(hex: 0x2C4237)).frame(width: width * 1.1, height: height * 0.5).offset(x: width * 0.3, y: height * 0.45)
        }
        .frame(width: width, height: height)
        let renderer = ImageRenderer(content: scene)
        renderer.scale = 1
        return renderer.uiImage?.jpegData(compressionQuality: 0.82) ?? Data()
    }

    static var photo: Data { picture(top: Color(hex: 0xF3B37A), bottom: Color(hex: 0xC8607A), sun: Color(hex: 0xFFE6A8)) }
    static var poster: Data { picture(top: Color(hex: 0x6FA3C7), bottom: Color(hex: 0xC9DCE6), sun: Color(hex: 0xFFF4D6)) }

    static func item(_ name: String, kind: ChatFile.Kind, data: Data, poster: Data? = nil, phase: StagedAttachment.Phase, progress: Double) -> StagedAttachment {
        let id = "debug-" + name
        let file = ChatFile(id: id, name: name, kind: kind, size: data.count, local: kind == .document ? nil : data, poster: poster)
        return StagedAttachment(id: id, file: file, remoteID: phase == .ready ? "sample-" + name : nil, phase: phase, progress: progress)
    }

    /// The composer while files go up: a photo ready, a video on its way, a document that failed.
    static var composer: [StagedAttachment] {
        let still = poster
        return [
            item("Shop front.jpg", kind: .image, data: photo, phase: .ready, progress: 1),
            item("Workshop.mov", kind: .video, data: still, poster: still, phase: .uploading, progress: 0.45),
            item("Price list.pdf", kind: .document, data: Data(repeating: 1, count: 180_000),
                 phase: .failed("Your desktop did not answer. Check that Kairos is open and remote access is on."), progress: 0.2),
        ]
    }

    /// A message about to go: a photo and a video, both up.
    static var sent: [StagedAttachment] {
        let still = poster
        return [
            item("Shop front.jpg", kind: .image, data: photo, phase: .ready, progress: 1),
            item("Workshop.mov", kind: .video, data: still, poster: still, phase: .ready, progress: 1),
        ]
    }
}

/// Kip's chat with files in the composer, or with a photo and a video just sent.
struct MediaDebugBotChat: View {
    let sent: Bool
    @State private var staged = false

    var body: some View {
        BotChatView(botID: SampleData.kip.id)
            .task {
                guard !staged else { return }
                staged = true
                let chat = ChatStore.shared.botChat(SampleData.kip.id)
                _ = await waitUntil(6) { chat.phase == .loaded }
                for item in sent ? ChatMediaSamples.sent : ChatMediaSamples.composer { chat.tray.debugInsert(item) }
                if sent { chat.send("Here is the shop front, and a quick walk round the workshop.") }
            }
    }
}

/// A new model chat with files in its composer.
struct MediaDebugModelChat: View {
    @State private var state: ModelChatState = {
        let chat = ChatStore.shared.modelChat(nil)
        for item in ChatMediaSamples.composer { chat.tray.debugInsert(item) }
        return chat
    }()

    var body: some View {
        ModelChatView(chatID: nil, debugState: state)
    }
}

// MARK: - The checks

enum ChatMediaChecks {
    /// A stand-in for the desktop: uploads wait until let go, and can fail.
    final class FakeDesk {
        var failNext = false
        var held = false
        /// Each upload's progress callback, in order, so a check can send a late tick.
        var progressHooks: [@Sendable (Double) -> Void] = []
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func upload(_ file: OutgoingFile, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
            progressHooks.append(progress)
            progress(0.5)
            if held { await withCheckedContinuation { waiting.append($0) } }
            if failNext {
                failNext = false
                throw ChatFailure("Your desktop did not answer.")
            }
            return "remote-" + file.name
        }

        func letGo() {
            held = false
            let all = waiting
            waiting = []
            for one in all { one.resume() }
        }
    }

    static func staged(_ count: Int, kind: ChatFile.Kind, size: Int, failed: Bool = false) -> [StagedAttachment] {
        (0..<count).map { index in
            StagedAttachment(id: "s\(index)", file: ChatFile(id: "s\(index)", name: "f\(index)", kind: kind, size: size),
                             remoteID: nil, phase: failed ? .failed("No") : .ready)
        }
    }

    static func encoded(_ type: UTType, width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.6, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = context.makeImage()!
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return out as Data
    }

    static func run() async -> [CheckOutcome] {
        let mb = 1_048_576
        return await runChecks([
            ("rules.photo", {
                try expect(AttachmentRules.refusal(name: "Photo.jpg", size: 2 * mb, kind: .image, staged: []) == nil, "a 2 MB photo was refused")
                return "a 2 MB photo joins"
            }),
            ("rules.ten-files", {
                let words = AttachmentRules.refusal(name: "x.txt", size: 10, kind: .text, staged: staged(10, kind: .text, size: 10)) ?? ""
                try expect(words.contains("up to 10 files"), "said \"\(words)\"")
                return words
            }),
            ("rules.failed-do-not-count", {
                try expect(AttachmentRules.refusal(name: "x.txt", size: 10, kind: .text, staged: staged(10, kind: .text, size: 10, failed: true)) == nil,
                           "ten failed uploads still filled the message")
                return "failed uploads leave room"
            }),
            ("rules.video-too-big", {
                let words = AttachmentRules.refusal(name: "Video.mov", size: 30 * mb, kind: .video, staged: []) ?? ""
                try expect(words.hasPrefix("Video.mov is ") && words.contains("Videos can be up to 25 MB"), "said \"\(words)\"")
                return words
            }),
            ("rules.video-fits", {
                try expect(AttachmentRules.refusal(name: "Video.mov", size: 20 * mb, kind: .video, staged: []) == nil, "a 20 MB video was refused")
                return "a 20 MB video joins"
            }),
            ("rules.five-pictures", {
                let words = AttachmentRules.refusal(name: "p.jpg", size: mb, kind: .image, staged: staged(4, kind: .image, size: mb)) ?? ""
                try expect(words.contains("4 pictures"), "said \"\(words)\"")
                return words
            }),
            ("rules.pictures-total", {
                let words = AttachmentRules.refusal(name: "p.jpg", size: mb, kind: .image, staged: staged(3, kind: .image, size: 5 * mb)) ?? ""
                try expect(words.contains("15 MB"), "said \"\(words)\"")
                return words
            }),
            ("rules.big-picture", {
                let words = AttachmentRules.refusal(name: "p.png", size: 11 * mb, kind: .image, staged: []) ?? ""
                try expect(words.contains("Pictures can be up to 10 MB"), "said \"\(words)\"")
                return words
            }),
            ("rules.big-file", {
                let words = AttachmentRules.refusal(name: "Deck.pdf", size: 26 * mb, kind: .pdf, staged: []) ?? ""
                try expect(words.contains("Files can be up to 25 MB"), "said \"\(words)\"")
                return words
            }),
            ("rules.empty", {
                try expect(AttachmentRules.refusal(name: "a.txt", size: 0, kind: .text, staged: []) == "a.txt is empty.", "an empty file joined")
                return "an empty file is refused"
            }),
            ("sniff.types", {
                try expect(AttachmentRules.pictureType(encoded(.png, width: 4, height: 4)) == "png", "PNG not known")
                try expect(AttachmentRules.pictureType(encoded(.jpeg, width: 4, height: 4)) == "jpg", "JPEG not known")
                try expect(AttachmentRules.pictureType(Data("GIF89a......".utf8)) == "gif", "GIF not known")
                try expect(AttachmentRules.pictureType(Data("RIFF\0\0\0\0WEBPVP8 ".utf8)) == "webp", "WebP not known")
                try expect(AttachmentRules.pictureType(Data("\0\0\0\u{18}ftypheic".utf8)) == nil, "HEIC read as a desktop picture")
                try expect(AttachmentRules.pictureType(encoded(.tiff, width: 4, height: 4)) == nil, "TIFF read as a desktop picture")
                return "PNG, JPEG, GIF and WebP go as they are; HEIC and TIFF do not"
            }),
            ("prep.keeps-jpeg", {
                let jpeg = encoded(.jpeg, width: 40, height: 30)
                guard case .ready(let media) = MediaPrep.picture(jpeg, name: "Photo") else { throw CheckFailed("refused") }
                try expect(media.name == "Photo.jpg" && media.data == jpeg && media.kind == .image, "became \(media.name), \(media.data.count) bytes")
                return "a JPEG goes as it is"
            }),
            ("prep.redraws-tiff", {
                guard case .ready(let media) = MediaPrep.picture(encoded(.tiff, width: 40, height: 30), name: "Scan") else { throw CheckFailed("refused") }
                try expect(media.name == "Scan.jpg" && AttachmentRules.pictureType(media.data) == "jpg", "became \(media.name)")
                return "a TIFF becomes Scan.jpg"
            }),
            ("prep.shrinks-large", {
                guard case .ready(let media) = MediaPrep.picture(encoded(.png, width: 5000, height: 200), name: "Wide") else { throw CheckFailed("refused") }
                let side = MediaPrep.longSide(media.data)
                try expect(media.name == "Wide.jpg" && side <= MediaPrep.longestSide && side > 0, "long side \(side)")
                return "5000 px wide becomes \(side) px"
            }),
            ("prep.not-a-picture", {
                guard case .refused(let words) = MediaPrep.picture(Data("not a picture".utf8), name: "Photo") else { throw CheckFailed("accepted") }
                return words
            }),
            ("kind.video", {
                try expect(ChatFile.kind(forName: "Video.mov") == .video && ChatFile.kind(forName: "clip.MP4") == .video, "not a video")
                try expect(ChatFile.mimeType(forName: "Video.mov") == "video/quicktime", "wrong type")
                return "mov and mp4 are videos"
            }),
            ("tray.uploads", {
                let desk = FakeDesk()
                desk.held = true
                let tray = AttachmentTray(upload: desk.upload)
                var notices: [String] = []
                tray.onNotice = { notices.append($0) }
                try expect(tray.add(PreparedMedia(name: "Photo.jpg", data: Data(count: 1000), kind: .image)), "refused")
                try expect(tray.items.first?.phase == .uploading, "not uploading")
                try expect(await waitUntil { tray.items.first?.progress == 0.5 }, "progress stayed at \(tray.items.first?.progress ?? -1)")
                try expect(tray.takeForSend() == nil && notices.last == "Wait for the files to finish uploading.", "sent while uploading")
                desk.letGo()
                try expect(await waitUntil { tray.items.first?.phase == .ready }, "never ready")
                try expect(tray.items.first?.remoteID == "remote-Photo.jpg" && tray.items.first?.progress == 1, "wrong id or progress")
                let taken = tray.takeForSend()
                try expect(taken?.count == 1 && tray.items.isEmpty, "take left \(tray.items.count)")
                return "uploading, 50 percent, held back, ready, taken"
            }),
            ("tray.fails-and-retries", {
                let desk = FakeDesk()
                desk.failNext = true
                let tray = AttachmentTray(upload: desk.upload)
                var notices: [String] = []
                tray.onNotice = { notices.append($0) }
                tray.add(PreparedMedia(name: "Video.mov", data: Data(count: 2000), kind: .video))
                try expect(await waitUntil { tray.hasFailed }, "never failed")
                try expect(notices.last == "Video.mov did not upload. Your desktop did not answer.", "said \(notices.last ?? "nothing")")
                try expect(tray.takeForSend() == nil && notices.last == "A file did not upload. Try it again or remove it.", "sent with a failed file")
                tray.retry(tray.items[0])
                try expect(await waitUntil { tray.items.first?.phase == .ready }, "retry never ready")
                return "failed, held back, tried again, ready"
            }),
            ("tray.remove", {
                let desk = FakeDesk()
                desk.held = true
                let tray = AttachmentTray(upload: desk.upload)
                tray.add(PreparedMedia(name: "a.pdf", data: Data(count: 10), kind: .pdf))
                tray.remove(tray.items[0])
                desk.letGo()
                try? await Task.sleep(for: .milliseconds(80))
                try expect(tray.items.isEmpty, "the removed file came back")
                return "a removed file stays gone"
            }),
            ("tray.refuses-big-video", {
                let tray = AttachmentTray(upload: FakeDesk().upload)
                var notices: [String] = []
                tray.onNotice = { notices.append($0) }
                let added = tray.add(PreparedMedia(name: "Long.mov", data: Data(count: 26 * mb), kind: .video))
                try expect(!added && tray.items.isEmpty && (notices.last ?? "").contains("Videos can be up to 25 MB"), "took it")
                return notices.last ?? ""
            }),
            ("tray.keeps-media-bytes", {
                let tray = AttachmentTray(upload: FakeDesk().upload)
                tray.add(PreparedMedia(name: "v.mov", data: Data(count: 30), kind: .video, poster: Data([1, 2])))
                tray.add(PreparedMedia(name: "d.pdf", data: Data(count: 30), kind: .pdf))
                try expect(tray.items[0].file.local != nil && tray.items[0].file.poster == Data([1, 2]), "video lost its bytes")
                try expect(tray.items[1].file.local == nil, "a document kept its bytes in the transcript")
                return "videos play before the desktop has them"
            }),
            // Review fixes: each would have failed before them.
            ("H-1 names.photos-unique", {
                let one = MediaNames.fresh("Photo"), two = MediaNames.fresh("Photo")
                try expect(one != two && one.hasPrefix("Photo-") && two.hasPrefix("Photo-"), "\(one) and \(two)")
                guard case .ready(let media) = MediaPrep.picture(encoded(.jpeg, width: 8, height: 8), name: one) else { throw CheckFailed("refused") }
                try expect(media.name == one + ".jpg", "became \(media.name)")
                return "\(one).jpg, never Photo.jpg twice"
            }),
            ("H-1 tray.same-name-renamed", {
                let tray = AttachmentTray(upload: FakeDesk().upload)
                tray.knownNames = { ["Invoice.pdf"] }
                tray.add(PreparedMedia(name: "Photo.jpg", data: Data(count: 10), kind: .image))
                tray.add(PreparedMedia(name: "Photo.jpg", data: Data(count: 10), kind: .image))
                tray.add(PreparedMedia(name: "Invoice.pdf", data: Data(count: 10), kind: .pdf))
                let names = tray.items.map(\.file.name)
                try expect(names == ["Photo.jpg", "Photo 2.jpg", "Invoice 2.pdf"], "named \(names)")
                try expect(await waitUntil { !tray.isUploading }, "never up")
                _ = tray.takeForSend()
                tray.add(PreparedMedia(name: "photo.JPG", data: Data(count: 10), kind: .image))
                try expect(tray.items.first?.file.name == "photo 3.JPG", "a later message reused \(tray.items.first?.file.name ?? "")")
                return "Photo.jpg, Photo 2.jpg, Invoice 2.pdf, then photo 3.JPG"
            }),
            ("H-2 store.refused-send-keeps-files", {
                // The sample desktop refuses a send to a chat it does not have, as the desktop refuses a picture
                // for a model that does not take pictures.
                let chat = ChatStore.shared.modelChat("check-refused-" + UUID().uuidString)
                chat.tray.debugInsert(ChatMediaSamples.item("Shop front.jpg", kind: .image, data: ChatMediaSamples.photo, phase: .ready, progress: 1))
                chat.send("Here is the shop")
                try expect(chat.staged.isEmpty, "the files stayed in the composer while sending")
                try expect(await waitUntil { !chat.staged.isEmpty }, "the refused send threw the files away")
                try expect(chat.staged.first?.remoteID == "sample-Shop front.jpg" && chat.staged.first?.phase == .ready,
                           "the file came back as \(String(describing: chat.staged.first?.phase))")
                try expect(chat.restoredDraft == "Here is the shop", "the words were lost")
                return "words and files back in the composer, still uploaded"
            }),
            ("H-2 tray.restore", {
                let tray = AttachmentTray(upload: FakeDesk().upload)
                tray.add(PreparedMedia(name: "a.pdf", data: Data(count: 10), kind: .pdf))
                try expect(await waitUntil { !tray.isUploading }, "never up")
                guard let taken = tray.takeForSend() else { throw CheckFailed("not taken") }
                tray.add(PreparedMedia(name: "b.pdf", data: Data(count: 10), kind: .pdf))
                tray.restore(taken)
                try expect(tray.items.map(\.file.name) == ["a.pdf", "b.pdf"], "order \(tray.items.map(\.file.name))")
                tray.restore(taken)
                try expect(tray.items.count == 2, "restored twice")
                return "back in front of what was picked since, once"
            }),
            ("H-3 chip.failed-file-readable", {
                let failed = ChatMediaSamples.composer[2]
                let layers = StagedStrip.layers(failed, hasPicture: false)
                try expect(layers.contains(.retry) && !layers.contains(.name), "Retry drawn over the name: \(layers)")
                let photo = StagedStrip.layers(ChatMediaSamples.composer[0], hasPicture: true)
                try expect(photo == [.picture], "a ready photo drew \(photo)")
                return "a failed file shows its type and Retry, never Retry on its name"
            }),
            ("M-1 store.waits-for-preparing", {
                let chat = ChatStore.shared.modelChat("check-preparing-" + UUID().uuidString)
                chat.tray.beginPreparing(1)
                defer { chat.tray.endPreparing() }
                try expect(!chat.tray.isEmpty, "a video getting ready counted as nothing picked")
                chat.send("here's the shop")
                try expect(chat.entries.isEmpty, "the message went without the video still getting ready")
                try expect(chat.restoredDraft == "here's the shop", "the words were not kept")
                try expect(chat.notice == "Wait for the photos and videos to finish getting ready.", "said \(chat.notice ?? "nothing")")
                return chat.notice ?? ""
            }),
            ("M-1 tray.room-counts-preparing", {
                let tray = AttachmentTray(upload: FakeDesk().upload)
                tray.beginPreparing(AttachmentRules.maxFiles)
                try expect(tray.room == 0 && tray.fullRefusal != nil, "room \(tray.room)")
                return "items getting ready take their place in the message"
            }),
            ("M-4 line.files-alone", {
                var reloaded = TranscriptEntry(id: "u", role: .user, text: "", time: nil)
                reloaded.files = [ChatFile(id: "f", name: "Photo.jpg", kind: .image)]
                try expect(reloaded.userWords == nil, "a reloaded files-only message drew an empty line")
                var local = reloaded
                local.text = "(attachment)"
                try expect(local.userWords == nil, "the placeholder showed")
                local.text = "Here it is"
                try expect(local.userWords == "Here it is", "words lost")
                return "no empty line under files, after a reload too"
            }),
            ("M-5 video.too-big-not-copied", {
                let big = FileManager.default.temporaryDirectory.appendingPathComponent("check-big-\(UUID().uuidString).mov")
                try expect(FileManager.default.createFile(atPath: big.path, contents: Data(count: AttachmentRules.fileLimit + 1)), "no test file")
                defer { try? FileManager.default.removeItem(at: big) }
                let before = (try? FileManager.default.contentsOfDirectory(atPath: MediaPrep.folder.path).count) ?? 0
                let movie = try PickedMovie.take(big)
                let after = (try? FileManager.default.contentsOfDirectory(atPath: MediaPrep.folder.path).count) ?? 0
                try expect(movie.url == nil && movie.size == AttachmentRules.fileLimit + 1 && after == before, "copied it")
                return AttachmentRules.videoTooLarge("This video", size: movie.size)
            }),
            ("M-5 video.leftovers-cleared", {
                try FileManager.default.createDirectory(at: MediaPrep.folder, withIntermediateDirectories: true)
                let left = MediaPrep.folder.appendingPathComponent("left.mov")
                FileManager.default.createFile(atPath: left.path, contents: Data(count: 10))
                MediaPrep.clearLeftovers()
                try expect(!FileManager.default.fileExists(atPath: left.path), "a video from an earlier launch stayed")
                return "picked-media is emptied once a launch"
            }),
            ("M-6 header.blur-under-the-pill", {
                // The bot chat's header: 4 top, a 72 pt face, 5, the 26 pt name pill, 8 bottom.
                let height: CGFloat = 4 + 72 + 5 + 26 + 8
                let pillBottom = height - 8
                let statusBarHeight: CGFloat = 59
                let headerBottom = statusBarHeight + height
                let fadeStart = statusBarHeight + pillBottom
                let fadeMidpoint = headerBottom - 4
                try expect(HeaderFade.blurCover(at: 0, height: headerBottom) == 1, "the blur does not cover the screen top")
                try expect(HeaderFade.blurFadeStart(height: headerBottom) == fadeStart, "the fade does not start 8 pt above the header bottom")
                try expect(HeaderFade.blurCover(at: fadeStart, height: headerBottom) == 1, "the blur fades before the name pill ends")
                try expect(HeaderFade.blurCover(at: fadeMidpoint, height: headerBottom) == 0.5, "the blur does not fade linearly")
                try expect(HeaderFade.blurCover(at: headerBottom, height: headerBottom) == 0, "the blur reaches below the header")
                try expect(HeaderFade.wash(at: 0, height: headerBottom) == HeaderFade.washTop, "the screen top has the wrong wash opacity")
                try expect(abs(HeaderFade.wash(at: fadeStart, height: headerBottom) - HeaderFade.washAtFadeStart) < 0.0001, "the fade starts with the wrong wash opacity")
                try expect(abs(HeaderFade.wash(at: fadeMidpoint, height: headerBottom) - HeaderFade.washAtFadeStart / 2) < 0.0001, "the wash does not fade linearly")
                try expect(HeaderFade.wash(at: headerBottom, height: headerBottom) == 0, "the wash reaches below the header")
                // The solid header Reduce Transparency draws is today's, unchanged.
                try expect(HeaderFade.cover(at: pillBottom, height: height) == 1, "the solid header leaves the pill on \(Int(HeaderFade.cover(at: pillBottom, height: height) * 100)) percent ground")
                try expect(HeaderFade.cover(at: height + HeaderFade.tail, height: height) == 0, "the solid fade never ends")
                return "blur and wash cover the screen top and fade to clear over the last \(Int(HeaderFade.blurFade)) pt of the header"
            }),
            ("L-1 files.svg-and-gif", {
                try expect(MediaPrep.sendKind(forName: "Logo.svg") == .other, "an SVG went as a picture")
                let gif = Data("GIF89a".utf8) + Data(count: AttachmentRules.imageLimit)
                guard case .refused(let words) = MediaPrep.picture(gif, name: "Spin") else { throw CheckFailed("a big GIF was flattened") }
                try expect(words.contains("Moving pictures can be up to 10 MB"), "said \(words)")
                guard case .ready(let small) = MediaPrep.picture(Data("GIF89a......".utf8), name: "Spin") else { throw CheckFailed("refused") }
                try expect(small.name == "Spin.gif", "became \(small.name)")
                return "SVG goes as a file; a GIF is never redrawn"
            }),
            ("L-4 tray.late-tick-ignored", {
                let desk = FakeDesk()
                desk.failNext = true
                let tray = AttachmentTray(upload: desk.upload)
                tray.add(PreparedMedia(name: "v.mov", data: Data(count: 20), kind: .video))
                try expect(await waitUntil { tray.hasFailed }, "never failed")
                desk.held = true
                tray.retry(tray.items[0])
                try expect(await waitUntil { tray.items.first?.progress == 0.5 }, "retry never moved")
                desk.progressHooks.first?(0.9)
                try? await Task.sleep(for: .milliseconds(80))
                let ring = tray.items.first?.progress ?? -1
                desk.letGo()
                try expect(ring == 0.5, "a tick from the failed attempt moved the ring to \(ring)")
                return "only the running attempt moves the ring"
            }),
            ("L-5 picker.one-toast", {
                let words = ChatMediaPickers.summary(["A message can carry up to 4 pictures.", "A message can carry up to 4 pictures."])
                try expect(words == "2 items were not added. A message can carry up to 4 pictures.", "said \(words ?? "nothing")")
                try expect(ChatMediaPickers.summary([]) == nil, "spoke for nothing")
                return words ?? ""
            }),
        ])
    }
}
#endif
