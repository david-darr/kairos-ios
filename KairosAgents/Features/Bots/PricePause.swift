import SwiftUI

// A bot whose model is billed per use and has no known price starts nothing while a monthly limit is set (the desktop's
// services/bot_unpriced.py, contract F286). Two ways on, everywhere the same: Add price and Change model. An older desktop
// sends none of this, so none of it shows.

/// A model without a price: a card's `price`, a room line's `meta.price`, one row of the limit's `unpriced`.
nonisolated struct BotPriceDTO: Decodable, Hashable, Identifiable, Sendable {
    var endpointId: String?
    /// "" for a sign-in that names no model: no price can be saved for it.
    var model: String?
    var name: String?
    /// The bots on it, by name (only in the limit's list).
    var bots: [String]?

    var id: String { (endpointId ?? "") + "|" + (model ?? "") }
    var shownName: String { name?.isEmpty == false ? name! : model?.isEmpty == false ? model! : "This model" }
    var takesPrice: Bool { model?.isEmpty == false }
}

nonisolated extension BotPriceDTO {
    /// From a room line's free `meta`.
    init?(_ value: JSONValue?) {
        guard let value, let name = value["name"]?.string else { return nil }
        self.init(endpointId: value["endpoint_id"]?.string, model: value["model"]?.string, name: name)
    }
}

/// `paused` of a bot (GET /api/agents).
nonisolated struct BotPausedDTO: Decodable, Hashable, Sendable {
    var reason: String?
    /// "Paused: price unknown"
    var label: String?
    var text: String?
    var endpointId: String?
    var model: String?
    var name: String?

    var price: BotPriceDTO { BotPriceDTO(endpointId: endpointId, model: model, name: name) }
}

/// GET and PUT /api/bot-usage/prices: only the person's own prices are read. One odd entry fails the whole read, so a save
/// never drops a price it could not read.
nonisolated struct BotPricesDTO: Decodable, Sendable {
    nonisolated struct Rate: Decodable, Hashable, Sendable {
        var input: Double
        var output: Double
        var cacheRead: Double
        var cacheWrite: Double
        var json: [String: Double] { ["input": input, "output": output, "cache_read": cacheRead, "cache_write": cacheWrite] }
    }
    var pricesOverride: [String: Rate]
}

nonisolated enum PricePause {
    /// Which chip a room writes when a bot was kept back.
    static let chip = "price_unknown"

    /// The desktop's own sentence for this pause: "Paused: <model> has no known price, and you have a monthly limit. …"
    static func says(_ line: String?) -> Bool { line?.hasPrefix("Paused: ") == true && line?.contains("has no known price") == true }

    /// That sentence when it is why the desktop refused (409), else nil.
    static func refusal(_ error: Error) -> String? {
        guard case .server(409, let detail)? = error as? APIError, says(detail) else { return nil }
        return detail
    }

    /// A price as typed: digits and at most one decimal mark of this phone's own. Nothing typed is not 0, and a mark that could
    /// be a thousands mark is refused, not guessed.
    static func number(_ typed: String, mark: String = Locale.current.decimalSeparator ?? ".") -> Double? {
        let text = typed.trimmingCharacters(in: .whitespaces)
        let parts = text.components(separatedBy: mark)
        guard parts.count <= 2, parts.allSatisfy({ $0.allSatisfy { ("0"..."9").contains($0) } }), !parts.joined().isEmpty,
              let value = Double(parts.joined(separator: ".")), value <= 1_000_000 else { return nil }
        return value
    }

    /// The four numbers, or nil while one is still open.
    static func rate(_ typed: [String], mark: String = Locale.current.decimalSeparator ?? ".") -> BotPricesDTO.Rate? {
        let numbers = typed.compactMap { number($0, mark: mark) }
        guard typed.count == 4, numbers.count == 4 else { return nil }
        return BotPricesDTO.Rate(input: numbers[0], output: numbers[1], cacheRead: numbers[2], cacheWrite: numbers[3])
    }

    /// A save replaces every saved price, so the others go along.
    static func body(_ saved: [String: BotPricesDTO.Rate], model: String, rate: BotPricesDTO.Rate) -> [String: Any] {
        ["prices_override": saved.merging([model: rate]) { _, new in new }.mapValues(\.json)]
    }

    /// The model a refusal is about, which carries only its name: the longest name found in the sentence.
    static func named(in sentence: String, _ list: [BotPriceDTO]) -> BotPriceDTO? {
        list.filter { $0.name?.isEmpty == false && sentence.contains("Paused: \($0.name!) has no known price") }
            .max { ($0.name ?? "").count < ($1.name ?? "").count }
    }

    /// What the limit's page says over the models, or nil without any.
    static func limitLine(_ list: [BotPriceDTO], limited: Bool) -> String? {
        if list.isEmpty { return nil }
        return limited ? "Bots are paused on these models until they have a price." : "With a cap, bots pause on these models."
    }

    nonisolated struct Limit: Decodable, Sendable { var monthlyUsd: Double?; var unpriced: [BotRoutineLossy<BotPriceDTO>]? }

    /// The models without a price, as the desktop has them now.
    @MainActor static func limit() async throws -> Limit { try await ChatsWire.ask("GET", "/api/bot-usage/budget") }

    /// Why this model of a bot's list would be refused now, or nil. Asked before an old reply is given up for a new one.
    @MainActor static func keepsBack(_ model: BotListModelDTO) async -> String? {
        guard let now = try? await limit(), now.monthlyUsd != nil,
              let found = now.unpriced?.compactMap(\.value).first(where: { $0.endpointId == model.endpointId && ($0.model ?? "") == (model.model ?? "") })
        else { return nil }
        return "Paused: \(found.shownName) has no known price, and you have a monthly limit. Add its price or pick another model."
    }
}

// MARK: - The two ways on

/// What one of the two buttons opens.
enum PricePauseStep: Identifiable, Hashable {
    /// The model, or the desktop's sentence where a refusal names it only there.
    case price(BotPriceDTO?, sentence: String)
    /// Where the bot's own model is chosen: Access on its page.
    case model(String)
    var id: Self { self }

    /// The bot's page has the model only on a desktop with a list for each bot.
    @MainActor static var canChange: Bool { DeskFeatures.shared.has(.modelChoice) }
}

extension View {
    /// Opens what a button of the pause asked for; `changed` once it is closed.
    func pricePause(_ step: Binding<PricePauseStep?>, changed: @escaping () -> Void = {}) -> some View {
        sheet(item: step, onDismiss: changed) { step in
            switch step {
            case .price(let price, let sentence): AddPriceSheet(price: price, sentence: sentence)
            case .model(let id):
                BotPanelView(bot: BotsStore.shared.bot(id), tab: .access).presentationBackground { Ground() }
            }
        }
    }
}

/// Add price and Change model on a page's own ground: a room's line, a call that did not start.
struct PricePauseButtons: View {
    var botID: String?
    var price: BotPriceDTO?
    let sentence: String
    var changed: () -> Void = {}
    @State private var step: PricePauseStep?

    var body: some View {
        HStack(spacing: 8) {
            if price?.takesPrice != false {
                PillButton(title: "Add price", look: .filled) { Haptics.tap(); step = .price(price, sentence: sentence) }
            }
            if let botID, PricePauseStep.canChange {
                PillButton(title: "Change model") { Haptics.tap(); step = .model(botID) }
            }
        }
        .pricePause($step, changed: changed)
    }
}

/// Under the monthly limit: the models without a price and the bots on them. Nothing without any.
struct UnpricedModels: View {
    let list: [BotPriceDTO]
    let limited: Bool
    var changed: () -> Void = {}
    @State private var step: PricePauseStep?

    var body: some View {
        if let line = PricePause.limitLine(list, limited: limited) {
            SettingsGroup("No known price", footer: line) {
                ForEach(list) { model in
                    HStack(spacing: 12) {
                        RowLabel(title: model.shownName, detail: (model.bots ?? []).joined(separator: ", "))
                        // One that names no model can have no price: only another model helps.
                        if model.takesPrice {
                            PillButton(title: "Add price") { Haptics.tap(); step = .price(model, sentence: "") }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
            .pricePause($step, changed: changed)
        }
    }
}

/// The four numbers of one model. None is filled in: 0 counts as free, so only the person may write it.
struct AddPriceSheet: View {
    var price: BotPriceDTO?
    var sentence = ""
    @Environment(\.dismiss) private var dismiss
    @State private var found: BotPriceDTO?
    @State private var typed = ["", "", "", ""]
    @State private var line: String?
    @State private var problem: String?
    @State private var saving = false

    private static let names = ["Input", "Output", "Cache read", "Cache write"]
    private var model: BotPriceDTO? { price ?? found }

    var body: some View {
        PartSheet(title: "Add price", detail: model?.shownName, estimate: 560) {
            if let model, model.takesPrice {
                VStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { index in
                        if index > 0 { RowLine(inset: 0) }
                        FieldRow(title: Self.names[index], text: $typed[index], prompt: "US dollars", keyboard: .decimalPad)
                            .accessibilityIdentifier("price-\(index)")
                    }
                }
                .kDrawerCard()
                note("US dollars per million tokens, from the provider’s price list. 0 counts as free.")
                if let problem { note(problem, color: Palette.danger) }
                let rate = PricePause.rate(typed)
                SheetButton(title: "Save price", gold: true, busy: saving) { if let rate { save(model, rate) } }
                    .disabled(rate == nil)
                    .opacity(rate == nil ? 0.45 : 1)
            } else if model != nil {
                note("This connection names no model, so no price can be saved for it. Pick another model instead.")
            } else if let line {
                note(line)
            } else {
                ProgressView().tint(Palette.gold).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .task { if price == nil { await look() } }
    }

    private func note(_ text: String, color: Color = Palette.inkDim) -> some View {
        Text(text).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }

    private func look() async {
        do {
            let list = try await PricePause.limit().unpriced?.compactMap(\.value) ?? []
            found = PricePause.named(in: sentence, list)
            if found == nil { line = "This model is not without a price any more." }
        } catch {
            line = ChatsWire.refusal(error) ?? "Could not read your prices. Try again."
        }
    }

    private func save(_ model: BotPriceDTO, _ rate: BotPricesDTO.Rate) {
        guard !saving, let name = model.model else { return }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do {
                let now: BotPricesDTO = try await ChatsWire.ask("GET", "/api/bot-usage/prices")
                let _: BotPricesDTO = try await ChatsWire.ask("PUT", "/api/bot-usage/prices", json: PricePause.body(now.pricesOverride, model: name, rate: rate))
                ActionNotices.shared.show("The price of \(model.shownName) is saved.", symbol: "checkmark.circle")
                dismiss()
            } catch {
                problem = ChatsWire.refusal(error) ?? "The price was not saved. Try again."
            }
        }
    }
}

#if DEBUG
/// The pause where the sample has no such screen: a room's line and the limit's list. Made-up names and amounts.
struct PricePauseDebug: View {
    static let paused = BotPausedDTO(reason: "price_unknown", label: "Paused: price unknown", text: ChatsStandIn.pricePause,
                                     endpointId: "e1", model: "gpt-mini", name: "gpt-mini")

    static var call: some View {
        CallScreen(bot: SampleData.bot("quill"),
                   state: CallScreenState.derive(hasSession: false, realCall: true, voiceLive: false, voiceEnding: false, onHold: false,
                                                 voiceStatus: nil, voiceLine: nil, voiceOpenedAt: nil, connectedAt: nil, failure: ChatsStandIn.pricePause),
                   muted: false, speaker: false, level: nil, minimize: {}, toggleSpeaker: {}, toggleMute: {}, hangUp: {}, tryAgain: {}, close: {})
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                BotRoomLiveBubble(message: BotRmMessageDTO(id: "m1", role: "system", text: ChatsStandIn.pricePause, meta: .object([
                    "kind_hint": .string(PricePause.chip), "bot_id": .string("quill"),
                    "price": .object(["endpoint_id": .string("e1"), "model": .string("gpt-mini"), "name": .string("gpt-mini")]),
                ])), roomID: "launch") { _ in }
                BotRoomLiveBubble(message: BotRmMessageDTO(id: "m2", role: "system", text: "Pia joined the room."), roomID: "launch") { _ in }
                ForEach([true, false], id: \.self) { limited in
                    UnpricedModels(list: [BotPriceDTO(endpointId: "e1", model: "gpt-mini", name: "gpt-mini", bots: ["Quill", "Pia"]),
                                          BotPriceDTO(endpointId: "e2", model: "", name: "Codex sign-in", bots: ["Scout"])], limited: limited)
                }
                UnpricedModels(list: [], limited: true)
            }
            .padding(16)
        }
        .background { Ground() }
    }
}
#endif
