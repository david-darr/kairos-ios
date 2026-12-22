import SwiftUI
import UIKit

// The bot's face travels. Tapping it in a chat's header, it grows into its place on the bot's page while the page's
// glass opens around it; closing takes it back. A face on Home or All bots flies into the chat's header the same way.
// One face the whole time, with its gold dot and its needs-you badge.
//
// How it is drawn: the page underneath is already in its final place. Over it lies a still picture of the screen it was
// opened from, with one rounded hole that grows from the face to the whole screen. So nothing is laid out again while it
// moves, and the page never jumps.

/// A bot's face with its needs-you badge, which sits on the gold dot as on the boards, at every size.
struct BadgedFace: View {
    let bot: Bot
    var size: CGFloat
    var showStatus = false

    var body: some View {
        BotFace(bot: bot, size: size, showStatus: showStatus, blinks: true)
            .overlay {
                let count = BotsStore.shared.needsCount(bot.id)
                if count > 0 { CountBadge(count: count).offset(x: size * 0.23, y: -size * 0.255) }
            }
    }
}

/// A still picture of what is on screen. It is the screen itself (glass included), so it can be drawn over.
@MainActor
enum ScreenPicture {
    static var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? scene?.windows.first
    }

    /// What the person sees now: the top cover, or the app under it. (The window itself gives no picture on iOS 26.)
    static func now() -> UIView? {
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top?.view.snapshotView(afterScreenUpdates: false)
    }

    /// What lies under a full-screen cover.
    static func underCover() -> UIView? { window?.rootViewController?.view.snapshotView(afterScreenUpdates: false) }
}

/// A push, a cover or their end without the system's own slide: the face is the movement.
@MainActor
enum StillChange {
    private static var running = 0

    static func run(_ change: () -> Void) {
        // The transaction alone does not reach a full-screen cover that closes, so UIKit is asked too, for a moment.
        running += 1
        UIView.setAnimationsEnabled(false)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still, change)
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            running -= 1
            if running == 0 { UIView.setAnimationsEnabled(true) }
        }
    }
}

private struct PictureView: UIViewRepresentable {
    let picture: UIView
    func makeUIView(context: Context) -> UIView {
        let holder = UIView()
        holder.isUserInteractionEnabled = false
        return holder
    }
    func updateUIView(_ holder: UIView, context: Context) {
        guard picture.superview !== holder else { return }
        holder.subviews.forEach { $0.removeFromSuperview() }
        picture.frame = holder.bounds
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(picture)
    }
}

/// One opening (or closing) of a page from a face.
@Observable
final class FaceFlight {
    /// 0: the face is where it was tapped. 1: the page is open.
    fileprivate(set) var progress: CGFloat
    /// The picture is up and the travelling face is drawn; the page hides its own.
    fileprivate(set) var flying: Bool
    /// Where the face was tapped, on screen.
    var source: CGRect
    /// Where the face belongs on the page, on screen. The page keeps it up to date, also while it is pulled down.
    var hero: CGRect = .zero {
        didSet { if oldValue == .zero, hero != .zero { heroFound?() } }
    }
    @ObservationIgnored fileprivate(set) var picture: UIView?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var heroFound: (() -> Void)?
    @ObservationIgnored var reduceMotion = false
    /// The status dot: worn at the face's start, and on the page.
    let dotAtStart: Bool
    let dotAtEnd: Bool
    @ObservationIgnored private let ticks = FrameTicks()
    /// What closes the page. true: the face is back in its place, so the page goes without a movement of its own.
    @ObservationIgnored var closed: (_ landed: Bool) -> Void = { _ in }
    /// The screen to draw while closing, taken afresh so the chat has not gone old under the page.
    @ObservationIgnored var under: () -> UIView? = { nil }

    /// `picture` nil: nothing to travel from (a debug picture, a link); the page is simply there.
    init(source: CGRect, picture: UIView?, dotAtStart: Bool, dotAtEnd: Bool) {
        self.dotAtStart = dotAtStart
        self.dotAtEnd = dotAtEnd
        self.source = source
        self.picture = picture
        flying = picture != nil
        progress = picture == nil ? 1 : 0
    }

    /// Starts once the page has laid out its face, so it has somewhere to land.
    func open() {
        guard flying, progress == 0 else { return }
        let go = { [weak self] in
            guard let self else { return }
            self.heroFound = nil
            // The first frame shows the face where it was tapped, however long the page took to build.
            let mine = self.generation
            self.ticks.after(2) { if self.generation == mine { self.move(to: 1) } }
        }
        if hero != .zero { go(); return }
        heroFound = go
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if self.heroFound != nil { go() }
        }
    }

    func close() {
        guard !flying else { return fold() }
        lift()
        guard flying else { return closed(false) }
        // The picture and the face are on screen once before they move.
        generation += 1
        let mine = generation
        ticks.after(2) { [weak self] in if let self, self.generation == mine { self.fold() } }
    }

    /// The page is pulled down by `distance`: it folds that far and follows the finger.
    func pull(_ distance: CGFloat) {
        guard !reduceMotion else { return }
        if !flying {
            guard distance > 4 else { return }
            lift()
            guard flying else { return }
        }
        generation += 1
        progress = 1 - min(0.6, max(0, distance) / 260)
    }

    /// Let go: closed when it was pulled far enough, else open again.
    func release(_ distance: CGFloat) {
        if distance > 70 { close() } else if flying { move(to: 1) }
    }

    private func fold() { move(to: 0) { [weak self] in self?.closed(true) } }

    private func lift() {
        picture = under()
        flying = picture != nil && source.width > 0
    }

    private func move(to target: CGFloat, then: (() -> Void)? = nil) {
        generation += 1
        let mine = generation
        withAnimation(reduceMotion ? Motion.gentle : Motion.bouncy, completionCriteria: target == 1 ? .removed : .logicallyComplete) {
            progress = target
        } completion: { [weak self] in
            guard let self, self.generation == mine else { return }
            if target == 1 {
                self.flying = false
                self.picture = nil
            }
            then?()
        }
    }
}

/// Runs something once a number of frames have been drawn.
private final class FrameTicks: NSObject {
    private var link: CADisplayLink?
    private var left = 0
    private var then: (() -> Void)?

    func after(_ frames: Int, then: @escaping () -> Void) {
        link?.invalidate()
        left = frames
        self.then = then
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        left -= 1
        guard left <= 0 else { return }
        link?.invalidate()
        link = nil
        let then = then
        self.then = nil
        then?()
    }
}

/// The screen the page was opened from, with the hole the page shows through, the glass at its edge and the face.
struct FaceFlightLayer: View {
    let flight: FaceFlight
    let bot: Bot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            if flight.flying {
                let bounds = geometry.frame(in: .global)
                let p = flight.progress
                let start = flight.source.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                if reduceMotion {
                    screen(p).opacity(1 - p)
                } else {
                    let end = CGRect(origin: .zero, size: bounds.size)
                    let hole = FaceHole.rect(start, end, p)
                    ZStack(alignment: .topLeading) {
                        screen(p)
                            .mask { FaceHole(progress: p, start: start).fill(style: FillStyle(eoFill: true)) }
                        // The page's glass: whole at the face, clear once the page is open.
                        Color.clear
                            .frame(width: hole.width, height: hole.height)
                            .kGlass(RoundedRectangle(cornerRadius: FaceHole.corner(start, p), style: .continuous), tint: Palette.glassTintStrong)
                            .opacity(1 - p)
                            .offset(x: hole.minX, y: hole.minY)
                        face(start, hero: flight.hero.offsetBy(dx: -bounds.minX, dy: -bounds.minY), p)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func screen(_ p: CGFloat) -> some View {
        ZStack {
            if let picture = flight.picture { PictureView(picture: picture) }
            Color.black.opacity(0.45 * p)
        }
    }

    /// Drawn at its size on the page and scaled, so it stays sharp where it lands.
    @ViewBuilder
    private func face(_ start: CGRect, hero: CGRect, _ p: CGFloat) -> some View {
        if hero.width > 0 {
            BadgedFace(bot: bot, size: hero.width)
                .overlay {
                    StatusDot(status: bot.status, size: hero.width * 0.163)
                        .offset(x: hero.width * 0.327, y: hero.width * 0.346)
                        .opacity(Double((flight.dotAtStart ? 1 - p : 0) + (flight.dotAtEnd ? p : 0)))
                }
                .scaleEffect(start.width / hero.width + (1 - start.width / hero.width) * p)
                .position(x: start.midX + (hero.midX - start.midX) * p, y: start.midY + (hero.midY - start.midY) * p)
        }
    }
}

/// Everything but one rounded rectangle, which grows from the face to the whole screen.
nonisolated struct FaceHole: Shape {
    var progress: CGFloat
    var start: CGRect

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    static func rect(_ start: CGRect, _ end: CGRect, _ p: CGFloat) -> CGRect {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        return CGRect(x: mix(start.minX, end.minX), y: mix(start.minY, end.minY),
                      width: max(1, mix(start.width, end.width)), height: max(1, mix(start.height, end.height)))
    }

    static func corner(_ start: CGRect, _ p: CGFloat) -> CGFloat {
        let from = min(start.width, start.height) / 2
        return max(0, from + (44 - from) * p)
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -40, dy: -40))
        path.addRoundedRect(in: Self.rect(start, rect, progress), cornerSize: CGSize(width: Self.corner(start, progress), height: Self.corner(start, progress)),
                            style: .continuous)
        return path
    }
}

// MARK: - From Home and All bots into the chat

/// Remembers the face just tapped, until the chat it opens takes it.
@MainActor
final class FaceDeparture {
    static let shared = FaceDeparture()
    private var frames: [String: CGRect] = [:]
    private var waiting: (botID: String, source: CGRect, picture: UIView, home: Bool, at: Date)?

    func note(_ place: String, _ botID: String, _ frame: CGRect) { frames[place + botID] = frame }

    /// The face of `botID` was tapped: the chat opens from it. Home's face takes it back when the chat closes.
    func leave(_ place: String, _ botID: String, home: Bool, then push: () -> Void) {
        guard let source = frames[place + botID], source.width > 0, let picture = ScreenPicture.now() else { return push() }
        waiting = (botID, source, picture, home, Date())
        StillChange.run(push)
    }

    /// The flight for a chat that has just come up, once.
    func take(_ botID: String) -> (flight: FaceFlight, home: Bool)? {
        guard let waiting, waiting.botID == botID, Date().timeIntervalSince(waiting.at) < 2 else { return nil }
        self.waiting = nil
        return (FaceFlight(source: waiting.source, picture: waiting.picture, dotAtStart: true, dotAtEnd: false), waiting.home)
    }
}

extension View {
    /// Marks a bot's face as a place its chat can open from. `place` keeps two faces of one bot apart.
    func faceDeparts(_ place: String, _ botID: String) -> some View {
        onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { FaceDeparture.shared.note(place, botID, $0) }
    }
}
