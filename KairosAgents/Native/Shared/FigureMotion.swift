import SwiftUI
import UIKit

// How the figure (Kip or a bot) moves on the Lock Screen and in the Dynamic Island.
//
// iOS draws a Live Activity only when an update reaches it, and moves from the old picture to the new one for two
// seconds at most; no loop runs there. So every update that says something new carries one short movement, and between
// updates the eyes look around once a second, moved on by the system's own timer text (Tools/build_fonts.py, `eyes`).
//
// What iOS plays there was tried in the simulator (iOS 26, December 2026). It plays a change of offset, scale and
// rotation with any SwiftUI animation, springs with a starting speed and repeats too, and the built-in transitions. It
// skips to the end of a transition made of one's own modifier, keyframes, phases, symbol effects and one's own shapes.
// A hop must end where it began, so nothing would change and nothing would move. Therefore the figure rests in one of
// two places a third of a point apart (`FigureKick`): each piece of news takes it to the other one, with a kick.
//
// Three parts, so that a new drawing changes only the last one:
//   FigureMove      the poses: how far and how fast (the once-a-second ones are in the font)
//   LiveFigure      plays a move when an update arrives
//   FigureDrawing   the picture itself: the one place that knows the figure is a `Mascot`

// MARK: - The moves

/// One movement for each thing an update can say. Lengths are shares of the figure's size, so a move fits every size.
nonisolated struct FigureMove: Equatable, Sendable {
    /// How far it goes at most: up, sideways, tilted about its feet (degrees), and taller (narrower by the same).
    var rise = 0.0
    var across = 0.0
    var tilt = 0.0
    var stretch = 0.0
    /// The eyes: how far they close (1 is shut), and how far they look to the side and up.
    var blink = 0.0
    var glance = 0.0
    var up = 0.0
    var hop = FigureSpring(response: 0.5, damping: 0.4)
    var sway = FigureSpring(response: 0.5, damping: 0.3)
    var eyes = FigureSpring(response: 0.7, damping: 0.4)
    /// The gold point goes once around the body.
    var turns = false

    /// A new step, or a call's own changes: a small lift and a look to both sides, and the point goes around.
    static let step = FigureMove(rise: 0.07, stretch: 0.04, blink: 0.95, glance: 0.06, hop: FigureSpring(response: 0.5, damping: 0.45), turns: true)
    /// The person left the app with work running: here it is now.
    static let hello = FigureMove(rise: 0.13, tilt: 11, stretch: 0.06, blink: 0.95, glance: 0.05, sway: FigureSpring(response: 0.55, damping: 0.2), turns: true)
    /// It needs the person: hops, and goes on hopping lower.
    static let needsYou = FigureMove(rise: 0.2, stretch: 0.1, blink: 0.95, up: 0.03, hop: FigureSpring(response: 0.62, damping: 0.2))
    /// Done: one hop and a nod from side to side.
    static let done = FigureMove(rise: 0.18, tilt: 13, stretch: 0.09, blink: 0.95, hop: FigureSpring(response: 0.55, damping: 0.35), sway: FigureSpring(response: 0.6, damping: 0.22))
    /// Could not finish: shakes its head.
    static let failed = FigureMove(rise: 0.03, across: 0.1, tilt: 4, sway: FigureSpring(response: 0.36, damping: 0.14))
    /// Stopped: settles.
    static let stopped = FigureMove(rise: 0.04, stretch: -0.05, blink: 0.95, hop: FigureSpring(response: 0.6, damping: 0.5))

    static let all: [(String, FigureMove)] = [
        ("step", step), ("hello", hello), ("needs you", needsYou), ("done", done), ("failed", failed), ("stopped", stopped),
    ]

    /// Until it stands still. iOS cuts a movement off after two seconds.
    var lasts: Double { max(hop.settles, sway.settles, eyes.settles, turns ? Self.turn : 0) }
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

    /// The way from one resting place to the other, `apart` from it, by way of `peak`. SwiftUI counts the starting
    /// speed in whole ways a second, and the way back to the first place is a negative one.
    func kick(to peak: Double, apart: Double, on: Bool) -> Animation {
        let speed = peak / (reach * apart) * (on ? 1 : -1)
        return .interpolatingSpring(mass: 1, stiffness: pace * pace, damping: 2 * damping * pace, initialVelocity: speed)
    }
}

/// What the figure is to do with this update.
nonisolated struct FigureNews: Equatable, Sendable {
    /// Turns over with each new step the phone sends, and the move that goes with it. No desktop push carries steps.
    var step = false
    var stepMove: FigureMove?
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
            // Back to work: on the phone's own update the step moves it, on a push the end of the wait does.
            if beat != nil { news.stepMove = hello == true ? .hello : .step } else { news.waitingMove = .step }
        case .waiting: news.waitingMove = .needsYou
        case .done: news.endedMove = .done
        case .failed: news.endedMove = .failed
        case .stopped: news.endedMove = .stopped
        }
        return news
    }

    /// Whether this says something new after `old`. Progress, helpers and details do not count: a figure that hops at
    /// every percent would never be still.
    nonisolated func isNews(after old: Self) -> Bool {
        phase != old.phase || step != old.step || stage != old.stage || muted != old.muted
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
        ZStack {
            drawing.body(size, around: news.step && !still)
                .animation(still || news.stepMove?.turns != true ? nil : .easeInOut(duration: FigureMove.turn), value: news.step)
            drawing.eyes(size, since: still ? nil : since)
                .modifier(EyesKick(on: news.step, move: still ? nil : news.stepMove, size: size))
                .modifier(EyesKick(on: news.waiting, move: still ? nil : news.waitingMove, size: size))
                .modifier(EyesKick(on: news.ended, move: still ? nil : news.endedMove, size: size))
        }
        // With Reduce Motion another expression is faded in; otherwise the gold point glides to its new place.
        .id(reduceMotion ? drawing.pose : nil)
        .transition(.opacity)
        .modifier(FigureKick(on: news.step, move: still ? nil : news.stepMove, size: size))
        .modifier(FigureKick(on: news.waiting, move: still ? nil : news.waitingMove, size: size))
        .modifier(FigureKick(on: news.ended, move: still ? nil : news.endedMove, size: size))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Low Power Mode keeps the eyes still too, from the next update on.
    private var since: Date? { looksAround && !ProcessInfo.processInfo.isLowPowerModeEnabled ? news.since : nil }
}

/// Takes the figure to its other resting place when `on` turns over, by way of the move. Without a move it is just there.
private struct FigureKick: ViewModifier {
    let on: Bool
    let move: FigureMove?
    let size: CGFloat
    /// How far apart the two places are: points, degrees and shares of the height. Too little to be seen.
    private let points = 0.3, degrees = 0.3, taller = 0.004

    func body(content: Content) -> some View {
        let there = on ? 1.0 : 0
        // A small figure moves a little further for its size, or nothing of it is seen.
        let reach = size * (size < 30 ? 1.3 : 1)
        content
            .rotationEffect(.degrees(there * degrees), anchor: FigureDrawing.feet)
            .animation(move.map { $0.sway.kick(to: $0.tilt, apart: degrees, on: on) }, value: on)
            .offset(x: there * points)
            .animation(move.map { $0.sway.kick(to: $0.across * reach, apart: points, on: on) }, value: on)
            .scaleEffect(x: 1 - there * taller, y: 1 + there * taller, anchor: FigureDrawing.feet)
            .animation(move.map { $0.hop.kick(to: $0.stretch, apart: taller, on: on) }, value: on)
            .offset(y: -there * points)
            .animation(move.map { $0.hop.kick(to: $0.rise * reach, apart: points, on: on) }, value: on)
    }
}

/// The same for the eyes alone.
private struct EyesKick: ViewModifier {
    let on: Bool
    let move: FigureMove?
    let size: CGFloat
    private let points = 0.2, open = 0.01
    private let lids = FigureSpring(response: 0.34, damping: 0.62)

    func body(content: Content) -> some View {
        let there = on ? 1.0 : 0
        content
            .scaleEffect(x: 1, y: 1 - there * open, anchor: FigureDrawing.eyeLine)
            .animation(move.map { lids.kick(to: $0.blink, apart: open, on: on) }, value: on)
            .offset(x: there * points)
            .animation(move.map { $0.eyes.kick(to: $0.glance * size, apart: points, on: on) }, value: on)
            .offset(y: -there * points)
            .animation(move.map { $0.eyes.kick(to: $0.up * size, apart: points, on: on) }, value: on)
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

    /// Where it stands and where its eyes are, in the picture (`Mascot` puts its 140 by 140 drawing at size / 108).
    static let feet = UnitPoint(x: 0.5, y: 0.5 + 42.0 / 108)
    static let eyeLine = UnitPoint(x: 0.5 - 3.0 / 108, y: 0.5 - 5.0 / 108)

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
