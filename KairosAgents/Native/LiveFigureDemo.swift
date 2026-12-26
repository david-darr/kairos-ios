#if DEBUG
import ActivityKit
import SwiftUI
import UIKit

/// A real Live Activity with made-up work, for the checks in Tools/screens/LiveActivityChecks.swift: it starts here,
/// and once the app has left the screen it takes the updates a chat gets, three seconds apart.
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
        if who == "probe" { attributes.title = "probe" }
        if asked.bool(forKey: "kFigureStill") { attributes.link = "still" }
        var state = LiveActivities.State(step: who == "call" ? "Listening" : "Reading your notes", startedAt: .now)
        // iOS starts one only for an app that is in front.
        while UIApplication.shared.applicationState != .active { try? await Task.sleep(for: .milliseconds(100)) }
        guard live.begin(attributes, state) else {
            line = "Off: enabled \(live.enabled), iOS \(ActivityAuthorizationInfo().areActivitiesEnabled) \(live.refused)"
            return
        }
        line = "Ready"

        for await _ in NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification).map({ _ in }) { break }
        let hold = UIApplication.shared.beginBackgroundTask(withName: "Live Activity check")
        defer { UIApplication.shared.endBackgroundTask(hold) }
        guard !asked.bool(forKey: "kFigureQuiet") else { try? await Task.sleep(for: .seconds(24)); return }

        func send(_ change: (inout LiveActivities.State) -> Void) async {
            try? await Task.sleep(for: .seconds(3))
            change(&state)
            live.update(attributes.id, state)
        }
        if who == "probe" {
            try? await Task.sleep(for: .seconds(8))
            for _ in 0..<5 { await send { $0.stage += 1 } }
            return
        } else if who == "call" {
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

/// What needs no Live Activity to be checked: when the figure moves, for how long, and the font its eyes are drawn with.
enum LiveFigureChecks {
    typealias State = KairosActivityAttributes.ContentState

    static func run() async -> [CheckOutcome] {
        await runChecks([
            ("figure.moves-fit", {
                for (name, move) in FigureMove.all {
                    try expect(move.lasts <= 2, "\(name) takes \(move.lasts) s, iOS cuts it off after 2")
                    try expect(abs(move.rise) >= 0.03 && abs(move.rise) <= 0.2, "\(name) rises \(move.rise): not seen, or out of the island")
                    try expect(move.rise * move.stretch >= 0, "\(name) rises and shrinks: one spring cannot do both")
                }
                return FigureMove.all.map { "\($0) \(($1.lasts * 10).rounded() / 10)" }.joined(separator: ", ")
            }),
            ("figure.kick-reaches", {
                // The spring itself, worked out step by step: it goes as far as the move says, then rests.
                let spring = FigureMove.needsYou.hop, pace = 2 * Double.pi / spring.response
                var place = 0.0, speed = 1 / spring.reach, top = 0.0
                for _ in 0..<20_000 {
                    speed += (-pace * pace * place - 2 * spring.damping * pace * speed) * 0.0001
                    place += speed * 0.0001
                    top = max(top, place)
                }
                try expect(abs(top - 1) < 0.01 && abs(place) < 0.05, "\(top) at most, \(place) after 2 s")
                return "to the top once, at rest after two seconds"
            }),
            ("figure.every-news-moves", {
                let was = State(step: "Reading", beat: 4)
                func next(_ change: (inout State) -> Void) -> (State, FigureNews) {
                    var state = was
                    change(&state)
                    if state.isStep(after: was) { state.beat = 5 }
                    return (state, state.news(for: .reply))
                }
                let old = was.news(for: .reply)
                let step = next { $0.step = "Writing" }.1, waits = next { $0.phase = .waiting }.1
                try expect(step.step != old.step && step.stepMove == .step, "step: \(step)")
                try expect(waits.waiting != old.waiting && waits.waitingMove == .needsYou && waits.stepMove == nil && waits.step == old.step, "needs you: \(waits)")
                for (phase, move) in [(ActivityPhase.done, FigureMove.done), (.failed, .failed), (.stopped, .stopped)] {
                    let end = next { $0.phase = phase }.1
                    try expect(end.ended != old.ended && end.endedMove == move && end.stepMove == nil && end.waitingMove == nil, "\(phase): \(end)")
                }
                return "a step, needs you and every end"
            }),
            ("figure.pushes-move", {
                // The desktop sends the phase only, and nothing the phone counts.
                let works = State(step: "Working").news(for: .reply)
                let waits = State(phase: .waiting, step: "Waiting for you").news(for: .reply)
                try expect(waits.waiting && waits.waitingMove == .needsYou, "\(waits)")
                try expect(!works.waiting && works.waitingMove == .nod, "back to work: \(works)")
                try expect(State(phase: .done, step: "Done").news(for: .reply).endedMove == .done, "done")
                return "needs you, back to work, done"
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
