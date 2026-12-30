import SwiftUI

// Details, the first page of Kip's one Settings button, on a computer whose Kip page is the round table (`page.table`): who he is now,
// Call and Email, his browser and computer, what he may read, the devices, and the way to what he did. An older computer keeps the
// settings it had.

/// GET /api/front-desk/panel, only the devices.
nonisolated struct KipDeviceDTO: Decodable, Sendable, Hashable {
    var name: String?
    var kind: String?
    var current: Bool?
}
nonisolated struct KipDevicesDTO: Decodable, Sendable { var devices: [KipDeviceDTO]? }

extension APIClient {
    func kipDevices() async throws -> KipDevicesDTO { try await get("/api/front-desk/panel") }
}

nonisolated enum KipDetailsWords {
    /// Whether this computer's Kip page has the one Settings button with Details first.
    static func oneButton(_ companion: KipCompanionDTO?) -> Bool { companion?.page?["table"]?.bool == true }

    static func ago(_ at: Double, now: Double) -> String {
        let seconds = max(0, (now - at).rounded())
        if seconds < 60 { return "just now" }
        let minutes = (seconds / 60).rounded()
        if minutes < 60 { return "\(Int(minutes)) \(minutes == 1 ? "minute" : "minutes") ago" }
        let hours = (minutes / 60).rounded()
        if hours < 48 { return "\(Int(hours)) \(hours == 1 ? "hour" : "hours") ago" }
        return "\(Int((hours / 24).rounded())) days ago"
    }

    /// The desktop's own status line (static/js/kipRowModel.js).
    static func status(_ status: String?, needs: Int?, checked: Date?, now: Date = Date()) -> String {
        switch status {
        case "paused": return "Paused"
        case "working": return "Working on something for you"
        case "needs": return needs == 1 ? "One thing needs you" : "\(needs.map(String.init) ?? "Some") things need you"
        default:
            guard let checked else { return "" }
            return Calendar.current.isDate(checked, inSameDayAs: now) ? "Checked your day " + ago(checked.timeIntervalSince1970, now: now.timeIntervalSince1970) : "Not checked today"
        }
    }

    /// "Last checked ..." and why he is paused; nothing when the computer says nothing about it.
    static func prep(_ status: KipDailyDTO.Status?, now: Date = Date()) -> [String] {
        guard let status else { return [] }
        let checked = status.checkedAt.map { $0 > 0 ? "Last checked " + ago($0, now: now.timeIntervalSince1970) : "Not checked yet" } ?? "Not checked yet"
        let paused = status.paused?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return paused.isEmpty ? [checked] : [checked, paused]
    }
}

struct KipDetails: View {
    let bot: Bot
    let open: (BotsRoute) -> Void
    let call: () -> Void
    let say: (String) -> Void

    @State private var devices: [KipDeviceDTO] = []
    private var kip: KipLive { .shared }
    private var sample: Bool { Connection.shared.usesSampleData }

    private static let kinds = [("mail", "Mail"), ("calendar", "Calendar"), ("files", "Files"), ("contacts", "Contacts")]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            who
            HStack(spacing: 8) {
                PillButton(title: "Call", look: .filled) { Haptics.tap(); call() }
                PillButton(title: "Email") { Haptics.tap(); open(.settings(bot.id, .delivery)) }
            }
            .padding(.vertical, 8)
            rule
            KipLineView(title: "\(bot.name)’s browser", press: { say("The browser is on your computer.") })
            rule
            KipLineView(title: "\(bot.name)’s computer", press: { say("His computer is on your computer.") })
            rule
            head("What I can see")
            if kip.shownAccess.isEmpty {
                KipLineView(title: "Nothing yet. Let me look", note: "Connect an account on your computer.")
            }
            ForEach(kip.shownAccess) { account in
                VStack(alignment: .leading, spacing: 8) {
                    Text(account.address ?? "An account").font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { chips(account) }
                        VStack(alignment: .leading, spacing: 6) { chips(account) }
                    }
                }
                .padding(.vertical, 9)
                rule
            }
            head("Devices")
            ForEach(shownDevices, id: \.self) { device in
                KipLineView(title: device.name ?? "A device", note: device.kind == "phone" ? (device.current == true ? "This \(Device.noun)" : "Phone") : "Computer")
                rule
            }
            KipLineView(title: "Recent activity", tail: "See", press: { open(.activity(bot.id)) })
        }
        .task {
            guard !sample, let client = Connection.shared.client else { return }
            let account = BotsStore.accountKey
            if let read = try? await client.kipDevices(), account == BotsStore.accountKey { devices = read.devices ?? [] }
        }
    }

    private var shownDevices: [KipDeviceDTO] {
        sample ? [KipDeviceDTO(name: "Desk computer", kind: "computer"), KipDeviceDTO(name: "This \(Device.noun)", kind: "phone", current: true)] : devices
    }

    private var rule: some View { Palette.line.frame(height: 1) }

    private func head(_ title: String) -> some View {
        Text(title).font(KFont.ui(14, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.ink)
            .padding(.top, 18).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }

    private var who: some View {
        let companion = kip.shownCompanion
        let status = KipDetailsWords.status(companion?.status, needs: companion?.needsCount, checked: companion?.lastCheckAt?.date)
        return HStack(alignment: .top, spacing: 12) {
            Button { Haptics.tap(); open(.settings(bot.id, .look)) } label: { BotFace(bot: bot, size: 60) }
                .buttonStyle(PressStyle(scale: 0.95))
                .accessibilityLabel("Change how \(bot.name) looks")
            VStack(alignment: .leading, spacing: 2) {
                Text(bot.name).font(KFont.display(26, relativeTo: .title2)).foregroundStyle(Palette.ink)
                if !status.isEmpty { Text(status).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim) }
                ForEach(KipDetailsWords.prep(kip.shownDaily?.status), id: \.self) { line in
                    Text(line).font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 12)
    }

    /// One chip for each kind the account can give. The phone only takes one away.
    @ViewBuilder
    private func chips(_ account: KipAccessAccountDTO) -> some View {
        ForEach(Self.kinds.filter { account.unavailable?[$0.0] == nil && account.switches?[$0.0] != nil }, id: \.0) { kind, title in
            let on = account.switches?[kind] == true
            PillButton(title: title, look: on ? .filled : .plain) {
                Haptics.select()
                if on { kip.turnOff(account, kind: kind, say: say) } else { say("Turn \(title.lowercased()) on in Kairos on your computer.") }
            }
            .accessibilityLabel("\(title), \(on ? "on" : "off")")
        }
    }
}
