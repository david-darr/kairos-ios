import SwiftUI

// A bot's shared skill on the phone (Last screens sections 7 to 9): the line under Done and its drawer, the
// Needs you card that asks first, and the one offer to turn learning on. Nothing here shows in a chat.

/// What the screens keep between reads.
@Observable
final class BotSkills {
    static let shared = BotSkills()

    /// The desktop's shared and stopped skills, by bot.
    var shares: [String: [SkillShareDTO]] = [:]
    /// Asks shown on this visit: an answered one stays where it is until the page is left.
    var shown: Set<String> = []
    /// The action that did not go through, by Inbox row.
    var failed: [String: String] = [:]
    var busy: Set<String> = []

    var offer: LearningOfferDTO?
    var offerFailed = false
    var offerGoing = false
    /// Said yes here, on this visit.
    var turnedOn = false

    @ObservationIgnored private var account = ""
    /// Debug pictures hold made-up data.
    @ObservationIgnored var sample = false

    private func follow() {
        if account != BotsStore.accountKey {
            account = BotsStore.accountKey
            shares = [:]
            shown = []
            failed = [:]
            busy = []
            offer = nil
            offerFailed = false
            turnedOn = false
        }
    }

    /// The asks on All bots, or one bot's.
    func asks(_ botID: String? = nil) -> [BotInboxRowDTO] {
        BotsInboxLive.shared.inboxRows.filter { row in
            guard let skill = row.skill, botID == nil || skill.botId == botID else { return false }
            return row.bucket == "needs-you" || shown.contains(row.id)
        }
    }

    func leftPage() {
        shown = []
        failed = [:]
        turnedOn = false
    }

    func loadShares(_ botID: String) async {
        follow()
        guard !sample, let client = Connection.shared.client else { return }
        // A desktop without sharing answers 404: nothing is shown.
        if let list = try? await client.skillShares(botID) { shares[botID] = list }
    }

    func loadOffer() async {
        follow()
        guard !sample, !offerGoing, let client = Connection.shared.client else { return }
        if let answer = try? await client.learningOffer() { offer = answer }
    }

    /// '' (no card), ask, going, failed, on, helper or connect. `needs`: how much is waiting for the person.
    func offerState(needs: Int) -> String {
        guard let offer else { return "" }
        if turnedOn {
            switch offer.learner {
            case "choose": return "helper"
            case "connect": return "connect"
            case "off": return ""
            default: return "on"
            }
        }
        if offer.answered == true || offer.on == true || offer.worked != true || needs > 0 { return "" }
        return offerGoing ? "going" : offerFailed ? "failed" : "ask"
    }

    func answerOffer(_ yes: Bool) async {
        if sample {
            turnedOn = yes
            if !yes { offer = nil }
            return
        }
        guard !offerGoing, let client = Connection.shared.client else { return }
        offerGoing = true
        defer { offerGoing = false }
        do {
            let answer = try await client.answerLearningOffer(yes)
            offerFailed = false
            turnedOn = yes
            offer = answer
        } catch {
            Connection.shared.note(error)
            offerFailed = true
        }
    }

    /// Answer an ask. Returns the card when the action was Read.
    @discardableResult
    func answer(_ row: BotInboxRowDTO, _ action: String) async -> SkillCardDTO? {
        guard !sample, let revision = row.revision, !busy.contains(row.id), let client = Connection.shared.client else { return nil }
        busy.insert(row.id)
        shown.insert(row.id)
        failed[row.id] = nil
        defer { busy.remove(row.id) }
        do {
            let answer = try await client.skillAnswer(row.id, action: action, revision: revision)
            await BotsInboxLive.shared.loadInbox()
            if action != "read" { Haptics.success() }
            return answer.card
        } catch {
            Connection.shared.note(error)
            // A row that changed under the tap is read again and drawn as it is now.
            await BotsInboxLive.shared.loadInbox()
            if BotsInboxLive.shared.inboxRows.first(where: { $0.id == row.id })?.revision == revision {
                failed[row.id] = action
            }
            return nil
        }
    }
}

/// The words for a time: "today at 9:12", "yesterday at 9:12", "14 December".
private func skillWhen(_ at: Double?) -> String {
    guard let at else { return "" }
    let date = Date(timeIntervalSince1970: at)
    let clock = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDateInToday(date) { return "today at \(clock)" }
    if Calendar.current.isDateInYesterday(date) { return "yesterday at \(clock)" }
    return date.formatted(.dateTime.day().month(.wide))
}

private func skillClock(_ at: Double) -> String {
    Date(timeIntervalSince1970: at).formatted(date: .omitted, time: .shortened)
}

// MARK: - Needs you

/// "Scout asks · Share /price-check with every bot?"
struct BotSkillAskCard: View {
    let row: BotInboxRowDTO
    let skills = BotSkills.shared
    @State private var reading: SkillCardDTO?

    private var skill: SkillRequestDTO? { row.skill }
    private var actions: [String] { row.actions ?? [] }
    private var state: String { skill?.state ?? "" }
    private var botName: String { row.sender?.name ?? BotsStore.shared.bot(skill?.botId ?? "").name }
    private var waiting: Bool { state == "ask" || state == "changed" || state == "gone" }

    private var line: String {
        var words = row.snippet ?? ""
        if state == "changed" {
            if let at = skill?.changedAt {
                words = words.replacingOccurrences(of: " changed it. ", with: " changed it at \(skillClock(at)). ")
            }
            if !words.hasSuffix(".") { words += "." }
        }
        if (state == "shared" || state == "not-shared"), skill?.answeredOn == "computer", let at = skill?.answeredAt {
            words = "Answered on your desktop at \(skillClock(at))"
        }
        return words
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                BotFace(bot: BotsStore.shared.bot(skill?.botId ?? ""), size: 22)
                HStack(spacing: 4) {
                    Text(botName).font(KFont.ui(14, .semibold, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                    Text("asks").font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                }
                Spacer()
                Text(ChatFormat.listTime(row.at.map { Date(timeIntervalSince1970: $0) }))
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(waiting ? Palette.needsText : Palette.inkFaint)
            }
            Text(row.subject ?? "Share /\(skill?.name ?? "") with every bot?")
                .font(KFont.ui(17, .medium)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let failed = skills.failed[row.id] {
                Label(failureWords(failed), systemImage: "exclamationmark.circle")
                    .font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.danger)
            } else {
                // The waiting card says what it does only when there is something to warn about or explain.
                if state != "ask" || skill?.outside == true, !line.isEmpty {
                    Text(line).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if state == "shared" {
                    Label("Shared", systemImage: "checkmark").font(KFont.ui(14, .medium, relativeTo: .footnote))
                        .foregroundStyle(Palette.success)
                } else if state == "not-shared" {
                    Text("Not shared").font(KFont.ui(14, .medium, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
            }
            buttons
                .disabled(skills.busy.contains(row.id))
                .opacity(skills.busy.contains(row.id) ? 0.5 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .kCard(radius: Radius.group, raised: waiting)
        .overlay {
            if waiting {
                RoundedRectangle(cornerRadius: Radius.group, style: .continuous).strokeBorder(Palette.gold.opacity(0.6), lineWidth: 1)
            }
        }
        .onAppear { skills.shown.insert(row.id) }
        .sheet(item: $reading) { card in
            BotSkillAskSheet(card: card, botName: botName) { action in
                reading = nil
                let now = BotsInboxLive.shared.inboxRows.first { $0.id == row.id } ?? row
                Task { await skills.answer(now, action) }
            }
        }
    }

    private func failureWords(_ action: String) -> String {
        switch action {
        case "share": "Could not share it. Nothing changed."
        case "undo": "Could not undo. Nothing changed."
        case "read": "Could not open it. Nothing changed."
        default: "Could not save that. Nothing changed."
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 8) {
            if let failed = skills.failed[row.id] {
                if failed == "share", actions.contains("deny") { PillButton(title: "Don’t share") { send("deny") } }
                PillButton(title: "Try again", look: .main) { send(failed) }
            } else if state == "ask" {
                if actions.contains("share") { PillButton(title: "Share", look: .main) { send("share") } }
                if actions.contains("deny") { PillButton(title: "Don’t share") { send("deny") } }
                if actions.contains("read") { PillButton(title: "Read") { send("read") } }
            } else if state == "changed" {
                if actions.contains("read") { PillButton(title: "Read again", look: .main) { send("read") } }
                if actions.contains("deny") { PillButton(title: "Don’t share") { send("deny") } }
            } else if actions.contains("dismiss") {
                PillButton(title: "Dismiss") { send("dismiss") }
            } else if actions.contains("undo"), skill?.answeredOn != "computer" {
                PillButton(title: "Undo", symbol: "arrow.uturn.backward") { send("undo") }
            }
        }
    }

    private func send(_ action: String) {
        Haptics.tap()
        Task {
            if let card = await skills.answer(row, action) { reading = card }
        }
    }
}

extension SkillCardDTO: Identifiable {
    var id: String { "\(bot?.id ?? "")/\(name ?? "")" }
}

/// The whole skill, with the same two answers.
struct BotSkillAskSheet: View {
    let card: SkillCardDTO
    let botName: String
    let answer: (String) -> Void

    var body: some View {
        StudioDrawer(title: "Share /\(card.name ?? "")?", detail: "\(botName) wants every bot to have it") {
            if let outside = card.outside, !outside.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "globe").foregroundStyle(Palette.goldText)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("It came from outside").font(KFont.ui(15, .semibold)).foregroundStyle(Palette.ink)
                        Text(Self.outsideWords(outside)).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(Palette.gold.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.gold.opacity(0.5), lineWidth: 1) }
            }
            BotSkillBody(card: card)
            Text("A skill is only instructions. It gives no new access.")
                .font(KFont.ui(13.5, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                .padding(.horizontal, 4)
        } footer: {
            HStack(spacing: 10) {
                PillButton(title: "Don’t share", wide: true) { answer("deny") }
                PillButton(title: "Share", look: .main, wide: true) { answer("share") }
            }
        }
    }

    static func outsideWords(_ reason: String) -> String {
        var words = reason
        if words.hasSuffix(".") { words.removeLast() }
        words = words.replacingOccurrences(of: " while writing this skill", with: " while writing it")
        return "\(words), so it waits for you, even at Full."
    }
}

/// What the skill does and its steps.
struct BotSkillBody: View {
    let card: SkillCardDTO

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let description = card.description, !description.isEmpty {
                Text(description).font(KFont.ui(15, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            ForEach(Array((card.sections ?? []).enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 8) {
                    if let title = section.title, !title.isEmpty { SectionLabel(text: title).padding(.horizontal, 4) }
                    VStack(alignment: .leading, spacing: 10) {
                        if let steps = section.steps, !steps.isEmpty {
                            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text("\(index + 1).").font(KFont.ui(15, .semibold)).foregroundStyle(Palette.goldText)
                                    Text(step).font(KFont.ui(15)).foregroundStyle(Palette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        if let text = section.text, !text.isEmpty {
                            Text(text).font(KFont.ui(15)).foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .kCard(radius: 18)
                }
            }
        }
    }
}

// MARK: - Done

/// The lines under Done on a bot's page: "Shared /price-check", opening the skill's drawer.
struct BotSkillShareRows: View {
    let botID: String
    let shares: [SkillShareDTO]
    @State private var open: SkillShareDTO?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(shares.enumerated()), id: \.element.name) { index, share in
                if index > 0 { RowLine(inset: 54) }
                Button {
                    Haptics.tap()
                    open = share
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: share.state == "shared" ? "person.2" : "lock")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(share.state == "shared" ? Palette.goldText : Palette.inkFaint)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title(share)).font(KFont.ui(15.5, .medium)).foregroundStyle(Palette.ink).lineLimit(2)
                            Text(detail(share)).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text(ChatFormat.listTime(share.at.map { Date(timeIntervalSince1970: $0) }))
                            .font(KFont.ui(12.5, relativeTo: .caption)).foregroundStyle(Palette.inkFaint)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.98))
            }
        }
        .kCard(radius: Radius.card)
        .sheet(item: $open) { share in
            BotSkillSheet(botID: botID, name: share.name)
        }
    }

    private func title(_ share: SkillShareDTO) -> String {
        share.state == "shared" ? "Shared /\(share.name)" : "Stopped sharing /\(share.name)"
    }

    private func detail(_ share: SkillShareDTO) -> String {
        if share.state != "shared" { return "Only \(BotsStore.shared.bot(botID).name) has it" }
        return share.sharedBy == "person" ? "With every bot · you shared it" : "With every bot · its own idea"
    }
}

extension SkillShareDTO: Identifiable {
    var id: String { name }
}

/// One shared skill: when, by whom, who has it, and Stop sharing.
struct BotSkillSheet: View {
    let botID: String
    let name: String
    /// Debug pictures draw a made-up card, and one that just failed.
    var fixed: SkillCardDTO? = nil
    var fixedProblem = ""
    let skills = BotSkills.shared
    @State private var card: SkillCardDTO?
    @State private var problem = ""
    @State private var reading = false
    @State private var working = false

    var body: some View {
        StudioDrawer(title: "/\(name)") {
            if let card {
                status(card)
                BotSkillBody(card: reading ? card : summary(card))
                if !problem.isEmpty {
                    Label(problem, systemImage: "exclamationmark.circle")
                        .font(KFont.ui(15)).foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.danger.opacity(0.8), lineWidth: 1) }
                } else if !reading {
                    rows(card)
                }
            } else if problem.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading it from your desktop.").font(KFont.ui(14)).foregroundStyle(Palette.inkDim)
                }
                .padding(.horizontal, 4)
            } else {
                Label(problem, systemImage: "exclamationmark.circle").font(KFont.ui(15)).foregroundStyle(Palette.ink)
                    .padding(.horizontal, 4)
            }
        } footer: {
            if let card {
                VStack(spacing: 10) {
                    if card.state == "shared", card.canUseOld == true, card.updatedAt != nil {
                        PillButton(title: "Use the old version", wide: true) { act("old") }
                    }
                    HStack(spacing: 10) {
                        PillButton(title: reading ? "Close the skill" : "Read it", wide: true) {
                            withAnimation(Motion.snappy) { reading.toggle() }
                        }
                        if card.state == "shared" {
                            PillButton(title: "Stop sharing", symbol: "arrow.uturn.backward", wide: true) { act("stop") }
                        } else if card.canShare == true {
                            PillButton(title: "Share again", wide: true) { act("share") }
                        }
                    }
                }
                .disabled(working)
                .opacity(working ? 0.5 : 1)
            }
        }
        .task { await load() }
    }

    private func summary(_ card: SkillCardDTO) -> SkillCardDTO {
        var short = card
        short.sections = []
        return short
    }

    private func status(_ card: SkillCardDTO) -> some View {
        let shared = card.state == "shared"
        let others = (card.who ?? []).compactMap(\.name)
        let who = card.bot?.name ?? BotsStore.shared.bot(botID).name
        let words = shared ? "Shared with every bot"
            : others.isEmpty ? "Only \(who) has it" : "\(([who] + others).formatted(.list(type: .and))) have it"
        return Label(words, systemImage: shared ? "checkmark" : "lock")
            .font(KFont.ui(14, .medium, relativeTo: .footnote))
            .foregroundStyle(shared ? Palette.success : Palette.inkDim)
            .padding(.horizontal, 4)
    }

    private func lines(_ card: SkillCardDTO) -> [(String, String)] {
        let who = card.bot?.name ?? BotsStore.shared.bot(botID).name
        var lines: [(String, String)] = []
        if card.state == "shared" {
            lines.append(("Shared", "By \(card.sharedBy == "person" ? "you" : who), \(skillWhen(card.sharedAt))"))
            if let updated = card.updatedAt {
                let words = skillWhen(updated)
                lines.append(("Updated", "\(words.prefix(1).uppercased())\(words.dropFirst()). Every bot has the \(card.wentBack == true ? "old" : "new") version"))
            } else {
                let names = (card.who ?? []).compactMap(\.name)
                lines.append(("Who has it", names.isEmpty ? "Every new bot" : (names + ["and every new bot"]).joined(separator: ", ")))
            }
            let own = (card.own ?? []).compactMap(\.name)
            if own.count == 1 {
                lines.append(("Not changed", "\(own[0]) keeps its own skill with this name"))
            } else if own.count > 1 {
                lines.append(("Not changed", "\(own.formatted(.list(type: .and))) keep their own skills with this name"))
            }
        } else if card.wontShareAgain == true {
            lines.append(("From now on", "\(who) won’t share this version again by itself"))
        }
        return lines
    }

    @ViewBuilder private func rows(_ card: SkillCardDTO) -> some View {
        let lines = lines(card)
        if !lines.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    if index > 0 { RowLine() }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(line.0).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                            .frame(width: 104, alignment: .leading)
                        Text(line.1).font(KFont.ui(14, .medium, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
            .kCard(radius: 18)
        }
    }

    private func load() async {
        if let fixed {
            card = fixed
            problem = fixedProblem
            return
        }
        guard let client = Connection.shared.client else { return }
        do {
            card = try await client.skillCard(botID, name)
        } catch {
            Connection.shared.note(error)
            problem = "Could not open it. Nothing changed."
        }
    }

    private func act(_ action: String) {
        guard fixed == nil, !working, let client = Connection.shared.client, let now = card else { return }
        Haptics.tap()
        working = true
        problem = ""
        Task {
            defer { working = false }
            do {
                card = try await client.skillAct(botID, name, action: action, sha256: action == "share" ? now.sha256 : nil)
                Haptics.success()
                await skills.loadShares(botID)
            } catch {
                Connection.shared.note(error)
                problem = action == "stop" ? "Could not stop sharing. Try again."
                    : action == "share" ? "Could not share it. Nothing changed." : "Could not go back. Nothing changed."
                if let fresh = try? await client.skillCard(botID, name) { card = fresh }
            }
        }
    }
}

// MARK: - The offer

/// "Kairos can learn from work that goes well", on All bots when nothing needs the person.
struct LearningOfferCard: View {
    /// ask, going, failed, on, helper or connect.
    let state: String
    let skills = BotSkills.shared
    @State private var openKnowHow = false

    private var title: String {
        switch state {
        case "on": "Learning is on"
        case "helper": "Learning is on, but it needs a helper model"
        case "connect": "Learning is on, but it needs a model"
        default: "Kairos can learn from work that goes well"
        }
    }

    private var line: String {
        switch state {
        case "on": "What it learns is in Settings › Know-how."
        case "helper": "Pick one on your desktop and it starts."
        case "connect": "Connect one on your desktop and it starts."
        case "failed": "Your desktop did not answer, so it is still off."
        default: "It keeps a short note on how it did it, and uses it the next time. You can read, change or forget any of it."
        }
    }

    private var symbol: String {
        switch state {
        case "on": "checkmark"
        case "helper", "connect": "cpu"
        case "failed": "exclamationmark.circle"
        default: "book"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(state == "on" ? Palette.success : state == "failed" ? Palette.danger : Palette.needsText)
                    .frame(width: 20)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(KFont.ui(16, .semibold)).foregroundStyle(Palette.ink)
                    Text(line).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if state == "ask" || state == "going" || state == "failed" {
                HStack(spacing: 10) {
                    PillButton(title: "No thanks", wide: true) { Task { await skills.answerOffer(false) } }
                    PillButton(title: state == "failed" ? "Try again" : "Turn on", look: .main, wide: true) {
                        Task { await skills.answerOffer(true) }
                    }
                }
                .disabled(state == "going")
                .opacity(state == "going" ? 0.5 : 1)
            } else if state == "on" {
                PillButton(title: "Open", wide: true) { openKnowHow = true }
            }
        }
        .padding(14)
        .kCard(radius: Radius.card)
        .navigationDestination(isPresented: $openKnowHow) { KnowHowScreen() }
    }
}
