import Foundation

nonisolated struct ModelUsageGroup: Identifiable, Sendable {
    let id: String
    let title: String
    var signIn: ModelUsageSignInDTO? = nil
    var reading: ModelUsageReading? = nil
    var models: [ModelUsageModelDTO] = []

    var kindLabel: String? {
        switch models.first?.kind {
        case "local": "Local"
        case "api": "API"
        default: nil
        }
    }

    var status: String? {
        if let status = reading?.status { return status }
        if signIn?.signedIn == false { return "needs_sign_in" }
        return models.first?.status
    }

    /// Endpoints sharing a sign-in share its allowance, but each keeps its own recorded tokens.
    static func groups(_ plan: BotKnowPlanDTO, signIns: ModelUsageSignInsDTO?) -> [Self] {
        let readings = BotKnowWire.items(plan.providers).items.map(ModelUsageReading.init)
        var signInByEndpoint: [String: ModelUsageSignInDTO] = [:]
        for signIn in BotKnowWire.items(signIns?.signIns).items {
            for endpoint in signIn.endpointIds ?? [] { signInByEndpoint[endpoint] = signIn }
        }

        var groups: [Self] = []
        for model in BotKnowWire.items(plan.models).items {
            let signIn = signInByEndpoint[model.id]
            let provider = model.quota?.provider ?? model.provider ?? signIn?.kind ?? Self.provider(forKind: model.kind)
            var reading = model.quota.map(ModelUsageReading.init)
            // Older plan responses listed the model's kind and kept its only reading at the top level.
            if reading == nil, model.status == nil, let provider {
                reading = readings.first { $0.provider == provider }
            }
            let shared = groups.firstIndex { group in
                if let signIn { return group.signIn?.id == signIn.id && group.signIn?.kind == signIn.kind }
                return reading != nil && group.signIn == nil && group.reading == reading
            }
            if let shared {
                groups[shared].models.append(model)
                if groups[shared].reading == nil { groups[shared].reading = reading }
            } else {
                groups.append(Self(id: "model-\(model.id)",
                                   title: provider.map(providerTitle) ?? model.name ?? model.model ?? model.id,
                                   signIn: signIn, reading: reading, models: [model]))
            }
        }
        for (index, reading) in readings.enumerated() where !groups.contains(where: { $0.reading == reading }) {
            groups.append(Self(id: "provider-\(index)",
                               title: reading.provider.map(providerTitle) ?? "Model group", reading: reading))
        }
        return groups
    }

    private static func provider(forKind kind: String?) -> String? {
        switch kind {
        case "claude_cli": "claude"
        case "codex_cli": "codex"
        case "antigravity_cli": "antigravity"
        default: nil
        }
    }

    private static func providerTitle(_ provider: String) -> String {
        switch provider {
        case "claude": "Claude"
        case "codex": "Codex"
        case "antigravity": "Antigravity"
        default: provider.capitalized
        }
    }
}

nonisolated struct ModelUsageReading: Equatable, Sendable {
    let provider: String?
    let status: String?
    let note: String?
    let stale: Bool
    let updatedAt: Date?
    let windows: [Window]

    struct Window: Equatable, Sendable {
        let name: String
        let percent: Double?
        let resetsAt: Date?
    }

    init(_ quota: BotKnowPlanProviderDTO) {
        provider = quota.provider
        status = quota.status
        note = quota.note
        stale = quota.stale == true
        updatedAt = quota.updatedAt?.date
        windows = BotKnowWire.items(quota.windows).items.map {
            Window(name: $0.name ?? "Usage limit", percent: $0.usedPercent, resetsAt: $0.resetsAt?.date)
        }
    }
}
