#if DEBUG
import ActivityKit
import SwiftUI
import UIKit

/// A real Live Activity with made-up work, for the checks in Tools/screens/LiveActivityChecks.swift: it starts here,
/// and once the check sees it in the island it takes the updates a chat gets, three seconds apart.
/// `-kFigure kip|bot|call` says whose face, `-kFigureEnd done|failed|stopped` how it ends, `none` goes on, `-kFigureQuiet YES` sends no update.
struct LiveFigurePage: View {
    @State private var line = "Starting"

    var body: some View {
        VStack(spacing: 8) {
            Text("Live Activity check").font(KFont.ui(17, .semibold)).foregroundStyle(Palette.ink)
            Text(line).font(KFont.ui(15)).foregroundStyle(Palette.inkDim)
        }
        .kScreen()
        .task { await run() }
    }

    private func run() async {
        let asked = UserDefaults.standard
        let who = asked.string(forKey: "kFigure") ?? "kip"
        let end = ActivityPhase(rawValue: asked.string(forKey: "kFigureEnd") ?? "done") ?? .done
        let live = LiveActivities.shared
        await live.clearAll()
        var attributes = NativeSample.attributes(who == "call" ? .call : .reply)
        if who == "bot" {
            attributes.botID = "quill"
            attributes.botName = "Quill"
            attributes.botColor = NativeSample.quillColor
            attributes.botShape = MascotShape.ghost.rawValue
        }
        // The figure as it was, for the cost of the new one (testCostStill).
        if asked.bool(forKey: "kFigureStill") { attributes.link = "still" }
        if let beat = asked.string(forKey: "kFigureBeat") { attributes.link = beat }
        var state = LiveActivities.State(step: who == "call" ? "Listening" : "Reading your notes", startedAt: .now)
        // iOS starts one only for an app that is in front.
        while UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(100)) }
        guard live.begin(attributes, state) else {
            line = "Off: enabled \(live.enabled), iOS \(ActivityAuthorizationInfo().areActivitiesEnabled) \(live.refused)"
            return
        }
        FigureSignal.listen()
        line = "Ready"

        for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification).map({ _ in }) { break }
        let hold = UIApplication.shared.beginBackgroundTask(withName: "Live Activity check")
        defer { UIApplication.shared.endBackgroundTask(hold) }
        guard !asked.bool(forKey: "kFigureQuiet") else { try? await Task.sleep(for: .seconds(24)); return }

        // The simulator can take many seconds to show the island: no update before the check has seen it.
        let left = Date()
        while !FigureSignal.came, Date().timeIntervalSince(left) < 9 { try? await Task.sleep(for: .milliseconds(100)) }
        guard FigureSignal.came else { return }

        func send(_ change: (inout LiveActivities.State) -> Void) async {
            try? await Task.sleep(for: .seconds(3))
            change(&state)
            live.update(attributes.id, state)
        }
        if who == "call" {
            await send { $0.step = "Kip is speaking" }
            await send { $0.step = "Listening" }
            await send { $0.muted = true }
            await send { $0.muted = false }
        } else {
            await send { $0.step = "Checking the prices" }
            await send { $0.step = "Writing the answer" }
            await send { $0.phase = .waiting }
            await send { $0.phase = .running; $0.step = "Working" }
        }
        try? await Task.sleep(for: .seconds(3))
        guard asked.string(forKey: "kFigureEnd") != "none" else { return }
        state.phase = end
        if end == .failed { state.detail = "model offline" }
        live.finish(attributes.id, state)
        try? await Task.sleep(for: .seconds(4))
    }
}

/// Every shape at work, in the island's smallest circle, beside its camera and on the Lock Screen's card. iOS shows its own
/// small circle only beside another app's activity.
struct LiveFigureShapes: View {
    private let since = Date()

    var body: some View {
        VStack(spacing: 8) {
            Text("Every shape").foregroundStyle(.white)
            ForEach([nil] + MascotShape.allCases.map(Optional.some), id: \.self) { shape in
                let attributes = looks(shape), state = LiveActivities.State(step: "Working", startedAt: since)
                HStack(spacing: 24) {
                    IslandMinimal(attributes: attributes, state: state).frame(width: 37, height: 37).background(.black, in: Circle())
                    IslandCompactLeading(attributes: attributes, state: state).fixedSize().clipped().frame(width: 60, height: 37).background(.black, in: Capsule())
                    ActivityFace(attributes: attributes, state: state, size: 52, stage: IslandInk.card).frame(width: 80, height: 66).background(IslandInk.card, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LockWallpaper())
    }

    /// nil is Kip.
    private func looks(_ shape: MascotShape?) -> KairosActivityAttributes {
        var attributes = NativeSample.attributes(.reply)
        if let shape {
            attributes.botColor = NativeSample.quillColor
            attributes.botShape = shape.rawValue
        }
        return attributes
    }
}

/// The check's word that it sees the figure. It comes from another process, so by a Darwin notification.
private enum FigureSignal {
    nonisolated(unsafe) static var came = false

    static func listen() {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in FigureSignal.came = true },
                                        "kairos.figure.seen" as CFString, nil, .deliverImmediately)
    }
}

/// What needs no Live Activity to be checked: when the figure moves, for how long, and the font its eyes are drawn with.
enum LiveFigureChecks {
    typealias State = KairosActivityAttributes.ContentState

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("figure.moves-fit", {
                for (name, move) in FigureMove.all {
                    try expect(move.lasts <= 2, "\(name) takes \(move.lasts) s, iOS cuts it off after 2")
                    // As the two circles really go: seen, inside the island, and back at the start.
                    let first = move.rise / 4 - move.across / 2, second = move.rise / 4 + move.across / 2
                    var far = 0.0
                    for part in 0...36 {
                        let angle = Double(part) / 36 * 2 * Double.pi
                        let x = (second - first) * sin(angle), up = (first + second) * (1 - cos(angle)), told = move.place(at: Double(part) / 36)
                        try expect(abs(x - told.across) < 0.001 && abs(up - told.up) < 0.001, "\(name) is at \(x), \(up), not at \(told)")
                        far = max(far, abs(x), abs(up))
                    }
                    try expect(move.rise <= 0.13, "\(name) rises \(move.rise): the island cuts its head off")
                    let last = move.place(at: 1)
                    try expect(abs(last.across) < 0.001 && abs(last.up) < 0.001, "\(name) does not come back")
                    try expect(far >= 0.06 && far <= 0.25, "\(name) goes \(far): not seen, or out of the island")
                }
                return FigureMove.all.map { "\($0) \($1.lasts)" }.joined(separator: ", ")
            }),
            ("figure.every-news-moves", {
                func news(_ phase: ActivityPhase, _ beat: Int?) -> FigureNews { State(phase: phase, step: "", beat: beat).news(for: .reply) }
                for beat in [nil, 4, 5] as [Int?] {
                    let works = news(.running, beat), waits = news(.waiting, beat)
                    try expect(news(.running, (beat ?? 0) + 1).step != works.step, "a step")
                    try expect(waits.waiting != works.waiting && waits.wait == .needsYou && works.wait == .needsYou, "needs you: \(waits)")
                    try expect(Set([works.key, news(.running, (beat ?? 0) + 1).key, waits.key, news(.done, beat).key]).count == 4, "iOS sees no change: \(works.key)")
                    try expect(waits.step == works.step, "two moves at once: \(waits)")
                    for (phase, move) in [(ActivityPhase.done, FigureMove.done), (.failed, .failed), (.stopped, .stopped)] {
                        let end = news(phase, beat)
                        try expect(end.ended && !works.ended && !waits.ended && end.end == move && end.lasts == move.lasts, "\(phase): \(end)")
                        try expect(works.end == .done && end.wait.rise == 0 && end.wait.across == 0, "two moves at once: \(end)")
                    }
                }
                return "a step, needs you, back to work and every end, also from a push that knows no steps"
            }),
            ("figure.numbers-do-not", {
                let first = State(step: "Filing", progress: 0.4)
                var next = first
                next.progress = 0.41
                next.detail = "Routine"
                next.helpers = [NativeSample.scout]
                try expect(!next.isStep(after: first), "a percent makes it hop")
                return "a percent, a detail or a helper leaves it still"
            }),
            ("figure.moves-only-at-work", {
                var state = State(step: "Reading")
                try expect(state.news(for: .reply).since != nil, "still while it works")
                try expect(state.news(for: .call).since == nil, "it is not at work in a call")
                for phase in [ActivityPhase.waiting, .done, .failed, .stopped] {
                    state.phase = phase
                    try expect(state.news(for: .reply).since == nil, "a timer for \(phase)")
                }
                state.phase = .running
                state.stale = true
                try expect(state.news(for: .reply).since == nil, "a timer for work it lost sight of")
                return "a timer only while work runs"
            }),
            ("figure.fonts", {
                let box = MascotLooks.box
                /// Where a time draws its one pose, in the figure's own 140 by 140.
                func drawn(_ name: String, _ time: String) throws -> CGRect {
                    guard let font = UIFont(name: name, size: box.width) else { throw SampleMismatch("no \(name)") }
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: time, attributes: [.font: font]))
                    try expect(abs(CTLineGetTypographicBounds(line, nil, nil, nil) - box.width) < 0.5, "\(name) at \(time) is not one pose wide")
                    let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                    return CGRect(x: box.minX + ink.minX, y: box.maxY - ink.maxY, width: ink.width, height: ink.height)
                }
                for shape in MascotShape.allCases {
                    let name = MascotLooks.body(shape), head = Mascot.shapePath(shape).boundingRect
                    let up = try drawn(name, "12:40"), down = try drawn(name, "12:41")
                    try expect(abs(up.minY - head.minY) < 0.6 && abs(up.maxY - head.maxY) < 0.6 && abs(up.minX - head.minX) < 0.6, "\(shape) is not itself while it is up: \(up)")
                    // Seen, and still well above the eyes.
                    try expect(down.minY - head.minY > 5 && down.minY - head.minY < 9, "\(shape) goes down to \(down.minY)")
                    try expect(try abs(drawn(name, "1:02:03").minY - down.minY) < 0.6 && abs(drawn(name, "4:--").minY - up.minY) < 0.6, "\(shape): an hour, or the dimmed display")
                }
                // The point: from the bite once around in ten equal steps, down with the head, never over the eyes nor out of the box.
                var last: Double?
                for second in 0...10 {
                    let spot = try drawn(MascotLooks.dot, "0:\(second == 10 ? "10" : "0\(second)")"), down = second % 2 == 1
                    let y = down ? 122 - (122 - spot.midY) / 0.92 : spot.midY
                    let far = hypot(spot.midX - 70, y - 76), angle = atan2(y - 76, spot.midX - 70) * 180 / .pi
                    try expect(abs(spot.width - 15.5) < 0.6 && abs(spot.height - 15.5) < 0.6, "a point of \(spot.size)")
                    try expect(abs(far - 50) < 0.6, "\(far) from the middle at \(second) s")
                    if let last { try expect(abs((angle - last + 720).truncatingRemainder(dividingBy: 360) - 36) < 1, "a step from \(last) to \(angle)") }
                    last = angle
                    try expect(!spot.insetBy(dx: -2.5, dy: -2.5).intersects(CGRect(x: 45, y: 58, width: 44, height: 37)), "over the eyes at \(second) s: \(spot)")
                    try expect(box.insetBy(dx: 1, dy: 1).contains(spot), "cut off at \(second) s: \(spot)")
                }
                return "\(MascotShape.allCases.count) shapes go down and up, the point goes around in ten steps"
            }),
            ("figure.old-push", {
                // The desktop's own push, which knows nothing of `beat`.
                let json = #"{"phase":"running","step":"Working","detail":"","stage":0,"helpers":[],"startedAt":786240000,"muted":false}"#
                let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
                try expect(state.beat == nil, "\(state)")
                return "reads as before"
            }),
        ])
    }
}
#endif
