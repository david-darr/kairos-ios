import SwiftUI

/// Archived chats on this phone: how many there are, which chats leave once their reply ends, and the acts. The
/// desktop decides everything; Home drops a row the moment it is archived and then reads its list again.
@Observable
final class ChatArchive {
    static let shared = ChatArchive()

    private(set) var counts = ArchiveCountsDTO()
    /// Grows when an archive or a restore happened anywhere, so an open list reads again.
    private(set) var changes = 0
    @ObservationIgnored private var owner = ""
    @ObservationIgnored private var asked = 0

    var on: Bool { DeskFeatures.shared.has(.archive) }
    var total: Int { on ? counts.total ?? 0 : 0 }
    func count(inProject id: String) -> Int { on ? counts.projects?[id] ?? 0 : 0 }
    /// Why a chat has not left yet ("working", "needs_you"), or nil.
    func waiting(_ id: String) -> String? { on ? counts.waiting?[id] : nil }

    func refresh() async {
        let account = SearchLiveModel.accountKey
        if owner != account {
            owner = account
            counts = ArchiveCountsDTO()
        }
        guard on else { return }
        asked += 1
        let mine = asked
        guard let read: ArchiveCountsDTO = try? await ChatsWire.ask("GET", "/api/chat-archive/counts"), mine == asked, account == SearchLiveModel.accountKey else { return }
        if read != counts { counts = read }
    }

    /// Something was archived or came back, here or on another device.
    func changed() async {
        changes += 1
        await refresh()
        await ChatStore.shared.homeChanged()
    }

    /// Archive chats, and say so with Undo. The rows leave at once; a refusal brings them back.
    func archive(_ ids: [String], title: String? = nil) async {
        guard !ids.isEmpty else { return }
        do {
            let answer: ArchiveAnswerDTO = try await ChatsWire.ask("POST", "/api/chat-archive", json: ["ids": ids])
            withAnimation(Motion.snappy) {
                ChatStore.shared.dropArchived(Set((answer.archived ?? []).map(\.id)))
                for one in answer.waiting ?? [] { counts.waiting = (counts.waiting ?? [:]).merging([one.id: one.why ?? "working"]) { _, new in new } }
            }
            let undoable = !(answer.archived ?? []).isEmpty && answer.group != nil
            let waits = (answer.waiting ?? []).map(\.id)
            ActionNotices.shared.show(ArchiveWords.archived(answer), action: undoable || !waits.isEmpty ? "Undo" : nil) {
                Task { await self.undo(group: undoable ? answer.group : nil, waits: waits) }
            }
            await changed()
        } catch {
            let name = title.map { "“\($0)”" } ?? ArchiveWords.chats(ids.count)
            ActionNotices.shared.show("Could not archive \(name).", action: "Try again", failed: true) {
                Task { await self.archive(ids, title: title) }
            }
        }
    }

    private func undo(group: String?, waits: [String]) async {
        do {
            if let group { let _: AnyAnswer = try await ChatsWire.ask("POST", "/api/chat-archive/undo", json: ["id": group]) }
            ChatStore.shared.letBack()
            for id in waits { let _: AnyAnswer = try await ChatsWire.ask("POST", "/api/chat-archive/keep", json: ["id": id]) }
            await changed()
        } catch {
            ActionNotices.shared.show("Could not undo that.", action: "Try again", failed: true) {
                Task { await self.undo(group: group, waits: waits) }
            }
        }
    }

    /// A chat that was going to leave when its reply ends stays.
    func keep(_ id: String) async {
        let before = counts.waiting
        withAnimation(Motion.snappy) { counts.waiting?[id] = nil }
        do {
            let _: AnyAnswer = try await ChatsWire.ask("POST", "/api/chat-archive/keep", json: ["id": id])
            await changed()
        } catch {
            counts.waiting = before
            ActionNotices.shared.show("Could not undo that.", action: "Try again", failed: true) { Task { await self.keep(id) } }
        }
    }

    /// Bring chats back. Answers whether it worked. `quiet`: the screen shows it itself.
    @discardableResult
    func restore(_ ids: [String], title: String? = nil, quiet: Bool = false) async -> Bool {
        do {
            let answer: ArchiveRestoredDTO = try await ChatsWire.ask("POST", "/api/chat-archive/restore", json: ["ids": ids])
            ChatStore.shared.letBack()
            if !quiet {
                ActionNotices.shared.show(ArchiveWords.restored(answer), action: "Undo") { Task { await self.archive(ids, title: title) } }
            }
            await changed()
            return true
        } catch {
            ActionNotices.shared.show(title.map { "Could not restore “\($0)”." } ?? "Could not bring them back.", action: "Try again", failed: true) {
                Task { await self.restore(ids, title: title, quiet: quiet) }
            }
            return false
        }
    }
}

// MARK: - A notice with something to press

/// The capsule at the foot of the screen that says what just happened and can take it back. One at a time.
@Observable
final class ActionNotices {
    static let shared = ActionNotices()

    struct Notice: Identifiable {
        let id = UUID()
        var text: String
        var action: String?
        var symbol: String
        var failed = false
        var run: () -> Void
    }

    private(set) var now: Notice?
    @ObservationIgnored private var leaving: Task<Void, Never>?

    func show(_ text: String, action: String? = nil, symbol: String = "archivebox", failed: Bool = false, seconds: Double = 8,
              run: @escaping () -> Void = {}) {
        leaving?.cancel()
        withAnimation(Motion.snappy) { now = Notice(text: text, action: action, symbol: failed ? "exclamationmark.circle" : symbol, failed: failed, run: run) }
        UIAccessibility.post(notification: .announcement, argument: action.map { "\(text) \($0) is available." } ?? text)
        // VoiceOver takes longer to reach the button than a finger does.
        let time = UIAccessibility.isVoiceOverRunning ? max(20, seconds) : seconds
        leaving = Task {
            try? await Task.sleep(for: .seconds(time))
            if !Task.isCancelled { withAnimation(Motion.snappy) { self.now = nil } }
        }
    }

    func press() {
        guard let notice = now else { return }
        leaving?.cancel()
        withAnimation(Motion.snappy) { now = nil }
        notice.run()
    }

    func clear() {
        leaving?.cancel()
        now = nil
    }
}

struct ActionNoticePill: View {
    let notice: ActionNotices.Notice

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: notice.symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(notice.failed ? Palette.danger : Palette.inkDim)
                .accessibilityHidden(true)
            Text(notice.text)
                .font(KFont.ui(15, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action = notice.action {
                Button { Haptics.tap(); ActionNotices.shared.press() } label: {
                    Text(action)
                        .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(Palette.goldText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("notice-action")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, notice.action == nil ? 18 : 12)
        .padding(.vertical, notice.action == nil ? 14 : 5)
        .frame(maxWidth: 520)
        .kGlass(RoundedRectangle(cornerRadius: 27, style: .continuous), tint: Palette.glassTintStrong)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

extension View {
    /// The notice on a pushed page, where the tab bar (which carries it on Home) is hidden.
    /// `covering`: the page is over the whole window, so the wide layout's own notice is behind it.
    func actionNotice(bottom: CGFloat = 6, covering: Bool = false) -> some View { modifier(ActionNoticeFoot(bottom: bottom, covering: covering)) }
}

private struct ActionNoticeFoot: ViewModifier {
    let bottom: CGFloat
    let covering: Bool
    @Environment(AppRouter.self) private var router: AppRouter?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            // The wide layout draws its notices once, over the detail column.
            if let notice = ActionNotices.shared.now, covering || router?.regular != true {
                ActionNoticePill(notice: notice).id(notice.id).padding(.horizontal, 16).padding(.bottom, bottom)
            }
        }
    }
}
