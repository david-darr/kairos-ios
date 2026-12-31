import SwiftUI

// Kip as the black knight, where the desktop says so (`figure` of GET /api/front-desk/companion). Everywhere else he stays the round
// one. The app writes which one it is; widgets and the Lock Screen card read it from the App Group. His pictures are stills: he takes a
// pose, he does not loop.

@Observable
final class KipFigure {
    static let shared = KipFigure()
    private(set) var knight = NativeSettings.kipKnight

    /// The extension can outlive a change made in the app, so there the stored word counts.
    var isKnight: Bool { Self.inExtension ? NativeSettings.kipKnight : knight }
    private static let inExtension = Bundle.main.bundlePath.hasSuffix(".appex")

    /// Answers whether anything changed.
    func set(_ value: Bool) -> Bool {
        guard value != knight || value != NativeSettings.kipKnight else { return false }
        knight = value
        NativeSettings.kipKnight = value
        return true
    }

    /// What he can look like. The state shows in his pose alone: no dot, ring or mark is laid on him.
    nonisolated enum Look: String, CaseIterable {
        case idle, thinking, needs, sleeping, success, error

        init(_ pose: MascotPose) {
            switch pose {
            case .idle: self = .idle
            case .thinking: self = .thinking
            case .needs: self = .needs
            case .sleeping: self = .sleeping
            }
        }
    }

    /// The picture for a size: the tiny one without states, the simple drawing, then the painted one. Between two sizes the next larger.
    nonisolated static func picture(_ look: Look, size: CGFloat) -> String {
        let state = look.rawValue
        switch size {
        case ...16: return "kip-16"
        case ..<22: return "kip-20"
        case ...24: return "kip-24-" + state
        case ...32: return "kip-32-" + state
        case ..<48: return "kip-40-" + state
        case ...48: return "kip-48-" + state
        case ...64: return "kip-64-" + state
        default: return "kip-96-" + state
        }
    }
}

/// Which picture, light or dark, goes by the colour scheme around him: a place that is always dark sets it.
struct KnightKip: View {
    var look: KipFigure.Look = .idle
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Image(KipFigure.picture(look, size: size))
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .id(look)
                .transition(.opacity)
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: look)
        .accessibilityHidden(true)
    }
}

/// The one-colour helmet, where the system gives the colour.
struct KipMark: View {
    var size: CGFloat
    var body: some View {
        Image("kip-mark").renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
    }
}
