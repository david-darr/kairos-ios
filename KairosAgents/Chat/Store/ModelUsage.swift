import Foundation

/// One row of the Model usage panel: a provider's allowance for one sign-in, or a model with its own quota.
nonisolated struct ModelUsageGroup: Identifiable, Sendable {
    let id: String
    /// "Claude", or "Claude · Personal" when the provider has more than one signed-in account.
    let name: String
    let hour: Double?
    let week: Double?
    let hourReset: Date?
    let weekReset: Date?

    static func groups(_ plan: BotKnowPlanDTO) -> [Self] {
        var entries: [Entry] = []
        var seen: Set<String> = []
        var seenAllowances: Set<Allowance> = []

        for model in BotKnowWire.items(plan.models).items {
            guard let quota = model.quota else { continue }
            append(quota, provider: quota.provider ?? model.provider, account: model.account?.value ?? quota.account?.value,
                   id: "model-\(model.id)", fallback: model.name ?? model.id)
        }
        // Older desktops only report provider-level readings. Skip any already listed with a model.
        for (index, quota) in BotKnowWire.items(plan.providers).items.enumerated() {
            append(quota, provider: quota.provider, account: quota.account?.value, id: "provider-\(index)", fallback: "Model group")
        }
        return label(entries)

        func append(_ quota: BotKnowPlanProviderDTO, provider: String?, account: UsageAccountDTO?, id: String, fallback: String) {
            let windows = BotKnowWire.items(quota.windows).items
            let hour = windows.first { $0.id == "session" || $0.name?.lowercased() == "5-hour" }.flatMap(Reading.init)
            let week = windows.first { $0.id == "weekly" || $0.name?.lowercased() == "weekly" }.flatMap(Reading.init)
            guard hour != nil || week != nil else { return }
            let name = provider?.capitalized ?? fallback
            if let key = account?.key {
                // Each sign-in is its own allowance, even when two read the same.
                guard seen.insert("\(name)|\(key)").inserted else { return }
            } else {
                guard seenAllowances.insert(Allowance(name: name, hour: hour, week: week)).inserted else { return }
            }
            entries.append(Entry(id: id, provider: name, account: account, hour: hour, week: week))
        }
    }

    /// Providers keep their order; within one, the default account comes first. A provider with several accounts
    /// names each one: "Claude · Personal", "Claude · FedStack".
    private static func label(_ entries: [Entry]) -> [Self] {
        var providers: [String] = []
        for entry in entries where !providers.contains(entry.provider) { providers.append(entry.provider) }

        return providers.flatMap { provider -> [Self] in
            let mine = entries.filter { $0.provider == provider }
            let accounts = Set(mine.compactMap { $0.account?.key })
            let ordered = mine.enumerated().sorted { a, b in
                let ad = a.element.account?.isDefault == true, bd = b.element.account?.isDefault == true
                return ad != bd ? ad : a.offset < b.offset
            }.map(\.element)
            return ordered.map { entry in
                var name = entry.provider
                if accounts.count > 1, let label = entry.account?.label { name += " · \(label)" }
                return Self(id: entry.id, name: name, hour: entry.hour?.percent, week: entry.week?.percent,
                            hourReset: entry.hour?.reset, weekReset: entry.week?.reset)
            }
        }
    }

    private nonisolated struct Entry {
        let id: String
        let provider: String
        let account: UsageAccountDTO?
        let hour: Reading?
        let week: Reading?
    }

    private nonisolated struct Allowance: Hashable {
        let name: String
        let hour: Reading?
        let week: Reading?
    }

    private nonisolated struct Reading: Hashable {
        let percent: Double?
        // Separate allowances can have the same percentages and different reset schedules.
        let reset: Date?

        init?(_ window: BotKnowPlanWindowDTO) {
            if let used = window.usedPercent, used.isFinite {
                percent = min(100, max(0, used))
            } else {
                percent = nil
            }
            reset = window.resetsAt?.date
            guard percent != nil || reset != nil else { return nil }
        }
    }
}

extension UsageAccountDTO {
    /// What tells two sign-ins apart.
    nonisolated var key: String? { Self.nonEmpty(signIn) ?? Self.nonEmpty(name) ?? Self.nonEmpty(email) }
    /// What a person calls it: its name, else its email.
    nonisolated var label: String? { Self.nonEmpty(name) ?? Self.nonEmpty(email) }

    private nonisolated static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
