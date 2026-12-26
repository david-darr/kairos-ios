import SwiftUI
import UIKit

// How the figure (Kip or a bot) moves on the Lock Screen and in the Dynamic Island.
//
// iOS draws a Live Activity only when an update reaches it, and moves from the old picture to the new one for two
// seconds at most; no loop runs there. So every update that says something new carries one short movement, and between
// updates the eyes look around once a second, moved on by the system's own timer text (Tools/build_fonts.py, `eyes`).
//
// What iOS plays there was tried in the simulator (iOS 26, December 2026):
//   - A change of offset, scale or rotation plays with any SwiftUI animation, also with springs that start with a speed,
//     repeats and delays; so do the built-in transitions. iOS skips to the end of a transition made of one's own
//     modifier, of keyframes, phases, symbol effects and one's own shapes.
//   - One view has one animation, the innermost, for all its changes. `geometryGroup` parts them.
//   - A spring never goes behind the place it started from: that half of its swing is cut off.
// A hop must end where it began, so nothing would change and nothing would move. Therefore each kind of news has a layer
// with two resting places a third of a point apart (`FigureKick`), and going from one to the other takes a kick.
//
// Three parts, so that a new drawing changes only the last one:
//   FigureMove      the poses: how far and how fast (the once-a-second ones are in the font)
//   LiveFigure      plays a move when an update arrives
//   FigureDrawing   the picture itself: the one place that knows the figure is a `Mascot`

// MARK: - The moves

/// One movement for each thing an update can say. Lengths are shares of the figure's size, so a move fits every size.
nonisolated struct FigureMove: Equatable, Sendable {
    /// How far it goes at most: up, and taller (narrower by the same). It comes down and bounces lower.
    var rise = 0.0
    var stretch = 0.0
    var hop = FigureSpring(response: 0.6, damping: 0.2)
    /// From side to side: how far, and how far tilted about its feet (degrees).
    var across = 0.0
    var tilt = 0.0
    var sway = FigureSpring(response: 0.5, damping: 0.2)
    /// The gold point goes once around the body.
    var turns = false

    /// A new step, or a call's own changes: a small hop, and the point goes around.
    static let step = FigureMove(rise: 0.09, stretch: 0.05, hop: FigureSpring(response: 0.5, damping: 0.3), turns: true)
    /// It needs the person: hops, and goes on hopping lower.
    static let needsYou = FigureMove(rise: 0.2, stretch: 0.1, hop: FigureSpring(response: 0.62, damping: 0.2))
    /// The answer came, back to work: a nod, down and up again.
    static let nod = FigureMove(rise: -0.07, stretch: -0.08, hop: FigureSpring(response: 0.6, damping: 0.3))
    /// Done: one hop, swaying from side to side.
    static let done = FigureMove(rise: 0.18, stretch: 0.09, hop: FigureSpring(response: 0.62, damping: 0.25), tilt: 13, sway: FigureSpring(response: 0.6, damping: 0.2))
    /// Could not finish: shakes its head.
    static let failed = FigureMove(rise: 0.03, across: 0.1, tilt: 4, sway: FigureSpring(response: 0.36, damping: 0.13))
    /// Stopped: settles.
    static let stopped = FigureMove(rise: -0.03, stretch: -0.1, hop: FigureSpring(response: 0.8, damping: 0.4))

    static let all: [(String, FigureMove)] = [
        ("step", step), ("needs you", needsYou), ("nod", nod), ("done", done), ("failed", failed), ("stopped", stopped),
    ]

    /// Until it stands still. iOS cuts a movement off after two seconds.
    var lasts: Double {
        max(rise == 0 && stretch == 0 ? 0 : hop.settles, across == 0 && tilt == 0 ? 0 : sway.settles, turns ? Self.turn : 0)
    }
    static let turn = 0.9
}

nonisolated struct FigureSpring: Equatable, Sendable {
    var response: Double
    var damping: Double

    private var pace: Double { 2 * .pi / response }

    /// Seconds until less than a thirtieth of the way is left.
    var settles: Double { log(30) / (damping * pace) }

    /// How far a kick of one unit a second takes it at most.
    var reach: Double {
        let swing = pace * (1 - damping * damping).squareRoot()
        let top = atan2(swing, damping * pace) / swing
        return exp(-damping * pace * top) * sin(swing * top) / swing
    }

    /// Half a swing, and what is left of the way after it.
    var half: Double { .pi / (pace * (1 - damping * damping).squareRoot()) }
    var left: Double { exp(-damping * pace * half) }

    /// The way from one resting place to the other, by way of `peak` times the distance between them.
    func kick(_ peak: Double) -> Animation {
        .interpolatingSpring(mass: 1, stiffness: pace * pace, damping: 2 * damping * pace, initialVelocity: peak / reach)
    }
}

/// What the figure is to do with this update.
nonisolated struct FigureNews: Equatable, Sendable {
    /// Turns over with each new step the phone sends, and the move that goes with it. No desktop push carries steps.
    var step = false
    var stepMove: FigureMove?
    /// A change of phase, which every push carries.
    var waiting = false
    var waitingMove: FigureMove?
    var ended = false
    var endedMove: FigureMove?
    /// Set while work runs: the eyes look around on this timer. nil: they stay.
    var since: Date?
}

extension KairosActivityAttributes.ContentState {
    nonisolated func news(for kind: ActivityKind) -> FigureNews {
        let lost = stale == true && !phase.ended && kind != .call
        var news = FigureNews(step: (beat ?? 0) % 2 == 1, waiting: phase == .waiting, ended: phase.ended)
        switch phase {
        case .running:
            guard !lost else { break }
            news.since = startedAt
            news.stepMove = .step
            news.waitingMove = .nod
        case .waiting: news.waitingMove = .needsYou
        case .done: news.endedMove = .done
        case .failed: news.endedMove = .failed
        case .stopped: news.endedMove = .stopped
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

struct LiveFigure: View {
    let drawing: FigureDrawing
    let news: FigureNews
    var size: CGFloat
    /// Off where the figure is too small for it to be seen (the island's small circle).
    var looksAround = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var alwaysOn

    var body: some View {
        let still = reduceMotion || alwaysOn
        let step = still ? nil : news.stepMove, waiting = still ? nil : news.waitingMove, ended = still ? nil : news.endedMove
        ZStack {
            drawing.body(size, around: news.step && !still)
                .animation(step?.turns == true ? .easeInOut(duration: FigureMove.turn) : nil, value: news.step)
            drawing.eyes(size, since: still ? nil : since)
        }
        // With Reduce Motion another expression is faded in; otherwise the gold point glides to its new place.
        .id(reduceMotion ? drawing.pose : nil)
        .transition(.opacity)
        // A step turns over and back, and hops both times: one layer for each way.
        .modifier(FigureKick(on: news.step, move: news.step ? step : nil, size: size))
        .modifier(FigureKick(on: !news.step, move: news.step ? nil : step, size: size))
        .modifier(FigureKick(on: news.waiting, move: waiting, size: size))
        .modifier(FigureSway(on: news.ended, move: ended, size: size))
        .modifier(FigureKick(on: news.ended, move: ended, size: size))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Low Power Mode keeps the eyes still too, from the next update on.
    private var since: Date? { looksAround && !ProcessInfo.processInfo.isLowPowerModeEnabled ? news.since : nil }
}

/// A small figure moves a little further for its size, or nothing of it is seen.
private nonisolated func reach(_ size: CGFloat) -> Double { size * (size < 30 ? 1.3 : 1) }

/// Up and down. Takes the figure to its other resting place when `on` turns over; without a move it is just there.
/// On the way back everything is the other way round: `nod` goes down, and is squashed as much as `needsYou` was taller.
private struct FigureKick: ViewModifier {
    let on: Bool
    let move: FigureMove?
    let size: CGFloat
    /// How far apart the two places are, in points: too little to be seen.
    private let apart = 0.3

    func body(content: Content) -> some View {
        let there = on ? 1.0 : 0
        // The height goes with the rise in the same spring, in the share this news has of the two.
        let taller = move.map { $0.rise == 0 ? 0 : $0.stretch / ($0.rise * reach(size)) } ?? 0
        let way = (move?.rise ?? 0) < 0 && on ? -1.0 : 1
        content
            .geometryGroup()
            .scaleEffect(x: 1 - way * there * apart * taller, y: 1 + way * there * apart * taller, anchor: FigureDrawing.feet)
            .offset(y: -way * there * apart)
            .animation(move.map { $0.hop.kick(abs($0.rise) * reach(size) / apart) }, value: on)
    }
}

/// From side to side: a spring that swings to one side only, and half a swing later the same to the other side.
private struct FigureSway: ViewModifier {
    let on: Bool
    let move: FigureMove?
    let size: CGFloat
    private let apart = 0.01

    func body(content: Content) -> some View {
        content.modifier(side(1)).modifier(side(-1))
    }

    private func side(_ way: Double) -> Side {
        let there = on ? way * apart : 0
        let spring = move.flatMap { $0.across == 0 && $0.tilt == 0 ? nil : $0.sway }
        return Side(on: on, tilt: there * (move?.tilt ?? 0), across: there * (move?.across ?? 0) * reach(size),
                    animation: spring.map { way > 0 ? $0.kick(1 / apart) : $0.kick($0.left / apart).delay($0.half) })
    }

    struct Side: ViewModifier {
        let on: Bool
        let tilt: Double
        let across: Double
        let animation: Animation?

        func body(content: Content) -> some View {
            content
                .geometryGroup()
                .rotationEffect(.degrees(tilt), anchor: FigureDrawing.feet)
                .offset(x: across)
                .animation(animation, value: on)
        }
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

    /// Where it stands in the picture (`Mascot` puts its 140 by 140 drawing at size / 108).
    static let feet = UnitPoint(x: 0.5, y: 0.5 + 42.0 / 108)

    /// `around`: the gold point has gone once around, which looks the same.
    func body(_ size: CGFloat, around: Bool) -> some View {
        Mascot(shape: MascotShape(rawValue: shape) ?? .round, colorHex: color, pose: pose, size: size, stage: stage,
               part: .body, turned: around ? 360 : 0)
    }

    func eyes(_ size: CGFloat, since: Date?) -> some View {
        Mascot(shape: MascotShape(rawValue: shape) ?? .round, colorHex: color, pose: pose, size: size, stage: stage,
               part: .eyes, looksSince: Self.canLookAround ? since : nil)
    }

    /// Without the font the digits would be drawn over the face, so the eyes then stay still.
    private static let canLookAround = UIFont(name: MascotLooks.font, size: 12) != nil
}
