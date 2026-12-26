import SwiftUI
#if DEBUG
import os
#endif

// Where a conversation is, for every kind of chat (Chats, bots and Kip, rooms): it keeps the newest words in view only
// while the person is at the end, never moves the place of someone reading higher up, and shows the scroll-down button.

/// What is in the conversation, as far as scrolling cares. `growth` changes when the newest entry gets longer.
nonisolated struct ChatFollowStamp: Equatable, Sendable {
    var count: Int
    var first: String?
    var last: String?
    /// The newest entry is the person's own.
    var mine: Bool
    var growth: Int
}

@Observable
final class ChatFollow {
    /// Close enough to the end that new words keep it in view.
    private(set) var near = true
    /// The end is wanted: true until the person scrolls away from it. A long reply arriving is not scrolling away.
    private(set) var following = true
    /// The first entry that arrived while the person was reading higher up ("2 new").
    private(set) var unseenFrom: Int?

    /// How far the end is, in points.
    @ObservationIgnored private var distance: CGFloat = 0
    @ObservationIgnored private var offset: CGFloat = 0
    /// Left far below its own last row, on an empty page: a jump measured against guessed heights that came out shorter.
    /// A short conversation is not that: it never scrolled.
    private var past: Bool { distance < -140 && offset > 1 }
    /// A finger is on the conversation, or it still glides from one.
    @ObservationIgnored private var byHand = false
    /// A jump is under way: the places it passes say nothing about what the person wants.
    @ObservationIgnored private var jumping = false
    @ObservationIgnored private var jumpNumber = 0
    /// The end of the conversation is drawn. Rows go blank when a lazy list is left past its last one: only this tells.
    @ObservationIgnored fileprivate var endDrawn = false
    /// The newest entry.
    @ObservationIgnored fileprivate var last: String?
    @ObservationIgnored fileprivate var proxy: ScrollViewProxy?

    static let end = "end"

    #if DEBUG
    init() { ChatRowCount.places += 1 }
    deinit { ChatRowCount.places -= 1 }
    #endif

    // MARK: How much is built

    /// So many entries are built at once, the newest first. Earlier ones follow when somebody gets to the top.
    static let page: Int = {
        #if DEBUG
        let asked = UserDefaults.standard.integer(forKey: "kChatPage")
        if asked > 0 { return asked }
        #endif
        return 60
    }()
    /// The first entry built. nil until something is there.
    private(set) var from: String?
    /// Every entry's id, in order. nil where the whole conversation is always built. It names what it reads (`[chat] in`):
    /// with the screen itself in it, the screen and this would hold each other for good.
    @ObservationIgnored fileprivate var ids: (() -> [String])?
    /// What stays where it is while earlier rows come in above: the row that was first, or the end for somebody at the end
    /// (a conversation shorter than the screen).
    @ObservationIgnored fileprivate var held: (id: String, anchor: UnitPoint)?
    @ObservationIgnored private var top: CGFloat = .infinity

    func shown<Entry>(_ all: [Entry], id: (Entry) -> String) -> ArraySlice<Entry> {
        let start = from.flatMap { from in all.firstIndex { id($0) == from } } ?? max(0, all.count - Self.page)
        return all[start...]
    }

    /// Nothing earlier waits to be built: only then does a chat offer to read earlier messages from the desktop.
    func showsAll<Entry>(_ all: [Entry], id: (Entry) -> String) -> Bool { shown(all, id: id).startIndex == all.startIndex }

    /// Holds the start, so a new message never takes the oldest row away under somebody reading it. At the end it moves back
    /// to a full page: a chat opens with what this phone had saved, and the rest arrives a moment later.
    fileprivate func pin() {
        guard let all = ids?(), !all.isEmpty else { return }
        let page = max(0, all.count - Self.page)
        if let from, let at = all.firstIndex(of: from), at <= page || !following { return }
        if from != all[page] { from = all[page] }
    }

    /// Back at the end after reading far up, or after a search went far back: the newest page again. Every row built is laid
    /// out again for each word that arrives, so a long chat would stay slow until it was opened again.
    private func trim() {
        guard following, near, !byHand, !jumping, let from, let all = ids?(), let at = all.firstIndex(of: from),
              at < all.count - 2 * Self.page else { return }
        held = (id: Self.end, anchor: .bottom)
        self.from = all[all.count - Self.page]
        note("one page again")
    }

    /// The top is reached: the page before it, with the row that was first kept in its place.
    private func earlier(within reach: CGFloat = 40) {
        guard top < reach, !byHand, !jumping, let from, let all = ids?(), let at = all.firstIndex(of: from), at > 0 else { return }
        jumpNumber += 1
        let number = jumpNumber
        jumping = true
        let hold = following ? (id: Self.end, anchor: UnitPoint.bottom) : (id: from, anchor: UnitPoint.top)
        held = hold
        self.from = all[max(0, at - Self.page)]
        note("earlier rows")
        Task {
            for _ in 0..<2 {
                try? await Task.sleep(for: .milliseconds(30))
                guard number == jumpNumber else { return }
                proxy?.scrollTo(hold.id, anchor: hold.anchor)
            }
            held = nil
            jumping = false
        }
    }

    /// An entry somebody jumps to is built first, with a few before it.
    private func reveal(_ id: String) -> Bool {
        guard let from, let all = ids?(), let at = all.firstIndex(of: id), let start = all.firstIndex(of: from), at < start else { return false }
        held = nil
        self.from = all[max(0, at - 10)]
        return true
    }

    /// The longest way a jump glides. Further than this it goes straight there: gliding past rows that were never drawn,
    /// while a reply grows under them, hung the app (F8).
    static let glide: CGFloat = 1200

    #if DEBUG
    /// What moved the conversation, for the tap checks (Tools/screenshots.sh keeps it next to each recording).
    private static let trace = Logger(subsystem: "app.kairos-agents.follow", category: "chat")
    #endif

    private func note(_ what: String) {
        #if DEBUG
        let line = "\(what) distance \(Int(distance)) following \(following) byHand \(byHand) jumping \(jumping)"
        Self.trace.notice("\(line, privacy: .public)")
        #endif
    }

    var showsButton: Bool { !near && !following }

    // MARK: Moving

    func toEnd(_ proxy: ScrollViewProxy, animated: Bool = true) {
        following = true
        unseenFrom = nil
        go(to: Self.end, anchor: .bottom, proxy, animated: animated)
    }

    /// To one entry (a search match). The end is not wanted any more, unless this lands near it.
    func toEntry(_ id: String, anchor: UnitPoint, _ proxy: ScrollViewProxy) {
        following = false
        let new = reveal(id)
        go(to: id, anchor: anchor, proxy, animated: !new)
    }

    /// To the first words of the first new reply. It is seen then: the next tap goes to the end, not back to these words.
    func toNew(_ id: String, _ proxy: ScrollViewProxy) {
        unseenFrom = nil
        toEntry(id, anchor: .top, proxy)
    }

    /// Rows far away have only a guessed height until they are drawn, so one jump can stop short. It is asked again until
    /// it is really there.
    private func go(to id: String, anchor: UnitPoint, _ proxy: ScrollViewProxy, animated: Bool) {
        let animated = animated && abs(distance) < Self.glide
        held = nil
        jumpNumber += 1
        let number = jumpNumber
        jumping = true
        note("jump to \(id), glides \(animated)")
        if animated {
            withAnimation(Motion.snappy) { proxy.scrollTo(id, anchor: anchor) }
        } else {
            proxy.scrollTo(id, anchor: anchor)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(animated ? 450 : 30))
            var before = CGFloat.infinity
            for turn in 0..<15 {
                guard number == jumpNumber else { return }
                if id == Self.end ? endDrawn && (abs(distance) <= 20 || turn > 3 && distance <= 20 && !past) : abs(distance - before) < 1 { break }
                before = distance
                // Left past the end, asking for the end again changes nothing: go by the newest entry.
                if id == Self.end, !endDrawn || past, turn % 2 == 1, let last { proxy.scrollTo(last, anchor: .bottom) }
                proxy.scrollTo(id, anchor: anchor)
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard number == jumpNumber else { return }
            jumping = false
            if near { following = true }
            if id == Self.end { trim() }
        }
    }

    /// A tall row is about to get much shorter (the open list on a card): its top first, so it is still on screen after.
    func lift(_ id: String) {
        guard let proxy else { return }
        held = nil
        jumpNumber += 1
        jumping = true
        proxy.scrollTo(id, anchor: .top)
    }

    /// It has closed: the end again, or the row where more was said after it.
    func settle(_ id: String) {
        guard let proxy else { return }
        held = nil
        jumpNumber += 1
        let number = jumpNumber
        jumping = true
        Task {
            for _ in 0..<6 {
                guard number == jumpNumber else { return }
                proxy.scrollTo(id == last ? Self.end : id, anchor: .bottom)
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard number == jumpNumber else { return }
            jumping = false
            if near { following = true }
        }
    }

    // MARK: What happened

    func changed(_ old: ChatFollowStamp, _ new: ChatFollowStamp, _ proxy: ScrollViewProxy) {
        // The first read is not news: the chat opens at its end (defaultScrollAnchor), with nothing to move.
        guard old.count > 0 else { return }
        if new.count > old.count, new.last == old.last {
            // Earlier messages came in above. The button that asked for them can be tapped while it is not quite at the top.
            if let unseen = unseenFrom { unseenFrom = unseen + new.count - old.count }
            earlier(within: 120)
            return
        }
        if new.last != old.last || new.count != old.count {
            if new.mine && new.last != old.last || following {
                if !byHand { toEnd(proxy) }
            } else if new.count > old.count, unseenFrom == nil {
                unseenFrom = old.count
            }
        } else if following, !byHand, !jumping {
            proxy.scrollTo(Self.end, anchor: .bottom)
        }
    }

    func moved(from old: Place, to new: Place, _ proxy: ScrollViewProxy) {
        distance = new.distance
        offset = new.offset
        top = new.top
        if top < 40, old.top != new.top { earlier() }
        if past, following, !jumping, !byHand {
            note("past the end")
            toEnd(proxy, animated: false)
            return
        }
        if abs(new.offset - old.offset) > 60 { note("moved \(Int(old.offset)) to \(Int(new.offset)), the end was \(Int(old.distance)) away") }
        let isNear = new.distance < JumpToLatest.showsAfter
        if isNear {
            // Back at the end only by going down to it: a conversation that got shorter for a moment is not a wish to follow.
            if !jumping, !following, new.offset > old.offset { following = true; note("following again") }
            if unseenFrom != nil { unseenFrom = nil }
            // It was at the end, and something under the newest words grew by a little, or the keyboard came up.
            if following, !jumping, !byHand, old.distance <= 20, new.distance > 20, new.offset >= old.offset - 1 {
                proxy.scrollTo(Self.end, anchor: .bottom)
            }
        } else if !jumping, following {
            // Up, or by hand: the person (or VoiceOver, or a tap on the clock) went to read. Otherwise the reply grew,
            // or the keyboard came up, and the end is still wanted.
            if byHand || new.offset < old.offset - 1 {
                following = false
                note("stopped following")
            } else {
                toEnd(proxy, animated: false)
            }
        }
        if near != isNear { near = isNear }
    }

    func touched(_ phase: ScrollPhase) {
        let hand = phase == .tracking || phase == .interacting || phase == .decelerating
        if hand, !byHand {
            // A finger always wins over a jump.
            held = nil
            jumpNumber += 1
            jumping = false
        }
        byHand = hand
        if phase == .idle { earlier() }
    }

    nonisolated struct Place: Equatable, Sendable {
        var distance: CGFloat
        var offset: CGFloat
        /// How far its first row is above the screen.
        var top: CGFloat
    }
}

/// The rows of a conversation: all of them built, none with a guessed height. A lazy list guesses, and while a reply grew
/// under somebody who scrolled up, its guesses and the scroll view moved each other for ever: the app froze (F8). A long
/// chat stays quick because only its newest entries are handed over (`ChatFollow.shown`).
struct ChatColumn<Content: View>: View {
    var spacing: CGFloat = 14
    @ViewBuilder let content: () -> Content

    var body: some View { VStack(alignment: .leading, spacing: spacing) { content() } }
}

/// The entries of a conversation, each drawn again only when it, or what its drawing depends on (`Look`), changed: not for
/// each word of the reply under them. Whatever `content` reads that changes with every word has to come through `look`.
///
/// An equatable row is not enough. SwiftUI asks `==` only once it has worked out the row's type in the background, and until
/// then, up to 24 seconds into a reply on a simulator, every row was drawn again for each word. So a row is handed one object that
/// stays the same while nothing in it changed.
struct ChatRows<Entry: Identifiable & Equatable & Sendable, Look: Equatable & Sendable, Content: View>: View where Entry.ID == String {
    let entries: ArraySlice<Entry>
    let look: (Entry) -> Look
    @ViewBuilder let content: (Entry, Look) -> Content
    /// Here, not in the screen: what it keeps holds the screen, which would never go away.
    @State private var kept = Kept()

    final class Row {
        nonisolated let id: String
        let entry: Entry
        let look: Look
        let content: (Entry, Look) -> Content
        init(_ entry: Entry, _ look: Look, _ content: @escaping (Entry, Look) -> Content) {
            (self.id, self.entry, self.look, self.content) = (entry.id, entry, look, content)
            #if DEBUG
            ChatRowCount.alive += 1
            #endif
        }
        #if DEBUG
        deinit { ChatRowCount.alive -= 1 }
        #endif
    }

    final class Kept {
        private var rows: [String: Row] = [:]

        func rows(_ entries: ArraySlice<Entry>, _ look: (Entry) -> Look, _ content: @escaping (Entry, Look) -> Content) -> [Row] {
            let made = entries.map { entry in
                let now = look(entry)
                if let row = rows[entry.id], row.look == now, row.entry == entry { return row }
                return Row(entry, now, content)
            }
            rows = Dictionary(made.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            return made
        }
    }

    private struct Drawn: View {
        let row: Row

        var body: some View {
            #if DEBUG
            let _ = ChatRowCount.drawn += 1
            #endif
            row.content(row.entry, row.look)
        }
    }

    var body: some View {
        ForEach(kept.rows(entries, look, content), id: \.id) { row in
            Drawn(row: row).id(row.id)
        }
    }
}

/// What a row shows that is not in its entry.
nonisolated struct ChatRowState: Equatable, Sendable {
    /// A reply is being written, so nothing can be edited or tried again.
    var busy: Bool
    var newest: Bool
    var designs: [ChatThumbDesign] = []
}

#if DEBUG
/// How many times a row was drawn, and the screen around a model chat's rows, for the checks.
enum ChatRowCount {
    static var drawn = 0, screens = 0
    /// Rows still held by a conversation: none once its screen is gone.
    nonisolated(unsafe) static var alive = 0
    /// The places kept of open conversations. One that stays after its screen is gone keeps all the screen remembered.
    nonisolated(unsafe) static var places = 0
}
#endif

extension View {
    /// A conversation opens at its end, and a short one sits there.
    ///
    /// While a reply is being written the list is not also pinned to its end whenever its size changes: `followsEnd` keeps
    /// the newest words in view then, and leaves somebody who reads higher up where they are.
    func opensAtEnd(_ anchor: UnitPoint = .bottom, writing: Bool) -> some View {
        defaultScrollAnchor(anchor, for: .initialOffset)
            .defaultScrollAnchor(anchor, for: .alignment)
            .defaultScrollAnchor(writing ? nil : anchor, for: .sizeChanges)
    }

    /// On the ScrollView, inside its ScrollViewReader and before the bars. Its content ends with `ChatFollowEnd(follow:)`.
    /// - ids: every entry's id, for a conversation whose rows come from `follow.shown`. It is kept, so it must not hold the screen.
    /// - replies: how many replies there are from an entry on, and the first one's id.
    func followsEnd(_ follow: ChatFollow, _ proxy: ScrollViewProxy, stamp: ChatFollowStamp, busy: Bool = false,
                    arrived: Bool = false, steps: [StepLine] = [], ids: (() -> [String])? = nil,
                    replies: @escaping (Int) -> [String]) -> some View {
        modifier(ChatFollowModifier(follow: follow, proxy: proxy, stamp: stamp, busy: busy, arrived: arrived, steps: steps,
                                    ids: ids, replies: replies))
    }
}

/// The end of the conversation, after its last row.
struct ChatFollowEnd: View {
    let follow: ChatFollow

    var body: some View {
        Color.clear.frame(height: 1).id(ChatFollow.end)
            .onAppear { follow.endDrawn = true }
            .onDisappear { follow.endDrawn = false }
    }
}

private struct ChatFollowModifier: ViewModifier {
    let follow: ChatFollow
    let proxy: ScrollViewProxy
    let stamp: ChatFollowStamp
    let busy: Bool
    let arrived: Bool
    let steps: [StepLine]
    let ids: (() -> [String])?
    let replies: (Int) -> [String]

    func body(content: Content) -> some View {
        content
            .onAppear { ChatMemory.opened() }
            .onDisappear { ChatMemory.closed() }
            .onScrollPhaseChange { _, phase in follow.touched(phase) }
            .onScrollGeometryChange(for: ChatFollow.Place.self) { geometry in
                .init(distance: (geometry.contentSize.height - geometry.visibleRect.maxY).rounded(),
                      offset: geometry.contentOffset.y.rounded(),
                      top: (geometry.contentOffset.y + geometry.contentInsets.top).rounded())
            } action: { old, new in
                follow.moved(from: old, to: new, proxy)
            }
            .onChange(of: stamp, initial: true) {
                follow.ids = ids
                follow.pin()
            }
            .onChange(of: stamp) { old, new in follow.changed(old, new, proxy) }
            // In the same pass as the rows that came in above, so the place never jumps on screen.
            .onChange(of: follow.from) { if let held = follow.held { proxy.scrollTo(held.id, anchor: held.anchor) } }
            .onChange(of: stamp.last, initial: true) { _, new in
                follow.last = new
                follow.proxy = proxy
            }
            .overlay(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    if follow.showsButton && stamp.count > 0 {
                        let new = follow.unseenFrom.map(replies) ?? []
                        JumpToLatest(streaming: busy, arrived: arrived, newCount: new.count, steps: steps) {
                            if let first = new.first {
                                follow.toNew(first, proxy)
                            } else {
                                follow.toEnd(proxy)
                            }
                        }
                        .padding(.bottom, 12)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .animation(Motion.snappy, value: follow.showsButton)
            }
    }
}
