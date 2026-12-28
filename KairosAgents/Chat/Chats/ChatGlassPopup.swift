import SwiftUI

// The popups over a chat (usage, •••, +, model), opening as Home's Model usage and the bar's Jump to do: the button's own
// glass grows into the panel and folds back into it. One shape, never a second panel beside the button.

/// The button a popup grows out of.
nonisolated enum ChatPopupSource: Hashable, Sendable {
    case header, plus, model
    /// The name in the middle of Kip's header.
    case name

    /// The corner that stays where it is while the glass grows.
    var anchor: UnitPoint {
        switch self {
        case .header: .topTrailing
        case .name: .top
        case .plus, .model: .bottomLeading
        }
    }
}

extension ChatPopupKind {
    nonisolated var source: ChatPopupSource {
        switch self {
        case .usage, .more: .header
        case .plus: .plus
        case .model: .model
        case .sections: .name
        }
    }
}

/// Which popup is open, and where the buttons are. A class of its own, so a button that moves redraws only the popup.
@Observable
final class ChatPopups {
    var open: ChatPopupKind?
    /// Each button's place on the screen. Only the open popup reads them.
    var frames: [ChatPopupSource: CGRect] = [:]

    /// The model's pill shows only while typing. Without it, the card grows from +.
    func frame(_ source: ChatPopupSource) -> CGRect? {
        frames[source] ?? (source == .model ? frames[.plus] : nil)
    }

    func hides(_ source: ChatPopupSource) -> Bool {
        guard let open else { return false }
        return open.source == source || (open == .model && source == .plus && frames[.model] == nil)
    }
}

extension View {
    /// Marks the glass of a popup's button: its place is where the panel grows from, and it is out of sight while open.
    func chatPopupSource(_ source: ChatPopupSource) -> some View { modifier(ChatPopupSourceModifier(source: source)) }
}

private struct ChatPopupSourceModifier: ViewModifier {
    let source: ChatPopupSource
    @Environment(ChatPopups.self) private var popups: ChatPopups?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let hidden = popups?.hides(source) == true
        content
            // As Home's pill: gone in the first quarter of the opening, back as the glass folds in.
            .opacity(hidden ? 0 : 1)
            .animation(hidden ? .easeOut(duration: 0.12) : Motion.gentle.delay(reduceMotion ? 0 : 0.24), value: hidden)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { popups?.frames[source] = $0.isEmpty ? nil : $0 }
            // Only the model's pill comes and goes; + is drawn anew when the bar changes shape, so its place is kept.
            .onDisappear { if source == .model { popups?.frames[source] = nil } }
    }
}

/// The dim and the open panel. `content` draws one popup's rows; they are laid out at full size and never stretched.
struct ChatPopupLayer<Content: View>: View {
    let popups: ChatPopups
    let width: (ChatPopupKind) -> CGFloat
    let label: (ChatPopupKind) -> String
    @ViewBuilder var content: (ChatPopupKind) -> Content
    @Environment(AppRouter.self) private var router
    @Environment(\.kHostTab) private var hostTab
    /// The popup drawn. It stays until its glass has folded back.
    @State private var shown: ChatPopupKind?

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.frame(in: .global)
            ZStack(alignment: .topLeading) {
                ZStack {
                    if popups.open != nil {
                        Rectangle()
                            .fill(Color.black.opacity(0.45))
                            .ignoresSafeArea()
                            .onTapGesture(perform: close)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(Motion.gentle, value: popups.open == nil)

                if let shown, let frame = popups.frame(shown.source) {
                    panel(shown, source: frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY), bounds: bounds.size)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .allowsHitTesting(popups.open != nil)
        .onChange(of: popups.open, initial: true) { changed() }
        .onDisappear { if popups.open != nil { router.escapePopup = nil } }
    }

    private func panel(_ kind: ChatPopupKind, source: CGRect, bounds: CGSize) -> some View {
        ChatPopupPanel(isOpen: popups.open == kind, anchor: kind.source.anchor, source: source, bounds: bounds,
                       contentWidth: width(kind), label: label(kind), dragsInside: kind == .model, close: close) {
            content(kind)
        }
        .id(kind)
    }

    private func changed() {
        guard let open = popups.open else {
            router.escapePopup = nil
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                if popups.open == nil { shown = nil }
            }
            return
        }
        // A hardware keyboard's Esc closes the popup before it stops a reply.
        router.escapePopup = (tab: hostTab, run: { close() })
        shown = open
    }

    private func close() { popups.open = nil }
}

private struct ChatPopupPanel<Content: View>: View {
    let isOpen: Bool
    let anchor: UnitPoint
    let source: CGRect
    let bounds: CGSize
    let contentWidth: CGFloat
    let label: String
    /// The rows have drags of their own (the model card's chips and slider), so the closing swipe never takes over.
    let dragsInside: Bool
    let close: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The rows' own height at full size. The glass starts to grow once it is known.
    @State private var contentHeight: CGFloat = 0
    /// The glass has been drawn at the button once, so it has somewhere to grow from.
    @State private var ready = false

    var body: some View {
        let inset: CGFloat = 16
        let open = isOpen && ready
        let width = min(contentWidth, max(1, bounds.width - 2 * inset))
        // Taller than the room there is (the model card over the keyboard on an iPhone SE): it scrolls, and leaves a strip
        // of the dim above it to tap.
        let tall = dragsInside && contentHeight > bounds.height - 8
        let height = min(contentHeight, max(1, bounds.height - (tall ? 48 : 8)))
        let glass = open ? CGSize(width: width, height: height) : source.size
        // The button's own corner stays put; the panel never leaves the screen.
        let fullX = anchor.x == 1 ? source.maxX - width : anchor.x == 0.5 ? source.midX - width / 2 : source.minX
        let fullY = anchor.y == 1 ? source.maxY - height : source.minY
        let x = open ? min(max(inset, fullX), bounds.width - inset - width) : source.minX
        let y = open ? min(max(4, fullY), max(4, bounds.height - 4 - height)) : source.minY
        let shape = RoundedRectangle(cornerRadius: open ? Radius.chromePanel : min(source.width, source.height) / 2, style: .continuous)
        let alignment = Alignment(horizontal: anchor.x == 1 ? .trailing : anchor.x == 0.5 ? .center : .leading, vertical: anchor.y == 1 ? .bottom : .top)

        ZStack(alignment: alignment) {
            Color.clear
                .frame(width: glass.width, height: glass.height)
                .kGlass(shape, tint: Palette.glassTintStrong)

            scrolling(tall: tall, height: height) {
                swiping(content, tall: tall)
                    .frame(width: width)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                        contentHeight = height
                        if !ready { DispatchQueue.main.async { ready = true } }
                    }
            }
                .opacity(open ? 1 : 0)
                .scaleEffect(open || reduceMotion ? 1 : Motion.chromePanelScale, anchor: anchor)
                // As on Home: the rows fade in a little after the glass starts, and out at once.
                .animation(open ? Motion.gentle.delay(reduceMotion ? 0 : 0.06) : .easeOut(duration: 0.16), value: open)
                .frame(width: glass.width, height: glass.height, alignment: alignment)
                .clipShape(shape)
        }
        .contentShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
        .accessibilityAction(named: "Close") { close() }
        .accessibilityHidden(!open)
        .offset(x: x, y: y)
        .animation(reduceMotion ? Motion.gentle : Motion.bouncy, value: open)
        .animation(Motion.snappy, value: contentHeight)
        // The glass sits on the button only while it is open or folding back; once folded, the button shows again.
        .opacity(open ? 1 : 0)
        .animation(open ? nil : .easeIn(duration: 0.1).delay(reduceMotion ? 0.1 : 0.3), value: open)
        .allowsHitTesting(open)
    }

    @ViewBuilder
    private func scrolling(tall: Bool, height: CGFloat, @ViewBuilder _ rows: () -> some View) -> some View {
        if dragsInside {
            ScrollView { rows() }
                .scrollDisabled(!tall)
                .scrollIndicators(.hidden)
                .frame(height: max(1, height))
        } else {
            rows()
        }
    }

    /// A swipe closes it. Over the menus the swipe wins over the row it started on, so no choice is made by it.
    @ViewBuilder
    private func swiping(_ content: Content, tall: Bool) -> some View {
        if dragsInside {
            // While it scrolls, a swipe down only scrolls.
            content.simultaneousGesture(PanelDismissSwipe(close: close), including: tall ? .subviews : .all)
        } else {
            content.contentShape(Rectangle()).highPriorityGesture(PanelDismissSwipe(close: close))
        }
    }
}
