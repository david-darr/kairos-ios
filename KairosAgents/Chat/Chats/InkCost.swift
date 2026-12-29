#if DEBUG
import SwiftUI

// Debug only: what the drawing costs on Home and on a new chat. The page measures itself (a test tool reads the whole page around each of
// its swipes, on the app's main thread, and that came out larger than what was to be measured). The test opens it with the drawing and
// without, in turns: `-kDebugView chat.ink-cost-home` or `-new`, with or without `-kInkScene standard`.
// Not in these numbers: what the graphics chip does, and a real phone's battery.

struct InkCostPage: View {
    let home: Bool
    @State private var line = "measuring"
    @State private var frames = InkCostFrames()

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if home { HomeView() } else { ModelChatView(chatID: nil) }
            Text(verbatim: line).font(.system(size: 9)).foregroundStyle(.white).frame(width: 90).background(.black).accessibilityIdentifier("cost")
        }
        .task {
            try? await Task.sleep(for: .seconds(5))
            // Opened: everything the app did up to here, the drawing's making among it.
            let opened = Self.seconds, scrolled = home ? await scroll() : "no scroll"
            try? await Task.sleep(for: .seconds(1))
            let before = Self.seconds
            try? await Task.sleep(for: .seconds(10))
            line = "done opened \(Self.two(opened)) \(scrolled) still \(Self.two(Self.seconds - before)) memory \(FootprintBadge.megabytes())"
        }
    }

    /// Down and up 14 times, each swipe fast at first and slower to its end, as a finger's is.
    private func scroll() async -> String {
        guard let list = Self.list() else { return "no list" }
        let before = Self.seconds
        var way = 0.0
        frames.start()
        for swipe in 0..<28 {
            let from = list.contentOffset.y, start = CACurrentMediaTime(), far = swipe.isMultiple(of: 2) ? 600.0 : -600.0
            frames.move = {
                let top = -list.adjustedContentInset.top, end = max(top, list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height)
                let next = min(end, max(top, from + far * (1 - exp((start - CACurrentMediaTime()) / 0.25))))
                way += abs(next - list.contentOffset.y)
                list.contentOffset.y = next
            }
            try? await Task.sleep(for: .seconds(1))
        }
        let seen = frames.stop()
        return "scroll \(Self.two(Self.seconds - before)) \(seen) way \(Int(way))"
    }

    private static func list() -> UIScrollView? {
        func all(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).flatMap(all)
            .filter { $0.window != nil }.max { $0.contentSize.height < $1.contentSize.height }
    }

    private static func two(_ value: Double) -> String { String(format: "%.2f", value) }

    /// The processor time the app has used.
    private static var seconds: Double {
        var used = rusage()
        getrusage(RUSAGE_SELF, &used)
        return Double(used.ru_utime.tv_sec + used.ru_stime.tv_sec) + Double(used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1_000_000
    }
}

/// How often the screen waited for the app: gaps of more than 50 ms between two frames, and the longest.
private final class InkCostFrames: NSObject {
    private var link: CADisplayLink?
    private var last = 0.0, late = 0, worst = 0.0
    var move: (() -> Void)?

    func start() {
        let made = CADisplayLink(target: self, selector: #selector(tick))
        made.add(to: .main, forMode: .common)
        link = made
    }

    func stop() -> String {
        link?.invalidate()
        link = nil
        move = nil
        return "late \(late) longest \(Int(worst * 1000))"
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 {
            worst = max(worst, now - last)
            if now - last > 0.05 { late += 1 }
        }
        last = now
        move?()
    }
}
#endif
