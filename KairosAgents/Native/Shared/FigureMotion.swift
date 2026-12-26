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
//   - One view has one animation, the innermost, for all its changes, the change of its picture too. `geometryGroup`
//     parts what is inside from what is outside.
//   - A spring never goes behind the place it started from: that half of its swing is cut off.
// A hop must end where it began, so nothing would change and nothing would move. Therefore the figure rests at one of a
// few heights a tenth of a point apart (`FigureNews.place`), another one after each news, and gets there with a kick.
//
// Three parts, so that a new drawing changes only the last one:
//   FigureMove      the poses: how far and how fast (the once-a-second ones are in the font)
//   LiveFigure      plays a move when an update arrives
//   FigureDrawing   the picture itself: the one place that knows the figure is a `Mascot`

// MARK: - The moves

/// One movement for each thing an update can say. Lengths are shares of the figure's size, so a move fits every size.
nonisolated struct FigureMove: Equatable, Sendable {
    /// How far it hops, or dips when its new place is the lower one. It is taller by half of that, and comes to rest bouncing.
    var rise = 0.0
    var hop = FigureSpring(response: 0.6, damping: 0.2)
    /// From side to side, at an end only: how far, and how far tilted about its feet (degrees).
    var across = 0.0
    var tilt = 0.0
    var sway = FigureSpring(response: 0.5, damping: 0.2)
    /// The gold point goes once around the body.
    var turns = false

    /// A new step, or a call's own changes: a small hop, the next time a small nod, and the point goes around.
    /// The same move twice as far is the nod with which it goes back to work.
    static let step = FigureMove(rise: 0.09, hop: FigureSpring(response: 0.55, damping: 0.25), turns: true)
    /// It needs the person: hops, and goes on hopping lower.
    static let needsYou = FigureMove(rise: 0.2, hop: FigureSpring(response: 0.62, damping: 0.2))
    /// Done: one hop, swaying from side to side.
    static let done = FigureMove(rise: 0.18, hop: FigureSpring(response: 0.62, damping: 0.25), tilt: 13, sway: FigureSpring(response: 0.6, damping: 0.2))
    /// Could not finish: shakes its head.
    static let failed = FigureMove(rise: 0.03, across: 0.1, tilt: 4, sway: FigureSpring(response: 0.36, damping: 0.13))
    /// Stopped: sinks and settles.
    static let stopped = FigureMove(rise: 0.08, hop: FigureSpring(response: 0.8, damping: 0.4))

    static let all: [(String, FigureMove)] = [
        ("step", step), ("needs you", needsYou), ("done", done), ("failed", failed), ("stopped", stopped),
    ]

    /// Until it stands still. iOS cuts a movement off after two seconds.
    var lasts: Double { max(hop.settles, across == 0 && tilt == 0 ? 0 : sway.settles + sway.half, turns ? Self.turn : 0) }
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
    /// The height it rests at, in tenths of a point. A new one moves the figure there with `move`, which is meant for a
    /// way of `way` tenths; a longer way goes further.
    var place = 0
    var way = 1
    var move = FigureMove.step
    /// Every other step the phone sent: the point goes around.
    var step = false
    var ended = false
    /// Set while work runs: the eyes look around on this timer. nil: they stay.
    var since: Date?

    static let unit = 0.1
}

extension KairosActivityAttributes.ContentState {
    nonisolated func news(for kind: ActivityKind) -> FigureNews {
        let step = (beat ?? 0) % 2
        var news = FigureNews(place: step, step: step == 1, ended: phase.ended)
        func rest(_ way: Int, _ move: FigureMove) { news.place += way; news.way = abs(way); news.move = move }
        switch phase {
        case .running: news.since = stale == true && kind != .call ? nil : startedAt
        case .waiting: rest(2, .needsYou)
        case .done: rest(5, .done)
        case .failed: rest(5, .failed)
        case .stopped: rest(-2, .stopped)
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
        // A small figure moves a little further for its size, or nothing of it is seen.
        let reach: Double = Double(size) * (size < 30 ? 1.3 : 1)
        let move: FigureMove? = still ? nil : news.move
        ZStack {
            drawing.body(size, around: news.step && !still)
                .animation(still ? nil : .easeInOut(duration: FigureMove.turn), value: news.step)
            drawing.eyes(size, since: still ? nil : since)
        }
        // Another expression fades in quickly. Without a time of its own it would come and go with every bounce.
        .animation(still ? nil : .easeOut(duration: 0.15), value: drawing.pose)
        .modifier(FigureSway(on: news.ended, way: 1, move: move, reach: reach))
        .modifier(FigureSway(on: news.ended, way: -1, move: move, reach: reach))
        .modifier(FigureHop(place: news.place, way: news.way, move: move, reach: reach))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Low Power Mode keeps the eyes still too, from the next update on.
    private var since: Date? { looksAround && !ProcessInfo.processInfo.isLowPowerModeEnabled ? news.since : nil }
}

/// Up or down to its new place, by way of the hop.
private struct FigureHop: ViewModifier {
    let place: Int
    let way: Int
    let move: FigureMove?
    let reach: Double

    func body(content: Content) -> some View {
        let height: Double = Double(place) * FigureNews.unit
        let taller: CGFloat = height / reach / 2
        content
            .geometryGroup()
            .scaleEffect(x: 1 - taller, y: 1 + taller, anchor: FigureDrawing.feet)
            .offset(x: 0, y: -height)
            .animation(kick, value: place)
    }

    private var kick: Animation? {
        guard let move else { return nil }
        let apart: Double = Double(way) * FigureNews.unit
        return move.hop.kick(move.rise * reach / apart)
    }
}

/// At an end, to one side and back: a spring swings to one side only, so a second one swings to the other side, half a
/// swing later.
private struct FigureSway: ViewModifier {
    let on: Bool
    let way: Double
    let move: FigureMove?
    let reach: Double
    private let apart = 0.01

    func body(content: Content) -> some View {
        let there: Double = on ? way * apart : 0
        let tilt: Double = there * (move?.tilt ?? 0)
        let across: Double = there * (move?.across ?? 0) * reach
        content
            .geometryGroup()
            .rotationEffect(.degrees(tilt), anchor: FigureDrawing.feet)
            .offset(x: across)
            .animation(swing, value: on)
    }

    private var swing: Animation? {
        guard let sway = move?.sway else { return nil }
        return way > 0 ? sway.kick(1 / apart) : sway.kick(sway.left / apart).delay(sway.half)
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
