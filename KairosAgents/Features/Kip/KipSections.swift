import SwiftUI

// Memory, Connections and Activity on Kip's page: Kip small at the left with his words beside him, four plain words in a row, and the
// lines of the one that is chosen (spec.md). What is read and changed goes through the stores the app already has; a longer
// page (About you, what Kip may read, usage, automations) opens as the app shows it today.

/// Kip small at the left, his line and words beside him, the four words, and what stands under them.
private struct KipAside<Content: View>: View {
    let bot: Bot
    let words: KipSaying
    let tabs: [String]
    @Binding var tab: String
    let small: Bool
    let face: (CGRect) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    KipTable(bot: bot, mood: words.mood, amber: words.amber, face: face)
                        .frame(width: 118)
                    KipWordsView(words: words, beside: true)
                }
                if !small {
                    ViewThatFits(in: .horizontal) {
                        row.fixedSize()
                        ScrollView(.horizontal) { row }.scrollIndicators(.hidden)
                    }
                    .padding(.horizontal, -9)
                    .padding(.top, 12)
                    content.padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }

    private var row: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { one in
                Button { Haptics.select(); withAnimation(Motion.gentle) { tab = one } } label: {
                    Text(one)
                        .font(KFont.ui(15, one == tab ? .semibold : .regular, relativeTo: .subheadline))
                        .foregroundStyle(one == tab ? Palette.ink : Palette.inkDim)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(one == tab ? .isSelected : [])
            }
        }
        .lineLimit(1)
    }
}

/// Nothing, a failure, or still reading: one quiet line.
private struct KipQuiet: View {
    let load: BotsLiveLoad
    let none: String
    let again: () -> Void

    var body: some View {
        switch load {
        case .failed:
            VStack(alignment: .leading, spacing: 0) {
                Text("This could not be read.").font(KFont.ui(15)).foregroundStyle(Palette.inkDim)
                Button("Try again", action: again).font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink).frame(minHeight: 44)
            }
            .padding(.top, 10)
        case .idle, .loading:
            ProgressView().tint(Palette.inkDim).frame(maxWidth: .infinity).padding(.top, 24)
        default:
            Text(none).font(KFont.ui(15)).foregroundStyle(Palette.inkDim).padding(.top, 10)
        }
    }
}

/// What Kip remembers.
struct KipMemory: View {
    let bot: Bot
    let words: KipSaying
    let small: Bool
    let face: (CGRect) -> Void
    let open: (BotsRoute) -> Void

    nonisolated enum Group: String, CaseIterable { case you = "You", people = "People", projects = "Projects", work = "How you work" }

    @State private var tab = Group.you.rawValue
    @State private var forget: Forget?

    private struct Forget: Identifiable { var note: BotKnowNoteDTO; var hash: String; var id: String { note.id } }
    private var live: BotsKnowledgeLive { .shared }
    private var sample: Bool { Connection.shared.usesSampleData }

    /// Which of the four a note's heading belongs to. A heading nobody knows is about the person.
    nonisolated static func group(_ section: String?) -> Group {
        let name = (section ?? "").lowercased()
        if ["people", "person", "contact", "family", "team"].contains(where: name.contains) { return .people }
        if ["project", "this work", "plan"].contains(where: name.contains) { return .projects }
        if ["prefer", "correction", "how ", "style", "rule", "habit"].contains(where: name.contains) { return .work }
        return .you
    }

    private var notes: [BotKnowNoteDTO] {
        let all = sample ? Self.madeUp : live.notes(bot.id)
        return all.filter { Self.group($0.section).rawValue == tab }
    }

    var body: some View {
        KipAside(bot: bot, words: words, tabs: Group.allCases.map(\.rawValue), tab: $tab, small: small, face: face) {
            if notes.isEmpty {
                KipQuiet(load: sample ? .loaded : live.shown("memory|" + bot.id), none: "Nothing here yet.") { Task { await live.loadMemory(bot.id, force: true) } }
            }
            KipLines(rows: notes) { note in
                // The desktop keeps some notes itself: those cannot be forgotten here.
                let own = note.protected == true
                KipLineView(title: note.text ?? "", tail: own ? "" : "Forget", acts: !own, press: own ? nil : {
                    if sample { forget = Forget(note: note, hash: "") } else if let hash = live.memory[bot.id]?.index?.hash { forget = Forget(note: note, hash: hash) }
                })
            }
            if live.undos[bot.id] != nil {
                Button("Undo") { live.undoRemove(bot.id) }.font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink).frame(minHeight: 44)
            }
            Palette.line.frame(height: 1).padding(.top, 8)
            KipLineView(title: "All of his memory", note: "Add a note, turn memory off, About you") { open(.settings(bot.id, .memory)) }
        }
        .task(id: BotsKnowledgeLive.connectionKey) {
            // Without this the store belongs to no desktop, and a real one would be read for ever.
            live.followConnection()
            if !sample { await live.loadMemory(bot.id) }
        }
        .sheet(item: $forget) { one in
            ConfirmSheet(title: "Forget this?", detail: one.note.text ?? "", confirm: "Forget") {
                if !sample { live.removeNote(bot.id, one.note, hash: one.hash) }
            }
        }
    }

    private static let madeUp = [
        BotKnowNoteDTO(id: "1", section: "Notes", text: "You live near the old bridge and ride to work when it is dry."),
        BotKnowNoteDTO(id: "2", section: "Notes", text: "Your weekly report is due on Friday."),
        BotKnowNoteDTO(id: "3", section: "People", text: "Sam rides with you on Saturdays."),
        BotKnowNoteDTO(id: "4", section: "About this work", text: "The garden plan starts in March."),
        BotKnowNoteDTO(id: "5", section: "Preferences", text: "Short answers first, the details after.")]
}

/// What Kip can reach.
struct KipConnections: View {
    let bot: Bot
    let words: KipSaying
    let small: Bool
    /// The model that thinks for him now.
    let model: String
    let face: (CGRect) -> Void
    let openModel: () -> Void
    /// Kip's settings, where his access is.
    let openAccess: () -> Void

    @State private var tab = "Apps"
    private var live: KipLive { .shared }

    private struct Row: Identifiable { var id: String; var title: String; var note = ""; var tail = "" }

    private static let kinds = [("mail", "Mail"), ("calendar", "Calendar"), ("files", "Files"), ("contacts", "Contacts")]

    private var apps: [Row] {
        live.shownAccess.map { account in
            let on = Self.kinds.filter { account.switches?[$0.0] == true }.map(\.1)
            return Row(id: KipLive.accessKey(account), title: account.address ?? "An account", note: on.isEmpty ? "He reads nothing here" : "He reads " + on.joined(separator: ", ").lowercased(),
                       tail: account.error?.isEmpty == false ? "Sign in again" : "Connected")
        }
    }

    private var devices: [Row] {
        [Row(id: "desk", title: "Your computer", note: "Kip runs there", tail: WaitingText.shared.away(sample: Connection.shared.usesSampleData) ? "Away" : "Connected"),
         Row(id: "this", title: Device.isPad ? "This iPad" : "This iPhone", tail: "Connected")]
    }

    private var may: [Row] {
        let accounts = live.shownAccess
        let kinds = Self.kinds.map { kind in
            let count = accounts.filter { $0.switches?[kind.0] == true }.count
            return Row(id: kind.0, title: "Read your \(kind.1.lowercased())", tail: count == 0 ? "No" : count == 1 ? "Yes" : "\(count) accounts")
        }
        return kinds + (live.shownCompanion?.fullAccess.map { [Row(id: "full", title: "Full access", tail: $0 ? "On" : "Off")] } ?? [])
    }

    var body: some View {
        KipAside(bot: bot, words: words, tabs: ["Apps", "Devices", "Models", "What Kip may do"], tab: $tab, small: small, face: face) {
            switch tab {
            case "Devices": KipLines(rows: devices) { KipLineView(title: $0.title, note: $0.note, tail: $0.tail) }
            case "Models": KipLineView(title: model, note: "Thinks for Kip in this conversation", tail: "Change", acts: true, press: openModel)
            case "What Kip may do":
                KipLines(rows: may) { KipLineView(title: $0.title, tail: $0.tail) }
                Palette.line.frame(height: 1)
                KipLineView(title: "Change what Kip may do", note: "You can take access away here. Giving more happens on your computer.") { openAccess() }
            default:
                if apps.isEmpty { KipQuiet(load: live.accessLoad, none: "No accounts yet. Connect one on your computer.") { Task { await live.loadAccess() } } }
                KipLines(rows: apps) { KipLineView(title: $0.title, note: $0.note, tail: $0.tail) }
            }
        }
        .task { await live.loadAll(sample: Connection.shared.usesSampleData) }
    }
}

/// What Kip did, does and will do.
struct KipActivity: View {
    let bot: Bot
    let words: KipSaying
    let small: Bool
    let model: KipPageModel
    let face: (CGRect) -> Void
    let open: (BotsRoute) -> Void
    let openLine: (KipPageModel.Line) -> Void
    let openTask: (KipThing) -> Void

    @State private var tab = "Today"
    @State private var tasks: KipContent?
    @State private var usage: [ModelUsageGroup]?
    @State private var problem = false

    var body: some View {
        KipAside(bot: bot, words: words, tabs: ["Today", "Running now", "Automations", "Usage"], tab: $tab, small: small, face: face) {
            switch tab {
            case "Running now": work(model.now, none: "Nothing is running.")
            case "Automations":
                if let tasks {
                    if tasks.lines.isEmpty { Text(tasks.none).font(KFont.ui(15)).foregroundStyle(Palette.inkDim).padding(.top, 10) }
                    KipLines(rows: tasks.lines) { line in
                        KipLineView(title: line.title, note: line.note, tail: line.tail, press: line.opens.map { thing in { openTask(thing) } })
                    }
                    Palette.line.frame(height: 1)
                    KipLineView(title: "All automations", note: "Add one, change one, run one now") { open(.routines(bot.id)) }
                } else { waits }
            case "Usage":
                if let usage {
                    if usage.isEmpty { Text("No plan to show.").font(KFont.ui(15)).foregroundStyle(Palette.inkDim).padding(.top, 10) }
                    KipLines(rows: usage) { group in
                        KipLineView(title: group.name, note: group.hourReset.map { "New hours at " + $0.formatted(date: .omitted, time: .shortened) } ?? "",
                                    tail: [group.hour.map { "5-hour \(Int($0.rounded()))%" }, group.week.map { "Week \(Int($0.rounded()))%" }].compactMap(\.self).joined(separator: "\n"))
                    }
                    Palette.line.frame(height: 1)
                    KipLineView(title: "What Kip used") { open(.settings(bot.id, .usage)) }
                } else { waits }
            default:
                work(model.today, none: "Nothing done yet today.")
                Palette.line.frame(height: 1).padding(.top, 4)
                KipLineView(title: "All of his activity") { open(.activity(bot.id)) }
            }
        }
        .task(id: tab) { await read() }
    }

    private func work(_ rows: [KipPageModel.Line], none: String) -> some View {
        VStack(spacing: 0) {
            if rows.isEmpty { Text(none).font(KFont.ui(15)).foregroundStyle(Palette.inkDim).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10) }
            KipLines(rows: rows) { line in KipLineView(title: line.title, note: line.note, tail: line.tail, press: line.thread == nil ? nil : { openLine(line) }) }
        }
    }

    @ViewBuilder
    private var waits: some View {
        if problem { KipQuiet(load: .failed(""), none: "") { Task { await read() } } } else { ProgressView().tint(Palette.inkDim).frame(maxWidth: .infinity).padding(.top, 24) }
    }

    private func read() async {
        problem = false
        do {
            switch tab {
            case "Automations": tasks = try await KipReads.read(.tasks, day: Date())
            case "Usage": usage = try await ChatStore.shared.loadModelUsage()
            default: await model.load()
            }
        } catch {
            if !Task.isCancelled { problem = true }
        }
    }
}
