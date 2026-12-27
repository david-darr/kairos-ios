import PDFKit
import SwiftUI
import UIKit
import QuickLook
import ImageIO

// Real files in a chat: the fanned stack in the conversation and the viewer sheet over it.
// Sample files are drawn (`DocumentArt`); real ones are read from the desktop when first shown.

/// Bytes of files already read from the desktop, kept while the app is open.
/// Bounded by total size, not only by count: the phone stops an app that holds too much (a chat's Documents
/// once took the app past iOS's limit). Bigger files are read from disk instead (`FileCache.place`).
final class FileCache {
    static let shared = FileCache()
    /// The most one file and all of them together may weigh in memory.
    static let fileLimit = 8_000_000
    static let totalLimit = 40_000_000
    private var store: [String: Data] = [:]
    private var order: [String] = []
    private var total = 0

    func data(_ id: String) -> Data? { store[id] }

    func keep(_ data: Data, for id: String) {
        guard data.count < FileCache.fileLimit else { return }
        if let old = store[id] { total -= old.count } else { order.append(id) }
        store[id] = data
        total += data.count
        while total > FileCache.totalLimit || order.count > 40, !order.isEmpty {
            let gone = order.removeFirst()
            total -= store[gone]?.count ?? 0
            store[gone] = nil
        }
    }

    func drop() {
        store = [:]
        order = []
        total = 0
    }

    /// Where a file of a chat lives on this phone while the app is open: its own folder, under its own name,
    /// so QuickLook and the share sheet see the right type.
    static func place(for file: ChatFile) -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat-files", isDirectory: true)
            .appendingPathComponent(String(UInt(bitPattern: file.id.hashValue)), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = file.name.replacingOccurrences(of: "/", with: "-")
        return folder.appendingPathComponent(safe.isEmpty ? "file" : safe)
    }

    /// The file written where QuickLook and the share sheet can read it.
    static func temporaryURL(for file: ChatFile, data: Data) -> URL? {
        let url = place(for: file)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// A file already placed on this phone earlier while the app was open, if it is still there.
    static func placed(_ file: ChatFile) -> URL? {
        let url = place(for: file)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { return nil }
        return url
    }
}

/// Pictures decoded at the size they are shown, never at full size: a 48-megapixel photo is about 190 MB
/// once decoded, and a chat can hold dozens of them.
nonisolated enum ImageShrink {
    static func image(_ data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return image(source, maxPixels: maxPixels)
    }

    static func image(at url: URL, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return image(source, maxPixels: maxPixels)
    }

    /// A smaller copy of a picture that is already read.
    static func smaller(_ picture: UIImage, maxPixels: Int) -> UIImage? {
        guard let from = picture.cgImage else { return nil }
        let part = min(1, CGFloat(maxPixels) / CGFloat(max(1, from.width, from.height)))
        let size = CGSize(width: max(1, (CGFloat(from.width) * part).rounded()), height: max(1, (CGFloat(from.height) * part).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(from.alphaInfo)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            picture.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func image(_ source: CGImageSource, maxPixels: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: picture)
    }
}

/// What a file looks like on a card: its picture, the sample drawing, or a paper tile with its type.
struct FileArt: View {
    let file: ChatFile
    let load: (ChatFile) async throws -> Data
    /// The chat this file belongs to while the phone is paired. nil (not paired) keeps every file as it is drawn.
    var thumbChat: String? = nil
    @State private var image: UIImage?
    /// The file `image` was read for. A card in the stack moves to another file when the stack is swiped.
    @State private var imageFile = ""
    /// The system's thumbnail of a document, deck, sheet, PDF, text file or video: its first page or frame.
    @State private var thumb: UIImage?
    @State private var thumbFile = ""
    @State private var onScreen = false
    @Environment(\.chatOpening) private var opening
    /// A card is at most 236 points wide: three pixels a point, with room to fill a taller card.
    static let pixels = 900

    /// The thumbnail made for this file, or one already made earlier in this chat.
    private var shownThumb: UIImage? {
        if let thumb, thumbFile == file.id { return thumb }
        guard let thumbChat, file.sampleLook == nil else { return nil }
        return ChatThumbLive.shared.cached(file, chat: thumbChat)
    }

    var body: some View {
        ZStack {
            if let look = file.sampleLook {
                DocumentArt(look: look)
            } else if opening?.plain != true, let image, imageFile == file.id {
                Color(hex: 0xF4F1EC)
                Image(uiImage: image).resizable().scaledToFill()
            } else if opening?.plain != true, let thumb = shownThumb {
                Color(hex: 0xF4F1EC)
                // A page is shown from its top; a slide or a video frame from its middle.
                Image(uiImage: thumb).resizable().scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: file.kind == .video || file.kind == .deck ? .center : .top)
                    .clipped()
                if file.kind == .video {
                    GeometryReader { proxy in
                        let side = min(40, proxy.size.height * 0.4)
                        Image(systemName: "play.fill")
                            .font(.system(size: side * 0.4, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: side, height: side)
                            .background(Color.black.opacity(0.45), in: Circle())
                            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    }
                }
            } else {
                Palette.paper
                VStack(spacing: 8) {
                    Text(file.ext.isEmpty ? "FILE" : file.ext)
                        .font(KFont.ui(13, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Palette.cream)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Palette.night.opacity(0.75), in: Capsule())
                    Text(file.name)
                        .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                        .foregroundStyle(Palette.night)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 14)
                    if file.missing {
                        Text("No longer available").font(KFont.ui(11.5, relativeTo: .caption2)).foregroundStyle(Palette.night.opacity(0.6))
                    }
                }
            }
        }
        .task(id: file.id) {
            guard opening?.plain != true, file.sampleLook == nil, file.kind == .image, imageFile != file.id, !file.missing else { return }
            let reading = file.id
            if let data = file.local ?? FileCache.shared.data(file.id) {
                image = ImageShrink.image(data, maxPixels: FileArt.pixels)
                imageFile = reading
                return
            }
            if let data = try? await load(file), reading == file.id {
                FileCache.shared.keep(data, for: file.id)
                image = ImageShrink.image(data, maxPixels: FileArt.pixels)
                imageFile = reading
                // A picture this phone cannot decode itself (an SVG, say): the system draws it, while paired.
                if image == nil, let thumbChat,
                   let drawn = await ChatThumbLive.shared.thumbnail(fromBytes: data, for: file, chat: thumbChat), reading == file.id {
                    thumb = drawn
                    thumbFile = reading
                }
            }
        }
        .onScrollVisibilityChange(threshold: 0.1) { onScreen = $0 }
        .task(id: "\(file.id)|\(thumbChat ?? "")|\(onScreen)") {
            // Paired only, and only while this card is on screen. Leaving the screen cancels the read.
            guard opening?.plain != true, onScreen, thumbFile != file.id, let thumbChat, ChatThumbLive.wants(file) else { return }
            let reading = file.id
            guard let made = await ChatThumbLive.shared.thumbnail(for: file, chat: thumbChat), reading == file.id else { return }
            thumb = made
            thumbFile = reading
        }
    }
}

/// Files arrive as a fanned stack. Swipe the top card and it goes to the back; tap to open the viewer.
struct FileStack: View {
    let files: [ChatFile]
    let load: (ChatFile) async throws -> Data
    /// The chat these files belong to while the phone is paired (real thumbnails); nil keeps the drawn cards.
    var thumbChat: String? = nil
    let open: (ChatFile) -> Void

    @State private var top = 0
    @State private var drag: CGSize = .zero

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                ForEach((0..<min(3, files.count)).reversed(), id: \.self) { depth in
                    let index = (top + depth) % files.count
                    FileArt(file: files[index], load: load, thumbChat: thumbChat)
                        .frame(width: 236, height: 178)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                        .shadow(color: .black.opacity(0.4), radius: 14, y: 9)
                        .rotationEffect(.degrees(depth == 0 ? Double(drag.width) / 22 : Double(depth) * 3.6))
                        .offset(x: depth == 0 ? drag.width : CGFloat(depth) * 11, y: depth == 0 ? drag.height * 0.3 : CGFloat(depth) * 3)
                        .zIndex(Double(3 - depth))
                }
            }
            .frame(width: 262, height: 196, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { open(files[top % files.count]) }
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { drag = $0.translation }
                    .onEnded { value in
                        if abs(value.translation.width) > 70, files.count > 1 {
                            Haptics.select()
                            withAnimation(Motion.bouncy) {
                                top = (top + 1) % files.count
                                drag = .zero
                            }
                        } else {
                            withAnimation(Motion.bouncy) { drag = .zero }
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("\(files[top % files.count].name), \(top % files.count + 1) of \(files.count). Swipe for the next file")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(files[top % files.count]) }

            VStack(alignment: .leading, spacing: 6) {
                Text("\(top % files.count + 1) of \(files.count)")
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(Palette.inkFaint)
                    .contentTransition(.numericText())
                    .padding(.top, 4)
                Button { open(files[top % files.count]) } label: {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 40, height: 40)
                        .background(Palette.ink.opacity(0.1), in: Circle())
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Open \(files[top % files.count].name) to save or share it")
            }
        }
        .padding(.vertical, 6)
        .onChange(of: files.count) { top = 0 }
    }
}

/// The file viewer: "n of N", Copy and Share, a details pill, the file large on a light panel,
/// thumbnails bottom left, and sideways swipes between files.
struct FileViewer: View {
    let files: [ChatFile]
    @State var index: Int
    let load: (ChatFile) async throws -> Data
    /// The chat these files belong to while the phone is paired (real thumbnails below); nil keeps the drawn cards.
    var thumbChat: String? = nil
    /// Shown full screen (a photo or video from the conversation): a Close button, since there is no sheet to pull down.
    var close: (() -> Void)? = nil
    /// Reads a file from the desktop straight to disk (big files never pass through memory). nil reads it with `load`.
    var fetch: ((ChatFile) async throws -> URL)? = nil

    @State private var copied = false
    @State private var shareURL: URL?

    private var current: ChatFile { files[min(max(0, index), files.count - 1)] }

    var body: some View {
        // An empty list (the chat's files changed while the viewer was opening) shows nothing instead of failing.
        if files.isEmpty {
            Color.clear
        } else {
            viewer
        }
    }

    private var viewer: some View {
        VStack(spacing: 12) {
            ZStack {
                Text("\(index + 1) of \(files.count)")
                    .font(KFont.ui(15, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
                    .contentTransition(.numericText())
                HStack(spacing: 4) {
                    if let close {
                        GlassIconButton(symbol: "xmark", label: "Close") { close() }
                    }
                    Spacer()
                    Button(action: copy) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(current.kind == .image ? "Copy image" : "Copy name")
                    if let shareURL {
                        ShareLink(item: shareURL) {
                            Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Share or save")
                    } else {
                        ShareLink(item: current.name) {
                            Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Share")
                    }
                }
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Palette.ink)
            }
            .padding(.top, close == nil ? 28 : 6)
            .padding(.horizontal, 12)

            HStack(spacing: 10) {
                Text(current.label(at: index)).font(KFont.ui(13.5, .medium, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                Text(current.name).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).lineLimit(1)
                ForEach(current.details, id: \.self) { detail in
                    Text(detail).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .kCard(radius: 14)
            .padding(.horizontal, 16)

            TabView(selection: $index) {
                ForEach(Array(files.enumerated()), id: \.offset) { offset, file in
                    // Only the file on screen and its neighbours hold anything: the rest let go of their contents.
                    FilePage(file: file, load: load, fetch: fetch, active: abs(offset - index) <= 1) { url in
                        if offset == index { shareURL = url }
                    }
                    .padding(.horizontal, 16)
                    .tag(offset)
                    .accessibilityLabel(file.name)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            if files.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(files.enumerated()), id: \.offset) { offset, file in
                            Button {
                                Haptics.select()
                                withAnimation(Motion.snappy) { index = offset }
                            } label: {
                                FileArt(file: file, load: load, thumbChat: thumbChat)
                                    .frame(width: 56, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(offset == index ? Palette.gold : Palette.line, lineWidth: offset == index ? 2 : 1))
                                    .scaleEffect(offset == index ? 1.06 : 1)
                                    .frame(height: 48)
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityLabel("Show \(file.name)")
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .scrollIndicators(.hidden)
                .padding(.bottom, 12)
            } else {
                Color.clear.frame(height: 8)
            }
        }
        .animation(Motion.snappy, value: index)
        .onChange(of: index) { shareURL = nil }
    }

    private func copy() {
        if current.kind == .image, let data = current.local ?? FileCache.shared.data(current.id), let image = UIImage(data: data) {
            UIPasteboard.general.image = image
        } else {
            UIPasteboard.general.string = current.name
        }
        Haptics.success()
        withAnimation(Motion.snappy) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(Motion.snappy) { copied = false }
        }
    }
}

/// One file, large: a picture you can pinch, a system preview for documents, or the sample drawing.
struct FilePage: View {
    let file: ChatFile
    let load: (ChatFile) async throws -> Data
    let fetch: ((ChatFile) async throws -> URL)?
    /// On screen or next to it. A page further away shows nothing and holds nothing.
    let active: Bool
    /// The full-screen viewer: a picture has no card round it, and a PDF is pages on the look's ground.
    var bare = false
    let ready: (URL) -> Void

    private enum Phase { case loading, image(UIImage), pages(PDFDocument), preview(URL), failed(String) }

    private var paper: Bool {
        guard bare else { return true }
        switch phase {
        case .image, .pages: return false
        case .loading: return file.kind != .image && file.kind != .pdf
        case .preview, .failed: return true
        }
    }
    @State private var phase: Phase = .loading
    @State private var zoom: CGFloat = 1
    @State private var pinch: CGFloat = 1

    var body: some View {
        ZStack {
            if paper { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(hex: 0xF4F1EC)) }
            if let look = file.sampleLook {
                DocumentArt(look: look)
                    .aspectRatio(look == .page ? 0.77 : 1.6, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                    .padding(look == .page ? 28 : 0)
            } else {
                switch phase {
                case .loading:
                    ProgressView().tint(paper ? Palette.night : Palette.gold)
                case .pages(let document):
                    PDFPages(document: document)
                case .image(let image):
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(min(6, max(1, zoom * pinch)))
                        .gesture(
                            MagnifyGesture()
                                .onChanged { pinch = $0.magnification }
                                .onEnded { value in
                                    zoom = min(6, max(1, zoom * value.magnification))
                                    pinch = 1
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(Motion.snappy) { zoom = zoom > 1 ? 1 : 2.5 }
                        }
                        .padding(bare ? 0 : 6)
                        .accessibilityHint("Pinch or double tap to zoom")
                case .preview(let url):
                    QuickLookPreview(url: url)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                case .failed(let reason):
                    VStack(spacing: 6) {
                        Image(systemName: "doc.questionmark").font(.system(size: 26)).foregroundStyle(Palette.night.opacity(0.6))
                        Text("Preview unavailable.")
                            .font(KFont.ui(15.5, .medium))
                            .foregroundStyle(Palette.night)
                        Text(reason)
                            .font(KFont.ui(13.5, relativeTo: .footnote))
                            .foregroundStyle(Palette.night.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: paper ? 22 : 0, style: .continuous))
        .task(id: "\(file.id)|\(active)") {
            if active { await open() } else { phase = .loading }
        }
    }

    private func open() async {
        guard file.sampleLook == nil else { return }
        if file.missing {
            phase = .failed("This file is no longer on your desktop.")
            return
        }
        do {
            let url = try await placed()
            guard !Task.isCancelled else { return }
            ready(url)
            if file.kind == .image, let image = await FilePage.shrink(url) {
                guard !Task.isCancelled else { return }
                phase = .image(image)
            } else if bare, file.kind == .pdf || file.ext == "PDF", let document = PDFPages.open(url) {
                phase = .pages(document)
            } else {
                phase = .preview(url)
            }
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(error.plainWords)
        }
    }

    /// The file on this phone's disk: bytes already here are written out, the rest is read from the desktop
    /// straight to disk when it can be. Never held whole in memory for longer than it takes to write it.
    private func placed() async throws -> URL {
        if let known = file.local ?? FileCache.shared.data(file.id) {
            guard let url = FileCache.temporaryURL(for: file, data: known) else { throw ChatFailure("The file could not be opened on this \(Device.noun).") }
            return url
        }
        if let url = FileCache.placed(file) { return url }
        if let fetch { return try await fetch(file) }
        let data = try await load(file)
        FileCache.shared.keep(data, for: file.id)
        guard let url = FileCache.temporaryURL(for: file, data: data) else { throw ChatFailure("The file could not be opened on this \(Device.noun).") }
        return url
    }

    /// A picture at up to 2,400 pixels on its long side (room to zoom on a phone screen), decoded off the main thread.
    private static func shrink(_ url: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { ImageShrink.image(at: url, maxPixels: 2400) }.value
    }
}

/// The system's own preview for documents, sheets, decks, PDFs, text, audio and video.
private struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            controller.reloadData()
        }
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
