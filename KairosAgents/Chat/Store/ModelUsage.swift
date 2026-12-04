import Foundation

nonisolated struct ModelUsageGroup: Identifiable, Sendable {
    let id: String
    let name: String
    let hour: Double?
    let week: Double?
    let hourReset: Date?
    let weekReset: Date?

    static func groups(_ plan: BotKnowPlanDTO) -> [Self] {
        var groups: [Self] = []
        var seen: Set<Allowance> = []

        for model in BotKnowWire.items(plan.models).items {
            guard let quota = model.quota else { continue }
            append(quota, provider: quota.provider ?? model.provider, id: "model-\(model.id)", fallback: model.name ?? model.id)
        }
        // Older desktops only report provider-level readings. Skip any already listed with a model.
        for (index, quota) in BotKnowWire.items(plan.providers).items.enumerated() {
            append(quota, provider: quota.provider, id: "provider-\(index)", fallback: "Model group")
        }
        return groups

        func append(_ quota: BotKnowPlanProviderDTO, provider: String?, id: String, fallback: String) {
            let windows = BotKnowWire.items(quota.windows).items
            let hour = windows.first { $0.id == "session" || $0.name?.lowercased() == "5-hour" }.flatMap(Reading.init)
            let week = windows.first { $0.id == "weekly" || $0.name?.lowercased() == "weekly" }.flatMap(Reading.init)
            guard hour != nil || week != nil else { return }
            let name = provider?.capitalized ?? fallback
            let allowance = Allowance(name: name, hour: hour, week: week)
            guard seen.insert(allowance).inserted else { return }
            groups.append(Self(id: id, name: name, hour: hour?.percent, week: week?.percent,
                               hourReset: hour?.reset, weekReset: week?.reset))
        }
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
