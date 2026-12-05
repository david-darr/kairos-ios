import SwiftUI

// The You > Settings pages while paired, drawn from YouSettingsLive. Each keeps the title, grouping and order of its
// sample page; what the phone cannot change says where it is changed and why, in one line.

/// A page whose setting lives only on the desktop, with the reason.
struct YouSettingsDesktopPage: View {
    let title: String
    var subtitle: String?
    let rowTitle: String
    let reason: String

    var body: some View {
        SettingsPage(title, subtitle: subtitle) {
            SettingsGroup {
                YouSettingsDesktopRow(title: rowTitle, reason: reason)
            }
            .arrives(0)
        }
        .environment(\.youShowsLive, true)
    }
}

/// A card of plain text lines (a diff, a log), in a fixed-width font.
private struct YouSettingsMonoBlock: View {
    let text: String
    /// Log lines wrap so nothing hides off the edge; a diff keeps its lines and scrolls sideways.
    var wraps = false

    var body: some View {
        Group {
            if wraps {
                lines
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal) {
                    lines.fixedSize(horizontal: true, vertical: true)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var lines: some View {
        Text(text)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(Palette.inkDim)
            .textSelection(.enabled)
            .padding(12)
    }
}

/// A row with a title, a line of detail, a status pill, and buttons under it.
private struct YouSettingsItemRow<Buttons: View>: View {
    let title: String
    var detail: String?
    var status: String?
    var tone: YouSettingsTone = .muted
    var symbol: String?
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                RowLabel(title: title, detail: detail, symbol: symbol)
                if let status { StatusPill(text: status, tone: tone.pill) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, Buttons.self == EmptyView.self ? 12 : 2)
            .frame(minHeight: 52)
            .accessibilityElement(children: .combine)
            if Buttons.self != EmptyView.self {
                HStack(spacing: 8) { buttons }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

extension YouSettingsItemRow where Buttons == EmptyView {
    init(title: String, detail: String? = nil, status: String? = nil, tone: YouSettingsTone = .muted, symbol: String? = nil) {
        self.init(title: title, detail: detail, status: status, tone: tone, symbol: symbol) { EmptyView() }
    }
}

/// What a confirm sheet is about to send.
private struct YouSettingsAsk: Identifiable {
    let change: YouSettingsChange
    let title: String
    let detail: String
    let confirm: String
    var danger = true
    var id: String { change.key }
}

private extension View {
    /// The confirm sheet for one change; Confirm sends it.
    func youSettingsConfirm(_ ask: Binding<YouSettingsAsk?>) -> some View {
        sheet(item: ask) { item in
            ConfirmSheet(title: item.title, detail: item.detail, confirm: item.confirm, danger: item.danger) {
                Task { await YouSettingsLive.shared.perform(item.change) }
            }
        }
    }
}

// MARK: - Integrations

struct YouSettingsIntegrationsScreen: View {
    private let live = YouSettingsLive.shared
    @State private var ask: YouSettingsAsk?

    var body: some View {
        SettingsPage("Integrations", subtitle: "Calendars, contacts, services and tool servers your chats can use.") {
            YouSettingsLoadLine(part: .integrations, loading: "Reading your integrations from your desktop.")
            YouSettingsNoticeLine(part: .integrations)

            if live.ready(.integrations) || !live.integrations.isEmpty {
                SettingsGroup("Your integrations", footer: "Sync reads a calendar or contacts again. Nothing is written back.") {
                    if live.integrations.isEmpty {
                        EmptyRow(text: "No integrations yet.")
                    }
                    ForEach(live.integrations) { item in
                        YouSettingsItemRow(title: item.name, detail: [item.kindWord, item.host].compactMap { $0 }.joined(separator: " · "),
                                           status: item.status, tone: item.tone) {
                            if item.canSync {
                                YouSettingsChangeButton(change: .syncIntegration(id: item.id, name: item.name), title: "Sync now", working: "Syncing...") {
                                    Task { await live.perform(.syncIntegration(id: item.id, name: item.name)) }
                                }
                            }
                            YouSettingsChangeButton(change: .removeIntegration(id: item.id, name: item.name), title: "Remove", working: "Removing...", danger: true) {
                                ask = YouSettingsAsk(change: .removeIntegration(id: item.id, name: item.name), title: "Remove \(item.name)?",
                                                     detail: item.canSync ? "Its synced events or contacts are cleared from Kairos too." : "Chats can no longer use it.",
                                                     confirm: "Remove")
                            }
                        }
                    }
                    if live.skippedIntegrations > 0 {
                        EmptyRow(text: live.skippedIntegrations == 1 ? "1 more could not be read here. See it in Kairos on your desktop."
                                 : "\(live.skippedIntegrations) more could not be read here. See them in Kairos on your desktop.")
                    }
                }
                .arrives(0)
            }

            SettingsGroup {
                YouSettingsDesktopRow(title: "Add an integration",
                                      reason: "Adding one asks for its address and key, and keys are only typed on your desktop, in Settings, Integrations.",
                                      symbol: "plus")
            }
            .arrives(1)

            SettingsGroup("More") {
                YouNavRow(title: "MCP catalog", detail: "Known tool servers and which are added", symbol: "square.grid.2x2", to: .mcpCatalog)
                YouNavRow(title: "Google accounts", detail: "Gmail, Calendar and Drive", symbol: "person.crop.circle", to: .google)
                // Image generation is admin only on the desktop, so a member never sees a page they cannot use.
                if YouSettingsLive.isAdmin {
                    YouNavRow(title: "Image generation", detail: "Your own image key for designs", symbol: "photo", to: .images)
                }
            }
            .arrives(2)
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.integrations) }
        .youSettingsConfirm($ask)
    }
}

struct YouSettingsCatalogScreen: View {
    private let live = YouSettingsLive.shared

    var body: some View {
        SettingsPage("MCP catalog", subtitle: "Known tool servers your desktop can add.") {
            YouSettingsLoadLine(part: .catalog, loading: "Reading the catalog from your desktop.")
            if live.ready(.catalog) {
                SettingsGroup("Servers") {
                    if live.catalog.isEmpty { EmptyRow(text: "The catalog is empty.") }
                    ForEach(live.catalog) { item in
                        YouSettingsItemRow(title: item.name, detail: [item.about, item.how].filter { !$0.isEmpty }.joined(separator: " · "),
                                           status: item.added ? "Added" : nil, tone: .ok)
                    }
                }
                .arrives(0)
            }
            SettingsGroup {
                YouSettingsDesktopRow(title: "Add a server",
                                      reason: "A server's sign-in opens in the browser on your desktop, and one that runs a program is only added there. Add servers in the Tool Store on your desktop.",
                                      symbol: "plus")
            }
            .arrives(1)
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.catalog) }
    }
}

struct YouSettingsGoogleScreen: View {
    private let live = YouSettingsLive.shared
    @State private var ask: YouSettingsAsk?

    var body: some View {
        SettingsPage("Google", subtitle: "Google accounts your bots can use for Gmail, Calendar and Drive.") {
            YouSettingsLoadLine(part: .google, loading: "Reading your Google accounts from your desktop.")
            YouSettingsNoticeLine(part: .google)
            if live.ready(.google) {
                SettingsGroup("Accounts", footer: "The default account is the one Drive and Calendar open on.") {
                    if live.googleAccounts.isEmpty {
                        EmptyRow(text: live.googleConfigured == false ? "Google is not set up on your desktop yet." : "No Google account is connected.")
                    }
                    ForEach(live.googleAccounts) { account in
                        YouSettingsItemRow(title: account.email, detail: account.problem.map(Self.problemWords) ?? account.uses,
                                           status: account.problem != nil ? "Needs sign-in" : account.isDefault ? "Default" : nil,
                                           tone: account.problem != nil ? .warn : .ok) {
                            YouSettingsChangeButton(change: .disconnectGoogle(id: account.id, email: account.email), title: "Disconnect",
                                                    working: "Disconnecting...", danger: true) {
                                ask = YouSettingsAsk(change: .disconnectGoogle(id: account.id, email: account.email),
                                                     title: "Disconnect \(account.email)?",
                                                     detail: "Kairos stops using its mail, calendar and Drive. Your other accounts stay.",
                                                     confirm: "Disconnect")
                            }
                        }
                    }
                }
                .arrives(0)
            }
            SettingsGroup {
                YouSettingsDesktopRow(title: "Add or reconnect an account",
                                      reason: "Google's sign-in opens in the browser on your desktop, so it is done in Kairos there, in Settings, Integrations.",
                                      symbol: "plus")
            }
            .arrives(1)
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.google) }
        .youSettingsConfirm($ask)
    }

    /// The desktop's problem, and where it is fixed. Reconnecting opens Google's sign-in, which is on the desktop.
    private static func problemWords(_ problem: String) -> String {
        let fix = "Reconnect it on your desktop, in Settings, Integrations."
        return problem.lowercased().contains("sign in") ? fix : problem + " " + fix
    }
}

struct YouSettingsImagesScreen: View {
    private let live = YouSettingsLive.shared
    @State private var limit = 0
    @State private var edited = false
    @State private var ask: YouSettingsAsk?

    init() {}

    /// Debug pictures only: open with the limit edited and its confirm up.
    fileprivate init(limit: Int, ask: YouSettingsAsk?) {
        _limit = State(initialValue: limit)
        _edited = State(initialValue: true)
        _ask = State(initialValue: ask)
    }

    /// A limit that lets designs spend more (higher, or 0 for no limit) is confirmed first; a lower one is sent at once.
    fileprivate static func limitAsk(_ value: Int, current: Int) -> YouSettingsAsk? {
        guard value == 0 || value > current else { return nil }
        return YouSettingsAsk(change: .imageLimit(value),
                              title: value == 0 ? "Turn the daily limit off?" : "Raise the daily limit to \(value) images?",
                              detail: value == 0 ? "Designs can make as many pictures as they ask for. Each one is billed to your own image key."
                                  : "Designs can make up to \(value) pictures a day, each billed to your own image key.",
                              confirm: value == 0 ? "Turn the limit off" : "Raise the limit", danger: false)
    }

    var body: some View {
        SettingsPage("Image generation", subtitle: "Admin. Your own image key, so designs can make new pictures.") {
            YouSettingsLoadLine(part: .images, loading: "Reading the image connection from your desktop.")
            YouSettingsNoticeLine(part: .images)
            if live.ready(.images), let images = live.images {
                if images.configured {
                    SettingsGroup("Image connection", footer: "A daily limit of 0 turns the limit off.") {
                        ValueRow(title: "Provider", value: images.provider)
                        if let model = images.model { ValueRow(title: "Model", value: model) }
                        if let host = images.host { ValueRow(title: "Server", value: host) }
                        ValueRow(title: "Made today", value: "\(images.used)")
                        YouStepperRow(title: "Daily limit", value: Binding(get: { edited ? limit : images.limit },
                                                                           set: { limit = $0; edited = true }),
                                      range: 0...500, unit: "images")
                        HStack(spacing: 8) {
                            if edited && limit != images.limit {
                                YouSettingsChangeButton(change: .imageLimit(limit), title: "Save limit", working: "Saving...", prominent: true) {
                                    let value = limit
                                    if let confirm = Self.limitAsk(value, current: images.limit) {
                                        ask = confirm
                                    } else {
                                        Task {
                                            await live.perform(.imageLimit(value))
                                            edited = false
                                        }
                                    }
                                }
                            }
                            YouSettingsChangeButton(change: .imageTest, title: "Test", working: "Testing...") {
                                Task { await live.perform(.imageTest) }
                            }
                            YouSettingsChangeButton(change: .imageRemove, title: "Remove", working: "Removing...", danger: true) {
                                ask = YouSettingsAsk(change: .imageRemove, title: "Remove the image connection?",
                                                     detail: "Designs stop making new pictures until a key is saved again on your desktop.", confirm: "Remove")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .arrives(0)
                    if let result = live.imageTestResult {
                        NoteText(text: result, symbol: "checkmark.circle")
                    }
                } else {
                    SettingsGroup("Image connection") {
                        EmptyRow(text: "No image connection is saved yet.")
                    }
                    .arrives(0)
                }
            }
            // Only once the desktop has answered an admin: a member is never offered a key they cannot add.
            if live.ready(.images), let images {
                SettingsGroup {
                    YouSettingsDesktopRow(title: images.configured ? "Change the key or server" : "Add an image key",
                                          reason: "Keys are only typed on your desktop, in Settings, Image generation.", symbol: "key")
                }
                .arrives(1)
            }
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.images) }
        .onChange(of: live.images?.limit) { _, _ in edited = false }
        .youSettingsConfirm($ask)
    }

    private var images: YouSettingsImages? { live.images }
}

// MARK: - Vault

struct YouSettingsVaultScreen: View {
    private let live = YouSettingsLive.shared

    var body: some View {
        SettingsPage("Vault", subtitle: "The folder of notes your bots read and write, on your desktop.") {
            YouSettingsLoadLine(part: .vault, loading: "Reading the vault from your desktop.")
            YouSettingsNoticeLine(part: .vault)
            if live.ready(.vault) {
                SettingsGroup("Vault folder") {
                    ValueRow(title: "Folder", symbol: "folder", value: live.vaultFolder ?? "Not set")
                    YouSettingsDesktopRow(title: "Choose another folder",
                                          reason: "A folder is picked with your desktop's own file picker, in Settings, Vault.")
                }
                .arrives(0)

                SettingsGroup("Task list sync", footer: "Runs every time Kairos starts on the desktop. Sync now picks up edits made since then.") {
                    HStack(spacing: 8) {
                        RowLabel(title: "Sync the task list into Notes", detail: live.vaultResult, symbol: "arrow.triangle.2.circlepath")
                        YouSettingsChangeButton(change: .vaultSync, title: "Sync now", working: "Syncing...", prominent: true) {
                            Task { await live.perform(.vaultSync) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(minHeight: 52)
                }
                .arrives(1)
            }
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.vault) }
    }
}

// MARK: - Phone line

struct YouSettingsPhoneScreen: View {
    private let live = YouSettingsLive.shared
    @State private var ask: YouSettingsAsk?
    @State private var number = ""

    var body: some View {
        SettingsPage("Phone line", subtitle: "Call a bot from your own mobile, and let your bots call or text you.") {
            YouSettingsLoadLine(part: .phoneLine, loading: "Reading the phone line from your desktop.")
            YouSettingsNoticeLine(part: .phoneLine)
            if live.ready(.phoneLine), let line = live.phoneLine {
                if line.configured {
                    configured(line)
                } else {
                    SettingsGroup("Your phone number") {
                        EmptyRow(text: "No phone line is set up yet.")
                    }
                    .arrives(0)
                }
            }
            SettingsGroup {
                YouSettingsDesktopRow(title: live.phoneLine?.configured == true ? "Keys, numbers and the PIN" : "Set up a phone line",
                                      reason: "Provider keys and the PIN are only typed on your desktop, in Settings, Phone lines.", symbol: "key")
            }
            .arrives(5)
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) {
            await live.read(.phoneLine)
            await live.read(.phoneCalls)
        }
        .youSettingsConfirm($ask)
    }

    @ViewBuilder
    private func configured(_ line: YouSettingsPhoneLine) -> some View {
        SettingsGroup("Your phone number", footer: "It runs through your own \(line.provider) account and number.") {
            YouSettingsItemRow(title: "Phone line", detail: line.callsReady ? "Ready for calls" : "Not ready: check its settings on your desktop",
                               status: line.enabled ? "On" : "Off", tone: line.enabled ? .ok : .muted) {
                if line.enabled {
                    YouSettingsChangeButton(change: .phoneOff, title: "Turn off", working: "Turning off...", danger: true) {
                        ask = YouSettingsAsk(change: .phoneOff, title: "Turn the phone line off?",
                                             detail: "Calls in and out stop until it is turned on again on your desktop.", confirm: "Turn off")
                    }
                }
            }
            if let number = line.number { ValueRow(title: "Kairos number", value: number) }
            if let mobile = line.mobile { ValueRow(title: "Your mobile", value: mobile) }
            if let host = line.host { ValueRow(title: "Reaching Kairos", value: host) }
        }
        .arrives(0)

        SettingsGroup("Incoming call PIN") {
            YouSettingsItemRow(title: "Ask for the PIN", detail: line.pinSet ? "A PIN is saved." : "No PIN is saved yet.",
                               status: line.requirePin ? "On" : "Off", tone: line.requirePin ? .ok : .warn) {
                if !line.requirePin && line.pinSet {
                    YouSettingsChangeButton(change: .phonePinOn, title: "Turn on", working: "Turning on...", prominent: true) {
                        Task { await live.perform(.phonePinOn) }
                    }
                }
            }
        }
        .arrives(1)

        SettingsGroup("Who answers") {
            let bot = botName(line.botID)
            ValueRow(title: "Bot", detail: bot.detail, value: bot.value)
        }
        .arrives(2)

        SettingsGroup("Calls to other people", footer: "You approve every call before it is placed.") {
            YouSettingsItemRow(title: "Bots may call other people", status: line.others ? "On" : "Off", tone: line.others ? .ok : .muted) {
                if line.others {
                    YouSettingsChangeButton(change: .phoneOthersOff, title: "Turn off", working: "Turning off...", danger: true) {
                        Task { await live.perform(.phoneOthersOff) }
                    }
                }
            }
        }
        .arrives(3)

        calls
    }

    @ViewBuilder
    private var calls: some View {
        YouSettingsLoadLine(part: .phoneCalls, loading: "Reading recent calls.")
        YouSettingsNoticeLine(part: .phoneCalls)
        if live.ready(.phoneCalls) {
            SettingsGroup("Recent calls to other people") {
                if live.calls.isEmpty { EmptyRow(text: "No calls yet.") }
                ForEach(live.calls.prefix(10)) { call in
                    YouSettingsItemRow(title: call.title, detail: [call.detail, call.summary].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
                }
            }
            .arrives(4)

            SettingsGroup("Do-not-call list", footer: "Bots never call a number on this list. Numbers are taken off it on your desktop.") {
                ForEach(live.blocked, id: \.self) { blocked in
                    ValueRow(title: YouSettingsWire.maskedNumber(blocked) ?? "A number", value: "Blocked")
                }
                FieldRow(title: "Block a number", text: $number, prompt: "+15551234567", keyboard: .phonePad)
                RowButtons {
                    YouSettingsChangeButton(change: .phoneBlock(number), title: "Block", working: "Blocking...", prominent: true) {
                        let typed = number
                        Task {
                            await live.perform(.phoneBlock(typed))
                            if live.notice[.phoneCalls] == nil { number = "" }
                        }
                    }
                }
            }
            .arrives(4)
        }
    }

    /// The bot's name when this phone has read your bots; otherwise it says where the choice was made.
    private func botName(_ id: String?) -> (value: String, detail: String?) {
        guard let id, !id.isEmpty else { return ("Kairos picks", nil) }
        let chats = ChatStore.shared
        if !chats.isSample, let bot = chats.bots.first(where: { $0.id == id }) { return (bot.name, nil) }
        return ("Picked on your desktop", "Its name shows here once your bots are read.")
    }
}

// MARK: - Administration

struct YouSettingsUsersScreen: View {
    var body: some View {
        SettingsPage("Users", subtitle: "Admin. Who can open this Kairos, and what they may do.") {
            SettingsGroup("People") {
                if let account = YouAccessLive.pairedAccount {
                    ValueRow(title: account.name, detail: "This \(Device.noun) is paired as this account", symbol: "person.crop.circle", value: account.role)
                }
                YouSettingsDesktopRow(title: "Add people, reset passwords and change roles",
                                      reason: "A paired phone cannot change who can sign in, so people are managed in Kairos on your desktop, in Settings, Users.",
                                      symbol: "lock")
            }
            .arrives(0)
        }
        .environment(\.youShowsLive, true)
    }
}

struct YouSettingsSystemScreen: View {
    private let live = YouSettingsLive.shared

    var body: some View {
        SettingsPage("Backups and system", subtitle: "Admin. The state of your desktop, and copies of everything.") {
            YouSettingsLoadLine(part: .diagnostics, loading: "Reading the diagnostics from your desktop.")
            if live.ready(.diagnostics) {
                SettingsGroup("Diagnostics") {
                    ForEach(live.facts) { fact in
                        ValueRow(title: fact.title, value: fact.value)
                    }
                }
                .arrives(0)
            }
            SettingsGroup("Backups, restore and wipe") {
                YouSettingsDesktopRow(title: "Back up, restore, export, import and wipe",
                                      reason: "These copy or erase everything, so a paired phone cannot do them. Use Kairos on your desktop.",
                                      symbol: "externaldrive")
            }
            .arrives(1)
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.diagnostics) }
    }
}

struct YouSettingsLogsScreen: View {
    @Bindable private var live = YouSettingsLive.shared
    @State private var search = ""

    private static let levels: [(String, String)] = [("", "All levels"), ("INFO", "Info and up"), ("WARNING", "Warnings and up"), ("ERROR", "Errors only")]
    private static let times: [(String, String)] = [("", "Any time"), ("15m", "Last 15 minutes"), ("1h", "Last hour"), ("24h", "Last day"), ("7d", "Last week")]

    var body: some View {
        SettingsPage("Logs", subtitle: "Admin. What your desktop wrote down.") {
            YouSettingsLoadLine(part: .logFiles, loading: "Reading the log files from your desktop.")
            if live.ready(.logFiles) {
                SettingsGroup {
                    if !live.logFiles.isEmpty {
                        PickRow(title: "File", selection: binding(\.file), options: live.logFiles.map(\.name)) { name in
                            let file = live.logFiles.first { $0.name == name }
                            return name.capitalized + (file.map { " (\($0.size))" } ?? "")
                        }
                    }
                    PickRow(title: "Level", selection: binding(\.level), options: Self.levels.map { $0.0 }) { value in
                        Self.levels.first { $0.0 == value }?.1 ?? value
                    }
                    PickRow(title: "Time", selection: binding(\.since), options: Self.times.map { $0.0 }) { value in
                        Self.times.first { $0.0 == value }?.1 ?? value
                    }
                }
                .arrives(0)

                SearchField(prompt: "Search the log", text: $search)
                    .onSubmit { set(\.text, search) }
                    .arrives(1)

                YouSettingsLoadLine(part: .logs, loading: "Reading the log.")
                if live.ready(.logs) {
                    SettingsGroup(lineCount, footer: "Lines that look like a key or password are hidden here.") {
                        if live.logLines.isEmpty {
                            EmptyRow(text: live.logExists ? "No lines match." : "Nothing has been written to this log yet.")
                        } else {
                            YouSettingsMonoBlock(text: live.logLines.suffix(120).map(\.text).joined(separator: "\n"), wraps: true)
                                .padding(.top, 12)
                        }
                        ActionRow(title: "Read again", symbol: "arrow.clockwise") {
                            Task { await live.read(.logs) }
                        }
                    }
                    .arrives(2)
                }
            }
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) {
            await live.read(.logFiles)
            await live.read(.logs)
        }
    }

    private var lineCount: String {
        let count = live.logLines.count
        return count > 120 ? "The last 120 of \(count) lines" : count == 1 ? "1 line" : "\(count) lines"
    }

    private func binding(_ key: WritableKeyPath<YouSettingsLogFilter, String>) -> Binding<String> {
        Binding(get: { live.logFilter[keyPath: key] }, set: { set(key, $0) })
    }

    private func set(_ key: WritableKeyPath<YouSettingsLogFilter, String>, _ value: String) {
        guard live.logFilter[keyPath: key] != value else { return }
        live.logFilter[keyPath: key] = value
        Task { await live.read(.logs, fresh: true) }
    }
}

struct YouSettingsRunsScreen: View {
    @Bindable private var live = YouSettingsLive.shared
    private static let outcomes = ["", "failed", "stopped", "finished"]

    var body: some View {
        SettingsPage("Runs", subtitle: "The last 100 runs of tasks and bots.") {
            YouChipPicker(items: Self.outcomes, selection: Binding(get: { live.runOutcome }, set: { value in
                guard value != live.runOutcome else { return }
                live.runOutcome = value
                Task { await live.read(.runs, fresh: true) }
            })) { $0.isEmpty ? "Every run" : $0.capitalized }
            .arrives(0)

            YouSettingsLoadLine(part: .runs, loading: "Reading the runs from your desktop.")
            if live.ready(.runs) {
                SettingsGroup(footer: "Each run's steps are listed on your desktop, in Settings, Runs.") {
                    if live.runs.isEmpty {
                        EmptyRow(text: live.runOutcome.isEmpty ? "No runs yet." : "No \(live.runOutcome) runs.")
                    }
                    ForEach(live.runs) { run in
                        YouSettingsItemRow(title: run.title, detail: run.detail, status: run.outcome, tone: run.tone)
                    }
                }
                .arrives(1)
            }
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.runs) }
    }
}

struct YouSettingsSandboxScreen: View {
    private let live = YouSettingsLive.shared
    @State private var open: Set<String> = []
    @State private var ask: YouSettingsAsk?

    init() {}

    /// Debug pictures only: open with these change sets shown.
    fileprivate init(open: Set<String>) {
        _open = State(initialValue: open)
    }

    var body: some View {
        SettingsPage("Sandbox changes", subtitle: "Admin. File changes a chat made in a sandbox, waiting for you.") {
            YouSettingsLoadLine(part: .sandbox, loading: "Reading the sandbox changes from your desktop.")
            YouSettingsNoticeLine(part: .sandbox)
            if live.ready(.sandbox) {
                if live.sandbox.isEmpty {
                    SettingsGroup { EmptyRow(text: "No sandbox changes waiting.") }.arrives(0)
                }
                ForEach(Array(live.sandbox.enumerated()), id: \.element.id) { index, change in
                    SettingsGroup(footer: change.applicable ? nil : "Too large to keep for applying. Read only.") {
                        YouSettingsItemRow(title: "Change set \(change.id)", detail: change.when + "\n" + change.files.joined(separator: "\n")) {
                            YouPillButton(title: open.contains(change.id) ? "Hide changes" : "Show changes") { toggle(change.id) }
                            YouSettingsChangeButton(change: .sandboxDiscard(change.id), title: "Discard", working: "Discarding...", danger: true) {
                                ask = YouSettingsAsk(change: .sandboxDiscard(change.id), title: "Discard these changes?",
                                                     detail: "The sandbox copy is thrown away. The Kairos folder is not touched.", confirm: "Discard")
                            }
                        }
                        if open.contains(change.id) { diff(change.id) }
                    }
                    .arrives(index)
                }
            }
            SettingsGroup(footer: "Lines that look like a key or password are hidden in the changes shown here.") {
                YouSettingsDesktopRow(title: "Apply changes",
                                      reason: "Applying writes code into Kairos itself, so a paired phone cannot do it. Apply them on your desktop, in Settings, Sandbox changes.",
                                      symbol: "lock")
            }
            .arrives(live.sandbox.count + 1)
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.sandbox) }
        .youSettingsConfirm($ask)
    }

    @ViewBuilder
    private func diff(_ id: String) -> some View {
        if let text = live.sandboxDiffs[id] {
            YouSettingsMonoBlock(text: text)
        } else if case .failed(let words)? = live.detailLoads["sandbox:" + id] {
            EmptyRow(text: words)
        } else {
            EmptyRow(text: "Reading the changes.")
        }
    }

    private func toggle(_ id: String) {
        withAnimation(Motion.snappy) {
            if open.contains(id) { open.remove(id) } else { open.insert(id) }
        }
        if open.contains(id) { Task { await live.readSandboxDiff(id) } }
    }
}

struct YouSettingsCheckpointsScreen: View {
    private let live = YouSettingsLive.shared
    @State private var open: Set<String> = []
    @State private var ask: YouSettingsAsk?

    init() {}

    /// Debug pictures only: open with these checkpoints shown, and a confirm up.
    fileprivate init(open: Set<String>, ask: YouSettingsAsk? = nil) {
        _open = State(initialValue: open)
        _ask = State(initialValue: ask)
    }

    /// The confirm for restoring these files. It says which files are deleted: the ones the turn added.
    fileprivate static func restoreAsk(_ id: String, _ files: [YouSettingsCheckpointFile]) -> YouSettingsAsk {
        YouSettingsAsk(change: .checkpointRestore(id: id, files: files.map { YouSettingsRestoreFile(root: $0.root, path: $0.path) }),
                       title: "Restore these files?", detail: YouSettingsLive.restoreWords(files), confirm: "Restore files")
    }

    var body: some View {
        SettingsPage("File checkpoints", subtitle: "Each turn saves the vault and working files it touched, so you can put them back.") {
            YouSettingsLoadLine(part: .checkpoints, loading: "Reading the checkpoints from your desktop.")
            YouSettingsNoticeLine(part: .checkpoints)
            if live.ready(.checkpoints) {
                if live.checkpoints.isEmpty {
                    SettingsGroup { EmptyRow(text: "No file changes recorded yet.") }.arrives(0)
                }
                ForEach(Array(live.checkpoints.enumerated()), id: \.element.id) { index, event in
                    SettingsGroup(footer: event.overlap ? "Another turn changed the same folder at the same time. Check which turn made each change." : nil) {
                        YouSettingsItemRow(title: event.source, detail: event.detail) {
                            YouPillButton(title: open.contains(event.id) ? "Hide" : "Review") { toggle(event.id) }
                        }
                        if open.contains(event.id) { files(event) }
                    }
                    .arrives(index)
                }
            }
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) {
            // Restoring needs this computer's permission: a member's grant is read so Restore shows only if they have it.
            if YouSettingsLive.isPaired && !YouSettingsLive.isAdmin && YouAccessLive.shared.flags == nil {
                await YouAccessLive.shared.read(.account)
            }
            await live.read(.checkpoints)
        }
        .youSettingsConfirm($ask)
    }

    @ViewBuilder
    private func files(_ event: YouSettingsCheckpoint) -> some View {
        if let files = live.checkpointFiles[event.id] {
            ForEach(files) { file in
                ValueRow(title: file.path, detail: file.added ? file.folder + " · added by this turn" : file.folder,
                         value: Self.stateWord(file.state))
            }
            let ready = files.filter { $0.state == "available" }
            if ready.isEmpty {
                EmptyRow(text: "Nothing left to restore.")
            } else if !YouSettingsLive.canRestore {
                YouSettingsDesktopRow(title: "Restore on your desktop",
                                      reason: "Restoring writes files with this computer's permission, which this account does not have. An admin can give it in Users on your desktop.",
                                      symbol: "lock")
            } else {
                let restore = Self.restoreAsk(event.id, ready)
                RowButtons {
                    YouSettingsChangeButton(change: restore.change,
                                            title: ready.count == 1 ? "Restore 1 file" : "Restore \(ready.count) files",
                                            working: "Restoring...", danger: true) {
                        ask = restore
                    }
                }
            }
        } else if case .failed(let words)? = live.detailLoads["checkpoint:" + event.id] {
            EmptyRow(text: words)
        } else {
            EmptyRow(text: "Reading the files.")
        }
    }

    private static func stateWord(_ state: String) -> String {
        switch state {
        case "available": "Can be restored"
        case "restored": "Restored"
        case "at_before": "Already as before"
        default: "Changed again"
        }
    }

    private func toggle(_ id: String) {
        withAnimation(Motion.snappy) {
            if open.contains(id) { open.remove(id) } else { open.insert(id) }
        }
        if open.contains(id) { Task { await live.readCheckpoint(id) } }
    }
}

struct YouSettingsHooksScreen: View {
    private let live = YouSettingsLive.shared
    @State private var open: Set<String> = []
    @State private var ask: YouSettingsAsk?

    init() {}

    /// Debug pictures only: open with a confirm up.
    fileprivate init(ask: YouSettingsAsk?) {
        _ask = State(initialValue: ask)
    }

    /// Pausing stops every guard: the confirm names the ones that check tool calls.
    fileprivate static func pauseAsk() -> YouSettingsAsk {
        YouSettingsAsk(change: .hooksPaused(true), title: "Pause every hook?", detail: YouSettingsLive.shared.pauseWords(), confirm: "Pause all")
    }

    fileprivate static func offAsk(_ hook: YouSettingsHook) -> YouSettingsAsk {
        YouSettingsAsk(change: .hookEnabled(id: hook.id, name: hook.name, on: false), title: "Turn \(hook.name) off?",
                       detail: YouSettingsLive.offWords(hook), confirm: "Turn off")
    }

    var body: some View {
        SettingsPage("Hooks", subtitle: "Small actions that run when something happens. Each account has its own.") {
            YouSettingsLoadLine(part: .hooks, loading: "Reading your hooks from your desktop.")
            YouSettingsNoticeLine(part: .hooks)
            if live.ready(.hooks) {
                SettingsGroup {
                    if live.hooksPaused == true {
                        YouSettingsItemRow(title: "All hooks are paused", detail: pausedWords, status: "Paused", tone: .warn) {
                            if live.canResumeHooks {
                                YouSettingsChangeButton(change: .hooksPaused(false), title: "Resume all", working: "Resuming...", prominent: true) {
                                    Task { await live.perform(.hooksPaused(false)) }
                                }
                            }
                        }
                    } else {
                        YouSettingsItemRow(title: "Hooks are running", detail: "Pause stops every hook at once.", status: "On", tone: .ok) {
                            YouSettingsChangeButton(change: .hooksPaused(true), title: "Pause all", working: "Pausing...") {
                                ask = Self.pauseAsk()
                            }
                        }
                    }
                }
                .arrives(0)

                SettingsGroup("Your hooks", footer: "A command hook runs a program on your desktop, so it is turned on and tested there. One this \(Device.noun) turned off can be turned back on here.") {
                    if live.hooks.isEmpty { EmptyRow(text: "No hooks yet.") }
                    ForEach(live.hooks) { hook in
                        hookRow(hook)
                    }
                }
                .arrives(1)
            }
            SettingsGroup {
                YouSettingsDesktopRow(title: "Add or edit a hook",
                                      reason: "A hook posts to an address or runs a command, so it is set up in Kairos on your desktop, where the exact step is confirmed before it is saved.",
                                      symbol: "plus")
            }
            .arrives(2)
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) { await live.read(.hooks) }
        .youSettingsConfirm($ask)
    }

    private var pausedWords: String {
        if !live.canResumeHooks { return "A command hook is on, so hooks are resumed on your desktop." }
        return live.hookUndo.paused ? "This \(Device.noun) paused them, so it can resume them." : "Nothing runs until you resume them."
    }

    @ViewBuilder
    private func hookRow(_ hook: YouSettingsHook) -> some View {
        let backOn = live.canTurnBackOn(hook)
        YouSettingsItemRow(title: hook.name, detail: "\(hook.event) · \(hook.does.lowercased()) · \(hook.lastRun)"
                           + (backOn ? "\nTurned off from this \(Device.noun)." : "")
                           + (live.hookResult[hook.id].map { "\n" + $0 } ?? ""),
                           status: hook.enabled ? (hook.runs.first?.word ?? "On") : "Off",
                           tone: hook.enabled ? (hook.runs.first?.tone ?? .ok) : .muted) {
            if hook.enabled {
                YouSettingsChangeButton(change: .hookEnabled(id: hook.id, name: hook.name, on: false), title: "Turn off", working: "Turning off...",
                                        danger: hook.isGuard) {
                    ask = Self.offAsk(hook)
                }
            } else if !hook.isCommand || backOn {
                YouSettingsChangeButton(change: .hookEnabled(id: hook.id, name: hook.name, on: true), title: backOn ? "Turn back on" : "Turn on",
                                        working: "Turning on...", prominent: backOn) {
                    Task { await live.perform(.hookEnabled(id: hook.id, name: hook.name, on: true)) }
                }
            }
            if !hook.isCommand {
                YouSettingsChangeButton(change: .hookTest(id: hook.id, name: hook.name), title: "Test", working: "Testing...") {
                    Task { await live.perform(.hookTest(id: hook.id, name: hook.name)) }
                }
            }
            if !hook.runs.isEmpty {
                YouPillButton(title: open.contains(hook.id) ? "Hide runs" : "Runs") {
                    withAnimation(Motion.snappy) {
                        if open.contains(hook.id) { open.remove(hook.id) } else { open.insert(hook.id) }
                    }
                }
            }
            YouSettingsChangeButton(change: .hookDelete(id: hook.id, name: hook.name), title: "Delete", working: "Deleting...", danger: true) {
                ask = YouSettingsAsk(change: .hookDelete(id: hook.id, name: hook.name), title: "Delete \(hook.name)?",
                                     detail: "It stops running at once.", confirm: "Delete hook")
            }
        }
        if open.contains(hook.id) {
            ForEach(hook.runs) { run in
                StatusRow(title: run.title, detail: run.detail, status: run.word, tone: run.tone.pill)
            }
        }
    }
}

// MARK: - Tool Store and tabs

struct YouSettingsStoreScreen: View {
    private let live = YouSettingsLive.shared
    @State private var query = ""
    @State private var ask: YouSettingsAsk?

    init() {}

    /// Debug pictures only: open with a confirm up.
    fileprivate init(ask: YouSettingsAsk?) {
        _ask = State(initialValue: ask)
    }

    fileprivate static func addonOffAsk(_ addon: YouSettingsAddon) -> YouSettingsAsk {
        YouSettingsAsk(change: .addonOff(id: addon.id, name: addon.name), title: "Turn \(addon.name) off?",
                       detail: "Its tools and skills stop until it is turned on again on your desktop.", confirm: "Turn off")
    }

    var body: some View {
        SettingsPage("Tool Store", subtitle: "Your skills, tools, tabs and add-ons on your desktop.") {
            SearchField(prompt: "Search skills, tools and tabs", text: $query)
                .arrives(0)

            YouSettingsNoticeLine(part: .tabs)
            YouSettingsNoticeLine(part: .addons)

            section(.skills, "Skills", loading: "Reading your skills.", count: skills.count) {
                if skills.isEmpty { EmptyRow(text: query.isEmpty ? "No skills yet." : "No skill matches.") }
                ForEach(skills) { skill in
                    YouSettingsItemRow(title: skill.id, detail: skill.problem ?? skill.about,
                                       status: skill.problem == nil ? nil : "Can't be read", tone: .bad)
                }
            }
            .arrives(1)

            section(.integrations, "Tool servers", loading: "Reading your tool servers.", count: servers.count) {
                if servers.isEmpty { EmptyRow(text: query.isEmpty ? "No tool servers yet." : "No tool server matches.") }
                ForEach(servers) { server in
                    YouSettingsItemRow(title: server.name, detail: [server.kindWord, server.host].compactMap { $0 }.joined(separator: " · "),
                                       status: server.status, tone: server.tone)
                }
            }
            .arrives(2)

            section(.tabs, "Tabs", loading: "Reading your tabs.", count: tabs.count) {
                if tabs.isEmpty { EmptyRow(text: query.isEmpty ? "No tabs yet." : "No tab matches.") }
                ForEach(tabs) { tab in
                    YouSettingsItemRow(title: tab.name, detail: tab.about, status: tab.status, tone: tab.tone) {
                        if tab.userTab && tab.on && YouSettingsLive.isAdmin {
                            YouSettingsChangeButton(change: .tabOff(slug: tab.id, name: tab.name), title: "Turn off", working: "Turning off...") {
                                Task { await live.perform(.tabOff(slug: tab.id, name: tab.name)) }
                            }
                        }
                    }
                }
            }
            .arrives(3)

            section(.addons, "Add-ons", loading: "Reading the add-ons.", count: addons.count) {
                if addons.isEmpty { EmptyRow(text: query.isEmpty ? "No add-ons." : "No add-on matches.") }
                ForEach(addons) { addon in
                    YouSettingsItemRow(title: addon.name, detail: addon.about,
                                       status: !addon.installed ? "Not installed" : addon.enabled ? "On" : "Off",
                                       tone: addon.installed && addon.enabled ? .ok : .muted) {
                        if addon.installed && addon.enabled && YouSettingsLive.isAdmin {
                            YouSettingsChangeButton(change: .addonOff(id: addon.id, name: addon.name), title: "Turn off", working: "Turning off...") {
                                ask = Self.addonOffAsk(addon)
                            }
                        }
                    }
                }
            }
            .arrives(4)

            section(.community, "Community", loading: "Reading the community catalog.", count: community.count,
                    footer: live.communityStale ? "This is the saved catalog. Refresh it on your desktop." : nil) {
                if community.isEmpty {
                    EmptyRow(text: !query.isEmpty ? "Nothing matches."
                             : live.communitySaved ? "The saved catalog is empty." : "No catalog is saved yet. Open the Tool Store on your desktop once.")
                }
                ForEach(community) { item in
                    YouSettingsItemRow(title: item.name, detail: item.about, status: item.status, tone: item.tone)
                }
            }
            .arrives(5)

            SettingsGroup {
                YouSettingsDesktopRow(title: "Install, review and share",
                                      reason: "Installing shows a scan of the files to review before anything runs, so it is done in the Tool Store on your desktop.",
                                      symbol: "bag")
            }
            .arrives(6)
        }
        .environment(\.youShowsLive, true)
        .task(id: YouSettingsLive.connectionKey) {
            await live.read(.skills)
            await live.read(.integrations)
            await live.read(.tabs)
            await live.read(.addons)
            await live.read(.community)
        }
        .youSettingsConfirm($ask)
    }

    @ViewBuilder
    private func section<Rows: View>(_ part: YouSettingsPart, _ title: String, loading: String, count: Int, footer: String? = nil,
                                     @ViewBuilder rows: () -> Rows) -> some View {
        if live.ready(part) {
            SettingsGroup("\(title) · \(count)", footer: footer) { rows() }
        } else {
            YouSettingsLoadLine(part: part, loading: loading)
        }
    }

    private func matches(_ texts: String...) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return needle.isEmpty || texts.contains { $0.lowercased().contains(needle) }
    }

    private var skills: [YouSettingsSkill] { live.skills.filter { matches($0.id, $0.about) } }
    private var servers: [YouSettingsIntegration] { live.integrations.filter { $0.kind == "mcp_server" && matches($0.name, $0.kindWord) } }
    private var tabs: [YouSettingsTab] { live.tabs.filter { matches($0.name, $0.about, $0.id) } }
    private var addons: [YouSettingsAddon] { live.addons.filter { matches($0.name, $0.about) } }
    private var community: [YouSettingsCommunityItem] { live.community.filter { matches($0.name, $0.about) } }
}

struct YouSettingsAddTabScreen: View {
    var fixture: [PhoneTab]? = nil
    var fixtureOffline = false
    private let tabs = TabsStore.shared

    private var labels: [PhoneTabLabel] { fixture?.map(\.label) ?? tabs.labels }
    private var offline: Bool { fixture != nil ? fixtureOffline : tabs.offline }
    private var waiting: Bool { fixture == nil && tabs.waiting }

    var body: some View {
        SettingsPage("Add a tab", subtitle: "Tabs on your desktop, built by you or ready-made.") {
            if offline {
                EmptyRow(text: TabPageState.offline.line)
            } else if waiting {
                EmptyRow(text: "Reading your tabs from your desktop.")
            } else if fixture == nil, let problem = tabs.problem {
                EmptyRow(text: problem)
            }
            if !waiting || !labels.isEmpty {
                let prebuilt = labels.filter { tab in
                    !offline && (fixture?.first { $0.slug == tab.slug } ?? tabs.entry(tab.slug))?.kind == "prebuilt"
                }
                SettingsGroup("Your tabs") {
                    let own = labels.filter { !prebuilt.contains($0) }
                    if own.isEmpty { EmptyRow(text: "No tabs of your own yet.") }
                    ForEach(own) { row($0) }
                }
                .arrives(0)
                if !offline {
                    SettingsGroup("Prebuilt") {
                        if prebuilt.isEmpty { EmptyRow(text: "No ready-made tabs.") }
                        ForEach(prebuilt) { row($0) }
                    }
                    .arrives(1)
                }
            }
            SettingsGroup("Make your own") {
                YouSettingsDesktopRow(title: "Build, install or turn on a tab",
                                      reason: "A tab runs its own code, so its files are reviewed and approved in the Tool Store on your desktop before it turns on.",
                                      symbol: "plus.square.dashed")
            }
            .arrives(2)
        }
        .environment(\.youShowsLive, true)
        .refreshable { if fixture == nil { await tabs.refresh() } }
        .youDestinations()
    }

    private func row(_ tab: PhoneTabLabel) -> some View {
        NavigationLink(value: YouRoute.liveTab(tab.slug)) {
            HStack(spacing: 12) {
                PhoneTabIcon(tab: tab)
                RowLabel(title: tab.name)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.inkFaint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .disabled(offline)
        .opacity(offline ? 0.45 : 1)
    }
}

// MARK: - Debug pictures

enum YouSettingsDebug {
    /// Live pages drawn from the bundled sample answers, unpaired, so the build can picture them.
    static func view(_ name: String) -> AnyView? {
        let live = YouSettingsLive.shared
        switch name {
        case "settings-checks": return AnyView(YouSettingsChecksView())
        case "live-integrations": live.debugFill(); return AnyView(YouSettingsIntegrationsScreen())
        case "live-integrations-failed": live.debugFill(failing: [.integrations]); return AnyView(YouSettingsIntegrationsScreen())
        case "live-catalog": live.debugFill(); return AnyView(YouSettingsCatalogScreen())
        case "live-google": live.debugFill(); return AnyView(YouSettingsGoogleScreen())
        case "live-images": live.debugFill(); return AnyView(YouSettingsImagesScreen())
        case "live-images-member": live.debugFill(); live.apply(.images, .failure(APIError.server(status: 403, detail: "")))
            return AnyView(YouSettingsImagesScreen())
        case "live-vault": live.debugFill(); return AnyView(YouSettingsVaultScreen())
        case "live-phone": live.debugFill(); return AnyView(YouSettingsPhoneScreen())
        case "live-users": return AnyView(YouSettingsUsersScreen())
        case "live-system": live.debugFill(); return AnyView(YouSettingsSystemScreen())
        case "live-logs": live.debugFill(); return AnyView(YouSettingsLogsScreen())
        case "live-runs": live.debugFill(); return AnyView(YouSettingsRunsScreen())
        case "live-sandbox": live.debugFill(); return AnyView(YouSettingsSandboxScreen())
        case "live-checkpoints": live.debugFill(); return AnyView(YouSettingsCheckpointsScreen())
        case "live-hooks": live.debugFill(); return AnyView(YouSettingsHooksScreen())
        case "live-hooks-failed": live.debugFill(failing: [.hooks]); return AnyView(YouSettingsHooksScreen())
        case "live-store": live.debugFill(); return AnyView(YouSettingsStoreScreen())
        case "live-add-tab": return AnyView(YouSettingsAddTabScreen(fixture: TabWebFixture.entries))
        // Drawn as an admin, so the admin-only buttons and confirms are pictured too.
        case "live-store-admin": YouSettingsLive.debugAdmin = true; live.debugFill(); return AnyView(YouSettingsStoreScreen())
        case "live-sandbox-open": YouSettingsLive.debugAdmin = true; live.debugFill(); return AnyView(YouSettingsSandboxScreen(open: ["sb1"]))
        case "live-checkpoints-open":
            YouSettingsLive.debugAdmin = true; live.debugFill()
            return AnyView(YouSettingsCheckpointsScreen(open: ["cp1"]))
        case "live-checkpoints-member":
            live.debugFill()
            return AnyView(YouSettingsCheckpointsScreen(open: ["cp1"]))
        case "live-checkpoints-confirm":
            YouSettingsLive.debugAdmin = true; live.debugFill()
            let ready = (live.checkpointFiles["cp1"] ?? []).filter { $0.state == "available" }
            return AnyView(YouSettingsCheckpointsScreen(open: ["cp1"], ask: YouSettingsCheckpointsScreen.restoreAsk("cp1", ready)))
        case "live-hooks-pause-confirm":
            YouSettingsLive.debugAdmin = true; live.debugFill()
            return AnyView(YouSettingsHooksScreen(ask: YouSettingsHooksScreen.pauseAsk()))
        case "live-hooks-off-confirm":
            YouSettingsLive.debugAdmin = true; live.debugFill()
            return AnyView(YouSettingsHooksScreen(ask: live.hooks.first { $0.isGuard }.map(YouSettingsHooksScreen.offAsk)))
        case "live-hooks-undo":
            YouSettingsLive.debugAdmin = true; live.debugFill(); live.debugUndo(off: ["h2"], paused: true)
            return AnyView(YouSettingsHooksScreen())
        case "live-images-limit-confirm":
            YouSettingsLive.debugAdmin = true; live.debugFill()
            return AnyView(YouSettingsImagesScreen(limit: 100, ask: YouSettingsImagesScreen.limitAsk(100, current: live.images?.limit ?? 0)))
        case "live-integrations-admin": YouSettingsLive.debugAdmin = true; live.debugFill(); return AnyView(YouSettingsIntegrationsScreen())
        // The list failed, so the More group (with the admin-only Image generation row) is in view.
        case "live-integrations-admin-more":
            YouSettingsLive.debugAdmin = true; live.debugFill(failing: [.integrations])
            return AnyView(YouSettingsIntegrationsScreen())
        case "live-store-addon-confirm":
            YouSettingsLive.debugAdmin = true; live.debugFill()
            return AnyView(YouSettingsStoreScreen(ask: live.addons.first { $0.installed && $0.enabled }.map(YouSettingsStoreScreen.addonOffAsk)))
        default: return nil
        }
    }
}
