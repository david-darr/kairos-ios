import SwiftUI
import AVFoundation

// Finished videos from chats in Make (Net/MakeFinishedAPI.swift): files, not projects. One can be played, saved or shared,
// and its chat opened. Nothing here edits it.

extension MakeItem {
    var fromChat: Bool { id.hasPrefix("finished:") }
}

/// One finished video: its picture, where it came from, and the three things that can be done with it.
struct MakeFinishedScreen: View {
    let video: MakeFinishedVideo

    @Environment(\.dismiss) private var dismiss
    @Environment(MakeStore.self) private var store
    @State private var watch = MakeFinishedWatch()
    private let live = MakeHomeLive.shared

    /// Its length and picture can arrive while this is open.
    private var item: MakeItem { live.item(video.itemID) ?? MakeHomeLive.finishedItem(video) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MakeThumbArt(item: item)
                    .frame(maxWidth: .infinity)
                    .frame(height: 210)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(KFont.ui(20, .semibold, relativeTo: .title3)).foregroundStyle(Palette.ink)
                    Text([item.detail, size, item.when].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                    if let chat = video.chat.title, !chat.isEmpty {
                        Text(chat).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).lineLimit(2)
                    }
                }
                if let share = watch.share {
                    HStack(spacing: 12) {
                        ProgressView(value: share).tint(Palette.gold)
                        MakePillButton(title: "Cancel") { watch.stop() }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Downloading the video")
                } else {
                    if video.plays { MakePillButton(title: "Play", symbol: "play.fill", filled: true, expand: true) { watch.start(video, toShare: false) } }
                    MakePillButton(title: "Save or share", symbol: "square.and.arrow.up", expand: true) { watch.start(video, toShare: true) }
                    MakePillButton(title: "Open chat", symbol: "bubble.left.and.bubble.right", expand: true) { store.openChat(video) }
                }
                if let problem = watch.problem { MakeHomeLine(text: problem, action: "OK") { watch.problem = nil } }
                if !video.plays { HintLine(text: "This kind of video does not play on this \(Device.noun). You can save or share it.") }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            MakeHeader(title: "Video", subtitle: MakeFinishedVideo.line, back: { dismiss() }) { EmptyView() }
        }
        .kScreen()
        .fullScreenCover(item: $watch.playing, onDismiss: { watch.stop() }) { file in
            MakeVideoPlayerScreen(file: file) { watch.playing = nil }
        }
        .sheet(item: $watch.sharing, onDismiss: { watch.stop() }) { file in
            FilesShareSheet(urls: [file.url]).presentationDetents([.medium, .large])
        }
        // Another desktop or account: nothing of the old one stays.
        .onChange(of: MakeHomeLive.accountKey) { watch.stop() }
        .onDisappear { if watch.playing == nil, watch.sharing == nil { watch.stop() } }
    }

    private var size: String {
        guard let bytes = video.bytes, bytes > 0, bytes < 1e15 else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// The download behind Play and Save or share: one at a time, one temporary file, gone when the player or the sheet closes.
@Observable
final class MakeFinishedWatch {
    /// How far the download is, while one runs.
    private(set) var share: Double?
    var problem: String?
    var playing: MakeVideoLocalFile?
    var sharing: MakeVideoLocalFile?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private var turn = 0

    /// Ends the download, and deletes the file.
    func stop() {
        turn += 1
        task?.cancel()
        task = nil
        share = nil
        playing = nil
        sharing = nil
        if let folder { MakeVideoWatchFiles.remove(folder: folder) }
        folder = nil
    }

    func start(_ video: MakeFinishedVideo, toShare: Bool) {
        stop()
        problem = nil
        share = 0
        let mine = turn
        task = Task { await run(video, toShare: toShare, mine: mine) }
    }

    private func run(_ video: MakeFinishedVideo, toShare: Bool, mine: Int) async {
        let account = MakeHomeLive.accountKey
        do {
            guard let client = Connection.shared.client else { throw APIError.notPaired }
            let request = try client.makeFinishedRequest(video.url, under: "/generated-files/")
            let made = try MakeVideoWatchFiles.newFolder()
            folder = made
            let file = made.appendingPathComponent(video.fileName)
            let size = video.bytes ?? 0
            try await MakeVideoFetch().run(request, to: file) { count, total in
                Task { @MainActor [weak self] in
                    let whole = total > 0 ? Double(total) : size
                    if let self, self.turn == mine, self.share != nil, whole > 0 { self.share = min(1, Double(count) / whole) }
                }
            }
            guard turn == mine else { return }
            guard account == MakeHomeLive.accountKey else { return stop() }
            let playable = toShare ? true : ((try? await AVURLAsset(url: file).load(.isPlayable)) ?? false)
            guard turn == mine else { return }
            guard playable else {
                stop()
                problem = "This \(Device.noun) cannot play this video. You can save or share it."
                return
            }
            share = nil
            let local = MakeVideoLocalFile(url: file, folder: made, file: video.fileName, aspect: "", title: video.name)
            if toShare { sharing = local } else { playing = local }
        } catch {
            guard turn == mine else { return }
            stop()
            if error is CancellationError { return }
            if case .server(404, _)? = error as? APIError {
                problem = "Your desktop no longer has this video."
            } else {
                problem = "The video could not be downloaded. " + error.plainWords
            }
        }
    }
}
