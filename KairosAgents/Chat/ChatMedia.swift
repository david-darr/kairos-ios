import AVFoundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Photos, videos and files from this iPhone into a chat: the system photo picker (no library permission needed),
// the camera, and Files. Everything picked is made ready the way the desktop takes it, then handed to the chat's tray.

/// One picked thing, ready for the tray or refused with one plain sentence.
nonisolated enum MediaPick: Sendable {
    case ready(PreparedMedia)
    case refused(String)
}

/// Names for photos and videos from this iPhone. Photos hands the app no file name, and the desktop keeps a
/// message's files by name in one folder per chat, so every one gets its own: what it is, when it was picked,
/// and four letters of its own ("Photo-2026-11-30-094107-3fa2").
nonisolated enum MediaNames {
    static func fresh(_ kind: String, at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let token = UUID().uuidString.lowercased().prefix(4)
        return "\(kind)-\(formatter.string(from: date))-\(token)"
    }
}

/// Makes picked bytes ready to send. Pictures go as PNG, JPEG, GIF or WebP (what the desktop shows and hands to a
/// model); anything else (an iPhone's HEIC, a TIFF) or a picture too large is redrawn as a JPEG. A GIF is never
/// redrawn, since that would stop it moving. Nothing here touches the main actor, so it runs off it.
nonisolated enum MediaPrep {
    /// The longest side a redrawn picture keeps: sharp on any screen, a few hundred kB.
    static let longestSide = 2560
    /// Where picked videos wait while they are made ready. Emptied once a launch, before the first pick.
    static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("picked-media", isDirectory: true)
    }

    /// `called` is how a refusal names it ("This photo", a file's name); the file's own name by default.
    static func picture(_ data: Data, name base: String, called: String? = nil) -> MediaPick {
        let type = AttachmentRules.pictureType(data)
        if type == "gif" {
            // Redrawn, a GIF would become one still frame: it goes as it is, or is refused.
            guard data.count <= AttachmentRules.imageLimit else {
                return .refused("\(called ?? "\(base).gif") is \(ChatFile.sizeText(data.count)). Moving pictures can be up to 10 MB.")
            }
            return .ready(PreparedMedia(name: "\(base).gif", data: data, kind: .image))
        }
        if let type, data.count <= AttachmentRules.imageLimit, longSide(data) <= 4096 {
            return .ready(PreparedMedia(name: "\(base).\(type)", data: data, kind: .image))
        }
        guard let jpeg = redrawn(data, maxSide: longestSide) else {
            return .refused("\(called ?? base) could not be read as a picture.")
        }
        return .ready(PreparedMedia(name: "\(base).jpg", data: jpeg, kind: .image))
    }

    /// A video file on this iPhone: refused before its bytes are read when it is too large. A video in a format
    /// some computers cannot play (HEVC, an iPhone's usual one) is made into H.264 first.
    static func movie(at url: URL, name base: String, called: String? = nil) async -> MediaPick {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let original = "\(base).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased())"
        if size > AttachmentRules.fileLimit { return .refused(AttachmentRules.videoTooLarge(called ?? original, size: size)) }
        var source = url
        var made: URL?
        if await isHEVC(url), let compatible = await h264(url) {
            source = compatible
            made = compatible
        }
        defer { if let made { try? FileManager.default.removeItem(at: made) } }
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
        let name = "\(base).\(ext)"
        let finalSize = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if let refusal = AttachmentRules.refusal(name: called ?? name, size: finalSize, kind: .video, staged: []) {
            return .refused(refusal)
        }
        guard let data = try? Data(contentsOf: source, options: .mappedIfSafe) else {
            return .refused("\(called ?? name) could not be read.")
        }
        return .ready(PreparedMedia(name: name, data: data, kind: .video, poster: await poster(for: source)))
    }

    /// A file from Files. Pictures and videos in it are made ready like those from Photos. A file kept in iCloud
    /// Drive and not on this iPhone yet is downloaded first; one too large is refused before that.
    static func file(at url: URL) async -> MediaPick {
        let name = url.lastPathComponent.isEmpty ? "File" : url.lastPathComponent
        let base = url.deletingPathExtension().lastPathComponent
        let kind = sendKind(forName: name)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileSizeKey])
        let listed = values?.fileSize ?? values?.totalFileSize ?? 0
        if kind == .video, listed > AttachmentRules.fileLimit { return .refused(AttachmentRules.videoTooLarge(name, size: listed)) }
        // A picture is checked after it is made ready (a large photo gets smaller); any other file now.
        if kind != .image, kind != .video, listed > 0,
           let refusal = AttachmentRules.refusal(name: name, size: listed, kind: kind, staged: []) {
            return .refused(refusal)
        }
        if kind == .image, listed > 60 * 1024 * 1024 { return .refused("\(name) is too large to send.") }

        if kind == .video {
            guard let copy = await coordinatedCopy(url) else { return .refused("\(name) could not be read.") }
            defer { try? FileManager.default.removeItem(at: copy) }
            return await movie(at: copy, name: base, called: name)
        }
        guard let data = await coordinatedData(url) else { return .refused("\(name) could not be read.") }
        if kind == .image { return picture(data, name: base, called: name) }
        if let refusal = AttachmentRules.refusal(name: name, size: data.count, kind: kind, staged: []) { return .refused(refusal) }
        return .ready(PreparedMedia(name: name, data: data, kind: kind))
    }

    /// How a file from Files goes: as `ChatFile.kind` says, except an SVG, which the desktop takes as a plain file
    /// (it is not a picture it can show or hand to a model), so it is sent untouched.
    static func sendKind(forName name: String) -> ChatFile.Kind {
        if name.lowercased().hasSuffix(".svg") { return .other }
        return ChatFile.kind(forName: name)
    }

    /// The file's bytes, read through a file coordinator so a file in iCloud Drive is downloaded first.
    static func coordinatedData(_ url: URL) async -> Data? {
        await Task.detached {
            var result: Data?
            var problem: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &problem) { readable in
                result = try? Data(contentsOf: readable)
            }
            return result
        }.value
    }

    /// A copy of the file in `folder`, read through a file coordinator (an iCloud Drive file is downloaded first).
    static func coordinatedCopy(_ url: URL) async -> URL? {
        await Task.detached {
            var result: URL?
            var problem: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &problem) { readable in
                try? FileManager.default.createDirectory(at: MediaPrep.folder, withIntermediateDirectories: true)
                let ext = readable.pathExtension.isEmpty ? "mov" : readable.pathExtension
                let copy = MediaPrep.folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
                if (try? FileManager.default.copyItem(at: readable, to: copy)) != nil { result = copy }
            }
            return result
        }.value
    }

    /// The video's picture is HEVC.
    static func isHEVC(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let formats = try? await track.load(.formatDescriptions) else { return false }
        return formats.contains { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_HEVC }
    }

    /// The video made again as H.264 in an MP4, at most 1080p, or nil when that fails (the original then goes).
    static func h264(_ url: URL) async -> URL? {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        do {
            try await session.export(to: out, as: .mp4)
            return out
        } catch {
            try? FileManager.default.removeItem(at: out)
            return nil
        }
    }

    /// Empty `folder`: a video left there when the app was closed mid-pick.
    static func clearLeftovers() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The first moment of a video as a small JPEG.
    static func poster(for url: URL) async -> Data? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        guard let frame = try? await generator.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image else { return nil }
        return jpeg(frame, quality: 0.75)
    }

    /// The longest side of a picture, in pixels, read without decoding it.
    static func longSide(_ data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return 0 }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        return max(width, height)
    }

    /// The picture drawn again, upright, no larger than `maxSide`, as a JPEG.
    static func redrawn(_ data: Data, maxSide: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return jpeg(image, quality: 0.82)
    }

    static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}

/// A video from the photo picker. One too large to send is never copied: only its size comes back.
nonisolated struct PickedMovie: Transferable {
    /// Where the copy is, or nil when the video was too large to copy.
    let url: URL?
    let size: Int

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try PickedMovie.take(received.file)
        }
    }

    /// Copy the picker's file where the app can read it, unless it is too large to send.
    static func take(_ file: URL) throws -> PickedMovie {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > AttachmentRules.fileLimit { return PickedMovie(url: nil, size: size) }
        try FileManager.default.createDirectory(at: MediaPrep.folder, withIntermediateDirectories: true)
        let ext = file.pathExtension.isEmpty ? "mov" : file.pathExtension
        let copy = MediaPrep.folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try FileManager.default.copyItem(at: file, to: copy)
        return PickedMovie(url: copy, size: size)
    }
}

/// The three ways in, put on a chat screen: the photo picker, the camera and Files. What is picked goes to `tray`;
/// what cannot go is said once for the whole pick.
struct ChatMediaPickers: ViewModifier {
    @Binding var photos: Bool
    @Binding var camera: Bool
    @Binding var files: Bool
    let tray: AttachmentTray
    /// Files dropped on the chat are taken too.
    let drops: Bool
    let refuse: (String) -> Void

    @State private var picked: [PhotosPickerItem] = []
    /// Videos left from an earlier launch are cleared once, when the first chat opens.
    private static var cleared = false

    func body(content: Content) -> some View {
        content
            // Before anything is picked in this launch (a camera video is copied there before it is loaded).
            .onAppear { clearOnce() }
            // The system picker stops at what the message still has room for. `.current` hands videos over as
            // they are, so one too large is refused at once instead of after a long conversion.
            .photosPicker(isPresented: $photos, selection: $picked, maxSelectionCount: max(1, tray.room),
                          selectionBehavior: .ordered, matching: .any(of: [.images, .videos]),
                          preferredItemEncoding: .current)
            .onChange(of: picked) {
                guard !picked.isEmpty else { return }
                let items = picked
                picked = []
                Task { await load(items) }
            }
            .fileImporter(isPresented: $files, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result, !urls.isEmpty else { return }
                Task { await load(urls) }
            }
            // Files and pictures dropped on the chat (iPad, Mac) go through the same rules as the pickers.
            .onDrop(of: drops ? [.fileURL, .image] : [], isTargeted: nil) { providers in
                drop(providers)
            }
            .fullScreenCover(isPresented: $camera) {
                CameraPicker { shot in
                    camera = false
                    if let shot { Task { await load(shot) } }
                }
                .ignoresSafeArea()
            }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        let wanted = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || $0.canLoadObject(ofClass: UIImage.self) }
        guard !wanted.isEmpty else { return false }
        let tray = tray
        Task {
            tray.beginPreparing(wanted.count)
            var refusals: [String] = []
            for provider in wanted {
                let pick: MediaPick
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    let url: URL? = await withCheckedContinuation { done in
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
                    }
                    guard let url else {
                        tray.endPreparing()
                        refusals.append("A file could not be read.")
                        continue
                    }
                    let opened = url.startAccessingSecurityScopedResource()
                    pick = await MediaPrep.file(at: url)
                    if opened { url.stopAccessingSecurityScopedResource() }
                } else {
                    let data: Data? = await withCheckedContinuation { done in
                        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in done.resume(returning: data) }
                    }
                    let name = MediaNames.fresh("Photo")
                    if let data {
                        pick = await Task.detached { MediaPrep.picture(data, name: name, called: "This photo") }.value
                    } else {
                        pick = .refused("A picture could not be read.")
                    }
                }
                tray.endPreparing()
                if let refusal = hand(pick) { refusals.append(refusal) }
            }
            say(refusals)
        }
        return true
    }

    private func clearOnce() {
        guard !Self.cleared else { return }
        Self.cleared = true
        MediaPrep.clearLeftovers()
    }

    private func load(_ items: [PhotosPickerItem]) async {
        tray.beginPreparing(items.count)
        var refusals: [String] = []
        for item in items {
            let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .audiovisualContent) }
            let pick: MediaPick
            if isMovie {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    if let url = movie.url {
                        pick = await MediaPrep.movie(at: url, name: MediaNames.fresh("Video"), called: "This video")
                        try? FileManager.default.removeItem(at: url)
                    } else {
                        pick = .refused(AttachmentRules.videoTooLarge("This video", size: movie.size))
                    }
                } else {
                    pick = .refused("A video could not be read. If it is in iCloud, open it in Photos first.")
                }
            } else {
                let name = MediaNames.fresh("Photo")
                if let data = try? await item.loadTransferable(type: Data.self) {
                    pick = await Task.detached { MediaPrep.picture(data, name: name, called: "This photo") }.value
                } else {
                    pick = .refused("A photo could not be read. If it is in iCloud, open it in Photos first.")
                }
            }
            tray.endPreparing()
            if let refusal = hand(pick) { refusals.append(refusal) }
        }
        say(refusals)
    }

    private func load(_ urls: [URL]) async {
        tray.beginPreparing(urls.count)
        var refusals: [String] = []
        for url in urls {
            let opened = url.startAccessingSecurityScopedResource()
            let pick = await MediaPrep.file(at: url)
            if opened { url.stopAccessingSecurityScopedResource() }
            tray.endPreparing()
            if let refusal = hand(pick) { refusals.append(refusal) }
        }
        say(refusals)
    }

    private func load(_ shot: CameraShot) async {
        tray.beginPreparing(1)
        let pick: MediaPick
        switch shot {
        case .photo(let data):
            let name = MediaNames.fresh("Photo")
            pick = await Task.detached { MediaPrep.picture(data, name: name, called: "This photo") }.value
        case .movie(let url):
            pick = await MediaPrep.movie(at: url, name: MediaNames.fresh("Video"), called: "This video")
            try? FileManager.default.removeItem(at: url)
        }
        tray.endPreparing()
        say(hand(pick).map { [$0] } ?? [])
    }

    /// Into the tray, or why not.
    private func hand(_ pick: MediaPick) -> String? {
        switch pick {
        case .ready(let media): return tray.stage(media)
        case .refused(let words): return words
        }
    }

    /// One toast for the whole pick: the reason, and how many were left out when it was more than one.
    private func say(_ refusals: [String]) {
        guard let first = refusals.first else { return }
        refuse(ChatMediaPickers.summary(refusals) ?? first)
    }

    /// "3 items were not added. A message can carry up to 4 pictures." nil for none.
    nonisolated static func summary(_ refusals: [String]) -> String? {
        guard let first = refusals.first else { return nil }
        return refusals.count == 1 ? first : "\(refusals.count) items were not added. \(first)"
    }
}

extension View {
    func chatMediaPickers(photos: Binding<Bool>, camera: Binding<Bool>, files: Binding<Bool>, tray: AttachmentTray,
                          drops: Bool = true, refuse: @escaping (String) -> Void) -> some View {
        modifier(ChatMediaPickers(photos: photos, camera: camera, files: files, tray: tray, drops: drops, refuse: refuse))
    }
}

/// What the camera took: a photo's JPEG, or a video file the app owns.
enum CameraShot {
    case photo(Data)
    case movie(URL)
}

/// The system camera, for a photo or a short video. Only offered where the iPhone has a camera.
struct CameraPicker: UIViewControllerRepresentable {
    let done: (CameraShot?) -> Void

    static var available: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        // A minute at medium quality stays well under the 25 MB a chat takes.
        picker.videoQuality = .typeMedium
        picker.videoMaximumDuration = 60
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (CameraShot?) -> Void

        init(done: @escaping (CameraShot?) -> Void) {
            self.done = done
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                // The camera's own file can go once this returns: keep a copy where leftovers are cleared.
                try? FileManager.default.createDirectory(at: MediaPrep.folder, withIntermediateDirectories: true)
                let copy = MediaPrep.folder.appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension(url.pathExtension.isEmpty ? "mov" : url.pathExtension)
                if (try? FileManager.default.copyItem(at: url, to: copy)) != nil {
                    done(.movie(copy))
                    return
                }
                done(nil)
            } else if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                done(.photo(data))
            } else {
                done(nil)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            done(nil)
        }
    }
}
