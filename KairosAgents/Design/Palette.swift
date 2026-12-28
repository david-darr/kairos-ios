import SwiftUI
import UIKit

/// The Kairos colours ("Parchment and Bistre"), in three looks: Kairos brown (dark: deep brown with cream ink and
/// gold), Parchment (light: parchment with bistre ink) and Night (dark with `NeutralNightTrait` on: neutral black and
/// grey, the gold kept). Each colour is `dyn(brown, parchment, …, night:)`; a colour with no `night` value keeps
/// its brown one in Night.
nonisolated enum Palette {
    // Grounds
    static let ground = dyn(0x1B1612, 0xF3EADB, night: 0x000000, ink: Pair(0x000203, 0xF7F7F8))
    static let groundDeep = dyn(0x120E0B, 0xE9DDC9, night: 0x000000, ink: Pair(0x000000, 0xE1E1E4))
    static let glow = dyn(0x4A3524, 0xFBF6EE, night: 0x1A1A1C, ink: Pair(0x0A0C0E, 0xFCFCFD))

    // Surfaces drawn inside the content (cards, bubbles). Chrome uses real glass.
    static let surface = dyn(0xF2E8D8, 0xFBF6EE, 0.065, 0.78, night: 0x2C2C2E, nightAlpha: 0.85, ink: Pair(0xFFFFFF, 0xFCFCFD, 0.065, 0.78))
    static let surfaceRaised = dyn(0xF2E8D8, 0xFBF6EE, 0.11, 0.95, night: 0x3A3A3C, nightAlpha: 0.9, ink: Pair(0xFFFFFF, 0xFCFCFD, 0.11, 0.95))
    static let surfaceSolid = dyn(0x2A221C, 0xFBF6EE, night: 0x1C1C1E, ink: Pair(0x0B0D11, 0xFCFCFD))
    static let surface2 = dyn(0x3A3029, 0xEDE2D0, night: 0x48484A, ink: Pair(0x1F2125, 0xE1E1E4))
    /// The person's own message, with the desktop's values (quiet-messages.css): on black it is exactly 17191D.
    static let said = dyn(0x3A3029, 0x3A2A20, 1, 0.09, night: 0xCADBFF, nightAlpha: 0.114, ink: Pair(0x17191D, 0xE6E6E9))
    static let line = dyn(0xF2E8D8, 0xB8893B, 0.11, 0.30, night: 0xFFFFFF, nightAlpha: 0.10, ink: Pair(0xFFFFFF, 0x17181B, 0.12, 0.11))
    static let lineStrong = dyn(0xF2E8D8, 0xB8893B, 0.2, 0.5, night: 0xFFFFFF, nightAlpha: 0.18, ink: Pair(0xFFFFFF, 0x17181B, 0.2, 0.2))

    // Ink
    static let ink = dyn(0xF2E8D8, 0x3A2A20, night: 0xF5F5F7, ink: Pair(0xFFFFFF, 0x17181B))
    static let inkDim = dyn(0xC9BBA8, 0x6B5646, night: 0xC7C7CC, ink: Pair(0xC4C5C9, 0x47484D))
    static let inkFaint = dyn(0xA8998A, 0x7A6553, night: 0x98989F, ink: Pair(0xA5A6AB, 0x595A60))

    // Gold: the point of the brand
    static let gold = dyn(0xE2B154, 0xB8893B, ink: Pair(0xEFE9DB, 0x1B1C1F))
    static let goldHi = dyn(0xEDC274, 0xD9B260, ink: Pair(0xF8F4EA, 0x2B2C30))
    static let goldDeep = dyn(0xC9933A, 0x9C7430, ink: Pair(0xDDD6C6, 0x121316))
    static let goldText = dyn(0xE2B154, 0x83601F, night: 0xE8BE6A, ink: Pair(0xFFFFFF, 0x17181B))
    static let onGold = dyn(0x1B1612, 0x1B1612, ink: Pair(0x121316, 0xFFFFFF))

    // It needs the person, or it warns: gold in the warm looks, where gold is everything, and amber alone in Ink.
    static let needs = dyn(0xE2B154, 0xB8893B, ink: Pair(0xE2B154, 0x8F6317))
    static let needsText = dyn(0xE2B154, 0x83601F, night: 0xE8BE6A, ink: Pair(0xEDC274, 0x75541A))
    /// A meter that is getting full.
    static let needsDeep = dyn(0xC9933A, 0x9C7430, ink: Pair(0xE2B154, 0x8F6317))
    static let onNeeds = dyn(0x1B1612, 0x1B1612, ink: Pair(0x1B1612, 0xFFFFFF))

    // States
    static let working = dyn(0x8CB8D9, 0x4F84A8, ink: Pair(0x8CB8D9, 0x3F749A))
    static let success = dyn(0x6FBF73, 0x4F6E4A, ink: Pair(0x6FBF73, 0x40613B))
    static let danger = dyn(0xE8836E, 0xA8432F, ink: Pair(0xE8836E, 0xA03C29))
    static let hangUp = Color(hex: 0xC2412C)

    // Glass tints: a warm wash so the glass stays in the Kairos colours
    static let glassTint = dyn(0x3A2E26, 0xFBF6EE, 0.38, 0.35, night: 0x2C2C2E, nightAlpha: 0.55, ink: Pair(0x0B0D11, 0xFCFCFD, 0.38, 0.35))
    static let glassTintStrong = dyn(0x342922, 0xFBF6EE, 0.62, 0.6, night: 0x48484A, nightAlpha: 0.70, ink: Pair(0x0B0D11, 0xFCFCFD, 0.62, 0.6))

    // Kip's own body follows the look: cream at night, bistre in the light look
    static let kipBody = dyn(0xF2E8D8, 0x3A2A20, night: 0xF5F5F7)
    static let kipEye = dyn(0x1B1612, 0xF3EADB, night: 0x111111)

    // Kip's and the bots' own gold: theirs in every look, Ink too.
    static let figureGold = dyn(0xE2B154, 0xB8893B)
    static let figureGoldHi = dyn(0xEDC274, 0xD9B260)
    static let figureGoldDeep = dyn(0xC9933A, 0x9C7430)

    /// Under a link: Ink has no colour of its own left for one, so there it is underlined.
    static let linkLine = dyn(0x000000, 0x000000, 0, 0, ink: Pair(0xFFFFFF, 0x17181B, 0.55, 0.55))

    static let mascotShadow = dyn(0x000000, 0x3A2A20, 0.3, 0.13)

    // Fixed colours (same in both looks)
    static let cream = Color(hex: 0xF2E8D8)
    static let night = Color(hex: 0x1B1612)
    static let callTop = dyn(0x2B2119, 0x2B2119, ink: Pair(0x0B0D11, 0x0B0D11))
    static let callBottom = dyn(0x0D0A08, 0x0D0A08, ink: Pair(0x000203, 0x000203))
    static let paper = Color(hex: 0xF5EFE4)

    /// The six bot pastels from the desktop app.
    static let botGold: UInt32 = 0xD9B260
    static let botPowder: UInt32 = 0xB9D2E3
    static let botSand: UInt32 = 0xE8C39E
    static let botRose: UInt32 = 0xD99A92
    static let botSage: UInt32 = 0xB5C7A5
    static let botLilac: UInt32 = 0xCDBFD9

    /// A bot's shadow tone for cel shading: the same hue, deeper and a little darker.
    static func celShade(_ hex: UInt32) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        UIColor(hex: hex).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(hue: Double(hue), saturation: Double(min(1, saturation * 1.45 + 0.04)), brightness: Double(brightness * 0.88))
    }

    /// A colour of the Ink look: dark, light, and how much of each.
    struct Pair: Sendable {
        let dark: UInt32, light: UInt32, darkAlpha: Double, lightAlpha: Double
        init(_ dark: UInt32, _ light: UInt32, _ darkAlpha: Double = 1, _ lightAlpha: Double = 1) {
            (self.dark, self.light, self.darkAlpha, self.lightAlpha) = (dark, light, darkAlpha, lightAlpha)
        }
    }

    static func dyn(_ dark: UInt32, _ light: UInt32, _ darkAlpha: Double = 1, _ lightAlpha: Double = 1,
                    night: UInt32? = nil, nightAlpha: Double? = nil, ink: Pair? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            if let ink, traits[InkTrait.self] {
                return isDark ? UIColor(hex: ink.dark, alpha: ink.darkAlpha) : UIColor(hex: ink.light, alpha: ink.lightAlpha)
            }
            guard isDark else { return UIColor(hex: light, alpha: lightAlpha) }
            if traits[NeutralNightTrait.self] {
                return UIColor(hex: night ?? dark, alpha: nightAlpha ?? darkAlpha)
            }
            return UIColor(hex: dark, alpha: darkAlpha)
        })
    }
}

/// The Ink look (Designs/Colours/spec.md): with the dark style near-black with white words and ivory fills, with the light
/// style near-white with near-black ones. Set like `NeutralNightTrait`.
nonisolated struct InkTrait: UITraitDefinition {
    static let defaultValue = false
    static let affectsColorAppearance = true
    static let name = "Ink"
    static let identifier = "app.kairos-agents.ink"
}

/// The Night look: on (with the dark style) for neutral black and grey instead of Kairos brown. Set on the window
/// (`AppModel.applyLook`) and bridged into SwiftUI as `EnvironmentValues.neutralNight`.
nonisolated struct NeutralNightTrait: UITraitDefinition {
    static let defaultValue = false
    static let affectsColorAppearance = true
    static let name = "NeutralNight"
    static let identifier = "app.kairos-agents.neutral-night"
}

nonisolated extension UIColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: CGFloat(alpha)
        )
    }
}

nonisolated extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// Jost for the interface, Cormorant Garamond Italic for names and moments.
nonisolated enum KFont {
    enum Weight { case regular, medium, semibold }

    static func ui(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(name(weight), size: size, relativeTo: style)
    }

    private static func name(_ weight: Weight) -> String {
        switch weight {
        case .regular: "Jost-Regular"
        case .medium: "Jost-Medium"
        case .semibold: "Jost-SemiBold"
        }
    }

    /// Jost has no italic: its upright letters leaned over, as the desktop shows them. `points`: already at the phone's text size.
    static func slanted(_ points: CGFloat, _ weight: Weight = .regular) -> Font {
        var lean = CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0)
        return Font(CTFontCreateWithName(name(weight) as CFString, points, &lean))
    }

    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom("CormorantGaramond-SemiBoldItalic", size: size, relativeTo: style)
    }

    /// Small capital labels, like "THINKING" or "JUMP TO".
    static let label = ui(11.5, .medium, relativeTo: .caption2)
}

/// One motion language for the whole app.
nonisolated enum Motion {
    static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.82)
    static let bouncy = Animation.spring(response: 0.46, dampingFraction: 0.72)
    static let chromePanelScale: CGFloat = 0.9
    static let sheet = Animation.spring(response: 0.5, dampingFraction: 0.86)
    static let gentle = Animation.easeInOut(duration: 0.24)
    /// The pause after a single choice before a card moves to its next question.
    static let autoAdvance: Duration = .milliseconds(280)
    /// The pause before a field that has just appeared takes the keyboard.
    static let focusDelay: Duration = .milliseconds(150)
    /// How long a confirmed sheet stays up, showing its done state, before it closes.
    static let sheetCloseDelay: Duration = .milliseconds(500)
    /// How long a picker must settle before what it shows is sent.
    static let settleDelay: Duration = .milliseconds(800)
    /// How long an Undo banner stays up.
    static let undoWindow: Duration = .seconds(8)
    /// The short wait a sample refresh shows before it is up to date.
    static let sampleRefresh: Duration = .milliseconds(800)
    /// How long a press-and-hold confirmation must be held, in seconds.
    static let holdToConfirm: Double = 0.9
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func thud() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    /// For a no: Reject, Request changes.
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}
