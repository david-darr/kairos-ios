import SwiftUI

// What a seat opens in Kip's sheet: only the thing itself, as lines (spec.md, "Minimal, and every state"). Each reads the app's own
// routes, the same ones the desktop's panel reads; nothing here changes anything.

nonisolated enum KipThing: Hashable, Sendable {
    case calendar, mail, tasks, vault, files
    case mailItem(String), task(String), note(String), document(String)
    /// A bot's own conversation. The prompt bar writes to it while it is open.
    case bot(String)
    /// What only the talk opens: a week from its first day ("" is this one), the chats with these words, one chat, the to-do list, the bots.
    case week(String), chats(String), chat(String), todo, bots
    /// Just what a look-up found ("mail", "notes" or "chats"), and one mail as the talk names it.
    case found(String, [KipRow]), letter(KipLetter)

    /// The seat it belongs to.
    var seat: String {
        switch self {
        case .calendar: "calendar"
        case .mail, .mailItem: "mail"
        case .tasks, .task: "tasks"
        case .vault, .note: "vault"
        case .files, .document: "files"
        case .bot(let id): "bot:" + id
        case .week: "calendar"
        case .chats, .chat: "chats"
        case .todo: "tasks"
        case .bots: "bots"
        case .found(let kind, _): kind == "notes" ? "vault" : kind
        case .letter: "mail"
        }
    }

    static func of(_ seat: KipSeat) -> KipThing? {
        switch seat.id {
        case "calendar": .calendar
        case "mail": .mail
        case "tasks": .tasks
        case "vault": .vault
        case "files": .files
        default: seat.isBot ? .bot(String(seat.id.dropFirst(4))) : nil
        }
    }
}

/// What a thing holds once it is read.
nonisolated struct KipContent: Sendable, Equatable {
    struct Line: Identifiable, Equatable, Sendable {
        var id: String
        var title: String
        var note = ""
        var tail = ""
        var opens: KipThing?
        /// A bot's own character beside its name.
        var face: String?
    }

    var title = ""
    var under = ""
    var text = ""
    var lines: [Line] = []
    var none = "Nothing here."
}

@MainActor
enum KipReads {
    static func read(_ thing: KipThing, day: Date) async throws -> KipContent {
        guard !Connection.shared.usesSampleData else { return KipThingSamples.content(thing, day: day) }
        guard let client = Connection.shared.client else { throw APIError.notPaired }
        switch thing {
        case .calendar:
            let from = Calendar.current.startOfDay(for: day), to = Calendar.current.date(byAdding: .day, value: 1, to: from) ?? from
            return KipContent(lines: dayLines(try await client.calendarEvents(start: from, end: to), day: from), none: "Nothing on this day.")
        case .mail:
            let read = try await client.mailTriage()
            return KipContent(lines: mailLines(read.items), none: read.generatedAt == nil ? "Your mail has not been read yet." : "Nothing needs your attention.")
        case .mailItem(let id):
            guard let item = mailRows(try await client.mailTriage().items).first(where: { $0.id == id })?.item else { throw APIError.unreadable("mail") }
            return mail(item)
        case .tasks:
            return KipContent(lines: BotKnowWireLossy.routines(try await client.botRoutines()).map(taskLine), none: "No automations yet.")
        case .task(let id):
            return task(try await client.botRoutine(id))
        case .vault:
            let nodes = (try await client.vaultGraph().nodes ?? []).sorted { ($0.mtime ?? 0) > ($1.mtime ?? 0) }.prefix(60)
            return KipContent(lines: nodes.map { .init(id: $0.id, title: $0.name ?? $0.id, note: $0.folder ?? "", opens: .note($0.id)) }, none: "No notes yet.")
        case .note(let path):
            let note = try await client.vaultNote(path: path)
            return KipContent(title: String((path.split(separator: "/").last ?? "Note").prefix(120)).replacingOccurrences(of: ".md", with: ""), text: note.content ?? "")
        case .files:
            return KipContent(lines: try await client.docsList().documents.prefix(60).map { .init(id: $0.id, title: $0.title?.string ?? "Untitled", note: "Document", opens: .document($0.id)) },
                              none: "No files yet.")
        case .document(let id):
            let document = try await client.docsGet(id)
            return KipContent(title: document.title?.string ?? "Untitled", text: document.content?.string ?? "")
        case .bot: return KipContent()
        case .week(let start):
            let first = CalendarWire.localDay(start) ?? Calendar.current.startOfDay(for: day)
            let end = Calendar.current.date(byAdding: .day, value: 7, to: first) ?? first
            return weekContent(try await client.calendarEvents(start: first, end: end), from: first)
        case .chats(let find):
            return chatsContent(try await client.chatSessions(), find: find)
        case .chat(let id):
            let chat = try await client.chatSession(id)
            return chatContent(chat.title, (chat.messages ?? []).map { ($0.role, $0.content, $0.displayOnly == true || $0.workResult == true || $0.kind != nil) })
        case .todo:
            return todoContent(try await client.calendarNotes())
        case .bots:
            return botsContent(ChatStore.shared.bots)
        case .found(let kind, let rows):
            return foundContent(kind, rows)
        case .letter(let mail):
            return letterContent(mail)
        }
    }

    /// The rows as they came: a note or a chat opens, a mail is read on its own line.
    static func foundContent(_ kind: String, _ rows: [KipRow]) -> KipContent {
        let lines = rows.map { row in
            KipContent.Line(id: row.id, title: kind == "mail" ? sender(row.mail?.from) : row.title ?? "Untitled",
                            note: kind == "mail" ? row.mail?.subject ?? row.title ?? "" : row.note ?? "",
                            opens: kind == "notes" ? .note(row.id) : kind == "chats" ? .chat(row.id) : row.mail.map { .letter($0) })
        }
        return KipContent(title: kind.capitalized, lines: lines, none: "Nothing was found.")
    }

    static func letterContent(_ mail: KipLetter) -> KipContent {
        KipContent(title: mail.subject ?? "No subject", under: [sender(mail.from), mail.date ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    static func weekContent(_ events: [CalEventDTO], from first: Date) -> KipContent {
        let lines = (0..<7).flatMap { offset -> [KipContent.Line] in
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: first) else { return [] }
            let name = day.formatted(.dateTime.weekday(.abbreviated).day())
            return dayLines(events, day: day).map { var line = $0; line.id += "-\(offset)"; line.note = [name, line.note].joined(separator: " · "); return line }
        }
        return KipContent(title: "This week", lines: lines, none: "Nothing in these seven days.")
    }

    static func chatsContent(_ rows: [ChatSessionRowDTO], find: String) -> KipContent {
        let wanted = find.trimmingCharacters(in: .whitespaces).lowercased()
        let lines = rows.filter { $0.agentId == nil && (wanted.isEmpty || ($0.title ?? "").lowercased().contains(wanted)) }
            .sorted { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }.prefix(60)
            .map { row in KipContent.Line(id: row.id, title: row.title ?? "New chat", tail: row.updatedAt.map { ChatFormat.listTime(Date(timeIntervalSince1970: $0)) } ?? "", opens: .chat(row.id)) }
        return KipContent(title: "Chats", lines: lines, none: wanted.isEmpty ? "No chats yet." : "No chat has those words in its name.")
    }

    /// What was said, never the steps between.
    static func chatContent(_ title: String?, _ messages: [(role: String?, text: String?, hidden: Bool)]) -> KipContent {
        let said = messages.compactMap { message -> String? in
            guard !message.hidden, message.role == "user" || message.role == "assistant", let text = message.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return message.role == "user" ? "**You:** " + text : text
        }
        return KipContent(title: title ?? "Chat", text: said.suffix(20).joined(separator: "\n\n"), none: "Nothing said here yet.")
    }

    static func todoContent(_ notes: [CalNoteDTO]) -> KipContent {
        let lines = notes.filter { $0.completed != true }.prefix(60).map { KipContent.Line(id: $0.id, title: $0.text ?? "Untitled", tail: String(($0.dueDate ?? "").prefix(10))) }
        return KipContent(title: "To do", lines: Array(lines), none: "Nothing left to do.")
    }

    static func botsContent(_ bots: [Bot]) -> KipContent {
        KipContent(title: "Bots", lines: bots.filter { !$0.isKip && $0.members.isEmpty }.map { .init(id: $0.id, title: $0.name, opens: .bot($0.id), face: $0.id) }, none: "No bots yet.")
    }

    static func dayLines(_ events: [CalEventDTO], day: Date) -> [KipContent.Line] {
        let from = Calendar.current.startOfDay(for: day), to = Calendar.current.date(byAdding: .day, value: 1, to: from) ?? from
        let rows = events.enumerated().compactMap { index, event -> (at: Date, all: Bool, line: KipContent.Line)? in
            guard let start = event.start else { return nil }
            let all = event.allDay == true || CalendarWire.isDateOnly(start), zone = event.timeZone ?? TimeZone.current.identifier
            guard let at = all ? CalendarWire.localDay(String(start.prefix(10))) : CalendarWire.instant(start, naiveZone: zone), at < to else { return nil }
            let end = event.end.flatMap { all ? nil : CalendarWire.instant($0, naiveZone: zone) }
            // One that began earlier still counts while it lasts.
            guard at >= from || all || (end ?? at) > from else { return nil }
            var when = all ? "All day" : at.formatted(date: .omitted, time: .shortened)
            if let end, end > at { when += " to " + end.formatted(date: .omitted, time: .shortened) }
            return (at, all, .init(id: "\(event.id?.string ?? "")-\(index)", title: event.title ?? "Untitled",
                                   note: [when, event.location ?? ""].filter { !$0.isEmpty }.joined(separator: " · "), tail: event.completed == true ? "Done" : ""))
        }
        return rows.sorted { $0.all != $1.all ? $0.all : $0.at < $1.at }.map(\.line)
    }

    static func sender(_ from: String?) -> String {
        let text = from ?? "", name = text.prefix { $0 != "<" }.trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        return !name.isEmpty ? name : text.isEmpty ? "Someone" : text.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
    }

    static func mailRows(_ items: [MailTriageItemDTO]) -> [(id: String, item: MailTriageItemDTO)] {
        items.enumerated().map { ("\($0.offset)|\($0.element.from ?? "")|\($0.element.subject ?? "")", $0.element) }
    }

    static func mailLines(_ items: [MailTriageItemDTO]) -> [KipContent.Line] {
        mailRows(items).map { .init(id: $0.id, title: sender($0.item.from), note: $0.item.subject ?? "No subject", opens: .mailItem($0.id)) }
    }

    static func mail(_ item: MailTriageItemDTO) -> KipContent {
        KipContent(title: item.subject ?? "No subject", under: [sender(item.from), item.date ?? ""].filter { !$0.isEmpty }.joined(separator: ", "), text: item.reason ?? "")
    }

    static func next(_ routine: BotRoutineDTO) -> String {
        guard routine.enabled != false else { return "Off" }
        guard let raw = routine.nextRunAt, let at = CalendarWire.instant(raw, naiveZone: "UTC"), at > Date() else { return "On" }
        return Calendar.current.isDateInToday(at) ? at.formatted(date: .omitted, time: .shortened) : at.formatted(.dateTime.weekday(.abbreviated).day())
    }

    static func taskLine(_ routine: BotRoutineDTO) -> KipContent.Line {
        .init(id: routine.id, title: routine.name ?? "Automation", note: routine.sentence ?? "", tail: next(routine), opens: .task(routine.id))
    }

    static func task(_ routine: BotRoutineDTO) -> KipContent {
        KipContent(title: routine.name ?? "Automation", under: [routine.sentence ?? "", "Next: " + next(routine)].filter { !$0.isEmpty }.joined(separator: " · "),
                   text: routine.instructions ?? "")
    }
}

nonisolated enum BotKnowWireLossy {
    static func routines(_ answer: BotRoutineListDTO) -> [BotRoutineDTO] { (answer.routines ?? []).compactMap(\.value) }
}

/// Made-up things for the sample desktop.
@MainActor
enum KipThingSamples {
    static func content(_ thing: KipThing, day: Date) -> KipContent {
        switch thing {
        case .calendar:
            Calendar.current.component(.day, from: day) % 3 == 0 ? KipContent(none: "Nothing on this day.")
                : KipContent(lines: [.init(id: "1", title: "Route check", note: "3:00 PM to 3:45 PM"), .init(id: "2", title: "Dinner with Sam", note: "7:00 PM")])
        case .mail:
            KipContent(lines: [.init(id: "1", title: "Alex Reed", note: "Can I see the route today?", opens: .mailItem("1")), .init(id: "2", title: "Sam Lee", note: "Saturday, still on?", opens: .mailItem("2")),
                               .init(id: "3", title: "Wilhelmina Oosterhuis-Vandenberg", note: "Your offer for the garden, second version with the wall and the pear tree"),
                               .init(id: "4", title: "City Library", note: "Two books are due on Friday")])
        case .mailItem: KipContent(title: "Can I see the route today?", under: "Alex Reed, 2:10", text: "Asks for the route before five, to show it to the others.")
        case .tasks: KipContent(lines: [.init(id: "1", title: "Weekly report", note: "Every Friday at 16:00", tail: "Fri 1", opens: .task("1")), .init(id: "2", title: "Morning note", note: "Every day at 7:30", tail: "7:30")])
        case .task: KipContent(title: "Weekly report", under: "Every Friday at 16:00", text: "Gather what was finished this week and write it as one page.")
        case .vault: KipContent(lines: [.init(id: "1", title: "Garden", note: "Home", opens: .note("1")), .init(id: "2", title: "Ideas for spring", note: "Home", opens: .note("1"))])
        case .note: KipContent(title: "Garden", text: "Start in March if the ground is dry. Keep the old pear tree.\n\nAsk about care for the first two years.")
        case .files: KipContent(lines: [.init(id: "1", title: "Ride plan", note: "Document", opens: .document("1")), .init(id: "2", title: "Packing list", note: "Document", opens: .document("1"))])
        case .document: KipContent(title: "Ride plan", text: "Meet at **nine** by the bridge.\n\n- Spare tubes\n- Water\n- The long way back")
        case .bot: KipContent()
        case .week: KipContent(title: "This week", lines: [.init(id: "1", title: "Route check", note: "Mon 4 · 3:00 PM to 3:45 PM"), .init(id: "2", title: "Dinner with Sam", note: "Sat 9 · 7:00 PM")])
        case .chats: KipContent(title: "Chats", lines: [.init(id: "1", title: "Raised beds plan", tail: "2:10", opens: .chat("1")), .init(id: "2", title: "Route for Saturday", tail: "Mon", opens: .chat("2"))])
        case .chat: KipContent(title: "Raised beds plan", text: "**You:** What goes in the west bed?\n\nSeedlings on Wednesday, after the compost.")
        case .todo: KipContent(title: "To do", lines: [.init(id: "1", title: "Buy seed potatoes"), .init(id: "2", title: "Call about the pear tree", tail: "2027-01-08")])
        case .bots: KipReads.botsContent(ChatStore.shared.bots)
        case .found(let kind, let rows): KipReads.foundContent(kind, rows)
        case .letter(let mail): KipReads.letterContent(mail)
        }
    }

#if DEBUG
    /// The made-up held step as a desktop sends it once allowed.
    static func allowed(_ state: String) -> PendingRequest? {
        let text = ["running": "It is being done now.", "waiting": "It waits for an open window, which makes the change.", "done": "Done once, as you allowed.",
                    "failed": "It was not sent: the address was refused."][state] ?? ""
        guard var card = try? KJSON.decode(BotCardDTO.self, from: SampleBackend.heldStep) else { return nil }
        card.status = "allowed"
        card.waiting = false
        card.became = BotCardBecameDTO(state: state, text: text)
        return TranscriptParsing.request(card: card)
    }
#endif
}

/// The thing in the sheet.
struct KipThingView: View {
    let thing: KipThing
    /// The day Kip asked for.
    var startDay: Date? = nil
    let open: (KipThing) -> Void
    /// The person scrolled or pressed here: the talk does not put something else in its place.
    var touched: () -> Void = {}
    @State private var content: KipContent?
    @State private var problem: String?
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var tries = 0

    private struct Asked: Hashable { var thing: KipThing; var day: Date; var tries: Int }

    var body: some View {
        VStack(spacing: 0) {
            if case .bot(let id) = thing {
                let bot = ChatStore.shared.botChat(id).bot
                HStack(spacing: 10) {
                    BotFace(bot: bot, size: 30).accessibilityHidden(true)
                    Text(bot.name).font(KFont.display(26, relativeTo: .title2)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            if thing == .calendar { KipDays(day: $day).padding(.horizontal, 14).padding(.bottom, 6) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if case .bot(let id) = thing { KipBotLines(chat: ChatStore.shared.botChat(id)) } else { read }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(isBot ? .bottom : .top)
            .onScrollPhaseChange { _, phase in if phase == .interacting { touched() } }
            // More than fits fades at the lower edge.
            .mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.95), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
        }
        .task(id: startDay) { if let startDay { day = startDay } }
        .task(id: Asked(thing: thing, day: day, tries: tries)) {
            guard !isBot else { return }
            problem = nil
            do {
                let fresh = try await KipReads.read(thing, day: day)
                guard !Task.isCancelled else { return }
                content = fresh
            } catch {
                guard !Task.isCancelled else { return }
                content = nil
                problem = APIError.plain(error)
            }
        }
    }

    private var isBot: Bool { if case .bot = thing { true } else { false } }

    @ViewBuilder
    private var read: some View {
        if let problem {
            Text(problem).font(KFont.ui(15)).foregroundStyle(Palette.inkDim).padding(.top, 8)
            Button("Try again") { tries += 1 }.font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink).frame(minHeight: 44)
        } else if let content {
            if !content.title.isEmpty {
                Text(content.title).font(KFont.display(28, relativeTo: .title2)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            }
            if !content.under.isEmpty { Text(content.under).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim).padding(.top, 2) }
            if !content.text.isEmpty { MarkdownText(text: content.text, streaming: false).padding(.top, 12) }
            if content.title.isEmpty, content.lines.isEmpty { Text(content.none).font(KFont.ui(15)).foregroundStyle(Palette.inkDim).padding(.top, 8) }
            KipLines(rows: content.lines) { line in
                HStack(spacing: 10) {
                    if let id = line.face { BotFace(bot: ChatStore.shared.bot(id), size: 26).accessibilityHidden(true) }
                    KipLineView(title: line.title, note: line.note, tail: line.tail, press: line.opens.map { next in { open(next) } })
                }
            }
        } else {
            ProgressView().tint(Palette.inkDim).frame(maxWidth: .infinity).padding(.top, 30)
        }
    }
}

/// The seven days of the week that is shown, from the day weeks begin where the person lives; a swipe changes the week.
private struct KipDays: View {
    @Binding var day: Date

    private var days: [Date] {
        let calendar = Calendar.current, week = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week) }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { one in
                let on = Calendar.current.isDate(one, inSameDayAs: day)
                Button { Haptics.select(); day = one } label: {
                    VStack(spacing: 5) {
                        Text(one, format: .dateTime.weekday(.narrow)).font(KFont.ui(12, relativeTo: .caption)).foregroundStyle(Palette.inkDim)
                        Text(one, format: .dateTime.day())
                            .font(KFont.ui(16, .semibold))
                            .foregroundStyle(on ? Palette.ground : Palette.ink)
                            .frame(minWidth: 34, minHeight: 32)
                            .background { if on { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.ink) } }
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(one.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) * 1.5,
                  let next = Calendar.current.date(byAdding: .day, value: value.translation.width < 0 ? 7 : -7, to: day) else { return }
            withAnimation(Motion.gentle) { day = next }
        })
    }
}

/// A bot's conversation as lines: what was said, and what is being said now.
private struct KipBotLines: View {
    let chat: BotChatState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(chat.transcript.suffix(40)) { entry in
                switch entry.kind {
                case .mine: if !entry.text.isEmpty { UserLine(text: entry.text).frame(maxWidth: .infinity, alignment: .trailing) }
                case .theirs: if !entry.text.isEmpty { MarkdownText(text: entry.text, streaming: entry.running) }
                default: EmptyView()
                }
            }
            if chat.phase == .loaded, chat.transcript.isEmpty { Text("Nothing said here yet.").font(KFont.ui(15)).foregroundStyle(Palette.inkDim) }
            // An approval or a question of this bot is answered here, on the chat's own card.
            ForEach(chat.cards) { request in
                RequestCard(request: request, onChoice: { chat.answer(request, choice: $0) }, onRespond: { chat.respond(request, answers: $0, skip: $1) }).id(request.id)
            }
            if chat.isBusy { BotStatusLine(text: chat.turn?.request != nil ? "Waiting for your yes" : chat.statusLine ?? "Working", waiting: chat.turn?.request != nil) }
        }
        .task { await chat.load() }
        .readsWhileOpen(chat)
    }
}
