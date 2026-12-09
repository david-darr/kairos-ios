#if targetEnvironment(macCatalyst)
import Foundation
import UserNotifications

/// A ring on a Mac. A Mac has no CallKit or PushKit, so a ring arrives as an ordinary push and shows as a
/// time-sensitive notification. Answer (or a click on it) follows the ring's link, which answers the ring and opens
/// the app's own call screen (`CallCenter.answerFromLink`). Decline tells the desktop no.
nonisolated enum MacRing {
    static let categoryID = "kairos.ring"
    static let answerAction = "kairos.answer"
    static let declineAction = "kairos.decline"

    static var category: UNNotificationCategory {
        let answer = UNNotificationAction(identifier: answerAction, title: "Answer", options: [.foreground],
                                          icon: UNNotificationActionIcon(systemImageName: "phone.fill"))
        let decline = UNNotificationAction(identifier: declineAction, title: "Decline", options: [.destructive],
                                           icon: UNNotificationActionIcon(systemImageName: "phone.down.fill"))
        return UNNotificationCategory(identifier: categoryID, actions: [answer, decline], intentIdentifiers: [],
                                      hiddenPreviewsBodyPlaceholder: "Kairos", options: [.hiddenPreviewsShowTitle])
    }

    /// The relay's ring, `{kind: "ring", ring_id, expires_at, caller}`; `agent_id` and `bot_name` are read too, for a
    /// sender that adds them. A ring without a usable id, or one already over, shows nothing.
    @MainActor
    static func show(_ payload: [AnyHashable: Any]) async {
        guard let ringID = plainID(payload["ring_id"]) else { return }
        let expires = (payload["expires_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            ?? Date().addingTimeInterval(60)
        guard expires > Date() else { return }
        // Paired, the bot comes from the desktop's answer reply when the push does not say; never guessed.
        let botID = plainID(payload["agent_id"]) ?? (PushBridge.isPaired() ? "" : NativeLink.kip)
        let link = NativeLink.ring(ringID: ringID, botID: botID)

        let content = UNMutableNotificationContent()
        content.title = "\(callerName(payload)) is calling"
        content.body = "Answer to talk in Kairos."
        content.categoryIdentifier = categoryID
        content.interruptionLevel = .timeSensitive
        content.relevanceScore = 1
        content.sound = .default
        content.threadIdentifier = "ring"
        content.targetContentIdentifier = link.url.absoluteString
        content.userInfo = [
            "link": link.url.absoluteString,
            "ring_id": ringID,
            "expires_at": String(expires.timeIntervalSince1970),
        ]
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: requestID(ringID), content: content, trigger: nil))

        // The ring runs out here too: its notification goes.
        Task {
            try? await Task.sleep(for: .seconds(max(1, expires.timeIntervalSinceNow)))
            ended(ringID)
        }
    }

    /// Decline from the notification: it goes, and the desktop hears no (retried until the ring runs out).
    @MainActor
    static func decline(_ info: [String: String]) async {
        guard let ringID = plainID(info["ring_id"]) else { return }
        ended(ringID)
        let deadline = info["expires_at"].flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
            ?? Date().addingTimeInterval(30)
        _ = await PushBridge.ring(ringID, false, deadline)
    }

    /// The ring is over (answered somewhere, declined, missed or run out): its notification goes.
    static func ended(_ ringID: String) {
        guard !ringID.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [requestID(ringID)])
        center.removePendingNotificationRequests(withIdentifiers: [requestID(ringID)])
    }

    private static func requestID(_ ringID: String) -> String { "ring-" + ringID }

    /// Ring and bot ids from a push: letters, digits, dashes and underscores, as the relay checks them.
    private static func plainID(_ value: Any?) -> String? {
        guard let value = value as? String, !value.isEmpty, value.count <= 64,
              value.unicodeScalars.allSatisfy({ ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" || $0 == "_" })
        else { return nil }
        return value
    }

    /// `bot_name` when the push has it, else the relay's `caller`.
    private static func callerName(_ payload: [AnyHashable: Any]) -> String {
        for key in ["bot_name", "caller"] {
            let name = (payload[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return String(name.prefix(60)) }
        }
        return "A bot"
    }
}
#endif
