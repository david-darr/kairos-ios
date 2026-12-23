import Foundation
import Observation
import UIKit

/// What is typed in each prompt box and not sent yet: kept when the person leaves and comes back, changes tab, or the
/// app is closed and opened again. It belongs to one account on one desktop. The file on this phone holds that
/// account's words only, and they go when the phone is unpaired or paired as someone else.
@Observable
final class UnsentText {
    static let shared = UnsentText(account: UnsentText.pairedAccount, file: UnsentText.standardFile, watchesApp: true)

    static let sample = "sample"
    static func chat(_ id: String) -> String { "chat|" + id }
    /// A chat not made yet: one box for New chat, and one for each project's.
    static func newChat(inProject id: String?) -> String { id.map { "new|" + $0 } ?? "new" }
    static func bot(_ id: String) -> String { "bot|" + id }
    static let roomPrefix = "room|"
    static func room(_ id: String) -> String { roomPrefix + id }

    nonisolated private struct Saved: Codable {
        var account: String
        var texts: [String: String]
    }

    private var texts: [String: String] = [:]
    @ObservationIgnored private var holder = UnsentText.sample
    @ObservationIgnored private let account: () -> String
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var unsaved = false
    /// The file is there but could not be read (the phone is still locked after a restart). It is not written over.
    @ObservationIgnored private var unread = false
    /// Room words were dropped with their account, so the rooms can say so once.
    @ObservationIgnored private var droppedRooms = false

    init(account: @escaping () -> String, file: URL, watchesApp: Bool = false) {
        self.account = account
        self.file = file
        guard watchesApp else { return }
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification,
                     UIApplication.willTerminateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { UnsentText.shared.flush() }
            }
        }
    }

    static func pairedAccount() -> String {
        let connection = Connection.shared
        guard !connection.usesSampleData, let desktop = connection.desktop else { return sample }
        return desktop.address + "|" + desktop.username
    }

    private static var standardFile: URL {
        URL.applicationSupportDirectory.appending(path: "unsent-text.json")
    }

    // MARK: Reading and writing

    /// Nothing while another account's words are still being put away.
    func text(_ place: String) -> String {
        let words = texts[place] ?? ""
        return holder == account() ? words : ""
    }

    func set(_ text: String, at place: String) {
        follow()
        guard (texts[place] ?? "") != text else { return }
        texts[place] = text.isEmpty ? nil : text
        saveSoon()
    }

    /// The boxes with words in them.
    var places: [String] {
        let all = texts.keys.sorted()
        return holder == account() ? all : []
    }

    /// Each room's words, by room id.
    var rooms: [String: String] {
        get {
            let all = texts
            guard holder == account() else { return [:] }
            var out: [String: String] = [:]
            for (place, text) in all where place.hasPrefix(Self.roomPrefix) { out[String(place.dropFirst(Self.roomPrefix.count))] = text }
            return out
        }
        set {
            for id in Set(rooms.keys).union(newValue.keys) { set(newValue[id] ?? "", at: Self.room(id)) }
        }
    }

    /// Words put back in a box (a send that failed, a queued message taken back) go before anything typed since.
    nonisolated static func putBack(_ text: String, before typed: String) -> String {
        let old = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if new.isEmpty || new == old { return text }
        return old.isEmpty ? typed : text + "\n" + typed
    }

    // MARK: Whose words

    /// Hold the words of the account paired now. Another account's are dropped, on this phone too.
    func follow() {
        let now = account()
        guard now != holder else {
            if unread { read() }
            return
        }
        if holder != Self.sample, now != Self.sample { noteDropped() } else { flush() }
        pending?.cancel()
        unsaved = false
        unread = false
        texts = [:]
        holder = now
        if now != Self.sample { read() }
    }

    /// The phone was unpaired: its unsent words go with the pairing.
    func erase() {
        noteDropped()
        pending?.cancel()
        unsaved = false
        unread = false
        texts = [:]
        try? FileManager.default.removeItem(at: file)
    }

    /// True once after room words were dropped with their account.
    func takeDroppedRooms() -> Bool {
        defer { droppedRooms = false }
        return droppedRooms
    }

    private func noteDropped() {
        guard holder != Self.sample else { return }
        if texts.contains(where: { $0.key.hasPrefix(Self.roomPrefix) && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            droppedRooms = true
        }
    }

    // MARK: The file

    private func read() {
        guard FileManager.default.fileExists(atPath: file.path) else { unread = false; return }
        guard let data = try? Data(contentsOf: file) else { unread = true; return }
        unread = false
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.account == holder else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        // Words typed before the file could be read win.
        texts = saved.texts.merging(texts) { _, typed in typed }
    }

    private func saveSoon() {
        guard holder != Self.sample else { return }
        unsaved = true
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Write now. Also called when the app leaves the front.
    func flush() {
        guard unsaved, holder != Self.sample else { return }
        if unread { read() }
        guard !unread else { return }
        do {
            if texts.isEmpty {
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            } else {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(Saved(account: holder, texts: texts))
                    .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            unsaved = false
        } catch {
            // Tried again at the next change, and when the app leaves the front.
        }
    }
}
