import SwiftUI

/// Pictures of a bot's shared skill, the ask and the learning offer, with made-up data (`-kDebugView bots.<name>`).
enum BotSkillDebug {
    static func view(_ name: String) -> AnyView? {
        let parts = name.split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let state = parts[1]
        switch parts[0] {
        case "share":
            if state == "done" { return AnyView(SkillDonePicture().botsDestinations()) }
            var card = card()
            if state == "undone" {
                card.state = "stopped"
                card.stoppedAt = at(9, 30)
                card.wontShareAgain = true
                card.who = []
            }
            return AnyView(SkillDonePicture().sheet(isPresented: .constant(true)) {
                BotSkillSheet(botID: "scout", name: "price-check", fixed: card,
                              fixedProblem: state == "fail" ? "Could not stop sharing. Try again." : "")
            }.botsDestinations())
        case "ask":
            fill(state)
            let page = AllBotsScreen()
            if state != "outside" && state != "read" { return AnyView(page.botsDestinations()) }
            var card = card()
            card.state = "private"
            if state == "outside" { card.outside = "Scout read a web page while writing this skill." }
            return AnyView(page.sheet(isPresented: .constant(true)) {
                BotSkillAskSheet(card: card, botName: "Scout") { _ in }
            }.botsDestinations())
        case "learn":
            fill("none")
            // The offer shows only when nothing needs the person: the sample's waiting things are cleared.
            let store = BotsStore.shared
            store.needs = []
            for index in store.bots.indices where store.bots[index].status == .needsYou { store.bots[index].status = .online }
            let skills = BotSkills.shared
            skills.offer = LearningOfferDTO(answered: false, on: false, worked: true, learner: state == "helper" ? "choose" : "ready")
            skills.offerFailed = state == "fail"
            skills.turnedOn = state == "helper" || state == "on"
            return AnyView(AllBotsScreen().botsDestinations())
        default:
            return nil
        }
    }

    private static func at(_ hour: Int, _ minute: Int) -> Double {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())?.timeIntervalSince1970 ?? 0
    }

    private static func card() -> SkillCardDTO {
        SkillCardDTO(bot: .init(id: "scout", name: "Scout"), name: "price-check",
                     description: "Compares one item across shops and puts it in a table.", state: "shared", sha256: "0",
                     sections: [.init(title: "Steps", steps: ["Look the item up in each shop.", "Note the price, the size and the date.",
                                                             "Put it all in one table, cheapest first.", "Say which shops had none."])],
                     sharedAt: at(9, 12), sharedBy: "bot",
                     who: ["Nora", "Pia", "Archie", "Milo"].map { .init(name: $0) }, canShare: true)
    }

    /// `state` is ask or changed (or outside or read, which open the ask's drawer), or none for no ask.
    private static func fill(_ state: String) {
        let skills = BotSkills.shared
        skills.sample = true
        guard state != "none" else {
            BotsInboxLive.shared.inboxRows = []
            return
        }
        let changed = state == "changed"
        var row = BotInboxRowDTO(id: "skill:1")
        row.kind = "skill"
        row.sender = BotInboxSenderDTO(id: "scout", name: "Scout")
        row.subject = "Share /price-check with every bot?"
        row.snippet = changed ? "Scout changed it. Read the new version first"
            : "Compares one item across shops and puts it in a table."
        row.at = Date().timeIntervalSince1970
        row.actions = changed ? ["read", "deny"] : ["read", "deny", "share"]
        row.revision = "1"
        row.bucket = "needs-you"
        row.skill = SkillRequestDTO(request: "1", botId: "scout", name: "price-check", state: changed ? "changed" : "ask",
                                    changedAt: changed ? at(9, 30) : nil)
        BotsInboxLive.shared.inboxRows = [row]
    }
}

/// Scout's Done list with a shared skill in it, as a bot's Inbox draws it.
private struct SkillDonePicture: View {
    var body: some View {
        BotsPage("Scout", subtitle: "Research") {
            SectionLabel(text: "Done").padding(.horizontal, 4)
            BotSkillShareRows(botID: "scout", shares: [SkillShareDTO(name: "price-check", state: "shared", sharedBy: "bot",
                                                                     at: Date().timeIntervalSince1970)])
        }
    }
}
