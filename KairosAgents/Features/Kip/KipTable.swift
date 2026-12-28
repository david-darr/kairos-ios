import SwiftUI

// Kip in his globe over the round table (Designs/Kip - Round Table). The numbers are the desktop scene's own (its globe of 3632
// dots, the engraved rim, the crest, seven seats), seen by the same camera and worked out here by hand, so no 3D engine runs.
//
// At rest it is one still picture: nothing is drawn again until something changes. The globe moves only while Kip works,
// speaks or listens; never with Reduce Motion, and never behind another screen.

/// What the scene shows.
nonisolated enum KipMood: Equatable, Sendable { case rest, listening, you, speaking, working, muted }

/// The desktop scene's camera: over the table, looking slightly down. No perspective.
nonisolated enum KipScene {
    static let seats = 7
    /// Height over width of the picture.
    static let ratio: CGFloat = 0.871
    /// Half the height the camera sees.
    static let half = 2.68
    static let globeCenter = (x: 0.0, y: 0.77, z: 0.0)
    static let globeRadius = 1.6

    struct Spot { var x: Double, y: Double, depth: Double }

    static func see(_ x: Double, _ y: Double, _ z: Double) -> Spot {
        Spot(x: x, y: (y - 0.03) * 0.9486 - z * 0.3165, depth: (y - 0.03) * 0.3165 + z * 0.9486)
    }

    static func point(_ spot: Spot, in size: CGSize) -> CGPoint {
        let scale = Double(size.height) / 2 / half
        return CGPoint(x: Double(size.width) / 2 + spot.x * scale, y: Double(size.height) / 2 - spot.y * scale)
    }

    /// A place on the table: how far out, at which angle, how high, with the table turned.
    static func table(_ radius: Double, _ angle: Double, _ height: Double, turn: Double, in size: CGSize) -> CGPoint {
        let at = angle - turn
        return point(see(radius * cos(at), -1.61 + height, radius * sin(at)), in: size)
    }

    static func seatAngle(_ index: Int) -> Double { Double(index) * .pi * 2 / Double(seats) + 0.22 }

    static func seat(_ index: Int, turn: Double, in size: CGSize) -> CGPoint { table(2.39, seatAngle(index), 0.102, turn: turn, in: size) }

    /// The seats at the back come out higher and are drawn paler.
    static func isBack(_ index: Int, turn: Double) -> Bool { sin(seatAngle(index) - turn) < 0 }

    /// The turn that brings a seat to the right front, the short way round from where the table stands.
    static func turn(to index: Int, from now: Double) -> Double {
        let raw = seatAngle(index) - 0.24 - now
        return now + atan2(sin(raw), cos(raw))
    }

    struct Dot { var x: Double, y: Double, z: Double, seed: Double }

    /// The globe's dots, evenly spread over the ball (golden angle), as on the desktop.
    static let dots: [Dot] = {
        let count = 3632
        return (0..<count).map { i in
            let y = 1 - 2 * (Double(i) + 0.5) / Double(count), r = (1 - y * y).squareRoot(), a = Double(i) * 2.3999632297
            let seed = Double(UInt32(truncatingIfNeeded: i &* 1_664_525 &+ 1_013_904_223)) / 4_294_967_296
            return Dot(x: globeRadius * r * cos(a), y: globeRadius * y, z: globeRadius * r * sin(a), seed: seed)
        }
    }()

    static func smooth(_ from: Double, _ to: Double, _ value: Double) -> Double {
        let t = min(1, max(0, (value - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    static let steps = 9

    /// The globe's dots of one side as paths, one for each step of brightness: nine fills for a frame instead of thousands.
    static func globe(front: Bool, mood: KipMood, level: Double, time: Double, size: CGSize, square: Bool = false) -> [Path] {
        var paths = Array(repeating: Path(), count: steps)
        let heat = mood == .speaking ? level : 0, pull = mood == .you ? level : 0, working = mood == .working
        let scale = Double(size.height) / 2 / half, dot = max(0.62, min(1.6, Double(size.height) / 480))
        let dim = mood == .muted ? 0.49 : 1
        for one in dots {
            var (x, y, z) = (one.x, one.y, one.z)
            if heat > 0 || pull > 0 {
                let wave = 0.63 * sin(y * 4.7 - time * 5) + 0.37 * sin(y * 8.2 - time * 3.8)
                let swell = 1 + heat * 0.050 * wave - pull * 0.027 * (0.5 + 0.5 * sin(y * 5 + time * 4.1))
                x *= swell; y *= swell; z *= swell
            }
            let a = working ? time * 0.19 + 0.13 * y : time * 0.105
            (x, z) = (cos(a) * x + sin(a) * z, -sin(a) * x + cos(a) * z)
            let depth = y * 0.3165 + z * 0.9486
            guard (depth > 0) == front else { continue }
            let up = y * 0.9486 - z * 0.3165
            let rim = 1 - smooth(0.04, 1, abs(depth))
            var bright = 0.80 + 0.18 * rim + 0.10 * max(0, depth) / 1.65
            if front {
                // Kip's face shows through the globe's front.
                let away = (pow((x - 0.28) * 1.29, 2) + pow(up * 1.18, 2)).squareRoot()
                bright *= 1 - (1 - smooth(0.38, 0.94, away)) * 0.96
            } else {
                bright *= 0.73
            }
            bright *= (0.78 + 0.22 * one.seed) * dim
            guard bright > 0.06 else { continue }
            let wide = (1.2 + 1.12 * rim + 0.64 * one.seed + (front ? 0.26 : 0)) * dot
            let place = CGPoint(x: Double(size.width) / 2 + x * scale, y: Double(size.height) / 2 - ((globeCenter.y - 0.03) * 0.9486 + up) * scale)
            let step = min(steps - 1, Int(bright * Double(steps)))
            let box = CGRect(x: place.x - wide / 2, y: place.y - wide / 2, width: wide, height: wide)
            if square { paths[step].addRect(box.insetBy(dx: wide * 0.057, dy: wide * 0.057)) } else { paths[step].addEllipse(in: box) }
        }
        return paths
    }
}

/// One side of the globe. `clock` runs only while it moves.
private struct KipGlobe: View {
    let front: Bool
    let mood: KipMood
    let level: Double
    let moving: Bool
    let clock: KipClock

    /// Trials of what the movement costs (testCostTable...).
    private static var rate: Double {
        #if DEBUG
        let said = UserDefaults.standard.double(forKey: "kKipRate")
        if said > 0 { return said }
        #endif
        return 24
    }
    private static var square: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "kKipSquare")
        #else
        return false
        #endif
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / Self.rate, paused: !moving)) { context in
            let time = clock.time(context.date, moving: moving)
            Canvas { canvas, size in
                if !front {
                    // The glow behind the ball.
                    let middle = KipScene.point(KipScene.see(0, KipScene.globeCenter.y, 0), in: size), r = size.height * 0.39
                    let strength = (mood == .muted ? 0.4 : 1) * (mood == .speaking ? 1 + level * 0.33 : 1)
                    canvas.fill(Path(ellipseIn: CGRect(x: middle.x - r, y: middle.y - r, width: r * 2, height: r * 2)),
                                with: .radialGradient(Gradient(stops: [.init(color: Palette.ink.opacity(0.035 * strength), location: 0),
                                                                       .init(color: Palette.ink.opacity(0.012 * strength), location: 0.55),
                                                                       .init(color: Palette.ink.opacity(0.045 * strength), location: 0.77),
                                                                       .init(color: .clear, location: 1)]),
                                                      center: middle, startRadius: 0, endRadius: r))
                }
                for (step, path) in KipScene.globe(front: front, mood: mood, level: level, time: time, size: size, square: Self.square).enumerated() where !path.isEmpty {
                    canvas.fill(path, with: .color(Palette.ink.opacity((Double(step) + 0.5) / Double(KipScene.steps) * 0.86)))
                }
            }
        }
    }
}

/// How long the globe has moved. It stands while nothing moves, so the picture does not jump when it goes on.
final class KipClock {
    private var last: Date?
    private var passed = 2.35

    func time(_ now: Date, moving: Bool) -> Double {
        if moving, let last { passed += min(0.1, max(0, now.timeIntervalSince(last))) }
        last = moving ? now : nil
        return passed
    }
}

/// The table: rim, rings, crest and dots. Drawn again only when it turns, when a seat lights or when the size changes.
private struct KipTableTop: View, Animatable {
    var turn: Double
    let lit: Int?
    let mood: KipMood
    let amber: Bool

    var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    var body: some View {
        Canvas { canvas, size in
            let muted = mood == .muted ? 0.5 : 1.0
            func at(_ r: Double, _ a: Double, _ h: Double) -> CGPoint { KipScene.table(r, a, h, turn: turn, in: size) }
            func ring(_ r: Double, _ h: Double) -> Path {
                let middle = KipScene.point(KipScene.see(0, -1.61 + h, 0), in: size), scale = Double(size.height) / 2 / KipScene.half
                return Path(ellipseIn: CGRect(x: middle.x - r * scale, y: middle.y - r * scale * 0.3165, width: r * scale * 2, height: r * scale * 0.633))
            }
            let ink = Palette.ink
            canvas.fill(ring(2.4, 0.086), with: .radialGradient(Gradient(colors: [ink.opacity(0.13 * muted), ink.opacity(0.02 * muted), ink.opacity(0.05 * muted)]),
                                                               center: at(0, 0, 0.086), startRadius: 0, endRadius: size.height * 0.45))
            var rim = Path()
            for (r, h) in [(2.56, 0.0), (2.52, 0.043), (2.47, 0.080), (2.45, 0.094), (2.32, 0.094), (2.53, -0.065), (2.55, -0.08)] { rim.addPath(ring(r, h)) }
            canvas.stroke(rim, with: .color(ink.opacity(0.62 * muted)), lineWidth: 0.7)
            var cuts = Path()
            for i in stride(from: 0, to: 392, by: 2) {
                let a = Double(i) * .pi * 2 / 392
                cuts.move(to: at(2.32, a, 0.098)); cuts.addLine(to: at(i % 7 == 0 ? 2.453 : 2.425, a + 0.022, 0.098))
                cuts.move(to: at(2.555, a, -0.065)); cuts.addLine(to: at(2.56, a, 0.018))
            }
            canvas.stroke(cuts, with: .color(ink.opacity(0.32 * muted)), lineWidth: 0.6)
            var stones = Path()
            for i in 0..<28 {
                let a = Double(i) * .pi * 2 / 28
                stones.move(to: at(2.327, a, 0.1)); stones.addLine(to: at(2.395, a + 0.022, 0.1))
                stones.addLine(to: at(2.455, a, 0.1)); stones.addLine(to: at(2.395, a - 0.022, 0.1)); stones.closeSubpath()
            }
            canvas.stroke(stones, with: .color(ink.opacity(0.75 * muted)), lineWidth: 0.7)
            var rings = Path()
            for r in [0.62, 0.66, 0.74, 1.02, 1.27, 1.54, 1.81, 2.08, 2.21] { rings.addPath(ring(r, 0.09)) }
            canvas.stroke(rings, with: .color(ink.opacity(0.2 * muted)), lineWidth: 0.6)
            var near = Path(), far = Path()
            for j in 0..<22 {
                let r = 0.73 + Double(j) * 0.067, count = Int((49 + r * 36).rounded())
                for i in 0..<count {
                    let a = (Double(i) + Double(j % 2) * 0.5) * .pi * 2 / Double(count), spot = at(r, a, 0.095)
                    let box = CGRect(x: spot.x - 0.5, y: spot.y - 0.5, width: 1, height: 1)
                    if sin(a - turn) > 0 { near.addRect(box) } else { far.addRect(box) }
                }
            }
            canvas.fill(near, with: .color(ink.opacity(0.36 * muted)))
            canvas.fill(far, with: .color(ink.opacity(0.24 * muted)))
            // The compass in the middle, lighter on one side of each point.
            let shine = lit == nil ? 0.65 : 0.94
            for i in 0..<8 {
                let a = Double(i) * .pi / 4, long = i % 2 == 1 ? 0.48 : 0.65
                let tip = at(long, a, 0.13), one = at(0.17, a - 0.45, 0.13), two = at(0.17, a + 0.45, 0.13), heart = at(0.025, a + .pi, 0.13)
                var left = Path(), right = Path()
                left.addLines([tip, one, heart]); left.closeSubpath()
                right.addLines([tip, heart, two]); right.closeSubpath()
                canvas.fill(left, with: .color(ink.opacity(0.65 * muted)))
                canvas.fill(right, with: .color(ink.opacity(0.26 * muted)))
                canvas.stroke(left, with: .color(ink.opacity(shine * muted)), lineWidth: 0.6)
                canvas.stroke(right, with: .color(ink.opacity(shine * muted)), lineWidth: 0.6)
            }
            if let lit, mood != .muted {
                var line = Path()
                line.move(to: at(0, 0, 0.109)); line.addLine(to: KipScene.seat(lit, turn: turn, in: size))
                canvas.stroke(line, with: .color((amber ? Palette.gold : ink).opacity(0.45)), lineWidth: 0.8)
            }
        }
    }
}

/// A seat at the table: one of the person's tabs, or the bot that worked last.
struct KipSeat: Identifiable, Equatable {
    var id: String
    var label: String
    var symbol: String
    var isBot = false
}

private struct KipShield: Shape {
    func path(in r: CGRect) -> Path {
        var path = Path()
        let w = r.width, h = r.height
        path.move(to: CGPoint(x: r.midX, y: r.minY))
        path.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + h * 0.13), control: CGPoint(x: r.minX + w * 0.74, y: r.minY + h * 0.12))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY + h * 0.52))
        path.addQuadCurve(to: CGPoint(x: r.midX, y: r.maxY), control: CGPoint(x: r.maxX, y: r.minY + h * 0.86))
        path.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + h * 0.52), control: CGPoint(x: r.minX, y: r.minY + h * 0.86))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + h * 0.13))
        path.addQuadCurve(to: CGPoint(x: r.midX, y: r.minY), control: CGPoint(x: r.minX + w * 0.26, y: r.minY + h * 0.12))
        path.closeSubpath()
        return path
    }
}

private struct KipSeatMark: View {
    let seat: KipSeat
    let on: Bool
    let amber: Bool
    let back: Bool

    private var fill: Color { on ? (amber ? Palette.gold : Palette.ink) : Palette.surfaceSolid }
    private var mark: Color { on ? (amber ? Palette.onGold : Palette.ground) : Palette.inkDim }

    var body: some View {
        ZStack {
            if seat.isBot {
                Image(systemName: "seal.fill").font(.system(size: 28)).foregroundStyle(fill)
                if !on { Image(systemName: "seal").font(.system(size: 28, weight: .ultraLight)).foregroundStyle(Palette.inkFaint) }
            } else {
                KipShield().fill(fill)
                if !on { KipShield().stroke(Palette.inkFaint.opacity(0.7), lineWidth: 0.8) }
            }
            Image(systemName: seat.symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(mark)
        }
        .frame(width: 26, height: 30)
        .shadow(color: on ? fill.opacity(0.35) : .clear, radius: 7)
        .overlay(alignment: .top) {
            if on {
                Text(seat.label)
                    .font(KFont.ui(11, .medium, relativeTo: .caption2))
                    .foregroundStyle(Palette.ink)
                    .fixedSize()
                    .offset(y: -17)
            }
        }
        .opacity(back && !on ? 0.72 : 1)
    }
}

/// The whole scene: table, globe, Kip between the globe's two sides, and the seats.
struct KipTable: View {
    let bot: Bot
    var mood: KipMood = .rest
    var level: Double = 0.4
    var seats: [KipSeat] = []
    /// The seat in use. It lights and the table turns it to the front.
    var lit: String?
    var amber = false
    /// Where Kip's face is on the screen, for the face that flies here from Home.
    var face: (CGRect) -> Void = { _ in }
    var press: ((KipSeat) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var turn = 0.0
    @State private var clock = KipClock()
    @State private var onScreen = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    /// Movement only for something that is going on, and none in Low Power Mode.
    private var moving: Bool {
        guard onScreen, phase == .active, !reduceMotion, !lowPower else { return false }
        #if DEBUG
        // Measured against the same page without movement (testCostTableStill).
        if UserDefaults.standard.bool(forKey: "kKipStill") { return false }
        #endif
        return switch mood {
        case .working, .speaking, .you: true
        case .rest, .listening, .muted: false
        }
    }

    private var litIndex: Int? { lit.flatMap { id in seats.firstIndex { $0.id == id } } }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size, middle = KipScene.point(KipScene.see(0, KipScene.globeCenter.y, 0), in: size)
            let ball = size.height / 2 / KipScene.half * KipScene.globeRadius * 2
            ZStack(alignment: .topLeading) {
                KipTableTop(turn: turn, lit: litIndex, mood: mood, amber: amber)
                KipGlobe(front: false, mood: mood, level: level, moving: moving, clock: clock)
                BotFace(bot: bot, size: ball * 0.56)
                    .opacity(mood == .muted ? 0.72 : 1)
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }, action: face)
                    .position(middle)
                KipGlobe(front: true, mood: mood, level: level, moving: moving, clock: clock)
                    .allowsHitTesting(false)
                ForEach(Array(seats.prefix(KipScene.seats).enumerated()), id: \.element.id) { index, seat in
                    KipSeatPlace(turn: turn, index: index, size: size) {
                        Button { press?(seat) } label: {
                            KipSeatMark(seat: seat, on: seat.id == lit, amber: amber, back: KipScene.isBack(index, turn: turn))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle(scale: 0.92))
                        .accessibilityLabel("Open \(seat.label)")
                    }
                }
            }
        }
        .aspectRatio(1 / KipScene.ratio, contentMode: .fit)
        .onAppear { onScreen = true; focus(still: true) }
        .onDisappear { onScreen = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onChange(of: lit) { focus(still: reduceMotion || lowPower) }
    }

    private func focus(still: Bool) {
        guard let litIndex else { return }
        let next = KipScene.turn(to: litIndex, from: turn)
        if still { turn = next } else { withAnimation(.easeInOut(duration: 0.9)) { turn = next } }
    }
}

/// Holds one seat on its place while the table turns: along the round, not in a straight line.
private struct KipSeatPlace<Content: View>: View, Animatable {
    var turn: Double
    let index: Int
    let size: CGSize
    @ViewBuilder let content: Content

    var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    var body: some View {
        let spot = KipScene.seat(index, turn: turn, in: size)
        content.position(x: spot.x, y: spot.y - 16).zIndex(KipScene.isBack(index, turn: turn) ? 0 : 1)
    }
}
