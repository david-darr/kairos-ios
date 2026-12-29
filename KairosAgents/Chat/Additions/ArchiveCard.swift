import SwiftUI

/// The list a conversation proposes to archive (P-Archive-card and its states). Nothing moves until Apply.
struct ArchiveCard: View {
    let batchID: String
    /// Around closing the open list: the chat brings the card's top into view first (true), and settles after (false).
    var closing: (Bool) -> Void = { _ in }
    let openArchived: () -> Void

    @State private var view: ArchiveBatchDTO?
    @State private var read = false
    @State private var unreadable = false
    @State private var left: Set<String> = []
    @State private var expanded = false
    /// "apply", "cancel" or "undo" while it runs.
    @State private var going: String?
    @State private var failed: (act: String, line: String)?

    private var card: ArchiveWords.Card { ArchiveWords.card(view, left: left) }
    private var items: [ArchiveBatchDTO.Item] { view?.items ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            if unreadable {
                head("exclamationmark.circle", Palette.danger, "Could not read this list", "Nothing changed")
                Palette.line.frame(height: 1)
                buttons { CardButton(title: "Try again") { Task { await load() } } }
            } else if !read {
                head("archivebox", Palette.goldText, "Reading the list", "")
            } else if let failed {
                head("exclamationmark.circle", Palette.danger, title(failed: failed.act), failed.line)
                Palette.line.frame(height: 1)
                buttons {
                    CardButton(title: "Cancel") { withAnimation(Motion.snappy) { self.failed = nil } }
                    CardButton(title: "Try again", gold: true) { act(failed.act) }
                }
            } else {
                head(card.symbol, tone, going == "apply" ? "Archiving \(ArchiveWords.chats(card.chosen))" : card.title, going == "apply" ? "" : card.sub)
                if card.state == "preview" { preview }
                if card.state == "applied" { applied }
            }
        }
        .background(Palette.surfaceRaised.opacity(0.6), in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(card.state == "preview" && read && failed == nil && !unreadable ? Palette.needs : Palette.line, lineWidth: 1))
        .animation(Motion.snappy, value: expanded)
        .animation(Motion.snappy, value: card)
        .animation(Motion.snappy, value: going)
        .task(id: ChatArchive.shared.changes) { if going == nil { await load() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("archive-card")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }
    private var tone: Color { card.state == "applied" ? Palette.success : card.state == "gone" || card.state == "cancelled" ? Palette.inkDim : Palette.goldText }

    private func title(failed act: String) -> String {
        act == "undo" ? "Could not bring them back" : act == "cancel" ? "Could not cancel" : "Could not archive"
    }

    private func head(_ symbol: String, _ color: Color, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 13) {
            Group {
                if going == "apply" { ProgressView().controlSize(.small).tint(Palette.goldText) }
                else { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(color) }
            }
            .frame(width: 36, height: 36)
            .background(Palette.ink.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink)
                if !sub.isEmpty { Text(sub).font(KFont.ui(14, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var preview: some View {
        ForEach(ArchiveWords.groups(items)) { group in
            Palette.line.frame(height: 1)
            groupRow(group)
            if expanded {
                ForEach(group.items) { item in
                    Palette.line.frame(height: 1)
                    itemRow(item)
                }
            }
        }
        notes
        Palette.line.frame(height: 1)
        buttons {
            CardButton(title: "Cancel", busy: going == "cancel") { act("cancel") }
            CardButton(title: "Apply", gold: true) { act("apply") }.disabled(card.chosen == 0).opacity(card.chosen == 0 ? 0.5 : 1)
        }
        Button { Haptics.tap(); if expanded { Task { await close() } } else { expanded = true } } label: {
            Text(expanded ? "Show less" : "Show all \(items.count)")
                .font(KFont.ui(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.goldText)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .padding(.top, -8)
        .padding(.bottom, 4)
        .accessibilityIdentifier("archive-show-all")
    }

    @ViewBuilder
    private var notes: some View {
        if !card.notes.isEmpty {
            Palette.line.frame(height: 1)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(card.notes, id: \.self) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: note.symbol).font(.system(size: 13, weight: .medium)).frame(width: 16).accessibilityHidden(true)
                        Text(note.text).font(KFont.ui(15, relativeTo: .subheadline)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Palette.inkDim)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
        }
    }

    @ViewBuilder
    private var applied: some View {
        notes
        Palette.line.frame(height: 1)
        buttons {
            CardButton(title: "Open Archived", action: openArchived)
            if card.canUndo { CardButton(title: "Undo", symbol: "arrow.uturn.backward", busy: going == "undo") { act("undo") } }
        }
    }

    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 10) { content() }.padding(13).disabled(going != nil)
    }

    private func groupRow(_ group: ArchiveWords.Group) -> some View {
        let chosen = group.items.filter { !left.contains($0.id) }.count
        return Button {
            Haptics.select()
            let ids = group.items.map(\.id)
            if chosen > 0 { left.formUnion(ids) } else { left.subtract(ids) }
        } label: {
            HStack(spacing: 12) {
                PickTick(on: chosen == group.items.count, part: chosen > 0 && chosen < group.items.count)
                Text(group.name).font(KFont.ui(16.5, relativeTo: .body)).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 6)
                Text(chosen == group.items.count ? "\(chosen)" : "\(chosen) of \(group.items.count)")
                    .font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).monospacedDigit()
            }
            .padding(.horizontal, 15)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.99))
        .accessibilityLabel("\(group.name), \(chosen) of \(group.items.count) chosen")
    }

    private func itemRow(_ item: ArchiveBatchDTO.Item) -> some View {
        let on = !left.contains(item.id)
        return Button {
            Haptics.select()
            if on { left.insert(item.id) } else { left.remove(item.id) }
        } label: {
            HStack(spacing: 12) {
                PickTick(on: on)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title ?? "Chat").font(KFont.ui(16, relativeTo: .body)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(ArchiveWords.itemLine(item)).font(KFont.ui(14, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 31)
            .padding(.trailing, 14)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.99))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Reading and acting

    private var path: String { "/api/chat-archive/batches/\(ChatsWire.part(batchID))" }

    private func load() async {
        do {
            let next: ArchiveBatchDTO = try await ChatsWire.ask("GET", path)
            withAnimation(read ? Motion.snappy : nil) { view = next; read = true; unreadable = false }
        } catch {
            guard !Task.isCancelled else { return }
            // Asked for so long ago that the desktop has let it go.
            if ChatsWire.isMissing(error) { view = nil; read = true; unreadable = false } else if !read { unreadable = true }
        }
    }

    /// The open list is many screens tall. Closed from its foot, the chat would be left far below its own end, so the
    /// card's top is on screen before it closes.
    private func close() async {
        guard expanded else { return }
        closing(true)
        try? await Task.sleep(for: .milliseconds(120))
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { expanded = false }
        try? await Task.sleep(for: .milliseconds(60))
        closing(false)
    }

    private func act(_ what: String) {
        Haptics.tap()
        failed = nil
        going = what
        Task {
            await close()
            do {
                let next: ArchiveBatchDTO = try await ChatsWire.ask("POST", "\(path)/\(what)", json: what == "apply" ? ["leave": Array(left)] : [:])
                withAnimation(Motion.snappy) { view = next; going = nil }
                if what != "cancel" {
                    Haptics.success()
                    ChatStore.shared.letBack()
                    await ChatArchive.shared.changed()
                }
            } catch {
                going = nil
                // Used, undone or cancelled somewhere else since: show what it is now.
                if case .server(let status, _)? = error as? APIError, status == 404 || status == 409 { await load() }
                else { withAnimation(Motion.snappy) { failed = (what, ChatsWire.refusal(error) ?? "Nothing changed") } }
            }
        }
    }
}

struct CardButton: View {
    let title: String
    var symbol: String? = nil
    var gold = false
    var busy = false
    let action: () -> Void

    var body: some View {
        Button { action() } label: {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) }
                Text(title).font(KFont.ui(16, .medium)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .opacity(busy ? 0 : 1)
            .overlay { if busy { ProgressView().controlSize(.small).tint(Palette.ink) } }
            .foregroundStyle(gold ? ChatsAccent.ink : Palette.ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background { if gold { Capsule().fill(ChatsAccent.fill) } else { Capsule().fill(Palette.ink.opacity(0.05)).overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1)) } }
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }
}
