import Foundation

/// A long chat needs tens of megabytes while it is on screen. When it closes they are free for this app but stay counted as
/// used until iOS asks for them, and iOS ends the apps that use most first. So they are given back a moment after the last
/// chat closed, beside the screen's own work.
enum ChatMemory {
    private static var task: Task<Void, Never>?
    #if DEBUG
    /// How long the last time took, in milliseconds, and how many there were.
    private(set) static var last = 0.0
    private(set) static var times = 0
    #endif

    static func opened() { task?.cancel() }

    static func closed() {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "kGiveBack") == "NO" { return }
        #endif
        task?.cancel()
        task = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            let took = await Task.detached(priority: .utility) { giveBack() }.value
            #if DEBUG
            (last, times) = (took, times + 1)
            #endif
        }
    }

    nonisolated private static func giveBack() -> Double {
        let start = ContinuousClock.now
        malloc_zone_pressure_relief(nil, 0)
        return Double((ContinuousClock.now - start).components.attoseconds) / 1e15
    }
}
