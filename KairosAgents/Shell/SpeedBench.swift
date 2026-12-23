#if DEBUG
import Darwin
import SwiftUI
import UIKit

/// How fast the app is, measured in the app itself: `-kScreen speed` opens Home, opens and switches two 400-message
/// chats, scrolls one, types in it and lets a reply stream into it, three times over, and writes what each cost to
/// Documents/speed.log. The numbers come from a debug build on a simulator: good for before and after, not for what a
/// real iPhone does.
@MainActor
final class SpeedBench {
    static let shared = SpeedBench()
    static var on: Bool { UserDefaults.standard.string(forKey: "kScreen") == "speed" }

    /// The gaps between two frames while something happens. 17 ms is a frame; a gap is time the main thread was busy.
    private final class Meter: NSObject {
        private var link: CADisplayLink?
        private var last = CACurrentMediaTime()
        private let start = CACurrentMediaTime()
        private(set) var worst = 0.0
        /// Everything past two frames, added up: what a person could feel.
        private(set) var stalled = 0.0
        /// When the last long gap ended: from then on it runs freely.
        private(set) var settled = 0.0

        func begin() {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        @objc private func tick() {
            let now = CACurrentMediaTime()
            let gap = now - last
            last = now
            if gap > worst { worst = gap }
            if gap > 0.034 { stalled += gap - 0.017; settled = now - start }
        }

        func stop() { tick(); link?.invalidate(); link = nil }
    }

    private struct Cost { var worst: Double; var stalled: Double; var settled: Double }
    private var costs: [String: [Cost]] = [:]
    private var order: [String] = []
    private var lines: [String] = []
    private var launch: Double?

    /// Home is up: the time since the process began.
    func homeShown() {
        guard Self.on, launch == nil else { return }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return }
        let began = info.kp_proc.p_starttime
        launch = Date().timeIntervalSince1970 - (Double(began.tv_sec) + Double(began.tv_usec) / 1_000_000)
    }

    func run(_ router: AppRouter) {
        homeShown()
        Self.watch()
        Task {
            try? await Task.sleep(for: .seconds(4))
            await measure("home, idle", for: 2) {}
            for round in 1...3 {
                let suffix = round == 1 ? "first" : "again"
                await measure("open 400 messages, \(suffix)", for: 3) { router.push(.chat("c-400"), on: .home) }
                await measure("scroll up 400 messages", for: 4) { self.scroll(for: 3.5) }
                await measure("type 40 letters", for: 3) { self.type("c-400") }
                await measure("back to Home", for: 1.5) { router.paths[.home] = [] }
                await measure("switch to another 400, \(suffix)", for: 3) { router.push(.chat("c-400b"), on: .home) }
                await measure("in the chat, idle", for: 2) {}
                await measure("a reply streams in", for: 8) { ChatStore.shared.debugStream("c-400b", after: 0, parts: 38) }
                await measure("back to Home", for: 1.5) { router.paths[.home] = [] }
            }
            report()
        }
    }

    private func measure(_ name: String, for seconds: Double, _ act: () -> Void) async {
        Self.say(name)
        let meter = Meter()
        meter.begin()
        act()
        try? await Task.sleep(for: .seconds(seconds))
        meter.stop()
        if costs[name] == nil { order.append(name) }
        costs[name, default: []].append(Cost(worst: meter.worst, stalled: meter.stalled, settled: meter.settled))
    }

    private func report() {
        func ms(_ values: [Double]) -> String {
            let sorted = values.sorted()
            return String(format: "%6.0f", (sorted[sorted.count / 2]) * 1000)
        }
        lines = [String(format: "launch to Home: %.0f ms", (launch ?? 0) * 1000),
                 "milliseconds, the middle of the runs: longest gap / all gaps past two frames / until it ran freely"]
        for name in order {
            let runs = costs[name] ?? []
            lines.append("\(ms(runs.map(\.worst))) \(ms(runs.map(\.stalled))) \(ms(runs.map(\.settled)))  \(name)")
        }
        let text = lines.joined(separator: "\n") + "\nDONE\n"
        try? text.write(to: Self.file, atomically: true, encoding: .utf8)
        finished = text
        NotificationCenter.default.post(name: Self.done, object: nil)
    }

    private(set) var finished: String?
    static let done = Notification.Name("SpeedBenchDone")
    nonisolated static var file: URL { URL.documentsDirectory.appending(path: "speed.log") }
    nonisolated static var trail: URL { URL.documentsDirectory.appending(path: "speed-trail.log") }

    /// Written as it goes, so a run that never ends still says where it stopped.
    nonisolated private static func say(_ text: String) {
        let line = Data("\(text)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: trail) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
            try? handle.close()
        } else {
            try? line.write(to: trail)
        }
    }

    /// Asks the main thread for an answer every second, from outside it: a freeze is written down while it lasts.
    private static func watch() {
        try? FileManager.default.removeItem(at: trail)
        try? FileManager.default.removeItem(at: file)
        Thread.detachNewThread {
            while true {
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + 5) == .timedOut {
                    say("FROZEN: no answer from the main thread for 5 s")
                    answered.wait()
                    say("answers again")
                }
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }

    /// A steady drag up the page, a fixed step each frame.
    private func scroll(for seconds: Double) {
        guard let view = Self.chatScroll() else { return Self.say("no scroll view found") }
        Task {
            let end = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < end {
                view.contentOffset.y = max(-view.adjustedContentInset.top, view.contentOffset.y - 60)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private static func chatScroll() -> UIScrollView? {
        func all(_ view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all)
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.flatMap(all).filter { $0.window != nil && $0.contentSize.height > 3000 }
            .max { $0.contentSize.height < $1.contentSize.height }
    }

    private func type(_ chat: String) {
        Task {
            let state = ChatStore.shared.modelChat(chat)
            for letter in "what would the shop need to open late on" {
                state.typed(state.composer.text + String(letter))
                try? await Task.sleep(for: .milliseconds(60))
            }
            state.typed("")
        }
    }
}

/// The figures on the screen once they are in, so the picture holds them too.
struct SpeedBenchCard: View {
    @State private var text = SpeedBench.shared.finished

    var body: some View {
        VStack {
            if let text {
                Text(text)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .padding(10)
                    .background(Palette.surfaceSolid, in: RoundedRectangle(cornerRadius: 10))
                    .padding(8)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: SpeedBench.done)) { _ in text = SpeedBench.shared.finished }
        .allowsHitTesting(false)
    }
}
#endif
