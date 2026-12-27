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
    private var copies: [String: Task<Void, Never>] = [:]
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

    /// A picture at about `pixels` on its long side, from a copy of that size beside the file. The first time the file is
    /// decoded once and all its copies are written: to read a large picture again for every small one, and each time it came
    /// near, was more than half of what results cost in a scroll.
    func picture(_ file: ChatFile, _ pixels: Int) async throws -> UIImage? {
        let url = try await url(file)
        try Task.checkCancellation()
        if let copy = await Task.detached(priority: .userInitiated, operation: { AppResultCopies.read(url, pixels) }).value { return copy }
        let work = copies[file.id] ?? Task.detached(priority: .userInitiated) { AppResultCopies.make(url, [pixels] + AppResultCopies.sizes) }
        copies[file.id] = work
        await work.value
        copies[file.id] = nil
        try Task.checkCancellation()
        // Without room on the disk there is no copy: then from the file itself.
        return await Task.detached(priority: .userInitiated) { AppResultCopies.read(url, pixels) ?? ImageShrink.image(at: url, maxPixels: pixels) }.value
    }

    /// The chat is gone: nothing more is read for it.
    func end() {
        for read in reads.values { read.cancel() }
        reads = [:]
    }
}

/// Copies of a picture at the sizes a result shows it, beside the file itself and gone with it.
nonisolated enum AppResultCopies {
    /// The large picture's and the small ones' long side at three pixels a point (`AppResultBlockView.made`).
    static let sizes = [Int(AppResultSizes.tallest) * 3, 300]

    private static func place(_ file: URL, _ pixels: Int, _ type: String) -> URL {
        file.deletingLastPathComponent().appendingPathComponent("shown-\(pixels).\(type)")
    }

    private static func date(_ url: URL) -> Date? { try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date }

    static func read(_ file: URL, _ pixels: Int) -> UIImage? {
        AppResultSpent.on("read-copy") {
            for type in ["jpg", "png"] {
                let copy = place(file, pixels, type)
                // One made from an earlier file of this name is not this picture.
                guard let made = date(copy), let since = date(file), made >= since, let picture = UIImage(contentsOfFile: copy.path) else { continue }
                return picture.preparingForDisplay()
            }
            return nil
        }
    }

    static func make(_ file: URL, _ sizes: [Int]) {
        AppResultSpent.on("make-copies") {
            autoreleasepool {
                let wanted = Set(sizes).sorted(by: >)
                guard let first = wanted.first, var last = ImageShrink.image(at: file, maxPixels: first) else { return }
                for pixels in wanted {
                    if pixels < first { last = ImageShrink.smaller(last, maxPixels: pixels) ?? last }
                    // Only a picture that can be seen through needs the larger kind of file.
                    let clear = ![.none, .noneSkipFirst, .noneSkipLast].contains(last.cgImage?.alphaInfo ?? .none)
                    try? (clear ? last.pngData() : last.jpegData(compressionQuality: 0.9))?.write(to: place(file, pixels, clear ? "png" : "jpg"), options: .atomic)
                }
            }
        }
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

/// What a video and a sound share: a player, and what is shown of it. It is asked again only when the player has changed.
class AppResultPlayed: AppResultPart, AppResultHolder {
    let files: AppResultFiles
    let player = AppResultPlayer()
    /// It was played: the menu under the result is for this one now.
    var used: (() -> Void)?
    fileprivate(set) var item: AppResult.Media?
    fileprivate var type = UIContentSizeCategory.large
    fileprivate var reading: Task<Void, Never>?
    private var gone = false

    init(files: AppResultFiles) {
        self.files = files
        super.init(frame: .zero)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    /// The first time with this file.
    fileprivate func take(_ item: AppResult.Media, _ type: UIContentSizeCategory) -> Bool {
        let first = self.item?.url != item.url
        self.item = item
        self.type = type
        if first {
            player.recall(item.key, files)
            watch()
        } else {
            tell()
        }
        return first
    }

    private func watch() {
        guard !gone else { return }
        withObservationTracking { tell() } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.watch() }
        }
    }

    /// Shows how it is now.
    fileprivate func tell() {}

    func leave() {
        gone = true
        reading?.cancel()
        reading = nil
        if let item { player.leave(item.key, files) }
    }

    fileprivate func toggle() {
        guard let item else { return }
        used?()
        player.toggle(item.file, files)
    }

    fileprivate func label(_ color: Color = Palette.inkDim, digits: Bool = false) -> UILabel {
        let made = UILabel()
        made.textColor = UIColor(color)
        made.isAccessibilityElement = !digits
        return made
    }
}

final class AppResultVideo: AppResultPlayed {
    static let controls: CGFloat = 48

    var open: (() -> Void)?
    /// The shape of its still, for a video whose size the app did not give.
    var learned: ((Double) -> Void)?

    private let back = UIView(), still = UIImageView(), film = UIImageView()
    private let play = AppResultSymbol(size: 16), wide = AppResultSymbol(size: 14)
    private var track: AppResultTrack?
    private lazy var time = label(digits: true)
    private var screen: AppResultScreen?
    private var ring: AppResultRing?
    private var sorry: UILabel?
    private var poster: UIImage?

    override init(files: AppResultFiles) {
        super.init(files: files)
        backgroundColor = UIColor(Palette.surfaceRaised)
        back.backgroundColor = .black
        back.clipsToBounds = true
        back.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(pressed)))
        still.contentMode = .scaleAspectFit
        film.contentMode = .center
        film.tintColor = UIColor.white.withAlphaComponent(0.35)
        // No still could be read (the file is large, say): the place says it is a video.
        film.image = UIImage(systemName: "film", withConfiguration: UIImage.SymbolConfiguration(pointSize: 26))
        play.act = { [weak self] in self?.toggle() }
        wide.show("arrow.up.left.and.arrow.down.right")
        wide.accessibilityLabel = "Full screen"
        wide.act = { [weak self] in
            self?.player.pause()
            self?.open?()
        }
        let track = AppResultTrack(player)
        self.track = track
        for view in [film, still] { back.addSubview(view) }
        for view in [back, play, track, time, wide] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    @objc private func pressed() { toggle() }

    func show(_ item: AppResult.Media, type: UIContentSizeCategory, chat: String?) {
        time.font = KFont.plain(14, .regular, .footnote, type, digits: true)
        guard take(item, type) || (poster == nil && reading == nil), let chat else { return }
        reading = Task { [weak self] in
            let made = await ChatThumbLive.shared.thumbnail(for: item.file, chat: chat, wide: true)
            guard !Task.isCancelled, let self, let made else { return }
            self.poster = made
            self.still.image = made
            self.tell()
            if made.size.height > 0 { self.learned?(made.size.width / made.size.height) }
        }
    }

    override fileprivate func tell() {
        let phase = player.phase
        if let made = player.player {
            if screen == nil {
                let view = AppResultScreen()
                view.isUserInteractionEnabled = false
                view.video?.videoGravity = .resizeAspect
                screen = view
                back.addSubview(view)
            }
            if screen?.video?.player !== made { screen?.video?.player = made }
        } else {
            screen?.video?.player = nil
            screen?.removeFromSuperview()
            screen = nil
        }
        still.isHidden = player.player != nil
        film.isHidden = player.player != nil || poster != nil || phase != .idle
        if phase == .fetching, ring == nil {
            let made = AppResultRing()
            made.turning = true
            ring = made
            back.addSubview(made)
        } else if phase != .fetching {
            ring?.removeFromSuperview()
            ring = nil
        }
        if phase == .failed, sorry == nil {
            let made = label()
            made.text = "This video could not be played."
            made.font = KFont.plain(14, .regular, .footnote, type)
            made.textColor = UIColor.white.withAlphaComponent(0.85)
            made.textAlignment = .center
            made.numberOfLines = 2
            sorry = made
            back.addSubview(made)
        } else if phase != .failed {
            sorry?.removeFromSuperview()
            sorry = nil
        }
        play.show(player.playing ? "pause.fill" : "play.fill")
        let name = item?.name ?? ""
        play.accessibilityLabel = "\(player.playing ? "Pause" : "Play") \(name.isEmpty ? "the video" : name)"
        time.text = player.timeWords
        track?.tell()
        setNeedsLayout()
    }

    override func leave() {
        super.leave()
        screen?.video?.player = nil
        poster = nil
        still.image = nil
    }

    override func paint() {
        edge(AppResultLook.corner)
        track?.paint()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let tall = bounds.height - Self.controls, line = tall + 2
        back.frame = CGRect(x: 0, y: 0, width: bounds.width, height: tall)
        for view in [film, still, screen, sorry] as [UIView?] { view?.frame = back.bounds }
        ring?.frame = CGRect(x: back.bounds.midX - 13, y: back.bounds.midY - 13, width: 26, height: 26)
        play.frame = CGRect(x: 2, y: line, width: 44, height: 44)
        wide.frame = CGRect(x: bounds.width - 44, y: line, width: 44, height: 44)
        let size = time.text?.isEmpty == false ? time.sizeThatFits(back.bounds.size) : .zero
        time.frame = CGRect(x: wide.frame.minX - 4 - size.width.rounded(.up), y: line, width: size.width.rounded(.up), height: 44)
        let from = play.frame.maxX + 4
        track?.frame = CGRect(x: from, y: line, width: max(0, time.frame.minX - 12 - from), height: 44)
    }
}

/// The player's picture, without the system's controls. Made when a video is first played: iOS loads much for it.
private final class AppResultScreen: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var video: AVPlayerLayer? { layer as? AVPlayerLayer }
}

/// The place in a video or a sound, for VoiceOver: said, and moved five seconds at a time.
class AppResultSeeker: AppResultPart {
    fileprivate let player: AppResultPlayer

    init(_ player: AppResultPlayer) {
        self.player = player
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = "Position"
        accessibilityTraits = .adjustable
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    func tell() {
        accessibilityValue = player.timeWords
        setNeedsLayout()
    }

    override func accessibilityIncrement() { player.seek(to: player.at + 5) }

    override func accessibilityDecrement() { player.seek(to: player.at - 5) }

    fileprivate func part(_ touch: UIGestureRecognizer) -> Double { min(1, max(0, touch.location(in: self).x / max(1, bounds.width))) }

    @objc private func tapped(_ touch: UITapGestureRecognizer) {
        if player.total > 0 { player.seek(to: part(touch) * player.total) }
    }
}

/// Where a video is, as a gold line that can be moved.
final class AppResultTrack: AppResultSeeker, UIGestureRecognizerDelegate {
    private let line = CALayer(), gold = CALayer(), knob = CALayer()
    private var held: Double?

    override init(_ player: AppResultPlayer) {
        super.init(player)
        for one in [line, gold] {
            one.cornerRadius = 2
            layer.addSublayer(one)
        }
        knob.cornerRadius = 7
        knob.shadowOpacity = 0.25
        knob.shadowRadius = 1.5
        knob.shadowOffset = CGSize(width: 0, height: 0.5)
        layer.addSublayer(knob)
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        drag.delegate = self
        addGestureRecognizer(drag)
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    override func paint() {
        line.backgroundColor = shade(Palette.ink.opacity(0.14))
        gold.backgroundColor = shade(Palette.gold)
        knob.backgroundColor = shade(Palette.cream)
    }

    /// Sideways it moves the video, up and down the chat scrolls.
    override func gestureRecognizerShouldBegin(_ touch: UIGestureRecognizer) -> Bool {
        guard let drag = touch as? UIPanGestureRecognizer else { return true }
        let way = drag.velocity(in: self)
        return player.total > 0 && abs(way.x) > abs(way.y)
    }

    func gestureRecognizer(_ touch: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        touch is UIPanGestureRecognizer && other is UIPanGestureRecognizer
    }

    @objc private func dragged(_ drag: UIPanGestureRecognizer) {
        switch drag.state {
        case .began, .changed: held = part(drag)
        case .ended:
            player.seek(to: part(drag) * player.total)
            held = nil
        default: held = nil
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let part = held ?? (player.total > 0 ? min(1, player.at / player.total) : 0), middle = bounds.midY
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.frame = CGRect(x: 0, y: middle - 2, width: bounds.width, height: 4)
        gold.frame = CGRect(x: 0, y: middle - 2, width: bounds.width * part, height: 4)
        knob.frame = CGRect(x: (bounds.width - 14) * part, y: middle - 7, width: 14, height: 14)
        knob.isHidden = player.total <= 0
        CATransaction.commit()
    }
}

// MARK: - A sound

final class AppResultSound: AppResultPlayed {
    static let height: CGFloat = 64

    /// A sound up to this size is read when it comes near, for its wave. A larger one only when it is played.
    static let waveSize = 5_000_000

    private let round = UIView(), play = AppResultSymbol(size: 15, color: Palette.onGold)
    private var bars: AppResultBars?
    private lazy var time = label(digits: true)
    private var ring: AppResultRing?
    private var sorry: UILabel?
    private var wave: AppResultWave?
    private var plain = false

    override init(files: AppResultFiles) {
        super.init(files: files)
        backgroundColor = UIColor(Palette.surface)
        round.backgroundColor = UIColor(Palette.gold)
        round.layer.cornerRadius = 19
        round.isUserInteractionEnabled = false
        play.act = { [weak self] in self?.toggle() }
        let bars = AppResultBars(player)
        self.bars = bars
        for view in [round, play, bars, time] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    func show(_ item: AppResult.Media, type: UIContentSizeCategory, plain: Bool) {
        self.plain = plain
        time.font = KFont.plain(14, .regular, .footnote, type, digits: true)
        _ = take(item, type)
        read()
    }

    private func read() {
        guard !plain, wave == nil, reading == nil, let item else { return }
        let file = item.file
        // Small enough to read for its wave, or here already because it was played.
        guard player.phase == .ready || (item.size.map { $0 <= Self.waveSize } ?? false) || FileCache.placed(file) != nil else { return }
        reading = Task { [weak self, files] in
            let made = await AppResultWave.of(file, files)
            guard !Task.isCancelled, let self else { return }
            self.wave = made
            self.bars?.heights = made?.heights ?? []
            self.tell()
            // One that could not be read is tried again once it was played.
            if made == nil, self.player.phase != .ready { self.reading = nil }
        }
    }

    override fileprivate func tell() {
        let phase = player.phase, failed = phase == .failed
        if phase == .fetching, ring == nil {
            let made = AppResultRing(dark: true)
            made.turning = true
            ring = made
            addSubview(made)
        } else if phase != .fetching {
            ring?.removeFromSuperview()
            ring = nil
        }
        play.show(phase == .fetching ? "" : player.playing ? "pause.fill" : "play.fill")
        let name = item?.name ?? ""
        play.accessibilityLabel = "\(player.playing ? "Pause" : "Play") \(name.isEmpty ? "the sound" : name)"
        if failed, sorry == nil {
            let made = label()
            made.text = "This sound could not be played."
            made.font = KFont.plain(14, .regular, .footnote, type)
            sorry = made
            addSubview(made)
        } else if !failed {
            sorry?.removeFromSuperview()
            sorry = nil
        }
        bars?.isHidden = failed
        time.isHidden = failed
        time.text = player.total > 0 ? player.timeWords : wave.map { AppResultPlayer.words($0.seconds) } ?? ""
        bars?.tell()
        setNeedsLayout()
        if phase == .ready { read() }
    }

    override func paint() {
        edge(AppResultLook.corner)
        bars?.paint()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let middle = bounds.midY, right = bounds.width - 14
        play.frame = CGRect(x: 6, y: middle - 22, width: 44, height: 44)
        round.frame = CGRect(x: 9, y: middle - 19, width: 38, height: 38)
        ring?.frame = CGRect(x: 19, y: middle - 9, width: 18, height: 18)
        sorry?.frame = CGRect(x: 60, y: 0, width: max(0, right - 60), height: bounds.height)
        let size = time.text?.isEmpty == false ? time.sizeThatFits(bounds.size) : .zero
        time.frame = CGRect(x: right - size.width.rounded(.up), y: 0, width: size.width.rounded(.up), height: bounds.height)
        bars?.frame = CGRect(x: 60, y: middle - 17, width: max(0, time.frame.minX - 10 - 60), height: 34)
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
        let read = await Task.detached(priority: .utility) { AppResultSpent.on("wave") { AppResultWave(url) } }.value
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
final class AppResultBars: AppResultSeeker {
    var heights: [Float] = [] { didSet { setNeedsLayout() } }
    private let quiet = CAShapeLayer(), gold = CAShapeLayer()
    /// What is drawn: nothing is drawn again until another bar is gold.
    private var drawn = (count: 0, played: -1, heights: -1)

    override init(_ player: AppResultPlayer) {
        super.init(player)
        layer.addSublayer(quiet)
        layer.addSublayer(gold)
    }

    required init?(coder: NSCoder) { fatalError("Not made from a file") }

    override func paint() {
        quiet.fillColor = shade(Palette.ink.opacity(0.26))
        gold.fillColor = shade(Palette.gold)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let count = max(1, Int((bounds.width + 3) / 6)), part = player.total > 0 ? player.at / player.total : 0
        let played = Int((part * Double(count)).rounded(.up))
        guard drawn != (count, played, heights.count) else { return }
        drawn = (count, played, heights.count)
        let paths = [UIBezierPath(), UIBezierPath()]
        for bar in 0..<count {
            // As many as fit, each the highest of the ones it stands for.
            let from = bar * heights.count / count, to = max(from + 1, (bar + 1) * heights.count / count)
            let height = heights.isEmpty ? 0.12 : CGFloat(heights[from..<min(to, heights.count)].max() ?? 0)
            let tall = 4 + (bounds.height - 4) * height
            paths[bar < played ? 1 : 0].append(UIBezierPath(roundedRect: CGRect(x: CGFloat(bar) * 6, y: (bounds.height - tall) / 2, width: 3, height: tall), cornerRadius: 1.5))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        quiet.path = paths[0].cgPath
        gold.path = paths[1].cgPath
        CATransaction.commit()
    }
}
