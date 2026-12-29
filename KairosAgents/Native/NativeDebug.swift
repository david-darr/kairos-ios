import SwiftUI

/// Debug views for the Native area, so the build can take a picture of any screen in it.
/// Launch with `-kDebugView native.<name>` (see docs/DEV-GUIDE.md).
enum NativeDebug {
    static func view(_ name: String) -> AnyView? {
        if name.hasPrefix("activity-"), let kind = ActivityKind(rawValue: String(name.dropFirst("activity-".count))) {
            return AnyView(ActivityKindPage(kind: kind))
        }
        if let view = stateView(name) { return view }
        switch name {
        case "activity-ends": return AnyView(ActivityEndsPage())
        case "activity-private": return AnyView(ActivityPrivatePage())
        case "widgets-small":
            return AnyView(WidgetGridPage(title: "Home Screen widgets, small", kinds: [.needsYou, .running, .team, .posts, .spend, .nextEvent], family: .systemSmall))
        case "widgets-small-2":
            return AnyView(WidgetGridPage(title: "Home Screen widgets, small", kinds: [.usage, .desktop, .quickActions], family: .systemSmall))
        case "widgets-medium":
            return AnyView(WidgetGridPage(title: "Home Screen widgets, medium", kinds: [.needsYou, .running, .team, .posts], family: .systemMedium))
        case "widgets-medium-2":
            return AnyView(WidgetGridPage(title: "Home Screen widgets, medium", kinds: [.usage, .desktop, .quickActions], family: .systemMedium))
        case "widgets-large":
            return AnyView(WidgetGridPage(title: "Home Screen widget, large", kinds: [.running], family: .systemLarge))
        case "widgets-lock": return AnyView(LockWidgetsPage())
        case "notifications": return AnyView(NoticesPage(title: "Notifications", notices: Array(NoticeSamples.all[0..<6])))
        case "notifications-2": return AnyView(NoticesPage(title: "Notifications", notices: Array(NoticeSamples.all[6..<12])))
        case "notifications-3": return AnyView(NoticesPage(title: "Notifications", notices: Array(NoticeSamples.all[12...])))
        case "notification-actions": return AnyView(NoticeActionsPage())
        case "settings": return AnyView(NotificationSettingsScreen())
        case "call": return AnyView(CallView(bot: SampleData.kip))
        case "call-pill": return AnyView(CallPillPage())
        case "call-pill-chat": return AnyView(CallPillPage(inChat: true))
        #if DEBUG
        case "call-work": return AnyView(CallWordsPage(working: true))
        case "call-words": return AnyView(CallWordsPage(working: false))
        case let name where name.hasPrefix("call-approve-"):
            return CallApprovePage.Look(rawValue: String(name.dropFirst("call-approve-".count))).map { AnyView(CallApprovePage(look: $0)) }
        case "call-voice-checks": return AnyView(ChecksPage(title: "Calls by voice", run: CallVoiceChecks.run))
        case "call-voice-checks-2": return AnyView(ChecksPage(title: "Calls by voice", page: 2, run: CallVoiceChecks.run))
        case "call-voice-checks-3": return AnyView(ChecksPage(title: "Calls by voice", page: 3, run: CallVoiceChecks.run))
        case "call-connecting": return AnyView(CallStatePage(state: CallChecks.connecting))
        case "call-live": return AnyView(CallStatePage(state: CallChecks.listening, level: 0.55))
        case "call-model": return AnyView(CallStatePage(state: CallChecks.model("Opus 5.6 · default"), level: 0.55))
        case "call-model-long": return AnyView(CallStatePage(state: CallChecks.model(CallChecks.longModel), level: 0.55))
        case "call-model-room": return AnyView(CallRoomPage(speaking: false, model: "Sonnet 5.6 · on every bot’s list"))
        case "call-failed": return AnyView(CallStatePage(state: CallChecks.failed))
        case "call-room": return AnyView(CallRoomPage(speaking: false))
        case "call-room-speaking": return AnyView(CallRoomPage(speaking: true))
        case "call-video": return AnyView(CallSharePage())
        case "live-figure": return AnyView(LiveFigurePage())
        case "live-figure-shapes": return AnyView(LiveFigureShapes())
        case "live-figure-checks": return AnyView(ChecksPage(title: "Live Activity figure", run: LiveFigureChecks.run))
        case "call-checks": return AnyView(ChecksPage(title: "Calls", run: CallChecks.run))
        case "call-checks-2": return AnyView(ChecksPage(title: "Calls", page: 2, run: CallChecks.run))
        #endif
        default: return nil
        }
    }

    /// One picture per state: `activity-state-<state>`, `widgets-<small|medium|large|lock>-<state>`,
    /// where the state is working, needs, done, failed, idle or offline. Widgets also have `stale`:
    /// work a paired phone last saw 20 minutes ago.
    private static func stateView(_ name: String) -> AnyView? {
        let parts = name.split(separator: "-").map(String.init)
        guard parts.count == 3 else { return nil }
        let stale = parts[0] == "widgets" && parts[2] == "stale"
        let found: BotMood? = stale ? BotMood.offline : BotMood(galleryName: parts[2])
        guard let mood = found else { return nil }
        switch (parts[0], parts[1]) {
        case ("activity", "state"): return AnyView(ActivityStatePage(mood: mood))
        case ("widgets", "small"): return AnyView(WidgetStatePage(family: .systemSmall, mood: mood, stale: stale))
        case ("widgets", "medium"): return AnyView(WidgetStatePage(family: .systemMedium, mood: mood, stale: stale))
        case ("widgets", "large"): return AnyView(WidgetStatePage(family: .systemLarge, mood: mood, stale: stale))
        case ("widgets", "lock"): return AnyView(LockWidgetStatePage(mood: mood, stale: stale))
        default: return nil
        }
    }
}
