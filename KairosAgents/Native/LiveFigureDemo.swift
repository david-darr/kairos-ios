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
        state.phase = end
        if end == .failed { state.detail = "model offline" }
        live.finish(attributes.id, state)
        try? await Task.sleep(for: .seconds(4))
    }
}

#endif
