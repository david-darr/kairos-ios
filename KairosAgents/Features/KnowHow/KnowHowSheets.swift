import SwiftUI
import UIKit

/// The open card: a bottom drawer (boards Phone-card-*) that also holds the editor and the question before forgetting.
struct KnowHowCardSheet: View {
    let open: KnowHowOpen

    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    private let store = KnowHowStore.shared
    @State private var cardID: String?
    /// The editor's text, and what it started from (to tell what changed elsewhere).
    @State private var draft: KnowHowDraft?
    @State private var base = KnowHowDraft()
    @State private var revision = 0
    /// The desktop's copy, when it changed while the person was editing.
    @State private var theirs: KnowHowDraft?
    @State private var forgetting = false
    @State private var busy = false
    @State private var problem: String?
    @State private var access: Bot?
    @State private var started = false

    private var card: KnowHowCardDTO? { cardID.flatMap { store.card($0) } }

    var body: some View {
        FittedSheet(estimate: 560) {
            VStack(alignment: .leading, spacing: 14) {
                if draft != nil {
                    editor
                } else if let card {
                    reading(card)
                }
                if let problem {
                    Text(problem).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.danger)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 12)
        }
        .onAppear(perform: start)
        .sheet(isPresented: $forgetting) {
            if let card {
                KnowHowQuestion(title: "Forget “\(card.title)”?",
                                detail: "The card is deleted, and Kairos won’t learn it again. You can’t undo this.",
                                other: card.status == "retired" ? nil : "Retire instead", confirm: "Forget",
                                otherAction: { act(card, "retire") },
                                action: { forget(card) })
            }
        }
        .fullScreenCover(item: $access) { bot in BotPanelView(bot: bot, tab: .access) }
        .interactiveDismissDisabled(draft != nil && draft != base)
    }

    private func start() {
        guard !started else { return }
        started = true
        switch open {
        case .card(let id): cardID = id
        case .edit(let id), .conflict(let id):
            cardID = id
            if let card = store.card(id) { edit(card) }
            if case .conflict = open {
                draft?.steps[0] += " and save it"
                Task { await save() }
            }
        case .forget(let id):
            cardID = id
            // A sheet over a sheet needs the first one up.
            Task { try? await Task.sleep(for: .milliseconds(700)); forgetting = true }
        case .write: draft = KnowHowDraft()
        case .more, .forgetAll: break
        }
    }

    private func edit(_ card: KnowHowCardDTO) {
        base = KnowHowDraft(card)
        draft = base
        revision = card.revision
        theirs = nil
        problem = nil
    }

    // MARK: Reading

    @ViewBuilder
    private func reading(_ card: KnowHowCardDTO) -> some View {
        let botName = KnowHowFace.botName(card)
        HStack(spacing: 12) {
            KnowHowFace(card: card, size: 34)
            Text(card.title).font(KFont.ui(20, .semibold, relativeTo: .title3)).foregroundStyle(Palette.ink)
        }
        callout(card, botName: botName)
        if let when = card.whenToUse, !when.isEmpty {
            Text(when).font(KFont.ui(16)).foregroundStyle(Palette.inkDim).fixedSize(horizontal: false, vertical: true)
        }
        SectionLabel(text: "Steps")
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(card.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1).").font(KFont.ui(15.5, .semibold)).foregroundStyle(Palette.goldText)
                        .frame(width: 18, alignment: .leading)
                    Text(step).font(KFont.ui(15.5)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if let gotchas = card.gotchas, !gotchas.isEmpty {
            SectionLabel(text: "Watch out for")
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(gotchas.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.goldText).frame(width: 18, alignment: .leading)
                        Text(KnowHowWords.shown(line)).font(KFont.ui(15.5)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        VStack(alignment: .leading, spacing: 3) {
            Text(KnowHowWords.learned(card, botName: botName))
            Text(KnowHowWords.result(card))
            Text(KnowHowWords.audience(card, botName: botName))
            if let tools = card.tools, !tools.isEmpty { Text("Works with \(tools.joined(separator: ", "))") }
            if card.sourceOpen == true, let chat = card.source.ref {
                Button("Open the chat") {
                    router.sheet = nil
                    router.push(.chat(chat), on: .home)
                }
                .font(KFont.ui(14, .semibold, relativeTo: .footnote))
                .foregroundStyle(Palette.goldText)
                .frame(minHeight: 44)
            }
        }
        .font(KFont.ui(13.5, relativeTo: .footnote))
        .foregroundStyle(Palette.inkFaint)

        HStack(spacing: 8) {
            footer("Forget", look: .forget) { forgetting = true }
            switch card.status {
            case "retired":
                footer("Restore", look: .gold) { act(card, "restore") }
            case "waiting":
                footer("Edit") { edit(card) }
                footer("Approve", look: .gold) { act(card, "approve") }
            default:
                footer("Retire") { act(card, "retire") }
                footer("Edit") { edit(card) }
            }
        }
        .disabled(busy)
        .padding(.top, 10)
    }

    @ViewBuilder
    private func callout(_ card: KnowHowCardDTO, botName: String?) -> some View {
        switch card.status {
        case "waiting":
            KnowHowCallout(title: "Waiting for your OK",
                           line: card.needsApproval == true
                               ? "It read a web page, an email or a file while learning this. Nothing uses the card until you approve it."
                               : "Nothing uses the card until you approve it.")
        case "private":
            let name = botName ?? "its bot"
            KnowHowCallout(tone: .plain, title: "Only \(name) uses this", line: "\(name) keeps what it learns to itself.",
                           action: card.botId.flatMap { id in ChatStore.shared.bots.first { $0.id == id } } == nil ? nil : "Change") {
                access = card.botId.flatMap { id in ChatStore.shared.bots.first { $0.id == id } }
            }
        case "retired":
            KnowHowCallout(tone: .plain, title: "Retired", line: "Kept here, but nothing uses it.")
        default:
            if card.lastResult == "failed" {
                KnowHowCallout(tone: .red, title: "It didn’t work last time", line: "Still in use. The mark goes away the next time it works.")
            } else if card.lastResult == "corrected" {
                KnowHowCallout(title: "You corrected this last time", line: "Your correction is on the card now.")
            }
        }
    }

    nonisolated private enum Footer { case plain, forget, gold }

    private func footer(_ title: String, look: Footer = .plain, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(KFont.ui(16, .semibold))
                .foregroundStyle(look == .gold ? ChatsAccent.ink : look == .forget ? Palette.danger : Palette.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(look == .gold ? ChatsAccent.fill : Palette.ink.opacity(0.08), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }

    private func act(_ card: KnowHowCardDTO, _ action: String) {
        busy = true
        Task {
            defer { busy = false }
            let result = await store.act(card, action)
            problem = result.problem
            if action == "approve" {
                // Joined to a card already there: that one opens.
                if let fresh = result.card { cardID = fresh.id }
            } else if result.card != nil {
                dismiss()
            }
        }
    }

    private func forget(_ card: KnowHowCardDTO) {
        Task {
            if let failed = await store.forget(card) { problem = failed } else { dismiss() }
        }
    }

    // MARK: Editing

    private var writing: Bool { cardID == nil }

    private func binding(_ path: WritableKeyPath<KnowHowDraft, String>, limit: Int) -> Binding<String> {
        Binding(get: { draft?[keyPath: path] ?? "" }, set: { draft?[keyPath: path] = String($0.prefix(limit)) })
    }

    @ViewBuilder
    private var editor: some View {
        Text(writing ? "Write a card" : "Edit card").font(KFont.ui(20, .semibold, relativeTo: .title3)).foregroundStyle(Palette.ink)
        if let theirs {
            KnowHowCallout(title: "This card changed while you were editing",
                           line: KnowHowWords.changedLine(KnowHowWords.changed(from: base, to: theirs)))
        }
        SectionLabel(text: "Title")
        field(binding(\.title, limit: KnowHowDraft.titleLimit), prompt: "What it does",
              now: theirs.flatMap { $0.title == base.title ? nil : $0.title }) { draft?.title = $0 }
        SectionLabel(text: "When to use it")
        field(binding(\.when, limit: KnowHowDraft.whenLimit), prompt: "What someone asks for",
              now: theirs.flatMap { $0.when == base.when ? nil : $0.when }) { draft?.when = $0 }
        lines(\.steps, title: "Steps", add: "Add a step", most: KnowHowDraft.maxSteps, numbered: true)
        lines(\.gotchas, title: "Watch out for", add: "Add a warning", most: KnowHowDraft.maxGotchas, numbered: false)
        HStack(spacing: 8) {
            if theirs != nil {
                footer("Keep the new one") { if let card { edit(card); draft = nil } }
                footer("Save mine", look: .gold) { Task { await save() } }
            } else {
                footer("Cancel") { if writing { dismiss() } else { draft = nil; problem = nil } }
                footer("Save", look: .gold) { Task { await save() } }
                    .disabled(draft?.canSave != true)
                    .opacity(draft?.canSave == true ? 1 : 0.5)
            }
        }
        .disabled(busy)
        .padding(.top, 10)
    }

    private func field(_ text: Binding<String>, prompt: String, now: String?, use: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(prompt, text: text, axis: .vertical)
                .font(KFont.ui(15.5))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(now == nil ? Palette.line : Palette.gold, lineWidth: 1))
            if let now {
                HStack(alignment: .firstTextBaseline) {
                    Text("Now: \(now.isEmpty ? "(removed)" : now)")
                        .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    Spacer(minLength: 8)
                    Button("Use this") { use(now) }
                        .font(KFont.ui(14, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Palette.goldText)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    /// Steps and warnings: numbered or marked lines, dragged by their handle to reorder, removed with the cross.
    @ViewBuilder
    private func lines(_ path: WritableKeyPath<KnowHowDraft, [String]>, title: String, add: String, most: Int, numbered: Bool) -> some View {
        SectionLabel(text: title)
        ForEach(Array((draft?[keyPath: path] ?? []).indices), id: \.self) { index in
            let before = base[keyPath: path]
            let after = theirs?[keyPath: path]
            let changed: String? = after.flatMap { list in
                let new = index < list.count ? list[index] : ""
                let old = index < before.count ? before[index] : ""
                return new == old ? nil : new
            }
            HStack(alignment: .top, spacing: 4) {
                Group {
                    if numbered { Text("\(index + 1).") } else { Image(systemName: "exclamationmark.circle") }
                }
                .font(KFont.ui(15, .semibold))
                .foregroundStyle(Palette.goldText)
                .frame(width: 24, height: 44, alignment: .leading)
                field(Binding(get: {
                    let list = draft?[keyPath: path] ?? []
                    return index < list.count ? list[index] : ""
                }, set: { value in
                    guard index < (draft?[keyPath: path].count ?? 0) else { return }
                    draft?[keyPath: path][index] = String(value.prefix(KnowHowDraft.lineLimit))
                }), prompt: numbered ? "Step" : "Warning", now: changed) { value in
                    guard index < (draft?[keyPath: path].count ?? 0) else { return }
                    draft?[keyPath: path][index] = value
                }
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.inkFaint)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
                    .draggable("\(numbered ? "s" : "g")\(index)")
                    .accessibilityLabel("Drag to reorder")
                    .accessibilityAction(named: "Move up") { move(path, from: index, to: index - 1) }
                    .accessibilityAction(named: "Move down") { move(path, from: index, to: index + 1) }
                Button {
                    draft?[keyPath: path].remove(at: index)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.inkFaint)
                        .frame(width: 32, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Remove")
            }
            .dropDestination(for: String.self) { items, _ in
                guard let item = items.first, item.first == (numbered ? "s" : "g"), let from = Int(item.dropFirst()) else { return false }
                move(path, from: from, to: index)
                return true
            }
        }
        if (draft?[keyPath: path].count ?? 0) < most {
            Button(add, systemImage: "plus") { draft?[keyPath: path].append("") }
                .font(KFont.ui(14.5, .semibold, relativeTo: .subheadline))
                .foregroundStyle(Palette.goldText)
                .frame(minHeight: 44)
        }
    }

    private func move(_ path: WritableKeyPath<KnowHowDraft, [String]>, from: Int, to: Int) {
        guard var list = draft?[keyPath: path], list.indices.contains(from), list.indices.contains(to), from != to else { return }
        list.insert(list.remove(at: from), at: to)
        withAnimation(Motion.snappy) { draft?[keyPath: path] = list }
    }

    private func save() async {
        guard let draft, draft.canSave else { return }
        busy = true
        defer { busy = false }
        problem = nil
        switch await store.save(draft, id: cardID, revision: revision) {
        case .done(let card):
            cardID = card.id
            self.draft = nil
            theirs = nil
        case .changed(let now):
            // The person's text stays; the next save is against the copy they have now been shown.
            theirs = KnowHowDraft(now)
            revision = now.revision
        case .failed(let words):
            problem = words
        }
    }
}

/// Forget one, or everything: focus is not on the deleting button.
struct KnowHowQuestion: View {
    let title: String
    let detail: String
    let other: String?
    let confirm: String
    let otherAction: () -> Void
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet(estimate: 340) {
            VStack(spacing: 16) {
                SheetTitle(title: title, detail: detail)
                if let other {
                    PillButton(title: other, wide: true) { dismiss(); otherAction() }
                }
                PillButton(title: confirm, look: .danger, wide: true) {
                    Haptics.thud()
                    dismiss()
                    action()
                }
                QuietButton(title: "Cancel") { dismiss() }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }
}

/// The ••• sheet: learning on or off, export, forget everything.
struct KnowHowMore: View {
    let export: () -> Void
    let forgetAll: () -> Void
    private let store = KnowHowStore.shared
    @State private var problem: String?

    var body: some View {
        FittedSheet(estimate: 300) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsGroup {
                    Toggle(isOn: Binding(get: { store.status?.learn ?? false }, set: { on in
                        Task { problem = await store.setLearn(on) }
                    })) {
                        Text("Learn from finished work").font(KFont.ui(16)).foregroundStyle(Palette.ink)
                    }
                    .tint(Palette.gold)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    ActionRow(title: "Export all cards", symbol: "square.and.arrow.up", action: export)
                    ActionRow(title: "Forget everything", symbol: "trash", tone: .danger, action: forgetAll)
                }
                if let problem {
                    Text(problem).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.danger)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 30)
            .padding(.bottom, 16)
        }
    }
}

/// The system share sheet for the exported file.
struct KnowHowShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
