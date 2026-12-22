import Foundation

/// The usage reading of one chat's own model, for the header ring, its drawer and the model card's ring.
///
/// GET /api/bot-usage/plan lists every connection in `models` under its own id (quota_usage.py: _model_entry), the id
/// a chat keeps as `ChatSettings.modelID`. So the chat's row is looked up, never guessed from a name: a second sign-in
/// shows its own allowance, and an API or local model, which has none, shows no reading.
nonisolated struct ChatUsageReading: Sendable, Equatable {
    nonisolated struct Window: Sendable, Equatable {
        let label: String
        let percent: Double?
        let reset: Date?
    }

    /// "Claude", or "Claude · Work" when that provider has more than one sign-in.
    let name: String
    var hour: Window?
    var week: Window?
    /// Allowances with names of their own (Antigravity names them itself), when it reports no 5-hour or weekly one.
    var others: [Window] = []
    /// The one of `others` that is this chat's: the only one, or the one named after the chat's version.
    var own: Window?

    var isEmpty: Bool { hour == nil && week == nil && others.isEmpty }
    /// What the ring shows.
    var ring: Double? { hour == nil && week == nil ? own?.percent : hour?.percent }
    /// The drawer's lines. A subscription always has both of its lines, so a missing one says so.
    var lines: [Window] {
        if hour == nil && week == nil { return Array(others.prefix(2)) }
        return [hour ?? Window(label: "5-hour", percent: nil, reset: nil), week ?? Window(label: "Weekly", percent: nil, reset: nil)]
    }

    /// The drawer's heading: the account and the chat's current model.
    static func heading(_ reading: Self?, _ settings: ChatSettings) -> String {
        guard let reading else { return settings.chip }
        let model = settings.versionName ?? settings.modelName
        return reading.name == model ? model : "\(reading.name) · \(model)"
    }

    /// nil when the desktop reports no allowance for this chat's connection, or none has been read yet.
    static func reading(for settings: ChatSettings, in plan: BotKnowPlanDTO?) -> Self? {
        guard let plan, let id = settings.modelID else { return nil }
        let models = BotKnowWire.items(plan.models).items
        let providers = BotKnowWire.items(plan.providers).items

        if !(plan.models ?? []).isEmpty {
            // The desktop lists its connections: this one's own entry, or no reading.
            guard let mine = models.first(where: { $0.id == id }), let quota = mine.quota,
                  let provider = quota.provider ?? mine.provider else { return nil }
            return make(quota, provider: provider, account: mine.account?.value ?? quota.account?.value, settings, models, providers)
        }
        // An older desktop reports subscriptions only. One reading for this kind of connection can only be this chat's.
        guard let provider = subscription(settings.source) else { return nil }
        let rows = providers.filter { $0.provider == provider }
        guard rows.count == 1, let quota = rows.first else { return nil }
        return make(quota, provider: provider, account: quota.account?.value, settings, models, providers)
    }

    /// The provider behind a connection's kind, from the app's own word for it (LiveBackend.sourceWord) or the
    /// desktop's. The whole word: "API · claude-…" and "This PC · gpt-…" are not subscriptions.
    private static func subscription(_ source: String) -> String? {
        switch source {
        case "Claude subscription", "claude_cli": return "claude"
        case "Codex", "codex_cli": return "codex"
        case "Antigravity", "antigravity_cli": return "antigravity"
        default: return nil
        }
    }

    private static func make(_ quota: BotKnowPlanProviderDTO, provider: String, account: UsageAccountDTO?, _ settings: ChatSettings,
                             _ models: [ModelUsageModelDTO], _ providers: [BotKnowPlanProviderDTO]) -> Self {
        var accounts = Set(models.filter { ($0.quota?.provider ?? $0.provider) == provider }
            .compactMap { ($0.account?.value ?? $0.quota?.account?.value)?.key })
        accounts.formUnion(providers.filter { $0.provider == provider }.compactMap { $0.account?.value?.key })
        var name = provider.capitalized
        if accounts.count > 1, let label = account?.label { name += " · \(label)" }

        var out = Self(name: name)
        for window in BotKnowWire.items(quota.windows).items {
            let percent = window.usedPercent.flatMap { $0.isFinite ? min(100, max(0, $0)) : nil }
            let reset = window.resetsAt?.date
            guard percent != nil || reset != nil else { continue }
            if window.id == "session" || window.name?.lowercased() == "5-hour" {
                out.hour = out.hour ?? Window(label: "5-hour", percent: percent, reset: reset)
            } else if window.id == "weekly" || window.name?.lowercased() == "weekly" {
                out.week = out.week ?? Window(label: "Weekly", percent: percent, reset: reset)
            } else if let label = window.name ?? window.id {
                out.others.append(Window(label: label, percent: percent, reset: reset))
            }
        }
        out.own = out.others.count == 1 ? out.others.first : out.others.first { $0.label == settings.versionID }
        return out
    }
}

// MARK: - Checks

/// Made-up plans through the real decoder and lookup, run with the others on `chat.decoders`.
nonisolated enum ChatUsageChecks {
    /// Two Claude sign-ins, Codex, Antigravity, an API model named like Claude and a local one named like GPT.
    static let planJSON = #"""
    {"models": [
        {"id": "ep-claude", "name": "Claude", "kind": "claude_cli", "provider": "claude",
         "account": {"sign_in": "first", "name": "Personal", "email": null, "default": true},
         "quota": {"provider": "claude", "status": "ok", "windows": [
            {"name": "5-hour", "used_percent": 42.5, "resets_at": 1796413680},
            {"name": "Weekly", "used_percent": 64, "resets_at": 1796932080}]}},
        {"id": "ep-claude-work", "name": "Claude Work", "kind": "claude_cli", "provider": "claude",
         "account": {"sign_in": "s-work", "name": "Work", "email": null, "default": false},
         "quota": {"provider": "claude", "status": "ok", "windows": [
            {"name": "5-hour", "used_percent": 12, "resets_at": 1796420880},
            {"name": "Weekly", "used_percent": 31, "resets_at": 1797018480}]}},
        {"id": "ep-codex", "name": "Codex", "kind": "codex_cli", "provider": "codex",
         "account": {"sign_in": "first", "name": "First sign-in", "email": null, "default": true},
         "quota": {"provider": "codex", "status": "ok", "windows": [
            {"name": "5-hour", "used_percent": 22, "resets_at": 1796413680},
            {"name": "Weekly", "used_percent": 9, "resets_at": 1796932080}]}},
        {"id": "ep-gemini", "name": "Antigravity", "kind": "antigravity_cli", "provider": "antigravity",
         "account": {"sign_in": "first", "name": "First sign-in", "email": null, "default": true},
         "quota": {"provider": "antigravity", "status": "ok", "windows": [
            {"name": "gemini", "used_percent": 25, "resets_at": 1796932080}]}},
        {"id": "ep-api", "name": "Claude Opus API", "kind": "api", "provider": null, "account": null, "quota": null},
        {"id": "ep-qwen", "name": "gpt-oss local", "kind": "local", "provider": null, "account": null, "quota": null}],
     "providers": [
        {"provider": "claude", "account": {"sign_in": "first", "name": "Personal", "default": true},
         "windows": [{"name": "5-hour", "used_percent": 42.5, "resets_at": 1796413680}]},
        {"provider": "claude", "account": {"sign_in": "s-work", "name": "Work", "default": false},
         "windows": [{"name": "5-hour", "used_percent": 12, "resets_at": 1796420880}]},
        {"provider": "codex", "account": {"sign_in": "first", "name": "First sign-in", "default": true},
         "windows": [{"name": "5-hour", "used_percent": 22, "resets_at": 1796413680}]}]}
    """#

    /// An older desktop: subscriptions only, and two Codex rows it cannot tell apart.
    static let providersOnly = #"""
    {"providers": [
        {"provider": "claude", "windows": [{"name": "5-hour", "used_percent": 42.5}, {"name": "Weekly", "used_percent": 64}]},
        {"provider": "codex", "windows": [{"name": "5-hour", "used_percent": 22}]},
        {"provider": "codex", "windows": [{"name": "5-hour", "used_percent": 80}]}]}
    """#

    private static func chat(_ id: String?, _ name: String, _ source: String, version: String? = nil) -> ChatSettings {
        var settings = ChatSettings()
        settings.modelID = id
        settings.modelName = name
        settings.source = source
        settings.versionID = version
        settings.versionName = version
        return settings
    }

    static let all: [DecodeCheck] = [
        DecodeCheck("chatusage.sign-ins") {
            let plan = try KJSON.decode(BotKnowPlanDTO.self, from: planJSON)
            let first = chat("ep-claude", "Claude", "Claude subscription", version: "Opus 5.5")
            let second = chat("ep-claude-work", "Claude Work", "Claude subscription", version: "Opus 5.5")
            let a = ChatUsageReading.reading(for: first, in: plan), b = ChatUsageReading.reading(for: second, in: plan)
            guard a?.ring == 42.5, a?.week?.percent == 64, b?.ring == 12, b?.week?.percent == 31,
                  b?.hour?.reset?.timeIntervalSince1970 == 1796420880,
                  ChatUsageReading.heading(a, first) == "Claude · Personal · Opus 5.5",
                  ChatUsageReading.heading(b, second) == "Claude · Work · Opus 5.5"
            else { throw SampleMismatch("sign-ins: \(String(describing: a)), \(String(describing: b))") }
            return "each Claude sign-in reads its own"
        },
        DecodeCheck("chatusage.codex") {
            let plan = try KJSON.decode(BotKnowPlanDTO.self, from: planJSON)
            let settings = chat("ep-codex", "Codex", "Codex")
            let row = ChatUsageReading.reading(for: settings, in: plan)
            guard row?.ring == 22, row?.week?.percent == 9, ChatUsageReading.heading(row, settings) == "Codex"
            else { throw SampleMismatch("codex: \(String(describing: row))") }
            return "Codex, one sign-in, no account named"
        },
        DecodeCheck("chatusage.antigravity") {
            let plan = try KJSON.decode(BotKnowPlanDTO.self, from: planJSON)
            let row = ChatUsageReading.reading(for: chat("ep-gemini", "Antigravity", "Antigravity"), in: plan)
            guard row?.name == "Antigravity", row?.ring == 25, row?.lines.map(\.label) == ["gemini"]
            else { throw SampleMismatch("antigravity: \(String(describing: row))") }
            // Several allowances: only the one named after the chat's version fills the ring.
            let two = try KJSON.decode(BotKnowPlanDTO.self, from: #"""
            {"models": [{"id": "g", "provider": "antigravity", "quota": {"provider": "antigravity", "windows": [
                {"name": "made-up-pro", "used_percent": 90}, {"name": "made-up-flash", "used_percent": 5}]}}]}
            """#)
            guard ChatUsageReading.reading(for: chat("g", "Antigravity", "Antigravity"), in: two)?.ring == nil,
                  ChatUsageReading.reading(for: chat("g", "Antigravity", "Antigravity", version: "made-up-flash"), in: two)?.ring == 5
            else { throw SampleMismatch("antigravity with two allowances") }
            return "its own allowance, by its own name"
        },
        DecodeCheck("chatusage.api-and-local") {
            let plan = try KJSON.decode(BotKnowPlanDTO.self, from: planJSON)
            let old = try KJSON.decode(BotKnowPlanDTO.self, from: providersOnly)
            let api = chat("ep-api", "Claude Opus API", "API · claude-opus-5-5", version: "claude-opus-5-5")
            let local = chat("ep-qwen", "gpt-oss local", "This PC · gpt-oss")
            for settings in [api, local] {
                guard ChatUsageReading.reading(for: settings, in: plan) == nil, ChatUsageReading.reading(for: settings, in: old) == nil
                else { throw SampleMismatch("\(settings.modelName) got a subscription's reading") }
            }
            return "no reading, on either desktop"
        },
        DecodeCheck("chatusage.old-desktop") {
            let old = try KJSON.decode(BotKnowPlanDTO.self, from: providersOnly)
            guard ChatUsageReading.reading(for: chat("ep-claude", "Claude", "Claude subscription"), in: old)?.ring == 42.5,
                  ChatUsageReading.reading(for: chat("ep-codex", "Codex", "Codex"), in: old) == nil,
                  ChatUsageReading.reading(for: chat("ep-gemini", "Antigravity", "Antigravity"), in: old) == nil
            else { throw SampleMismatch("providers only") }
            return "the only Claude row; none of two Codex rows"
        },
        DecodeCheck("chatusage.switch") {
            let plan = try KJSON.decode(BotKnowPlanDTO.self, from: planJSON)
            var settings = chat("ep-claude", "Claude", "Claude subscription", version: "Opus 5.5")
            var seen = [ChatUsageReading.reading(for: settings, in: plan)?.ring]
            for next in [chat("ep-claude-work", "Claude Work", "Claude subscription"), chat("ep-codex", "Codex", "codex_cli"),
                         chat("ep-api", "Claude Opus API", "API"), chat("ep-new", "Claude New", "Claude subscription")] {
                settings = next
                seen.append(ChatUsageReading.reading(for: settings, in: plan)?.ring)
            }
            guard seen == [42.5, 12, 22, nil, nil], ChatUsageReading.reading(for: settings, in: nil) == nil
            else { throw SampleMismatch("switching: \(seen)") }
            return "the new model's number at once, or none"
        },
    ]
}
