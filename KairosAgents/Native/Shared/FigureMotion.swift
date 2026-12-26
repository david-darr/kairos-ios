import SwiftUI
import UIKit

// How the figure (Kip or a bot) moves on the Lock Screen and in the Dynamic Island.
//
// iOS draws a Live Activity only when an update reaches it, and animates from the old picture to the new one for two
// seconds at most; no loop runs there. So every update that says something new carries one short movement, and between
// updates the eyes look around once a second, moved on by the system's own timer text (Tools/build_fonts.py, `eyes`).
//
// Three parts, so that a new drawing changes only the last one:
//   FigurePose, FigureMove   what moves, how far and how fast (the poses: change them here, the once-a-second ones in the font)
//   LiveFigure               plays a move when an update arrives
//   FigureDrawing            the picture itself: the one place that knows the figure is a `Mascot`

// MARK: - The poses and moves

/// How far the figure is from standing still. Shares are of its size, so a pose fits every size.
nonisolated struct FigurePose: Equatable, Sendable {
    /// Up, and sideways.
    var rise = 0.0
    var across = 0.0
    /// Degrees, about its feet.
    var tilt = 0.0
    /// Its height; the width gives the difference back.
    var stretch = 1.0

    static let rest = FigurePose()
    /// Every move starts from this small stretch, so the old picture passes into the new one without a jump.
    static let ready = FigurePose(rise: 0.05, stretch: 1.05)
}

/// Where the eyes are, in shares of the figure's size, and how far open.
nonisolated struct FigureLook: Equatable, Sendable {
    var across = 0.0
    var down = 0.0
    var lids = 1.0

    static let ahead = FigureLook()
    static let shut = FigureLook(lids: 0.08)
}

/// A spring that may first go on the way it was going: a hop rises before it falls. All public SwiftUI.
nonisolated struct FigureSpring: Equatable, Sendable {
    var response: Double
    var damping: Double
    /// In whole ways per second; below zero it first moves on, away from rest.
    var speed = 0.0

    var animation: Animation {
        let pace = 2 * Double.pi / response
        return .interpolatingSpring(mass: 1, stiffness: pace * pace, damping: 2 * damping * pace, initialVelocity: speed)
    }

    /// Seconds until less than two hundredths of the way are left.
    var settles: Double {
        let pace = 2 * Double.pi / response
        return log(50 * max(1, abs(speed) / pace)) / (min(1, damping) * pace)
    }
}

/// One movement for each thing an update can say.
nonisolated enum FigureMove: String, CaseIterable, Sendable {
    /// The person left the app with work running: here it is now.
    case hello
    /// A new step, or a call's own changes: a blink, a small lift and a look to both sides.
    case step
    /// It needs the person: hops.
    case needsYou
    /// Done: one hop and a nod from side to side.
    case done
    /// Could not finish: shakes its head and sinks.
    case failed
    /// Stopped, or not up to date any more: settles.
    case stopped, lost

    /// The old picture's way out, the same for all: eyes shut while it gets ready.
    static let blink = 0.12

    var from: FigurePose {
        switch self {
        case .hello: FigurePose(rise: 0.05, tilt: 2.5, stretch: 1.05)
        case .step: .ready
        case .needsYou: FigurePose(rise: 0.06, stretch: 1.05)
        case .done: FigurePose(rise: 0.05, tilt: 2, stretch: 1.05)
        case .failed: FigurePose(rise: 0.02, across: 0.025, stretch: 1.02)
        case .stopped, .lost: .ready
        }
    }

    var spring: FigureSpring {
        switch self {
        case .hello: FigureSpring(response: 0.55, damping: 0.34, speed: -26)
        case .step: FigureSpring(response: 0.5, damping: 0.5, speed: -12)
        case .needsYou: FigureSpring(response: 0.52, damping: 0.32, speed: -38)
        case .done: FigureSpring(response: 0.5, damping: 0.34, speed: -30)
        case .failed: FigureSpring(response: 0.36, damping: 0.22, speed: -34)
        case .stopped, .lost: FigureSpring(response: 0.7, damping: 0.9)
        }
    }

    var look: FigureLook {
        switch self {
        case .hello: FigureLook(across: 0.03, lids: 0.08)
        case .step: FigureLook(across: -0.05, lids: 0.08)
        case .needsYou: FigureLook(down: -0.03, lids: 0.08)
        case .done, .failed, .stopped, .lost: .shut
        }
    }

    var eyes: FigureSpring {
        switch self {
        case .hello, .step: FigureSpring(response: 0.75, damping: 0.42, speed: -4)
        case .needsYou: FigureSpring(response: 0.5, damping: 0.5)
        case .done, .failed, .stopped, .lost: FigureSpring(response: 0.4, damping: 0.8)
        }
    }

    /// From the update to standing still. iOS cuts a movement off after two seconds.
    var lasts: Double { Self.blink + max(spring.settles, eyes.settles) }
}

/// What one update means to the figure: which move, and a key that changes only when there is something new to say.
nonisolated struct FigureBeat: Equatable, Sendable {
    var move: FigureMove
    var key: String
    /// Set while work runs: the eyes look around on this timer. nil: they stay.
    var since: Date?
}

extension KairosActivityAttributes.ContentState {
    /// Progress, helpers and the timer do not count: a figure that hops at every percent would never be still.
    nonisolated func beat(for kind: ActivityKind) -> FigureBeat {
        let lost = stale == true && !phase.ended && kind != .call
        var move: FigureMove = switch phase {
        case .running: hello == nil ? .step : .hello
        case .waiting: .needsYou
        case .done: .done
        case .failed: .failed
        case .stopped: .stopped
        }
        if lost { move = .lost }
        let key = [phase.rawValue, lost ? "lost" : step, String(stage), muted ? "muted" : "", hello.map(String.init) ?? ""].joined(separator: "|")
        return FigureBeat(move: move, key: key, since: phase == .running && !lost ? startedAt : nil)
    }
}

// MARK: - The figure in motion

struct LiveFigure: View {
    let drawing: FigureDrawing
    let beat: FigureBeat
    var size: CGFloat
    /// Off where the figure is too small for it to be seen (the island's small circle).
    var looksAround = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var alwaysOn

    var body: some View {
        // Two layers, body and eyes, that make the same movement; the eyes add their own to it.
        ZStack {
            drawing.body(size).id(beat.key).transition(stands)
            drawing.eyes(size, since: since).id(beat.key).transition(looks)
        }
        .frame(width: size, height: size)
        .animation(alwaysOn ? nil : (reduceMotion ? .easeInOut(duration: 0.35) : .linear(duration: FigureMove.blink)), value: beat.key)
        .accessibilityHidden(true)
    }

    /// The Always-On display, Reduce Motion and Low Power Mode keep the eyes still.
    private var since: Date? {
        looksAround && !reduceMotion && !alwaysOn && !ProcessInfo.processInfo.isLowPowerModeEnabled ? beat.since : nil
    }

    private var stands: AnyTransition {
        guard !alwaysOn else { return .identity }
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: arrives.combined(with: Self.appears), removal: Self.leaves(size).combined(with: Self.vanishes))
    }

    private var looks: AnyTransition {
        guard !alwaysOn else { return .identity }
        guard !reduceMotion else { return .opacity }
        let opens = AnyTransition.modifier(active: LookModifier(look: beat.move.look, size: size), identity: LookModifier(look: .ahead, size: size))
            .animation(beat.move.eyes.animation.delay(FigureMove.blink))
        let shuts = AnyTransition.modifier(active: LookModifier(look: .shut, size: size), identity: LookModifier(look: .ahead, size: size))
            .animation(.easeIn(duration: FigureMove.blink))
        return .asymmetric(insertion: opens.combined(with: arrives).combined(with: Self.appears),
                           removal: shuts.combined(with: Self.leaves(size)).combined(with: Self.vanishes))
    }

    private var arrives: AnyTransition {
        .modifier(active: PoseModifier(pose: beat.move.from, size: size), identity: PoseModifier(pose: .rest, size: size))
            .animation(beat.move.spring.animation.delay(FigureMove.blink))
    }

    private static func leaves(_ size: CGFloat) -> AnyTransition {
        .modifier(active: PoseModifier(pose: .ready, size: size), identity: PoseModifier(pose: .rest, size: size))
            .animation(.easeOut(duration: FigureMove.blink))
    }

    // The two pictures change places at once, while the eyes are shut.
    private static let appears = AnyTransition.opacity.animation(.linear(duration: 0.02).delay(FigureMove.blink))
    private static let vanishes = AnyTransition.opacity.animation(.linear(duration: 0.02).delay(FigureMove.blink))
}

private struct PoseModifier: ViewModifier {
    let pose: FigurePose
    let size: CGFloat

    func body(content: Content) -> some View {
        // A small figure moves a little further for its size, or nothing of it is seen.
        let reach = size * (size < 30 ? 1.35 : 1)
        content
            .scaleEffect(x: 2 - pose.stretch, y: pose.stretch, anchor: FigureDrawing.feet)
            .rotationEffect(.degrees(pose.tilt), anchor: FigureDrawing.feet)
            .offset(x: pose.across * reach, y: -pose.rise * reach)
    }
}

private struct LookModifier: ViewModifier {
    let look: FigureLook
    let size: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: 1, y: look.lids, anchor: FigureDrawing.eyeLine)
            .offset(x: look.across * size, y: look.down * size)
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

    func body(_ size: CGFloat) -> some View { mascot(.body, size, nil) }

    func eyes(_ size: CGFloat, since: Date?) -> some View { mascot(.eyes, size, Self.canLookAround ? since : nil) }

    private func mascot(_ part: MascotPart, _ size: CGFloat, _ since: Date?) -> some View {
        Mascot(shape: MascotShape(rawValue: shape) ?? .round, colorHex: color, pose: pose, size: size, stage: stage,
               part: part, looksSince: since)
    }

    /// Without the font the digits would be drawn over the face, so the eyes then stay still.
    private static let canLookAround = UIFont(name: MascotLooks.font, size: 12) != nil
}
