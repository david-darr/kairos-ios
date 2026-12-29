import SwiftUI

/// Who answers in one chat. The desktop holds the state; this keeps what it last said, this phone's own "Ask Kairos"
/// for the next message, and a change that did not go through.
@Observable
final class ChatAnswerer {
    private(set) var state: ChatAnswererDTO?
    /// The present face of every bot named in the chat, by id.
    private(set) var faces: [String: ChatBotFace] = [:]
    private(set) var failed: ChatBotWords.Failure?
    /// The next message goes to Kairos, whoever answers here.
    private(set) var forKairos = false
    private(set) var saving = false
    /// The message here that waits for one of the bot's models, as the desktop last said.
    private var held: BotModelHoldDTO?
    private(set) var holdBusy = false
    @ObservationIgnored private var holdLeaving: Task<Void, Never>?
    /// The bot the person was adding when it failed, for Try again. `.some(nil)` is Kairos.
    @ObservationIgnored private var wanted: ChatBotFace??
    @ObservationIgnored var chatID: String?
    /// Read the chat again: a change writes a line in it.
    @ObservationIgnored var reload: () async -> Void = {}

    var on: Bool { DeskFeatures.shared.has(.chatBot) }
    var bot: ChatBotFace? { on ? state?.bot : nil }
    /// The ••• menu offers Bot: the feature is on, and this person may change who answers.
    var canChange: Bool { on && state?.canChange == true }
    var bar: ChatBotWords.Bar? { on ? ChatBotWords.bar(state, failed: failed, forKairos: forKairos) : nil }
    var blocks: Bool { !forKairos && bar?.blocks == true }
    /// The prompt bar is closed. While a message waits for a busy bot the next one can be written, just not sent.
    var closes: Bool { blocks && bar?.key != "busy" }

    private var picks: Bool { on && DeskFeatures.shared.has(.modelChoice) }
    /// The bot here picks its model for each message: its own list. nil while it does not, and on a desktop without it.
    var choice: BotModelChoiceDTO? {
        guard picks, state?.bot != nil, let choice = state?.modelChoice?.value, choice.on == true else { return nil }
        return choice
    }
    /// The waiting message's card, for the person who may act on it.
    /// A pause for a missing price does not need a bot that picks.
    var hold: BotModelHoldDTO? { (picks || on && held?.reason == "price") && canChange && state?.bot != nil ? held : nil }

    func take(_ state: ChatAnswererDTO?, faces: [String: ChatBotFace]?) {
        if self.state != state { self.state = state }
        if let faces { self.faces.merge(faces) { _, new in new } }
        if let bot = state?.bot { self.faces[bot.id] = bot }
        if state?.bot == nil {
            forKairos = false
            held = nil
        } else {
            holdChanged(state?.modelHold?.value)
        }
    }

    /// It waits, starts, or no longer waits. "Starting with" stays six seconds, then goes.
    func holdChanged(_ next: BotModelHoldDTO?) {
        if next == held || next == nil && held?.state == "going" { return }
        holdLeaving?.cancel()
        withAnimation(Motion.snappy) { held = next }
        guard next?.state == "going" else { return }
        holdLeaving = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { withAnimation(Motion.snappy) { held = nil } }
        }
    }

    /// Try again, use this model, ask Kairos, or cancel the job.
    func actOnHold(_ tail: String, _ body: [String: Any] = [:]) async {
        guard let chatID, let now = held, !holdBusy else { return }
        holdBusy = true
        defer { holdBusy = false }
        var problem: String?
        do {
            if tail == "ask-kairos" {
                let _: AnyAnswer = try await ChatsWire.ask("POST", "/api/chat-bot/chats/\(ChatsWire.part(chatID))/ask-kairos", json: [:])
                holdChanged(nil)
            } else {
                let answer: BotHolds.Answer = try await ChatsWire.ask("POST", BotHolds.path(now, tail), json: body)
                holdChanged(tail == "cancel" ? nil : answer.hold)
            }
        } catch {
            if ChatsWire.isMissing(error) { holdChanged(nil) }
            problem = ChatsWire.refusal(error) ?? "Could not do that. Try again."
        }
        await refresh()
        await reload()
        if let problem { ActionNotices.shared.show(problem, failed: true) }
    }

    /// The person's model here, one of the bot's own. nil: back to the bot's pick.
    @discardableResult
    func pick(_ model: BotListModelDTO?) async -> Bool {
        guard let chatID, !saving else { return false }
        saving = true
        defer { saving = false }
        var body: [String: Any] = ["model_endpoint_id": model?.endpointId ?? NSNull()]
        if let model {
            body["effort"] = NSNull()
            // A model on the desktop itself has no versions: the desktop refuses one that names a version (400).
            if let id = model.model, model.kind != "local" { body["model_override"] = id }
        }
        do {
            let _: AnyAnswer = try await ChatsWire.ask("POST", "/api/sessions/\(ChatsWire.part(chatID))/model", json: body)
            await refresh()
            await reload()
            return true
        } catch {
            ActionNotices.shared.show(ChatsWire.refusal(error) ?? "Could not change the model. Try again.", failed: true)
            return false
        }
    }

    func face(_ id: String?) -> ChatBotFace? { id.flatMap { faces[$0] } }

    func refresh() async {
        guard on, let chatID else { return }
        guard let read: ChatAnswererDTO = try? await ChatsWire.ask("GET", "/api/chat-bot/chats/\(ChatsWire.part(chatID))") else { return }
        withAnimation(Motion.snappy) { take(read, faces: nil) }
    }

    /// Choose a bot, or Kairos (nil). Answers whether it took.
    @discardableResult
    func choose(_ face: ChatBotFace?) async -> Bool {
        guard let chatID, !saving else { return false }
        saving = true
        defer { saving = false }
        let still = state?.bot?.shownName
        do {
            let next: ChatAnswererDTO = try await ChatsWire.ask("POST", "/api/chat-bot/chats/\(ChatsWire.part(chatID))",
                                                                json: ["bot_id": face?.id ?? NSNull()])
            withAnimation(Motion.snappy) {
                failed = nil
                forKairos = false
                take(next, faces: nil)
            }
            await reload()
            await ChatStore.shared.refreshHome()
            return true
        } catch {
            wanted = .some(face)
            withAnimation(Motion.snappy) {
                failed = ChatBotWords.Failure(botID: face?.id, text: ChatsWire.refusal(error) ?? ChatBotWords.couldNotAdd(face?.shownName, still: still))
            }
            return false
        }
    }

    /// Take back the newest change (its line's id), or one still waiting for the reply (nil).
    func undo(line: String?) async {
        guard let chatID else { return }
        do {
            let next: ChatAnswererDTO = try await ChatsWire.ask("POST", "/api/chat-bot/chats/\(ChatsWire.part(chatID))/undo", json: ["line_id": line ?? NSNull()])
            withAnimation(Motion.snappy) { take(next, faces: nil) }
            await reload()
            await ChatStore.shared.refreshHome()
        } catch {
            ActionNotices.shared.show(ChatsWire.refusal(error) ?? "Could not undo that.", failed: true)
        }
    }

    /// A message was sent: `answer_by` was used up.
    func sent() { if forKairos { withAnimation(Motion.snappy) { forKairos = false } } }

    /// One of the bar's buttons. `fix` and `pick` open screens, so the chat does those.
    func press(_ act: ChatBotWords.Act) async {
        guard let chatID else { return }
        let path = "/api/chat-bot/chats/\(ChatsWire.part(chatID))"
        do {
            switch act {
            case .retry:
                if let wanted { await choose(wanted) } else { withAnimation(Motion.snappy) { failed = nil } }
            case .undoLater:
                await undo(line: nil)
            case .undoKairos:
                withAnimation(Motion.snappy) { forKairos = false }
            case .askKairos:
                if state?.waiting != nil {
                    let _: AnyAnswer = try await ChatsWire.ask("POST", path + "/ask-kairos", json: [:])
                    await refresh()
                    await reload()
                } else {
                    withAnimation(Motion.snappy) { forKairos = true }
                }
            case .turnOn, .restore:
                guard let id = state?.bot?.id else { return }
                let _: AnyAnswer = try await ChatsWire.ask("PATCH", "/api/agents/\(ChatsWire.part(id))", json: act == .turnOn ? ["enabled": true] : ["hidden": false])
                await refresh()
            case .undoMove:
                let _: AnyAnswer = try await ChatsWire.ask("POST", "/api/sessions/\(ChatsWire.part(chatID))/project", json: ["project_id": state?.moved?.from?.id ?? NSNull()])
                await refresh()
                await ChatStore.shared.refreshHome()
            case .fix, .pick:
                break
            }
        } catch {
            ActionNotices.shared.show(ChatsWire.refusal(error) ?? "Could not do that. Try again.", failed: true)
        }
    }
}
