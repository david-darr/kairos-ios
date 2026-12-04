import Foundation

/// One connected endpoint in the desktop usage overlay (core/quota_usage.py: _model_entry).
nonisolated struct ModelUsageModelDTO: Decodable, Sendable {
    var id: String
    var name: String?
    var kind: String?
    var model: String?
    var provider: String?
    var status: String?
    var quota: BotKnowPlanProviderDTO?
    var recorded: ModelUsageTokens?
}

nonisolated struct ModelUsageTokens: Decodable, Sendable {
    var todayTokens: Int64?
    var weekTokens: Int64?
    var totalTokens: Int64?
}

/// The display fields from GET /api/model-sign-ins. Endpoint IDs identify the shared allowance.
nonisolated struct ModelUsageSignInsDTO: Decodable, Sendable {
    var signIns: [BotKnowLossy<ModelUsageSignInDTO>]?
}

nonisolated struct ModelUsageSignInDTO: Decodable, Sendable {
    var id: String
    var kind: String
    var name: String?
    var plan: String?
    var signedIn: Bool?
    var endpointIds: [String]?
}

extension APIClient {
    func modelUsageSignIns() async throws -> ModelUsageSignInsDTO {
        try await get("/api/model-sign-ins")
    }
}

nonisolated enum ModelUsageSamples {
    static let plan = #"""
    {
      "providers": [{"provider": "antigravity", "status": "needs_sign_in", "stale": true,
                     "note": "Sign in to Antigravity on your desktop to see usage.", "windows": []}],
      "models": [
        {"id": "ep_claude", "name": "Claude Sonnet", "model": "claude-sonnet", "kind": "claude_cli", "status": "connected",
         "quota": {"provider": "claude", "status": "ok", "windows": [
           {"name": "5-hour", "used_percent": 42.5, "resets_at": "2026-12-04T18:30:00Z"},
           {"name": "Weekly", "used_percent": 64, "resets_at": "2026-12-07T14:00:00Z"}]},
         "recorded": {"today_tokens": 24120, "week_tokens": 187450, "total_tokens": 541260}},
        {"id": "ep_claude_2", "name": "Claude Haiku", "kind": "claude_cli", "status": "connected"},
        {"id": "ep_codex", "name": "Codex", "kind": "codex_cli", "status": "connected",
         "quota": {"provider": "codex", "status": "stale", "stale": true,
           "note": "The desktop is showing the last available reading.", "windows": [
             {"name": "5-hour", "used_percent": 22, "resets_at": "2026-12-04T20:00:00Z"},
             {"name": "Weekly", "used_percent": 9, "resets_at": "2026-12-08T14:00:00Z"}]}},
        {"id": "ep_local", "name": "Local Llama", "kind": "local", "status": "connected",
         "recorded": {"today_tokens": 0, "week_tokens": 8000, "total_tokens": 12000}}
      ]
    }
    """#

    static let signIns = #"""
    {"sign_ins": [
      {"id": "first", "kind": "claude", "name": "Personal", "plan": "Max", "signed_in": true,
       "endpoint_ids": ["ep_claude", "ep_claude_2"]},
      {"id": "first", "kind": "codex", "name": "Work", "plan": "Plus", "signed_in": true,
       "endpoint_ids": ["ep_codex"]}
    ]}
    """#
}
