import SwiftUI
import UIKit

// How the figure (Kip or a bot) moves on the Lock Screen and in the Dynamic Island.
//
// iOS draws a Live Activity only when an update reaches it, and moves from the old picture to the new one for two
// seconds at most; no loop runs there. So every update that says something new carries one short movement, and between
// updates, while work runs, the gold point goes around the head in ten seconds, a step every second, the eyes follow it and
// the head goes down and up, moved on by the system's own timer text (Tools/build_fonts.py, `figures`).
// `LiveFigure.everySecond` switches that off.
//
// What iOS plays there was tried in the simulator (iOS 26, December 2026): a change of offset, scale or rotation, with
// any SwiftUI animation, and the built-in transitions. It skips to the end of a transition made of one's own modifier, of
// keyframes, phases, symbol effects and one's own shapes. One view has one animation, the innermost, for everything about
// it that changes: also for its picture, and for its place when the card around it grows. So a spring that overshoots
// makes the face flicker and throws it off the card.
// A hop must end where it began, so nothing would change and nothing would move. A full turn does both: the figure goes
// around a circle and is back (`FigureLoop`), on a plain curve that never overshoots.
//
// Three parts, so that a new drawing changes only the last one:
//   FigureMove      the poses: how far and how fast (the once-a-second ones are in the font)
//   LiveFigure      plays a move when an update arrives
//   FigureDrawing   the picture itself: the one place that knows the figure is a `Mascot`

// MARK: - The moves

/// One movement for each thing an update can say. Lengths are shares of the figure's size, so a move fits every size.
nonisolated struct FigureMove: Equatable, Sendable {
    /// How far up it goes (down when negative), and how far to each side.
    var rise = 0.0
    var across = 0.0
    /// So many times, in so many seconds.
    var times = 1
    var lasts = 0.8

    /// A new step, or a call's own changes: a small hop, and the gold point goes once around the body.
    static let step = FigureMove(rise: 0.09)
    /// It needs the person: two hops, as high as the island lets a head go before it cuts it off. The same when the answer came and it goes back to work.
    static let needsYou = FigureMove(rise: 0.13, times: 2, lasts: 1.6)
    /// Done: hops in a loop to both sides.
    static let done = FigureMove(rise: 0.13, across: 0.1, times: 2, lasts: 1.7)
    /// Could not finish: shakes its head.
    static let failed = FigureMove(across: 0.09, times: 3, lasts: 1.7)
    /// Stopped: sinks once and comes back slowly.
    static let stopped = FigureMove(rise: -0.1, lasts: 1.2)

    static let all: [(String, FigureMove)] = [
        ("step", step), ("needs you", needsYou), ("done", done), ("failed", failed), ("stopped", stopped),
    ]

    /// Where it is after a share of one turn, as `FigureLoop` puts it together.
    func place(at share: Double) -> (across: Double, up: Double) {
        let angle = share * 2 * .pi
        return (across * sin(angle), rise / 2 * (1 - cos(angle)))
    }
}

/// What the figure is to do with this update. Each kind of news turns something over; the move beside it is played then.
/// iOS slides the size of a move from the old picture's to the new one's while it plays, so each is there beforehand.
nonisolated struct FigureNews: Equatable, Sendable {
    /// Every other step the phone sent. No desktop push carries steps.
    var step = false
    /// A change of phase, which every push carries.
    var waiting = false
    var wait = FigureMove.needsYou
    var ended = false
    var end = FigureMove.done
    var lasts = FigureMove.step.lasts
    /// Set while work runs: it moves once a second on this timer. nil: it stands still.
    var since: Date?

    /// What sets the move off. iOS keeps an animation's own time only for a plain number or a yes or no: with this whole
    /// value it falls back to half a second.
    var key: Int { (step ? 1 : 0) + (waiting ? 2 : 0) + (ended ? 4 : 0) }
}

extension KairosActivityAttributes.ContentState {
    nonisolated func news(for kind: ActivityKind) -> FigureNews {
        var news = FigureNews(step: (beat ?? 0) % 2 == 1, waiting: phase == .waiting, ended: phase.ended)
        switch phase {
        case .running:
            // In a call it listens and speaks, it is not at work.
            news.since = stale == true || kind == .call ? nil : startedAt
            // Without a step of the phone's own this can only be the way back from a wait.
            if beat == nil { news.lasts = news.wait.lasts }
        case .waiting: news.lasts = news.wait.lasts
        case .done: news.end = .done
        case .failed: news.end = .failed
        case .stopped: news.end = .stopped
        }
        if phase.ended {
            news.lasts = news.end.lasts
            // The end's own move is enough when it comes out of a wait.
            news.wait = FigureMove(times: FigureMove.needsYou.times)
        }
        return news
    }

    /// Whether this is a new step after `old`. A change of phase moves the figure by itself. Progress, helpers and details
    /// do not count: a figure that hops at every percent would never be still.
    nonisolated func isStep(after old: Self) -> Bool {
        phase == old.phase && (step != old.step || stage != old.stage || muted != old.muted)
    }
}

// MARK: - The figure in motion

/// What moves once a second while work runs.
nonisolated enum FigureBeat: String, Sendable { case none, body }

struct LiveFigure: View {
    let drawing: FigureDrawing
    let news: FigureNews
    var size: CGFloat
    /// The one switch: `.none`, and between updates the figure stands still. David chose the movement knowing that it costs
    /// about a quarter more drawing while nothing arrives; it goes out again if the battery or the warmth say so.
    nonisolated static let everySecond = FigureBeat.body
    var beat = LiveFigure.everySecond
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var alwaysOn

    var body: some View {
        let still = reduceMotion || alwaysOn
        ZStack {
            if let since, beat != .none, !still, drawing.canMove {
                // Not faded into the figure that stands still: for a moment two heads and two points would be seen.
                drawing.moving(size, since: since).transition(.identity)
            } else {
                drawing.body(size, around: news.step && !still).transition(.identity)
                drawing.eyes(size).transition(.identity)
            }
        }
        // Another expression is there quickly, however long the move takes.
        .animation(still ? nil : .easeOut(duration: 0.2), value: drawing.pose.rawValue)
        // One picture from here on, or the eyes stay behind when they change while the body hops.
        .geometryGroup()
        .compositingGroup()
        .modifier(FigureLoop(on: news.step && !still, move: .step, size: size))
        .modifier(FigureLoop(on: news.waiting && !still, move: news.wait, size: size))
        .modifier(FigureLoop(on: news.ended && !still, move: news.end, size: size))
        .animation(still ? nil : .easeInOut(duration: news.lasts), value: news.key)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Low Power Mode keeps it still too, from the next update on: nothing here is asked in between.
    private var since: Date? { ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : news.since }
}

/// Goes around when `on` turns over, and is back at the same place. To turn about a point above and turn back about its
/// own middle takes a figure around a circle upright; a second circle the other way round leaves of the two only the way
/// up, or only the way across, by how large each is.
private struct FigureLoop: ViewModifier {
    let on: Bool
    let move: FigureMove
    let size: CGFloat

    func body(content: Content) -> some View {
        let angle: Double = on ? 360 * Double(move.times) : 0
        // A small figure moves a little further for its size, or nothing of it is seen.
        let more: Double = size < 30 ? 1.3 : 1
        let first: Double = (move.rise / 4 - move.across / 2) * more
        let second: Double = (move.rise / 4 + move.across / 2) * more
        content
            .rotationEffect(.degrees(-angle))
            .rotationEffect(.degrees(angle), anchor: UnitPoint(x: 0.5, y: 0.5 - first))
            .rotationEffect(.degrees(angle))
            .rotationEffect(.degrees(-angle), anchor: UnitPoint(x: 0.5, y: 0.5 - second))
    }
}

// MARK: - The drawing

/// The figure as two pictures of one size that lie on each other: the body without its eyes, and the eyes alone.
/// A bot is told apart by its colour and shape; a bot with a face of its own is one more case here.
struct FigureDrawing {
    var color: UInt32?
    var shape: String
    var pose: MascotPose
    var stage: Color = .black

    /// `around`: the gold point has gone once around, which looks the same.
    func body(_ size: CGFloat, around: Bool) -> some View {
        Mascot(shape: form, colorHex: color, pose: pose, size: size, stage: stage, part: .body, turned: around ? 360 : 0)
    }

    func eyes(_ size: CGFloat) -> some View {
        Mascot(shape: form, colorHex: color, pose: pose, size: size, stage: stage, part: .eyes)
    }

    /// All of it at work, a step further every second from `since` on.
    func moving(_ size: CGFloat, since: Date) -> some View {
        Mascot(shape: form, colorHex: color, pose: pose, size: size, stage: stage, part: .body, movesSince: since)
    }

    /// Without the fonts digits would be drawn over the face, so it then stands still.
    private static let kipMoves = UIFont(name: MascotLooks.face(nil), size: 12) != nil
    private static let movable = Set(MascotShape.allCases.filter { shape in
        [MascotLooks.face(shape), MascotLooks.body(shape)].allSatisfy { UIFont(name: $0, size: 12) != nil }
    })
    var canMove: Bool { color == nil ? Self.kipMoves && form == .round : Self.movable.contains(form) }
    private var form: MascotShape { MascotShape(rawValue: shape) ?? .round }
}
