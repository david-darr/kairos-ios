import Foundation
import Observation

/// Messages sent while the desktop is offline: each waits in its chat with a dashed edge ("Sends when it's back"), also
/// after the app is closed and opened again, and goes by itself once the desktop answers. Kept like unsent words: for one
/// account on one desktop, and gone when the phone is unpaired.
@Observable
final class WaitingText {
    static let shared = WaitingText(box: UnsentText(account: UnsentText.pairedAccount, file: URL.applicationSupportDirectory.appending(path: "waiting-text.json")))

    nonisolated struct Item: Codable, Hashable, Identifiable, Sendable {
        var id = UUID().uuidString
        var text: String
        /// Dictated words stay dictated.
        var spoken = false
        /// Which of a bot's conversations it was written in.
        var thread: String?
    }

    /// The desktop made to look away, for the made-up chats (`-kDeskAway YES`, or the seconds until it is back).
    var pretendAway = false
    @ObservationIgnored private let box: UnsentText

    init(box: UnsentText) {
        self.box = box
        #if DEBUG
        let wish = UserDefaults.standard.string(forKey: "kDeskAway") ?? ""
        guard !wish.isEmpty else { return }
        pretendAway = true
        if let seconds = Double(wish), seconds > 1 {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                self?.pretendAway = false
                await ChatStore.shared.sendWaiting()
            }
        }
        #endif
    }

    /// The desktop is not answering right now, but the phone is still paired with it. A phone that has to pair again is not
    /// away: its message would never go, so it is refused as before.
    func away(sample: Bool) -> Bool {
        if sample { return pretendAway }
        switch Connection.shared.state {
        case .offline, .connecting: return true
        default: return false
        }
    }

    func items(at place: String?) -> [Item] {
        guard let place else { return [] }
        return Self.read(box.text(place))
    }

    /// The boxes with something waiting.
    var places: [String] { box.places }

    func add(_ item: Item, at place: String) { write(items(at: place) + [item], at: place) }
    func remove(_ id: String, at place: String) { write(items(at: place).filter { $0.id != id }, at: place) }
    func clear(_ place: String) { write([], at: place) }

    func follow() { box.follow() }
    func erase() { box.erase() }

    private func write(_ items: [Item], at place: String) {
        let data = items.isEmpty ? nil : try? JSONEncoder().encode(items)
        box.set(data.flatMap { String(data: $0, encoding: .utf8) } ?? "", at: place)
        // Written at once: it was sent, so it must outlive the app.
        box.flush()
    }

    private nonisolated static func read(_ words: String) -> [Item] {
        guard !words.isEmpty else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: Data(words.utf8))) ?? []
    }
}
