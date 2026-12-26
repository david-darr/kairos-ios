import AVFoundation
import SwiftUI
import UIKit

// A video and a sound of a connected app, played where they stand in the chat. Nothing plays by itself, one plays at a
// time, and a player is let go of when it is far from what is on screen, when another starts, and with its chat.

/// The files of one reply's results, each read from the desktop once and straight to this phone's disk.
@MainActor
final class AppResultFiles {
    private let fetch: (ChatFile) async throws -> URL
    private var reads: [String: Task<URL, Error>] = [:]
    /// Where each video and sound was left, while its reply is far from the screen.
    var left: [String: (at: Double, total: Double)] = [:]

    init(fetch: @escaping (ChatFile) async throws -> URL) { self.fetch = fetch }

    func url(_ file: ChatFile) async throws -> URL {
        if let here = FileCache.placed(file) { return here }
        if let read = reads[file.id] { return try await read.value }
        let read = Task { try await fetch(file) }
        reads[file.id] = read
        defer { reads[file.id] = nil }
        return try await read.value
    }

    /// The chat is gone: nothing more is read for it.
    func end() {
        for read in reads.values { read.cancel() }
        reads = [:]
    }
}

/// Plays one file. The file is read when the person first presses play, not before.
@MainActor
@Observable
final class AppResultPlayer {
    enum Phase { case idle, fetching, ready, failed }

    private(set) var phase = Phase.idle
    private(set) var playing = false
    private(set) var at = 0.0
    private(set) var total = 0.0
    private(set) var player: AVPlayer?

    @ObservationIgnored private static weak var current: AppResultPlayer?
    @ObservationIgnored private let audio = MakeVideoPlayerAudio()
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var clock: Any?
    @ObservationIgnored private var watches: [NSObjectProtocol] = []
    @ObservationIgnored private var rate: NSKeyValueObservation?

    #if DEBUG
    /// How many players hold a file now, for the checks.
    static var alive = 0
    #endif

    func toggle(_ file: ChatFile, _ files: AppResultFiles) {
        if playing { return pause() }
        if phase == .fetching { return free() }
        if let other = Self.current, other !== self { other.free() }
        Self.current = self
        if player != nil { return play() }
        phase = .fetching
        reading = Task { [weak self] in
            do {
                let url = try await files.url(file)
                guard !Task.isCancelled, let self, self.phase == .fetching else { return }
                self.hold(url)
                self.play()
            } catch {
                guard !Task.isCancelled, let self, self.phase == .fetching else { return }
                self.phase = .failed
            }
        }
    }

    func pause() {
        player?.pause()
        playing = false
        audio.give()
    }

    func seek(to seconds: Double) {
        guard let player, total > 0 else { return }
        at = min(total, max(0, seconds))
        player.seek(to: CMTime(seconds: at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Lets go of the file and its picture. The place it was at stays, for the next press.
    func free() {
        reading?.cancel()
        reading = nil
        if let clock { player?.removeTimeObserver(clock) }
        clock = nil
        rate = nil
        for watch in watches { NotificationCenter.default.removeObserver(watch) }
        watches = []
        if player != nil {
            #if DEBUG
            Self.alive -= 1
            #endif
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
            audio.give()
        }
        playing = false
        if phase != .failed { phase = .idle }
        if Self.current === self { Self.current = nil }
    }

    /// Its row comes back: the place it was at is there again. And goes away: the place is kept, the file let go.
    func recall(_ key: String, _ files: AppResultFiles) {
        guard player == nil, let was = files.left[key] else { return }
        (at, total) = was
    }

    func leave(_ key: String, _ files: AppResultFiles) {
        if total > 0 { files.left[key] = (at, total) }
        free()
    }

    private func play() {
        guard let player else { return }
        if total > 0, at >= total - 0.05 { seek(to: 0) }
        audio.take()
        player.play()
        playing = true
    }

    private func hold(_ url: URL) {
        let item = AVPlayerItem(url: url)
        let made = AVPlayer(playerItem: item)
        made.allowsExternalPlayback = false
        player = made
        phase = .ready
        #if DEBUG
        Self.alive += 1
        #endif
        if at > 0 { made.seek(to: CMTime(seconds: at, preferredTimescale: 600)) }
        Task { [weak self] in
            let length = try? await item.asset.load(.duration)
            guard let self, self.player === made else { return }
            if let seconds = length?.seconds, seconds.isFinite, seconds > 0 {
                self.total = seconds
            } else {
                // Not something this phone can play.
                self.free()
                self.phase = .failed
            }
        }
        // Asked only while it plays: the player calls it no more once it is paused.
        clock = made.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.playing, time.seconds.isFinite else { return }
                self.at = self.total > 0 ? min(time.seconds, self.total) : time.seconds
            }
        }
        // Headphones taken out, another app's sound, a call: the button follows what is.
        rate = made.observe(\.timeControlStatus, options: [.new]) { @Sendable [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player, self.playing, player.timeControlStatus == .paused else { return }
                self.playing = false
            }
        }
        watch(AVPlayerItem.didPlayToEndTimeNotification, item) { player in
            player.pause()
            player.at = player.total
        }
        watch(UIApplication.didEnterBackgroundNotification, nil) { $0.pause() }
    }

    private func watch(_ name: Notification.Name, _ object: Any?, _ act: @escaping @MainActor (AppResultPlayer) -> Void) {
        watches.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { act(self) }
            }
        })
    }

    /// "0:03 / 0:08", or nothing before its length is known.
    var timeWords: String { total > 0 ? "\(Self.words(at)) / \(Self.words(total))" : "" }

    nonisolated static func words(_ seconds: Double) -> String {
        let all = Int(max(0, min(seconds, 1e7)))
        let rest = String(format: "%02d", all % 60)
        return all < 3600 ? "\(all / 60):\(rest)" : "\(all / 3600):\(String(format: "%02d", all % 3600 / 60)):\(rest)"
    }
}

// MARK: - A video

struct AppResultVideo: View {
    static let controls: CGFloat = 48

    let item: AppResult.Media
    let shape: Double
    let files: AppResultFiles
    let thumbChat: String?
    let open: (ChatFile) -> Void
    /// The shape of its still, for a video whose size the app did not give.
    let learned: (Double) -> Void
    /// It was played: the buttons under the result are for this one now.
    let used: () -> Void

    @State private var player = AppResultPlayer()
    @State private var poster: UIImage?
    @Environment(\.chatOpening) private var opening

    var body: some View {
        VStack(spacing: 0) {
            AppResultFrame(shape: shape) {
                ZStack {
                    Color.black
                    if let made = player.player {
                        AppResultVideoLayer(player: made)
                    } else if let poster {
                        Image(uiImage: poster).resizable().scaledToFit()
                    } else if player.phase == .idle {
                        // No still could be read (the file is large, say): the place says it is a video.
                        Image(systemName: "film").font(.system(size: 26)).foregroundStyle(Color.white.opacity(0.35))
                    }
                    if player.phase == .fetching {
                        AppResultRing(turning: true).frame(width: 26, height: 26)
                    } else if player.phase == .failed {
                        Text("This video could not be played.")
                            .font(KFont.ui(14, relativeTo: .footnote))
                            .foregroundStyle(Color.white.opacity(0.85))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { press() }
                .accessibilityHidden(true)
            }
            HStack(spacing: 4) {
                Button(action: press) {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(player.playing ? "Pause" : "Play") \(item.name.isEmpty ? "the video" : item.name)")
                AppResultTrack(player: player)
                Text(player.timeWords)
                    .font(KFont.ui(14, relativeTo: .footnote).monospacedDigit())
                    .foregroundStyle(Palette.inkDim)
                    .fixedSize()
                    .padding(.leading, 8)
                    .accessibilityHidden(true)
                Button {
                    player.pause()
                    open(item.file)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Full screen")
            }
            .padding(.leading, 2)
            .frame(height: Self.controls)
        }
        .background(Palette.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .task(id: "\(item.url) \(opening?.plain == true)") {
            guard opening?.plain != true, poster == nil, let thumbChat else { return }
            poster = await ChatThumbLive.shared.thumbnail(for: item.file, chat: thumbChat, wide: true)
            AppResultTrial.note("poster")
            if let size = poster?.size, size.height > 0 { learned(size.width / size.height) }
        }
        .onAppear { player.recall(item.key, files) }
        .onDisappear { player.leave(item.key, files) }
    }

    private func press() {
        used()
        player.toggle(item.file, files)
    }
}

/// The player's picture, without the system's controls.
private struct AppResultVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    final class Screen: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var video: AVPlayerLayer? { layer as? AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.video?.videoGravity = .resizeAspect
        view.video?.player = player
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Screen, context: Context) {
        if view.video?.player !== player { view.video?.player = player }
    }

    static func dismantleUIView(_ view: Screen, coordinator: ()) { view.video?.player = nil }
}

/// Where it is, as a gold line that can be moved.
private struct AppResultTrack: View {
    let player: AppResultPlayer
    @State private var held: Double?

    private var part: Double { held ?? (player.total > 0 ? min(1, player.at / player.total) : 0) }

    var body: some View {
        GeometryReader { proxy in
            let wide = max(1, proxy.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.ink.opacity(0.14)).frame(height: 4)
                Capsule().fill(Palette.gold).frame(width: wide * part, height: 4)
                if player.total > 0 {
                    Circle().fill(Palette.cream).shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                        .frame(width: 14, height: 14)
                        .offset(x: (wide - 14) * part)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                .onChanged { held = min(1, max(0, $0.location.x / wide)) }
                .onEnded { value in
                    player.seek(to: min(1, max(0, value.location.x / wide)) * player.total)
                    held = nil
                })
            .simultaneousGesture(SpatialTapGesture().onEnded { player.seek(to: $0.location.x / wide * player.total) })
        }
        .frame(height: 44)
        .allowsHitTesting(player.total > 0)
        .appResultSeeking(player)
    }
}

extension View {
    /// The place in a video or a sound, for VoiceOver: said, and moved five seconds at a time.
    fileprivate func appResultSeeking(_ player: AppResultPlayer) -> some View {
        accessibilityElement()
            .accessibilityLabel("Position")
            .accessibilityValue(player.timeWords)
            .accessibilityAdjustableAction { player.seek(to: player.at + ($0 == .increment ? 5 : -5)) }
    }
}

// MARK: - A sound

struct AppResultSound: View {
    static let height: CGFloat = 64

    let item: AppResult.Media
    let files: AppResultFiles
    let used: () -> Void

    /// A sound up to this size is read when it comes near, for its wave. A larger one only when it is played.
    static let waveSize = 5_000_000

    @State private var player = AppResultPlayer()
    @State private var wave: AppResultWave?
    @Environment(\.chatOpening) private var opening

    var body: some View {
        HStack(spacing: 10) {
            Button {
                used()
                player.toggle(item.file, files)
            } label: {
                ZStack {
                    Circle().fill(Palette.gold)
                    if player.phase == .fetching {
                        AppResultRing(turning: true, dark: true).frame(width: 18, height: 18)
                    } else {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.onGold)
                    }
                }
                .frame(width: 38, height: 38)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("\(player.playing ? "Pause" : "Play") \(item.name.isEmpty ? "the sound" : item.name)")
            if player.phase == .failed {
                Text("This sound could not be played.")
                    .font(KFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                GeometryReader { proxy in
                    AppResultBars(wave: wave?.heights ?? [], part: player.total > 0 ? player.at / player.total : 0)
                        .contentShape(Rectangle())
                        .simultaneousGesture(SpatialTapGesture().onEnded { player.seek(to: $0.location.x / max(1, proxy.size.width) * player.total) })
                }
                .frame(height: 34)
                .appResultSeeking(player)
                Text(player.total > 0 ? player.timeWords : wave.map { AppResultPlayer.words($0.seconds) } ?? "")
                    .font(KFont.ui(14, relativeTo: .footnote).monospacedDigit())
                    .foregroundStyle(Palette.inkDim)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .frame(height: Self.height)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppResultLook.corner, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .task(id: "\(item.url) \(opening?.plain == true) \(player.phase == .ready)") {
            guard opening?.plain != true, wave == nil else { return }
            let file = item.file
            // Small enough to read for its wave, or here already because it was played.
            guard player.phase == .ready || (item.size.map { $0 <= Self.waveSize } ?? false) || FileCache.placed(file) != nil else { return }
            wave = await AppResultWave.of(file, files)
            AppResultTrial.note("wave")
        }
        .onAppear { player.recall(item.key, files) }
        .onDisappear { player.leave(item.key, files) }
    }
}

/// The heights of a sound's bars and its length, made once for each file.
nonisolated struct AppResultWave: Sendable {
    var heights: [Float]
    var seconds: Double

    static let bars = 60
    @MainActor private static var made: [String: AppResultWave] = [:]

    @MainActor static func of(_ file: ChatFile, _ files: AppResultFiles) async -> AppResultWave? {
        if let known = made[file.id] { return known }
        guard let url = try? await files.url(file), !Task.isCancelled else { return nil }
        let read = await Task.detached(priority: .utility) { AppResultWave(url) }.value
        if made.count > 200 { made = [:] }
        made[file.id] = read
        return read
    }

    /// Read a little at a time: the sound itself is never held whole.
    init?(_ url: URL) {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let part = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else { return nil }
        var tops = [Float](repeating: 0, count: Self.bars)
        let step = max(1, Double(file.length) / Double(Self.bars))
        var frame = 0
        while frame < Int(file.length) {
            guard (try? file.read(into: part)) != nil, part.frameLength > 0, let samples = part.floatChannelData?[0] else { break }
            for index in stride(from: 0, to: Int(part.frameLength), by: 8) {
                let bar = min(Self.bars - 1, Int(Double(frame + index) / step))
                tops[bar] = max(tops[bar], abs(samples[index]))
            }
            frame += Int(part.frameLength)
        }
        guard let top = tops.max(), top > 0 else { return nil }
        heights = tops.map { $0 / top }
        seconds = Double(file.length) / max(1, file.processingFormat.sampleRate)
    }
}

/// The bars of a sound, gold up to where it is. Low and even until its wave is read.
private struct AppResultBars: View {
    let heights: [Float]
    let part: Double

    init(wave: [Float], part: Double) {
        heights = wave
        self.part = part
    }

    var body: some View {
        Canvas { context, size in
            let count = max(1, Int((size.width + 3) / 6))
            let quiet = context.resolve(.color(Palette.ink.opacity(0.26))), gold = context.resolve(.color(Palette.gold))
            for bar in 0..<count {
                // As many as fit, each the highest of the ones it stands for.
                let from = bar * heights.count / count, to = max(from + 1, (bar + 1) * heights.count / count)
                let height = heights.isEmpty ? 0.12 : CGFloat(heights[from..<min(to, heights.count)].max() ?? 0)
                let tall = 4 + (size.height - 4) * height
                let box = CGRect(x: CGFloat(bar) * 6, y: (size.height - tall) / 2, width: 3, height: tall)
                context.fill(Path(roundedRect: box, cornerRadius: 1.5), with: Double(bar) < part * Double(count) ? gold : quiet)
            }
        }
    }
}
