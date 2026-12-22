import Foundation

// A bot's shared skill and the one offer to turn learning on (host features skill_sharing_by_level and
// learning_offer). With a feature off its routes answer 404 and the Inbox and Activity carry none of it.

nonisolated struct SkillBotDTO: Codable, Hashable, Sendable {
    var id: String?
    var name: String?
}

/// `skill` on an Inbox row of kind "skill": "Share /name with every bot?".
nonisolated struct SkillRequestDTO: Decodable, Hashable, Sendable {
    var request: String?
    var botId: String?
    var name: String?
    /// ask, changed, gone, shared, not-shared or closed.
    var state: String?
    var sha256: String?
    var description: String?
    var outside: Bool?
    var changedAt: Double?
    var answeredAt: Double?
    /// phone or computer.
    var answeredOn: String?
}

nonisolated struct SkillSectionDTO: Decodable, Hashable, Sendable {
    var title: String?
    var steps: [String]?
    var text: String?
}

/// GET /api/bots/{bot}/skill-shares/{name}: one skill's card.
nonisolated struct SkillCardDTO: Decodable, Hashable, Sendable {
    var bot: SkillBotDTO?
    var name: String?
    var description: String?
    /// shared, stopped or private.
    var state: String?
    var sha256: String?
    var sections: [SkillSectionDTO]?
    var sharedAt: Double?
    var sharedBy: String?
    var updatedAt: Double?
    var stoppedAt: Double?
    var who: [SkillBotDTO]?
    var own: [SkillBotDTO]?
    var canUseOld: Bool?
    var canShare: Bool?
    var outside: String?
    var wentBack: Bool?
    var wontShareAgain: Bool?
}

/// One line of GET /api/bots/{bot}/skill-shares.
nonisolated struct SkillShareDTO: Decodable, Hashable, Sendable {
    var name: String
    var state: String?
    var sharedAt: Double?
    var sharedBy: String?
    var at: Double?
}

nonisolated struct SkillSharesDTO: Decodable, Sendable {
    var shares: [SkillShareDTO]?
}

/// GET and POST /api/know-how/offer.
nonisolated struct LearningOfferDTO: Decodable, Hashable, Sendable {
    var answered: Bool?
    var answer: String?
    var on: Bool?
    var worked: Bool?
    /// ready, off, choose (a helper model) or connect (any model).
    var learner: String?
}

/// The answer to an Inbox skill line's action: `card` only for "read".
nonisolated struct SkillAnswerDTO: Decodable, Sendable {
    var ok: Bool?
    var result: String?
    var card: SkillCardDTO?
}

extension APIClient {
    private func skillPath(_ botID: String, _ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let safe = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
        return "/api/bots/\(botID)/skill-shares/\(safe)"
    }

    func skillShares(_ botID: String) async throws -> [SkillShareDTO] {
        let answer: SkillSharesDTO = try await get("/api/bots/\(botID)/skill-shares")
        return answer.shares ?? []
    }

    func skillCard(_ botID: String, _ name: String) async throws -> SkillCardDTO {
        try await get(skillPath(botID, name))
    }

    /// `action` is stop, share or old.
    func skillAct(_ botID: String, _ name: String, action: String, sha256: String? = nil) async throws -> SkillCardDTO {
        var body: [String: Any] = [:]
        if let sha256 { body["sha256"] = sha256 }
        return try await request("POST", "\(skillPath(botID, name))/\(action)", json: body)
    }

    func skillAnswer(_ rowID: String, action: String, revision: String) async throws -> SkillAnswerDTO {
        try await request("POST", "/api/bot-attention/inbox/\(rowID)/respond",
                          json: ["action": action, "expected_revision": revision])
    }

    func learningOffer() async throws -> LearningOfferDTO {
        try await get("/api/know-how/offer")
    }

    func answerLearningOffer(_ yes: Bool) async throws -> LearningOfferDTO {
        try await post("/api/know-how/offer", json: ["answer": yes ? "yes" : "no"])
    }
}
