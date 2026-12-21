import SwiftUI

// Kip's page, Today (iPhone board K-Page): what is next on the calendar, his reminders with New reminder, and what
// he has going. It shows only when the desktop answers Kip's reminders (GET /api/front-desk/reminders; 404 while
// the feature is off), so an older desktop keeps the page as it was.

nonisolated struct KipReminderDTO: Decodable, Sendable, Identifiable {
    var id: String
    var title: String
    var whenLabel: String?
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
}

@Observable
final class KipTodayModel {
    /// nil until read, or for good on a desktop without reminders: the Today tab shows only with a list.
    private(set) var reminders: [KipReminderDTO]?
    private(set) var next: KipEvent?
    private(set) var fullAccess: Bool?
    var problem: String?

    var available: Bool { reminders != nil }

    func load(sample: Bool) async {
        if sample {
            reminders = [KipReminderDTO(id: "a", title: "Send the report", whenLabel: "Friday · 17:00"),
                         KipReminderDTO(id: "b", title: "Call the bike shop", whenLabel: "Saturday · 10:00")]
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
        guard let client = Connection.shared.client else { return }
        do {
            try await client.call("POST", "/api/front-desk/reminders/\(reminder.id)/done", json: [:])
            reminders?.removeAll { $0.id == reminder.id }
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
            HStack(spacing: 8) {
                chip("Here")
                if let count = model.reminders?.count { chip(count == 1 ? "1 reminder" : "\(count) reminders") }
                if model.fullAccess == true { chip("Full access") }
            }
            .frame(maxWidth: .infinity)
            if let next = model.next { nextUp(next) }
            reminders
            if let run, run.status == .processing { going(run) }
            if let problem = model.problem {
                Text(problem).font(KFont.ui(13.5)).foregroundStyle(Palette.danger)
            }
        }
        .sheet(isPresented: $adding) { KipReminderSheet(model: model) }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(KFont.ui(12.5, .medium)).foregroundStyle(Palette.inkDim)
            .padding(.horizontal, 10).frame(height: 26)
            .background(Palette.ink.opacity(0.08), in: Capsule())
    }

    private func label(_ text: String) -> some View {
        Text(text).font(KFont.ui(12, .semibold)).tracking(1).foregroundStyle(Palette.inkFaint)
    }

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
                .background(Palette.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                if (model.reminders ?? []).isEmpty {
                    Text("No reminders.").font(KFont.ui(14.5)).foregroundStyle(Palette.inkFaint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                ForEach(model.reminders ?? []) { reminder in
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
