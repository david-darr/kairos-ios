import SwiftUI
import WidgetKit

/// Which Kip each desktop asks for, kept so he does not change his shape while its answer is on the way.
enum KipFigureStore {
    static let kept = "kipFigureByDesktop"

    /// Only the desktop's own word makes him the knight. No field, another word or no Kip at all: the round one.
    nonisolated static func isKnight(_ figure: String?) -> Bool { figure == "knight" }

    /// This account's desktop has answered.
    static func heard(_ figure: String?) {
        let defaults = UserDefaults.standard
        var all = defaults.dictionary(forKey: kept) as? [String: Bool] ?? [:]
        let key = BotsStore.accountKey
        if all[key] != isKnight(figure) {
            all[key] = isKnight(figure)
            defaults.set(all, forKey: kept)
        }
        apply()
    }

    /// The figure of the account on now.
    static func apply() {
        var knight = (UserDefaults.standard.dictionary(forKey: kept) as? [String: Bool])?[BotsStore.accountKey] ?? false
        #if DEBUG
        if let said = UserDefaults.standard.string(forKey: "kKipFigure") { knight = isKnight(said) }
        #endif
        guard KipFigure.shared.set(knight) else { return }
        WidgetCenter.shared.reloadAllTimelines()
        LiveActivities.shared.redraw()
    }

    /// After the desktop's switches were read: it is asked only where it has the knight, and without him he is round.
    static func follow() async {
        apply()
        guard !Connection.shared.usesSampleData else { return }
        if DeskFeatures.shared.has(.kipKnight) { await KipLive.shared.loadCompanion() }
        else if DeskFeatures.shared.isRead { heard(nil) }
    }
}
