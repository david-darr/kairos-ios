import SwiftUI

// Shared pieces of the iPhone Chats redesign (2.4.0, Designs/iPhone/spec.md section 3): the accent for Call and Send,
// the glass popup that grows out of a button, the one drawer look, the rotating new-chat words and the usage ring.

// MARK: - Accent

/// Call (not typing), Send, Stop, Allow once, Open website: gold in Kairos brown and Parchment, white with a black icon
/// in Night (David, 2026-12-19).
///
/// The app has two looks today (AppLook.night is the Kairos brown dark look, .light is Parchment); the boards' black
/// Night look is not in the app yet. `blackNight` is where it plugs in: the day it exists, set it from the look.
nonisolated enum ChatsAccent {
    static let blackNight = false

    static var fill: Color { blackNight ? Color(hex: 0xF5F5F7) : Palette.gold }
    static var ink: Color { blackNight ? Color.black : Palette.onGold }
}

// MARK: - Glass popup

/// Where a popup grows from: the header capsule's top right (•••, usage) or a button at the bottom left (+, model).
nonisolated enum PopupCorner: Hashable, Sendable {
    case topTrailing, bottomLeading

    var anchor: UnitPoint { self == .topTrailing ? .topTrailing : .bottomLeading }
    var alignment: Alignment { self == .topTrailing ? .topTrailing : .bottomLeading }
}

/// A glass card that grows out of the button that opened it with `Motion.bouncy`, over a 45% dim, with no title or X.
/// Tapping the dim closes it. Drawn in the screen's own overlay, so nothing behind it redraws while it is open.
struct ChatPopup<Content: View>: View {
    let corner: PopupCorner
    /// Space between the screen edge and the card, so it sits under (or over) its button.
    var inset: EdgeInsets
    var width: CGFloat = 252
    let close: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ZStack(alignment: corner.alignment) {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityLabel("Close")
                .accessibilityAddTraits(.isButton)
            content
                .frame(width: width)
                .kGlass(RoundedRectangle(cornerRadius: 24, style: .continuous), tint: Palette.glassTintStrong)
                .padding(inset)
                .transition(.scale(scale: 0.4, anchor: corner.anchor).combined(with: .opacity))
        }
    }
}

/// One row of a popup menu: icon in dim, the label. 46 pt rows in •••, 52 pt (label at 18) in +.
struct PopupRow: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    var height: CGFloat = 46
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: height > 48 ? 18 : 16, weight: .medium))
                    .foregroundStyle(role == .destructive ? Palette.danger : Palette.inkDim)
                    .frame(width: 24)
                Text(title)
                    .font(KFont.ui(height > 48 ? 18 : 16.5, relativeTo: .body))
                    .foregroundStyle(role == .destructive ? Palette.danger : Palette.ink)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .font(KFont.ui(14, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkFaint)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 18)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
    }
}

/// The thin line between groups of a popup menu.
struct PopupDivider: View {
    var body: some View { Palette.line.frame(height: 1).padding(.horizontal, 14) }
}

// MARK: - Drawer

/// The one drawer look (David, 2026-12-19): a solid sheet in the look's ground colour, full width, on the bottom edge,
/// top corners rounded 38 pt, the bottom flat and square, a grabber, the title at 20 semibold. It slides up as today's
/// sheets do. The dim behind it is the system sheet's.
struct ChatDrawer<Content: View>: View {
    let title: String
    var estimate: CGFloat = 420
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(KFont.ui(20, .semibold, relativeTo: .title3))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 26)
                    .accessibilityAddTraits(.isHeader)
                content
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .kDrawer([.height(height > 0 ? height : estimate)])
    }
}

extension View {
    /// The drawer's background: solid ground, 38 pt top corners, a flat bottom (the sheet's own corners are turned off).
    func kDrawer(_ detents: Set<PresentationDetent> = [.large]) -> some View {
        presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(38)
            .presentationBackground {
                UnevenRoundedRectangle(topLeadingRadius: 38, bottomLeadingRadius: 0, bottomTrailingRadius: 0,
                                       topTrailingRadius: 38, style: .continuous)
                    .fill(Palette.ground)
                    .ignoresSafeArea()
            }
    }

    /// A card of rows inside a drawer.
    func kDrawerCard() -> some View {
        background(Palette.surfaceSolid.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// A drawer's state when the desktop has no route for it yet, or refused: one quiet line and, when it helps, a way on.
struct DrawerUnavailable: View {
    let line: String
    var action: (title: String, run: () -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Palette.inkFaint)
            Text(line)
                .font(KFont.ui(15.5, relativeTo: .subheadline))
                .foregroundStyle(Palette.inkDim)
                .multilineTextAlignment(.center)
            if let action {
                Button(action.title, action: action.run)
                    .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.goldText)
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 12)
        .kDrawerCard()
    }
}

// MARK: - New chat words

/// The new chat's heading and placeholder, ported from the desktop's `static/js/homeWords.js` (HOME_HEADINGS,
/// HOME_PLACEHOLDERS, greeting(), pickIndex()). A pick never repeats the line shown last time; the last index of each
/// list is kept in UserDefaults, as the desktop keeps it in localStorage. Keep the lists in step with that file.
nonisolated enum HomeWords {
    static let headings = [
        "What should we work on?",
        "{greeting}",
        "Where were we?",
        "Ready when you are",
        "What's the plan?",
        "Back at it",
        "Let's make something",
        "What are we shipping today?",
        "The workshop is open",
        "Your wish, my backlog",
        "Fresh page, big ideas",
        "Coffee first, or straight to it?",
        "Suit up",
        "Let's break something, then fix it",
        "Somewhere, a deadline trembles",
        "Good to see you",
    ]

    static let placeholders = [
        "Ask, build, or describe a change…",
        "Create anything you want",
        "Wake up, daddy's home",
        "What are we building today?",
        "Describe it. I'll make it.",
        "Go on, make it weird",
        "Your move, boss",
        "Ask me anything. Within reason. Mostly.",
        "I read the docs so you don't have to",
        "One more feature can't hurt, right?",
        "Ship it before the coffee gets cold",
        "Tell me what to fix, I'll pretend it was easy",
        "Draft it, design it, debug it",
        "No meetings. Just results.",
        "Plans, code, emails, chaos: I take all kinds",
        "Say the word",
        "Start with a sentence, I'll handle the rest",
        "Let's make the boring part disappear",
    ]

    /// The time of day's greeting, for the {greeting} heading.
    static func greeting(_ date: Date = Date(), calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        return hour < 5 ? "Up late?" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
    }

    /// One index of a list of `length`, never `last` (unless the list has one line). `random` is in [0, 1).
    static func pickIndex(_ length: Int, last: Int = -1, random: Double) -> Int {
        guard length > 1 else { return 0 }
        let lastValid = last >= 0 && last < length
        let usable = lastValid ? length - 1 : length
        let at = min(usable - 1, Int((random * Double(usable)).rounded(.down)))
        return lastValid && at >= last ? at + 1 : at
    }

    /// The served greeting for `date`: the text of the last entry whose hour is at or before the local hour.
    static func greeting(_ date: Date, served: [HomeWordsDTO.Greeting], calendar: Calendar = .current) -> String? {
        let hour = calendar.component(.hour, from: date)
        return served.sorted { $0.fromHour < $1.fromHour }.last { $0.fromHour <= hour }?.text
    }

    /// One opening's words: draws from both lists and remembers what it drew. `served`: the desktop's lists
    /// (GET /api/home/words), used where they have lines; else the copy here.
    static func next(defaults: UserDefaults = .standard, date: Date = Date(), served: HomeWordsDTO? = nil) -> (heading: String, placeholder: String) {
        let headingList = served?.headings.flatMap { $0.isEmpty ? nil : $0 } ?? headings
        let placeholderList = served?.placeholders.flatMap { $0.isEmpty ? nil : $0 } ?? placeholders
        func draw(_ list: [String], _ key: String) -> String {
            let last = defaults.object(forKey: key) as? Int ?? -1
            let at = pickIndex(list.count, last: last, random: Double.random(in: 0..<1))
            defaults.set(at, forKey: key)
            let line = list[at]
            guard line == "{greeting}" else { return line }
            return served?.greetings.flatMap { greeting(date, served: $0) } ?? greeting(date)
        }
        return (draw(headingList, "kairos.home-heading"), draw(placeholderList, "kairos.home-placeholder"))
    }
}

/// The desktop's home words (GET /api/home/words), kept per desktop and account for the next new chat, so a chat never
/// changes its heading after it appears. A desktop without the route leaves the copy in HomeWords.
@MainActor
enum HomeWordsServed {
    private static func key() -> String? { ChatThumbAccount.key.map { "chats.homeWords|" + $0 } }

    static var stored: HomeWordsDTO? {
        guard let key = key(), let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? KJSON.decode(HomeWordsDTO.self, from: data)
    }

    static func refresh() async {
        guard let key = key(), let client = Connection.shared.client,
              let read = try? await client.homeWords(), let data = try? JSONEncoder().encode(read) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

// MARK: - Usage ring

/// The usage ring for this chat's model: gold, with the 5-hour percent inside. nil percent draws an empty ring.
struct UsageRing: View {
    let percent: Double?
    var size: CGFloat = 34
    var line: CGFloat = 3.5
    var showsNumber = true

    var body: some View {
        let value = min(1, max(0, (percent ?? 0) / 100))
        ZStack {
            Circle().stroke(Palette.ink.opacity(0.14), lineWidth: line)
            Circle()
                .trim(from: 0, to: value)
                .stroke(Palette.gold, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if showsNumber {
                Text(percent.map { "\(Int($0.rounded()))" } ?? "–")
                    .font(KFont.ui(size * 0.32, .semibold, relativeTo: .caption2))
                    .foregroundStyle(Palette.ink)
                    .monospacedDigit()
            }
        }
        .frame(width: size, height: size)
    }
}

/// Matches a chat's model to its usage row: "Claude · Personal" for a chat on a Claude sign-in. The chat's settings
/// name the connection's source ("Claude subscription") and model; the usage rows name the provider and account.
nonisolated enum ChatUsageMatch {
    static func row(for settings: ChatSettings, in groups: [ModelUsageGroup]) -> ModelUsageGroup? {
        let words = (settings.source + " " + settings.modelName + " " + (settings.versionName ?? "")).lowercased()
        let provider: String?
        if words.contains("claude") || words.contains("opus") || words.contains("sonnet") || words.contains("haiku") {
            provider = "claude"
        } else if words.contains("codex") || words.contains("gpt") || words.contains("openai") || words.contains("chatgpt") {
            provider = "codex"
        } else if words.contains("gemini") {
            provider = "gemini"
        } else {
            provider = nil
        }
        guard let provider else { return nil }
        let mine = groups.filter { $0.name.lowercased().hasPrefix(provider) }
        // An account named in the connection's source wins; else the first (the default account comes first).
        return mine.first { group in
            guard let account = group.name.split(separator: "·").last.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }),
                  group.name.contains("·") else { return false }
            return settings.source.lowercased().contains(account)
        } ?? mine.first
    }
}

// MARK: - Default model

/// Set as default (the model card): new chats started on this phone begin with this model. The desktop keeps no
/// default chat model on purpose (core/model_endpoints.py: "ships with NO default model"; each chat picks its own,
/// and the desktop's own pages remember a choice in the browser), so the phone remembers it too, per desktop and
/// account, and puts it on a new chat before its first message, which saves it with the chat.
@MainActor
enum ChatDefaultModel {
    private static func key() -> String? { ChatThumbAccount.key.map { "chats.defaultModel|" + $0 } }

    static func save(_ settings: ChatSettings) {
        guard let key = key(), let modelID = settings.modelID else { return }
        var stored: [String: String] = ["modelID": modelID, "modelName": settings.modelName, "source": settings.source]
        if let versionID = settings.versionID { stored["versionID"] = versionID }
        if let versionName = settings.versionName { stored["versionName"] = versionName }
        if let effort = settings.effort { stored["effort"] = effort }
        if !settings.efforts.isEmpty { stored["efforts"] = settings.efforts.joined(separator: ",") }
        UserDefaults.standard.set(stored, forKey: key)
    }

    static func isDefault(_ settings: ChatSettings) -> Bool {
        guard let key = key(), let stored = UserDefaults.standard.dictionary(forKey: key) as? [String: String] else { return false }
        return stored["modelID"] == settings.modelID && stored["versionID"] == settings.versionID
    }

    /// Puts the remembered model on `settings` when it has none yet.
    static func fill(_ settings: inout ChatSettings) {
        guard settings.modelID == nil, let key = key(),
              let stored = UserDefaults.standard.dictionary(forKey: key) as? [String: String],
              let modelID = stored["modelID"] else { return }
        settings.modelID = modelID
        settings.modelName = stored["modelName"] ?? settings.modelName
        settings.source = stored["source"] ?? ""
        settings.versionID = stored["versionID"]
        settings.versionName = stored["versionName"]
        settings.efforts = stored["efforts"].map { $0.split(separator: ",").map(String.init) } ?? []
        settings.effort = stored["effort"]
    }
}
