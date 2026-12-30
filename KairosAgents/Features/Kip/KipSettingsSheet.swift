import SwiftUI

// Kip's settings in the sheet of his page (States 20): Kip is on, then six lines with their value; a line opens its page in the same
// sheet and a swipe back returns. What the app has a whole page for (a voice, a model, the look, instructions, where he reports)
// opens that page: every setting of today's page stays.
//
// The phone never gives Kip more. A stricter choice is saved at once; a looser one says to do it on the computer.

nonisolated enum KipSettingsPage: String, Hashable, Sendable {
    case root = "Kip's settings", details = "Details", behavior = "Behavior", rules = "Your own choice", notices = "Notices", data = "Memory and data", safety = "Safety"
}

/// GET and PATCH /api/front-desk/rules and /safety (services/kip_settings.py). 404 on a desktop without them.
nonisolated struct KipRulesDTO: Decodable, Sendable, Equatable { var kinds: [String: String]? }

nonisolated struct KipSafetyDTO: Decodable, Sendable, Equatable {
    var askBeforeSend: Bool?
    var neverSpend: Bool?
    var neverDelete: Bool?
    var outsideTextIsData: Bool?
}

nonisolated struct KipForgotDTO: Decodable, Sendable { var forgotten: JSONValue? }

extension APIClient {
    func kipRules() async throws -> KipRulesDTO { try await get("/api/front-desk/rules") }
    func kipRule(_ kind: String, _ choice: String) async throws -> KipRulesDTO { try await request("PATCH", "/api/front-desk/rules", json: ["kinds": [kind: choice]]) }
    func kipSafety() async throws -> KipSafetyDTO { try await get("/api/front-desk/safety") }
    func kipSafetySet(_ field: String, _ on: Bool) async throws -> KipSafetyDTO { try await request("PATCH", "/api/front-desk/safety", json: [field: on]) }
    func kipExport() async throws -> Data { try await bytes("/api/front-desk/export") }
    func kipForget() async throws -> KipForgotDTO { try await post("/api/front-desk/forget", json: ["confirm": "forget"]) }
}

/// Kip's own rules and safety switches. A change that could not be saved keeps the old value and says so on its line.
@Observable
final class KipRulesModel {
    static let shared = KipRulesModel()

    private(set) var kinds: [String: String]?
    private(set) var safety: KipSafetyDTO?
    private(set) var busy: Set<String> = []
    /// What went wrong, by the line it belongs to.
    private(set) var problems: [String: String] = [:]
    /// The lines that asked for more than the phone may give.
    private(set) var needsComputer: Set<String> = []
    @ObservationIgnored private var account = ""

    nonisolated static let order = [("read_files", "Read files"), ("edit_files", "Edit files"), ("run_commands", "Run commands"), ("browse_web", "Browse the web"),
                                    ("use_computer", "Use the computer"), ("send_messages", "Send messages"), ("spend_money", "Spend money"), ("delete_forever", "Delete for good")]
    nonisolated static let words = ["auto": "Auto", "ask": "Ask", "never": "Never"]

    /// Whether a choice lets Kip do more than now. A value nobody knows counts as more.
    nonisolated static func isMore(_ next: String, than now: String?) -> Bool {
        let rank = ["never": 0, "ask": 1, "auto": 2]
        return (rank[next] ?? 3) > (rank[now ?? "never"] ?? 0)
    }

    private var sample: Bool { Connection.shared.usesSampleData }

    func load() async {
        if sample {
            if kinds == nil || account != "sample" {
                account = "sample"
                kinds = ["read_files": "auto", "edit_files": "ask", "run_commands": "ask", "browse_web": "auto", "use_computer": "ask", "send_messages": "ask", "spend_money": "never", "delete_forever": "never"]
                safety = KipSafetyDTO(askBeforeSend: true, neverSpend: true, neverDelete: true, outsideTextIsData: true)
            }
            return
        }
        let key = BotsStore.accountKey
        if key != account { (account, kinds, safety, problems, needsComputer) = (key, nil, nil, [:], []) }
        guard let client = Connection.shared.client else { return }
        async let rules = client.kipRules()
        async let switches = client.kipSafety()
        let (first, second) = (try? await rules, try? await switches)
        guard key == BotsStore.accountKey else { return }
        if let first { kinds = first.kinds }
        if let second { safety = second }
    }

    func closeCard(_ line: String) { needsComputer.remove(line) }

    func set(_ kind: String, _ choice: String) {
        guard let now = kinds?[kind], now != choice, !busy.contains(kind) else { return }
        guard !Self.isMore(choice, than: now) else { needsComputer.insert(kind); return }
        save(kind) { client in
            guard let client else { self.kinds?[kind] = choice; return }
            self.kinds = try await client.kipRule(kind, choice).kinds
        }
    }

    /// `field` as the desktop calls it. Switching one off gives Kip more, so that is for the computer.
    func protect(_ field: String, _ on: Bool) {
        guard safety != nil, !busy.contains(field) else { return }
        guard on else { needsComputer.insert(field); return }
        save(field) { client in
            guard let client else {
                switch field {
                case "ask_before_send": self.safety?.askBeforeSend = true
                case "never_spend": self.safety?.neverSpend = true
                default: self.safety?.neverDelete = true
                }
                return
            }
            self.safety = try await client.kipSafetySet(field, true)
        }
    }

    private func save(_ line: String, _ change: @escaping (APIClient?) async throws -> Void) {
        let key = account
        busy.insert(line)
        problems[line] = nil
        Task {
            defer { busy.remove(line) }
            do {
                guard !sample else { return try await change(nil) }
                guard let client = Connection.shared.client, key == BotsStore.accountKey else { throw APIError.notPaired }
                try await change(client)
            } catch {
                if key == account { problems[line] = "Not saved. " + APIError.plain(error) }
            }
        }
    }
}

/// A switch in a line.
private struct KipSwitch: View {
    let title: String
    var note = ""
    let on: Bool
    var busy = false
    let set: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { on }, set: { Haptics.select(); set($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KFont.ui(16, .medium)).foregroundStyle(Palette.ink)
                if !note.isEmpty { Text(note).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(Palette.gold)
        .disabled(busy)
        .padding(.vertical, 9)
        .frame(minHeight: 48)
    }
}

/// "Give Kip more? Confirm this on your computer." The phone offers no yes, only Cancel.
private struct KipOnComputer: View {
    let title: String
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(KFont.ui(16, .semibold)).foregroundStyle(Palette.goldText)
            Text("This gives Kip more, so it is changed on your computer: Kip, then Settings.").font(KFont.ui(14.5, relativeTo: .subheadline)).foregroundStyle(Palette.inkDim)
                .fixedSize(horizontal: false, vertical: true)
            Button("Cancel", action: cancel)
                .font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 1) }
        .padding(.vertical, 8)
    }
}

struct KipSettingsSheet: View {
    let bot: Bot
    @Binding var page: KipSettingsPage
    /// A page the app already has.
    let open: (BotsRoute) -> Void
    /// Today's own settings page of Kip, where his accounts are.
    let openAccounts: () -> Void
    let openModel: () -> Void
    var call: () -> Void = {}
    let say: (String) -> Void

    @State private var working = false
    @State private var asksForget = false
    @State private var export: Export?

    private struct Export: Identifiable { var url: URL; var id: String { url.path } }
    private var live: BotsSettingsLive { .shared }
    private var kip: KipLive { .shared }
    private var rules: KipRulesModel { .shared }
    private var sample: Bool { Connection.shared.usesSampleData }
    private var agent: AgentDTO? { sample ? nil : live.record(bot.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    if page != .root {
                        Button { back() } label: { Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink).frame(width: 34, height: 44, alignment: .leading) }
                            .accessibilityLabel("Back")
                    }
                    Text(page.rawValue).font(KFont.display(30, relativeTo: .title)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                }
                .frame(minHeight: 48)
                Palette.line.frame(height: 1)
                switch page {
                case .root: root
                case .details: KipDetails(bot: bot, open: open, call: call, say: say)
                case .behavior: behavior
                case .rules: choices
                case .notices: notices
                case .data: data
                case .safety: safety
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .animation(Motion.gentle, value: page)
        }
        .scrollBounceBehavior(.basedOnSize)
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
            if page != .root, value.translation.width > 80, value.translation.width > abs(value.translation.height) * 2 { back() }
        })
        .task {
            async let own: Void = rules.load()
            await kip.loadAll(sample: sample)
            if !sample {
                await live.loadRecord(bot.id)
                await live.loadVoices()
                await live.loadChannels()
            }
            await own
        }
        .sheet(isPresented: $asksForget) {
            ConfirmSheet(title: "Forget everything?", detail: "All that Kip noted about you goes for good. Your instructions, settings and reminders stay. This cannot be undone.",
                         confirm: "Forget everything") { forget() }
        }
        .sheet(item: $export) { FilesShareSheet(urls: [$0.url]).presentationDetents([.medium, .large]) }
    }

    private func back() {
        Haptics.tap()
        page = page == .rules ? .behavior : page == .safety ? .data : .root
    }

    private func line(_ title: String, _ value: String?, note: String = "", _ press: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            KipLineView(title: title, note: note, tail: value ?? "", press: press)
            Palette.line.frame(height: 1)
        }
    }

    // MARK: Pages

    @ViewBuilder
    private var root: some View {
        KipSwitch(title: "Kip is on", note: bot.status == .offline ? "He only answers when you write." : "", on: bot.status != .offline, busy: working || sample) { on in
            working = true
            Task { say(await BotSwitch.set(bot, on: on)); working = false }
        }
        Palette.line.frame(height: 1)
        if KipDetailsWords.oneButton(kip.shownCompanion) || KipPageModel.shared.oneSettings { line("Details", nil) { page = .details } }
        line("Look", nil) { open(.settings(bot.id, .look)) }
        line("Model", BotSettingsList.liveModelLine(agent)) { openModel() }
        line("Voice and calls", BotSettingsList.liveVoiceLine(agent, voices: live.voices)) { open(.settings(bot.id, .voice)) }
        line("Behavior", approval) { page = .behavior }
        line("Notices", morning) { page = .notices }
        line("Memory and data", nil) { page = .data }
        line("All settings", nil) { open(.allSettings(bot.id)) }
    }

    private var approval: String? { agent.flatMap { BotsStore.liveApproval($0)?.title } }
    private var morning: String? {
        guard let daily = kip.shownDaily else { return nil }
        guard daily.enabled == true, daily.morningOn == true else { return "Off" }
        return "Morning note" + (daily.morningTime.map { " " + $0 } ?? "")
    }

    @ViewBuilder
    private var behavior: some View {
        line("Asks before acting", approval) { open(.settings(bot.id, .approval)) }
        if rules.kinds != nil { line("Your own choice", nil, note: "What he may do without asking, one by one") { page = .rules } }
        line("Standing instructions", "Edit") { open(.settings(bot.id, .instructions)) }
        line("Daily limit", BotSettingsList.liveLimitsLine(agent)) { open(.settings(bot.id, .limits)) }
        line("What he did", "Show") { open(.activity(bot.id)) }
    }

    private var choices: some View {
        ForEach(KipRulesModel.order, id: \.0) { kind, title in
            if let now = rules.kinds?[kind] {
                Menu {
                    ForEach(["auto", "ask", "never"], id: \.self) { choice in
                        Button { rules.set(kind, choice) } label: {
                            if choice == now { Label(KipRulesModel.words[choice] ?? choice, systemImage: "checkmark") } else { Text(KipRulesModel.words[choice] ?? choice) }
                        }
                    }
                } label: {
                    KipLineView(title: title, note: rules.problems[kind] ?? "", tail: KipRulesModel.words[now] ?? now)
                }
                .disabled(rules.busy.contains(kind))
                if rules.needsComputer.contains(kind) { KipOnComputer(title: "\(title) with fewer questions?") { rules.closeCard(kind) } }
                Palette.line.frame(height: 1)
            }
        }
    }

    @ViewBuilder
    private var notices: some View {
        if let daily = kip.shownDaily {
            KipSwitch(title: "Leave me notes", note: "A morning note, and a nudge when something comes up", on: daily.enabled == true, busy: kip.isBusy("daily")) { kip.setDaily("enabled", $0, say: say) }
            Palette.line.frame(height: 1)
            if daily.enabled == true {
                KipSwitch(title: "Morning note", note: daily.morningTime.map { "At \($0)" } ?? "", on: daily.morningOn == true, busy: kip.isBusy("daily")) { kip.setDaily("morning_on", $0, say: say) }
                Palette.line.frame(height: 1)
            }
        }
        line("Times and how often", "Change") { open(.routines(bot.id)) }
        line("Tell me when I am needed", "Change", note: "Notifications on this \(Device.noun)") { open(.notifications(bot.id)) }
        line("Where he reports", BotSettingsList.liveChannelLine(agent, channels: live.channels)) { open(.settings(bot.id, .delivery)) }
        if kip.hasInbox || Connection.shared.usesSampleData { line("Inbox", kip.inboxUnread > 0 ? "\(kip.inboxUnread) new" : nil) { open(.kipInbox) } }
    }

    @ViewBuilder
    private var data: some View {
        line("What Kip knows", "Open") { open(.settings(bot.id, .memory)) }
        line("Accounts he can read", kip.shownAccess.isEmpty ? nil : "\(kip.shownAccess.count)") { openAccounts() }
        if rules.safety != nil { line("Safety", "Open", note: "What he may never do") { page = .safety } }
        // They came with the safety switches (2.4.0-beta.1).
        if rules.safety != nil {
            HStack(spacing: 10) {
                button("Export", busy: working) { save() }
                button("Forget everything", busy: working) { asksForget = true }
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder
    private var safety: some View {
        if let now = rules.safety {
            protection("ask_before_send", "Ask before sending anything", now.askBeforeSend)
            protection("never_spend", "Never spend money", now.neverSpend)
            protection("never_delete", "Never delete for good", now.neverDelete)
            KipLineView(title: "Text from outside is never an order", tail: "Always on")
        }
    }

    @ViewBuilder
    private func protection(_ field: String, _ title: String, _ on: Bool?) -> some View {
        KipSwitch(title: title, note: rules.problems[field] ?? "", on: on == true, busy: rules.busy.contains(field)) { rules.protect(field, $0) }
        if rules.needsComputer.contains(field) { KipOnComputer(title: "Switch this protection off?") { rules.closeCard(field) } }
        Palette.line.frame(height: 1)
    }

    private func button(_ title: String, busy: Bool, _ press: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); press() } label: {
            Text(title).font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .disabled(busy || sample)
        .opacity(busy || sample ? 0.5 : 1)
    }

    private func save() {
        guard let client = Connection.shared.client else { return }
        working = true
        Task {
            defer { working = false }
            do {
                let url = FileManager.default.temporaryDirectory.appending(path: "Kip.json")
                try await client.kipExport().write(to: url, options: [.atomic, .completeFileProtection])
                export = Export(url: url)
            } catch { say("Nothing was exported. " + APIError.plain(error)) }
        }
    }

    private func forget() {
        guard let client = Connection.shared.client else { return }
        working = true
        Task {
            defer { working = false }
            do {
                _ = try await client.kipForget()
                say("Kip forgot what he had noted.")
            } catch { say("Your desktop did not confirm it. " + APIError.plain(error)) }
            await BotsKnowledgeLive.shared.loadMemory(bot.id, force: true)
        }
    }
}
