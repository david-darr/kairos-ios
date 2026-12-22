import SwiftUI

// Kip's page, Today (iPhone board K-Page): what is next on the calendar, his reminders with New reminder, and what
// he has going. It shows only when the desktop answers Kip's reminders (GET /api/front-desk/reminders; 404 while
// the feature is off), so an older desktop keeps the page as it was.

nonisolated struct KipReminderDTO: Decodable, Sendable, Identifiable {
    var id: String
    var title: String
    var whenLabel: String?
    /// It has rung and waits for Done.
    var fired: Bool?
}

nonisolated struct KipRemindersDTO: Decodable, Sendable { var reminders: [KipReminderDTO] }
nonisolated struct KipCompanionDTO: Decodable, Sendable { var fullAccess: Bool? }

struct KipEvent: Equatable {
    var title: String
    var date: Date
    var allDay: Bool
}

extension APIClient {
    /// nil when this desktop has no Kip reminders (404).
    func kipReminders() async throws -> [KipReminderDTO]? {
        let answer: KipRemindersDTO? = try await APIClient.unlessMissing { try await get("/api/front-desk/reminders") }
        return answer?.reminders
    }

    func kipReminderDone(_ id: String) async throws {
        try await call("POST", "/api/front-desk/reminders/\(id)/done", json: [:])
    }

    func kipReminderSnooze(_ id: String, minutes: Int) async throws {
        try await call("POST", "/api/front-desk/reminders/\(id)/snooze", json: ["minutes": minutes])
    }
}

@Observable
final class KipTodayModel {
    /// Kept between openings of his page, so it opens on Today at once.
    static let shared = KipTodayModel()
    @ObservationIgnored private var key = ""
    /// Done here just now: they stay in the list, struck through, until the page is opened again.
    private(set) var finished: [KipReminderDTO] = []
    /// nil until read, or for good on a desktop without reminders: the Today tab shows only with a list.
    private(set) var reminders: [KipReminderDTO]?
    private(set) var next: KipEvent?
    private(set) var fullAccess: Bool?
    var problem: String?

    var available: Bool { reminders != nil }

    func load(sample: Bool) async {
        // Another desktop or account: nothing read for the last one is kept.
        if key != BotsStore.connectionKey {
            key = BotsStore.connectionKey
            (reminders, next, fullAccess) = (nil, nil, nil)
        }
        finished = []
        problem = nil
        if sample {
            reminders = [KipReminderDTO(id: "a", title: "Send the report", whenLabel: "Friday · 17:00"),
                         KipReminderDTO(id: "b", title: "Call the bike shop", whenLabel: "Saturday · 10:00")]
            finished = [KipReminderDTO(id: "c", title: "Water the garden", whenLabel: "This morning")]
            next = KipEvent(title: "Team meeting", date: Date().addingTimeInterval(86_400), allDay: false)
            fullAccess = true
            return
        }
        guard let client = Connection.shared.client else { return }
        do {
            reminders = try await client.kipReminders()
        } catch {
            problem = error.plainWords
        }
        guard reminders != nil else { return }
        let companion: KipCompanionDTO? = try? await client.get("/api/front-desk/companion")
        fullAccess = companion?.fullAccess
        next = await Self.nextEvent(client)
    }

    private static func nextEvent(_ client: APIClient) async -> KipEvent? {
        let now = Date()
        let events = (try? await client.calendarEvents(start: now, end: now.addingTimeInterval(14 * 86_400))) ?? []
        return events.compactMap { dto -> KipEvent? in
            guard dto.completed != true, let title = dto.title, let start = dto.start else { return nil }
            let allDay = dto.allDay == true || CalendarWire.isDateOnly(start)
            let date = allDay ? CalendarWire.localDay(start)
                : CalendarWire.instant(start, naiveZone: dto.timeZone ?? TimeZone.current.identifier)
            guard let date, allDay ? date >= Calendar.current.startOfDay(for: now) : date >= now else { return nil }
            return KipEvent(title: title, date: date, allDay: allDay)
        }
        .min { $0.date < $1.date }
    }

    func done(_ reminder: KipReminderDTO) async {
        do {
            if !Connection.shared.usesSampleData {
                guard let client = Connection.shared.client else { return }
                try await client.kipReminderDone(reminder.id)
            }
            withAnimation(Motion.snappy) {
                reminders?.removeAll { $0.id == reminder.id }
                finished.append(reminder)
            }
            // A repeating one is back with its next time.
            if !Connection.shared.usesSampleData, let list = try? await Connection.shared.client?.kipReminders() {
                withAnimation(Motion.snappy) {
                    reminders = list
                    finished.removeAll { done in list.contains { $0.id == done.id } }
                }
            }
        } catch {
            problem = error.plainWords
        }
    }

    /// `when` is the person's own local date and time, as the desktop reads it.
    func add(title: String, when: Date) async -> Bool {
        guard let client = Connection.shared.client else { return false }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm"
        do {
            try await client.call("POST", "/api/front-desk/reminders", json: ["title": title, "when": format.string(from: when)])
            reminders = try await client.kipReminders()
            return true
        } catch {
            problem = error.plainWords
            return false
        }
    }
}

struct KipTodaySection: View {
    let botID: String
    let model: KipTodayModel
    @State private var adding = false

    private var run: RunState? { ChatStore.shared.botChat(botID).run }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let next = model.next { nextUp(next) }
            reminders
            if let run, run.status == .processing { going(run) }
            if let problem = model.problem {
                Text(problem).font(KFont.ui(13.5)).foregroundStyle(Palette.danger)
            }
        }
        .sheet(isPresented: $adding) { KipReminderSheet(model: model) }
    }

    private func label(_ text: String) -> some View { SectionLabel(text: text).padding(.leading, 4) }

    private func nextUp(_ event: KipEvent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            label("NEXT UP")
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    Text(event.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(KFont.ui(11, .semibold)).foregroundStyle(Palette.goldText)
                    Text(event.date.formatted(.dateTime.day())).font(KFont.ui(22, .semibold)).foregroundStyle(Palette.ink)
                }
                .frame(width: 52, height: 52)
                .background(Palette.gold.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.gold.opacity(0.55), lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                    Text(event.allDay ? "All day" : event.date.formatted(date: .omitted, time: .shortened))
                        .font(KFont.ui(13.5)).foregroundStyle(Palette.inkFaint)
                }
                Spacer(minLength: 0)
            }
            .padding(12).kCard(radius: 22)
        }
    }

    private var reminders: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                label("REMINDERS")
                Spacer()
                Button("New reminder") { adding = true }
                    .font(KFont.ui(14, .medium)).foregroundStyle(Palette.goldText)
            }
            VStack(spacing: 0) {
                if (model.reminders ?? []).isEmpty && model.finished.isEmpty {
                    Text("No reminders.").font(KFont.ui(14.5)).foregroundStyle(Palette.inkFaint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                ForEach(Array((model.reminders ?? []).enumerated()), id: \.element.id) { index, reminder in
                    if index > 0 { RowLine(inset: 54) }
                    HStack(spacing: 12) {
                        Button { Task { await model.done(reminder) } } label: {
                            Image(systemName: "circle").font(.system(size: 20)).foregroundStyle(Palette.goldText)
                                .frame(width: 30, height: 44)
                        }
                        .accessibilityLabel("Done: \(reminder.title)")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reminder.title).font(KFont.ui(15.5)).foregroundStyle(Palette.ink)
                            if let when = reminder.whenLabel {
                                Text(when).font(KFont.ui(13)).foregroundStyle(Palette.inkFaint)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                }
                ForEach(Array(model.finished.enumerated()), id: \.element.id) { index, reminder in
                    if index > 0 || !(model.reminders ?? []).isEmpty { RowLine(inset: 54) }
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Palette.gold)
                            .frame(width: 30, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reminder.title).font(KFont.ui(15.5)).strikethrough().foregroundStyle(Palette.inkFaint)
                            if let when = reminder.whenLabel { Text(when).font(KFont.ui(13)).foregroundStyle(Palette.inkFaint) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Done: \(reminder.title)")
                }
            }
            .kCard(radius: 22)
        }
    }

    private func going(_ run: RunState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            label("KIP HAS GOING")
            HStack(spacing: 10) {
                PulsingDot(color: Palette.working, size: 7)
                Text(run.title.isEmpty ? (run.prompt.isEmpty ? "Working on a reply" : run.prompt) : run.title)
                    .font(KFont.ui(15.5)).foregroundStyle(Palette.ink).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(14).kCard(radius: 22)
        }
    }
}

private struct KipReminderSheet: View {
    let model: KipTodayModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var when = Date().addingTimeInterval(3600)
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New reminder").font(KFont.ui(20, .semibold)).foregroundStyle(Palette.ink)
            TextField("What should Kip remind you of?", text: $title)
                .font(KFont.ui(17)).padding(14).kCard(radius: 18)
            DatePicker("When", selection: $when, in: Date()...)
                .font(KFont.ui(16)).foregroundStyle(Palette.ink)
            Button {
                saving = true
                Task {
                    if await model.add(title: title.trimmingCharacters(in: .whitespacesAndNewlines), when: when) { dismiss() }
                    saving = false
                }
            } label: {
                Text("Add reminder").font(KFont.ui(16.5, .semibold)).foregroundStyle(ChatsAccent.ink)
                    .frame(maxWidth: .infinity, minHeight: 50).background(ChatsAccent.fill, in: Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let problem = model.problem {
                Text(problem).font(KFont.ui(13.5)).foregroundStyle(Palette.danger)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(Palette.ground.ignoresSafeArea())
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
