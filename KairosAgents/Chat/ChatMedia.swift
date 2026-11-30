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

/// Makes picked bytes ready to send. Pictures go as PNG, JPEG, GIF or WebP (what the desktop shows and hands to a
/// model); anything else (an iPhone's HEIC, a TIFF) or a picture too large is redrawn as a JPEG. Nothing here touches
/// the main actor, so it runs off it.
nonisolated enum MediaPrep {
    /// The longest side a redrawn picture keeps: sharp on any screen, a few hundred kB.
    static let longestSide = 2560

    static func picture(_ data: Data, name base: String) -> MediaPick {
        if let type = AttachmentRules.pictureType(data), data.count <= AttachmentRules.imageLimit, longSide(data) <= 4096 {
            return .ready(PreparedMedia(name: "\(base).\(type)", data: data, kind: .image))
        }
        guard let jpeg = redrawn(data, maxSide: longestSide) else {
            return .refused("\(base) could not be read as a picture.")
        }
        return .ready(PreparedMedia(name: "\(base).jpg", data: jpeg, kind: .image))
    }

    /// A video file on this iPhone: refused before its bytes are read when it is too large.
    static func movie(at url: URL, name base: String) async -> MediaPick {
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased()
        let name = "\(base).\(ext)"
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if let refusal = AttachmentRules.refusal(name: name, size: size, kind: .video, staged: []) {
            return .refused(refusal)
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .refused("\(name) could not be read.")
        }
        return .ready(PreparedMedia(name: name, data: data, kind: .video, poster: await poster(for: url)))
    }

    /// A file from Files. Pictures and videos in it are made ready like those from Photos.
    static func file(at url: URL) async -> MediaPick {
        let name = url.lastPathComponent.isEmpty ? "File" : url.lastPathComponent
        let kind = ChatFile.kind(forName: name)
        if kind == .video { return await movie(at: url, name: url.deletingPathExtension().lastPathComponent) }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        // A picture is checked after it is made ready (a large photo gets smaller); any other file now.
        if kind != .image, let refusal = AttachmentRules.refusal(name: name, size: size, kind: kind, staged: []) {
            return .refused(refusal)
        }
        if kind == .image, size > 60 * 1024 * 1024 { return .refused("\(name) is too large to send.") }
        guard let data = try? Data(contentsOf: url) else { return .refused("\(name) could not be read.") }
        if kind == .image { return picture(data, name: url.deletingPathExtension().lastPathComponent) }
        return .ready(PreparedMedia(name: name, data: data, kind: kind))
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

/// A video from the photo picker, copied where the app can read it.
nonisolated struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-media", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// The three ways in, put on a chat screen: the photo picker, the camera and Files.
struct ChatMediaPickers: ViewModifier {
    @Binding var photos: Bool
    @Binding var camera: Bool
    @Binding var files: Bool
    /// How many picked items are still being made ready, for the composer.
    @Binding var preparing: Int
    let add: (PreparedMedia) -> Void
    let refuse: (String) -> Void

    @State private var picked: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $photos, selection: $picked, maxSelectionCount: AttachmentRules.maxFiles,
                          selectionBehavior: .ordered, matching: .any(of: [.images, .videos]),
                          preferredItemEncoding: .compatible)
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
            .fullScreenCover(isPresented: $camera) {
                CameraPicker { shot in
                    camera = false
                    if let shot { Task { await load(shot) } }
                }
                .ignoresSafeArea()
            }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        preparing += items.count
        var photo = 0, video = 0
        for item in items {
            let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .audiovisualContent) }
            let pick: MediaPick
            if isMovie {
                video += 1
                let name = items.count > 1 ? "Video \(video)" : "Video"
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    pick = await MediaPrep.movie(at: movie.url, name: name)
                    try? FileManager.default.removeItem(at: movie.url)
                } else {
                    pick = .refused("A video could not be read. If it is in iCloud, open it in Photos first.")
                }
            } else {
                photo += 1
                let name = items.count > 1 ? "Photo \(photo)" : "Photo"
                if let data = try? await item.loadTransferable(type: Data.self) {
                    pick = await Task.detached { MediaPrep.picture(data, name: name) }.value
                } else {
                    pick = .refused("A photo could not be read. If it is in iCloud, open it in Photos first.")
                }
            }
            preparing = max(0, preparing - 1)
            hand(pick)
        }
    }

    private func load(_ urls: [URL]) async {
        preparing += urls.count
        for url in urls {
            let opened = url.startAccessingSecurityScopedResource()
            let pick = await MediaPrep.file(at: url)
            if opened { url.stopAccessingSecurityScopedResource() }
            preparing = max(0, preparing - 1)
            hand(pick)
        }
    }

    private func load(_ shot: CameraShot) async {
        preparing += 1
        let pick: MediaPick
        switch shot {
        case .photo(let data):
            pick = await Task.detached { MediaPrep.picture(data, name: "Photo") }.value
        case .movie(let url):
            pick = await MediaPrep.movie(at: url, name: "Video")
            try? FileManager.default.removeItem(at: url)
        }
        preparing = max(0, preparing - 1)
        hand(pick)
    }

    private func hand(_ pick: MediaPick) {
        switch pick {
        case .ready(let media): add(media)
        case .refused(let words): refuse(words)
        }
    }
}

extension View {
    func chatMediaPickers(photos: Binding<Bool>, camera: Binding<Bool>, files: Binding<Bool>, preparing: Binding<Int>,
                          add: @escaping (PreparedMedia) -> Void, refuse: @escaping (String) -> Void) -> some View {
        modifier(ChatMediaPickers(photos: photos, camera: camera, files: files, preparing: preparing, add: add, refuse: refuse))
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
                // The camera's own file can go once this returns: keep a copy.
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension.isEmpty ? "mov" : url.pathExtension)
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
