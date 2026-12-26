#if DEBUG
import ActivityKit
import SwiftUI
import UIKit

/// A real Live Activity with made-up work, for the checks in Tools/screens/LiveActivityChecks.swift: it starts here,
/// and once the app has left the screen it takes the updates a chat gets, three seconds apart.
/// `-kFigure kip|bot|call` says whose face, `-kFigureEnd done|failed|stopped` how it ends, `-kFigureQuiet YES` sends no update.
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
        if who == "probe" { attributes.title = "probe" }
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
            try? await Task.sleep(for: .seconds(4))
            for _ in 0..<4 { await send { $0.stage += 1 } }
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
                for move in FigureMove.allCases {
                    try expect(move.lasts <= 2, "\(move) takes \(move.lasts) s, iOS cuts it off after 2")
                    try expect(move.from != .rest && move.look != .ahead, "\(move) starts where it ends")
                }
                return FigureMove.allCases.map { "\($0) \(($0.lasts * 10).rounded() / 10)" }.joined(separator: ", ")
            }),
            ("figure.every-news-moves", {
                let start = Date(timeIntervalSinceReferenceDate: 0)
                let first = State(step: "Reading", startedAt: start)
                func beat(_ change: (inout State) -> Void) -> FigureBeat { var state = first; change(&state); return state.beat(for: .reply) }
                let was = first.beat(for: .reply)
                let news: [(FigureMove, FigureBeat)] = [
                    (.step, beat { $0.step = "Writing" }), (.needsYou, beat { $0.phase = .waiting }), (.done, beat { $0.phase = .done }),
                    (.failed, beat { $0.phase = .failed }), (.stopped, beat { $0.phase = .stopped }), (.lost, beat { $0.stale = true }),
                    (.hello, beat { $0.hello = 1 }),
                ]
                for (move, beat) in news { try expect(beat.move == move && beat.key != was.key, "\(move): \(beat)") }
                try expect(Set(news.map(\.1.key)).count == news.count, "two of them look the same")
                return "7 kinds of news, 7 moves"
            }),
            ("figure.numbers-do-not", {
                let first = State(step: "Filing", progress: 0.4)
                var next = first
                next.progress = 0.41
                next.detail = "Routine"
                next.helpers = [NativeSample.scout]
                try expect(first.beat(for: .task).key == next.beat(for: .task).key, "a percent makes it hop")
                return "a percent, a detail or a helper leaves it still"
            }),
            ("figure.eyes-look-only-at-work", {
                var state = State(step: "Reading")
                try expect(state.beat(for: .reply).since != nil && state.beat(for: .call).since != nil, "still while it works")
                for phase in [ActivityPhase.waiting, .done, .failed, .stopped] {
                    state.phase = phase
                    try expect(state.beat(for: .reply).since == nil, "a timer for \(phase)")
                }
                state.phase = .running
                state.stale = true
                try expect(state.beat(for: .reply).since == nil, "a timer for work it lost sight of")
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
                // The desktop's own push, which knows nothing of `hello`.
                let json = #"{"phase":"running","step":"Working","detail":"","stage":0,"helpers":[],"startedAt":786240000,"muted":false}"#
                let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
                try expect(state.hello == nil && state.beat(for: .reply).move == .step, "\(state)")
                return "reads as before"
            }),
        ])
    }
}
#endif
