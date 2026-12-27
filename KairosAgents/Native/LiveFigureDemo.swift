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
            ("figure.eyes-look-only-at-work", {
                var state = State(step: "Reading")
                try expect(state.news(for: .reply).since != nil && state.news(for: .call).since != nil, "still while it works")
                for phase in [ActivityPhase.waiting, .done, .failed, .stopped] {
                    state.phase = phase
                    try expect(state.news(for: .reply).since == nil, "a timer for \(phase)")
                }
                state.phase = .running
                state.stale = true
                try expect(state.news(for: .reply).since == nil, "a timer for work it lost sight of")
                return "a timer only while work runs"
            }),
            ("figure.eyes-font", {
                guard let font = UIFont(name: MascotLooks.font, size: MascotLooks.box.width) else { throw SampleMismatch("no \(MascotLooks.font)") }
                func drawn(_ time: String) -> (width: Double, ink: CGRect) {
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: time, attributes: [.font: font]))
                    return (CTLineGetTypographicBounds(line, nil, nil, nil), CTLineGetBoundsWithOptions(line, .useGlyphPathBounds))
                }
                for time in ["0:01", "12:41", "1:02:31", "4:--"] {
                    let now = drawn(time)
                    try expect(abs(now.width - MascotLooks.box.width) < 0.5, "\(time) is \(now.width) wide")
                    try expect(abs(now.ink.minX - 10) < 0.5 && abs(now.ink.width - 36) < 0.5 && abs(now.ink.height - 26) < 0.5, "\(time) draws \(now.ink)")
                }
                try expect(drawn("0:02").ink.minX < 5 && drawn("0:07").ink.minX > 15, "it does not look to both sides")
                try expect(drawn("0:05").ink.height < 5, "it does not blink")
                return "one pair of eyes, whatever the time"
            }),
            ("figure.body-fonts", {
                let wide = MascotLooks.bodyBox.width
                for shape in MascotShape.allCases {
                    guard let font = UIFont(name: MascotLooks.body(shape), size: wide) else { throw SampleMismatch("no \(MascotLooks.body(shape))") }
                    /// How high the stencil lets the head stand at its middle: 0 is the box's upper edge.
                    func top(_ time: String) throws -> Double {
                        let line = CTLineCreateWithAttributedString(NSAttributedString(string: time, attributes: [.font: font]))
                        try expect(abs(CTLineGetTypographicBounds(line, nil, nil, nil) - wide) < 0.5, "\(shape) at \(time) is not one pose wide")
                        return MascotLooks.bodyBox.height - CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).maxY
                    }
                    let head = Mascot.shapePath(shape).boundingRect.minY, up = try top("12:40"), down = try top("12:41")
                    try expect(abs(up) < 0.5, "\(shape) is cut off while it is up: \(up)")
                    // Seen, and still well above the eyes.
                    let sinks = MascotLooks.bodyBox.minY + down - head
                    try expect(sinks > 5 && sinks < 9, "\(shape) goes down by \(sinks)")
                    try expect(try abs(top("1:02:03") - down) < 0.5 && top("4:--") < 0.5, "\(shape): an hour, or the dimmed display")
                }
                return "\(MascotShape.allCases.count) shapes go down and up"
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
