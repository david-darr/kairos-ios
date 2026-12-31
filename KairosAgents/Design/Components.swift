import SwiftUI

// MARK: - Ground

/// The app's background: the deep ground with one warm glow.
struct Ground: View {
    var glowAt: UnitPoint = UnitPoint(x: 0.88, y: -0.05)
    @Environment(\.kRegular) private var regular
    @Environment(\.windowSize) private var window

    /// Wide layout: where the window's one glow sits, whatever screen is in whichever column.
    static let windowGlow = UnitPoint(x: 0.88, y: -0.05)

    var body: some View {
        if regular {
            // Wide layout: several columns each draw a ground. The glow is placed in the window, not in the
            // column, so the columns join into one ground with one glow (the same maths as `HeaderFade`).
            GeometryReader { proxy in
                let frame = proxy.frame(in: .global)
                let glowAt = Self.windowGlow
                ZStack {
                    Palette.ground
                    RadialGradient(
                        colors: [Palette.glow, Palette.glow.opacity(0)],
                        center: UnitPoint(
                            x: (glowAt.x * window.width - frame.minX) / max(frame.width, 1),
                            y: (glowAt.y * window.height - frame.minY) / max(frame.height, 1)),
                        startRadius: 0,
                        endRadius: 520
                    )
                }
            }
            .ignoresSafeArea()
        } else {
            ZStack {
                Palette.ground
                RadialGradient(
                    colors: [Palette.glow, Palette.glow.opacity(0)],
                    center: glowAt,
                    startRadius: 0,
                    endRadius: 520
                )
            }
            .ignoresSafeArea()
        }
    }
}

// MARK: - Glass and surfaces

/// Corner radii by role. Every rounded box takes one of these.
nonisolated enum Radius {
    /// Small tiles and swatch cells.
    static let tile: CGFloat = 14
    /// Boxes nested inside a card, and calendar entries.
    static let inset: CGFloat = 12
    /// Text fields and boxes that sit on the page, not inside a card.
    static let field: CGFloat = 18
    /// Cards.
    static let card: CGFloat = 20
    /// Grouped cards that hold a decision: approvals, questions, pickers.
    static let group: CGFloat = 22
    /// Large panels.
    static let panel: CGFloat = 28
    static let chromePanel: CGFloat = 34
}

/// Words for the device the app runs on, so copy written for the phone reads right on an iPad.
nonisolated enum Device {
    /// Read from the hardware's model name, so any code can ask, on any thread.
    static let isPad: Bool = {
        var info = utsname()
        uname(&info)
        let machine = withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        return (ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine).hasPrefix("iPad")
    }()
    /// "phone" or "iPad", for "this phone" and "this iPad".
    static let noun = isPad ? "iPad" : "phone"
}

extension View {
    /// iPad: a header row keeps clear of the window controls that sit in a window's top leading corner
    /// (it moves over and narrows by their width, only while they are there). iPhone is untouched.
    @ViewBuilder
    func kClearOfWindowControls() -> some View {
        if Device.isPad {
            containerCornerOffset(.leading, sizeToFit: true)
        } else {
            self
        }
    }

    /// iPad: for a column too narrow to move over (the sidebar's icon rail), the view drops below the window
    /// controls instead, only while they are there. The same `containerCornerOffset` reading decides it: a probe over
    /// the view's (unmoved) top leading corner measures how far the controls push it across and down.
    @ViewBuilder
    func kClearBelowWindowControls() -> some View {
        if Device.isPad {
            modifier(ClearBelowWindowControls())
        } else {
            self
        }
    }
}

/// How far a view in a narrow column drops to clear the window controls, from how far `containerCornerOffset`
/// pushes a probe across and down. Pure, so it can be checked without a window.
nonisolated enum WindowControlsClearance {
    /// The drop when the controls are there but the system gives no downward reach: their pill and a small gap.
    static let fallback: CGFloat = 26
    /// Never more than this, whatever a probe reports.
    static let most: CGFloat = 48

    static func drop(across: CGFloat, down: CGFloat) -> CGFloat {
        guard across > 0.5 || down > 0.5 else { return 0 }
        return min(max(down, fallback), most)
    }
}

private struct ClearBelowWindowControls: ViewModifier {
    @State private var across: CGFloat = 0
    @State private var down: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.top, WindowControlsClearance.drop(across: across, down: down))
            // Measured over the padded box, whose top leading corner does not move, so the reading is steady.
            .background {
                ZStack {
                    CornerProbe(edge: .leading) { across = $0 }
                    CornerProbe(edge: .top) { down = $0 }
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
    }
}

/// An empty box the size of its parent, offset by `containerCornerOffset` on one edge. It reports how far that
/// moved it: zero while no window controls are in the corner.
private struct CornerProbe: View {
    let edge: Edge
    let report: (CGFloat) -> Void
    @State private var moved: CGFloat?
    @State private var still: CGFloat?

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self, of: { [edge] in CornerProbe.position($0, edge) }) { value in
                moved = value
                send(moved: value, still: still)
            }
            .containerCornerOffset(edge == .leading ? .leading : .top)
            .onGeometryChange(for: CGFloat.self, of: { [edge] in CornerProbe.position($0, edge) }) { value in
                still = value
                send(moved: moved, still: value)
            }
    }

    nonisolated private static func position(_ proxy: GeometryProxy, _ edge: Edge) -> CGFloat {
        let frame = proxy.frame(in: .global)
        return edge == .leading ? frame.minX : frame.minY
    }

    private func send(moved: CGFloat?, still: CGFloat?) {
        guard let moved, let still else { return }
        report(max(0, moved - still))
    }
}

extension View {

    /// Real Liquid Glass with the warm Kairos wash. For chrome: bars, round buttons, pills, composers.
    func kGlass<S: Shape>(_ shape: S, tint: Color = Palette.glassTint, interactive: Bool = false) -> some View {
        glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
    }

    /// A quiet translucent card for things inside the content.
    func kCard(radius: CGFloat = Radius.card, raised: Bool = false) -> some View {
        background(raised ? Palette.surfaceRaised : Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    /// One option in a set of cards: raised with a gold edge when it is the chosen one. The whole box is tappable.
    func kOptionCard(selected: Bool, radius: CGFloat = Radius.card) -> some View {
        background(selected ? Palette.surfaceRaised : Palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(selected ? Palette.gold : Palette.line, lineWidth: selected ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Every screen: the ground behind it and no system bar on top.
    func kScreen(glowAt: UnitPoint = UnitPoint(x: 0.88, y: -0.05)) -> some View {
        environment(\.groundGlow, glowAt)
            .background { Ground(glowAt: glowAt) }
            .toolbar(.hidden, for: .navigationBar)
    }

    /// Sheets are warm frosted glass, not the system grey.
    func kSheet(_ detents: Set<PresentationDetent> = [.large]) -> some View {
        presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationBackground {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Palette.ground.opacity(0.8)
                    RadialGradient(colors: [Palette.glow.opacity(0.55), Palette.glow.opacity(0)], center: .top, startRadius: 0, endRadius: 420)
                }
            }
    }

    /// Rows and cards arrive one after another.
    func arrives(_ index: Int) -> some View { modifier(Arrive(index: index)) }
}

private struct Arrive: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.arrivalsSettled) private var settled

    func body(content: Content) -> some View {
        content
            .opacity(shown || settled ? 1 : 0)
            .offset(y: shown || settled || reduceMotion ? 0 : 14)
            .onAppear {
                guard !settled else { shown = true; return }
                // Capped, so the last rows of a long list do not wait.
                withAnimation(Motion.sheet.delay(Double(min(index, 12)) * 0.045)) { shown = true }
            }
    }
}

/// Buttons sink a little when pressed.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
            // A pointer (iPad, Mac) lifts rows, round buttons and chips; touch screens never show it.
            .hoverEffect(.highlight)
    }
}

/// A round glass button with one icon.
struct GlassIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .kGlass(Circle(), interactive: true)
        .accessibilityLabel(label)
    }
}

/// A round 44-point button with one icon on a quiet fill: steppers, move up and down, previous and next.
struct RoundIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(enabled ? Palette.ink : Palette.inkFaint.opacity(0.5))
                .frame(width: 44, height: 44)
                .background(Palette.ink.opacity(enabled ? 0.08 : 0.03), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel(label)
    }
}

/// The filled gold button for the one main action on a screen.
struct GoldButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(KFont.ui(17, .semibold))
                .foregroundStyle(Palette.onGold)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(
                    LinearGradient(colors: [Palette.goldHi, Palette.goldDeep], startPoint: .top, endPoint: .bottom),
                    in: Capsule()
                )
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
        }
        .buttonStyle(PressStyle(scale: 0.97))
    }
}

struct QuietButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(KFont.ui(16, .medium))
                .foregroundStyle(Palette.inkDim)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - Small pieces

/// A dot that sends out a soft ring while something is running.
struct PulsingDot: View {
    var color: Color
    var size: CGFloat = 7
    @State private var out = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .background {
                Circle()
                    .stroke(color.opacity(0.55), lineWidth: 1.5)
                    .scaleEffect(out ? 2.6 : 1)
                    .opacity(out ? 0 : 0.9)
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) { out = true }
            }
            .accessibilityHidden(true)
    }
}

/// The quiet activity dot for a row that is working: it only breathes (its own opacity), never scales, never moves
/// its row, and sits in a fixed frame. It reads the clock instead of keeping an animated state, so a list that
/// reloads around it (a new preview, a new time) cannot restart or bend it.
struct CalmDot: View {
    var color: Color
    var size: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: reduceMotion)) { context in
            let phase = (sin(context.date.timeIntervalSinceReferenceDate * 2 * .pi / 2.4) + 1) / 2
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .opacity(reduceMotion ? 1 : 0.4 + 0.6 * phase)
        }
        .frame(width: size + 4, height: size + 4)
        .accessibilityHidden(true)
    }
}

struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(KFont.label)
            .tracking(1.4)
            .foregroundStyle(Palette.inkFaint)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small rounded tag: the model chip, the approval chip, a type chip.
struct Chip: View {
    let text: String
    var symbol: String? = nil
    var filled = true
    /// A model's provider logo (ModelLogo), in the symbol's place.
    var logo: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let logo {
                ModelLogoView(key: logo, size: 13)
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
            }
            Text(text).font(KFont.ui(13, .medium, relativeTo: .footnote))
        }
        .foregroundStyle(filled ? Palette.ink : Palette.inkDim)
        .padding(.horizontal, 12)
        .frame(minHeight: 30)
        .background(filled ? Palette.ink.opacity(0.12) : .clear, in: Capsule())
        .overlay(Capsule().strokeBorder(filled ? .clear : Palette.lineStrong, lineWidth: 1))
    }
}

/// A plain grouped row, like iOS Settings.
struct GroupRow: View {
    let title: String
    var symbol: String? = nil
    var value: String? = nil
    var last = false

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Palette.goldText)
                    .frame(width: 26)
            }
            Text(title).font(KFont.ui(16)).foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            if let value { Text(value).font(KFont.ui(15)).foregroundStyle(Palette.inkFaint).lineLimit(1) }
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.inkFaint)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if !last { Palette.line.frame(height: 1).padding(.leading, symbol == nil ? 16 : 54) }
        }
    }
}

/// The big title row at the top of each tab, with its round buttons on the right.
struct TabHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(KFont.ui(32, .semibold, relativeTo: .largeTitle))
                .foregroundStyle(Palette.ink)
            Spacer()
            trailing
        }
        .kClearOfWindowControls()
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .background { HeaderFade() }
    }
}

extension EnvironmentValues {
    /// Where the screen's ground glow sits, so a header can continue it.
    @Entry var groundGlow: UnitPoint = UnitPoint(x: 0.88, y: -0.05)
    /// true where rows have already arrived once (a section shown again): they appear in place
    /// instead of replaying their entrance.
    @Entry var arrivalsSettled = false
    /// The size of the app's window, read once in `RootView`, so a header can place the screen's glow without
    /// asking the device for its screen (iPad windows and Mac are not the screen's size).
    @Entry var windowSize: CGSize = CGSize(width: 393, height: 852)
}

/// What sits behind a floating header: a blur and a soft wash of the screen's own ground, so what scrolls
/// under the header is blurred and dimmed instead of cut off at a line.
///
/// Two layers, drawn once per header (nothing per row or per message):
/// 1. A thin system material, strongest at the top of the screen and fading to clear at the header's lower edge.
/// 2. The screen's ground and glow over it, following the same full-height fade from `washTop` to clear.
///
/// With Reduce Transparency or Increase Contrast on, the blur goes and the solid header stays exactly as before
/// (solid ground that eases to half over the last `fade` points, then a `tail` fade). A masked material is one
/// blur that fades out, not a blur whose radius changes; no private blur API is used.
struct HeaderFade: View {
    // The blurred header.
    static let materialOpacity: Double = 0.90
    /// How much ground wash covers the very top edge.
    static let washTop: CGFloat = 0.54

    // The solid header (Reduce Transparency or Increase Contrast).
    /// How far, in points, the ground eases off at the header's bottom edge.
    static let fade: CGFloat = 6
    /// How far, in points, the fade reaches below the header.
    static let tail: CGFloat = 14
    /// How much ground is left at the header's bottom edge.
    static let edge: CGFloat = 0.5

    @Environment(\.groundGlow) private var screenGlow
    @Environment(\.kRegular) private var regular
    @Environment(\.windowSize) private var window
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    /// Debug builds can force the solid header with `-kReduceTransparency YES`, to picture that path.
    private static var forcedSolid: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "kReduceTransparency")
        #else
        false
        #endif
    }

    private var solid: Bool { reduceTransparency || contrast == .increased || Self.forcedSolid }

    /// The glow this header continues: the screen's own, or the window's one glow in the wide layout.
    private var glowAt: UnitPoint { regular ? Ground.windowGlow : screenGlow }

    /// Blur mask coverage at `y` points from the screen top, before applying the material opacity.
    static func blurCover(at y: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0 else { return 0 }
        return 1 - min(max(y / height, 0), 1)
    }

    /// Ground wash coverage at `y` points from the screen top.
    static func wash(at y: CGFloat, height: CGFloat) -> CGFloat {
        washTop * blurCover(at: y, height: height)
    }

    private static var fullHeightMask: LinearGradient {
        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
    }

    /// Where the solid ground ends, in points from the top of a header `height` tall.
    static func solidEnd(height: CGFloat) -> CGFloat {
        max(0, height - fade)
    }

    /// How much ground covers the point `y` points down a header `height` tall in the solid header: 1 is solid,
    /// 0 is clear.
    static func cover(at y: CGFloat, height: CGFloat) -> CGFloat {
        let start = solidEnd(height: height)
        if y <= start { return 1 }
        if y <= height { return 1 - (1 - edge) * (y - start) / max(height - start, 1) }
        return max(0, edge * (1 - (y - height) / tail))
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let isSolid = solid
            // The background can still start below the screen top after ignoring the safe area.
            let topExtension = isSolid ? 0 : max(0, frame.minY)
            let total = frame.height + (isSolid ? Self.tail : topExtension)
            ZStack {
                if !isSolid {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .opacity(Self.materialOpacity)
                        .mask { Self.fullHeightMask }
                }
                ZStack {
                    Palette.ground
                    RadialGradient(
                        colors: [Palette.glow, Palette.glow.opacity(0)],
                        center: UnitPoint(
                            x: (glowAt.x * window.width - frame.minX) / max(frame.width, 1),
                        y: (glowAt.y * window.height - frame.minY + topExtension) / max(total, 1)),
                        startRadius: 0,
                        endRadius: 520
                    )
                }
                .mask {
                    if isSolid {
                        let solidStop = Self.solidEnd(height: frame.height) / total
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: solidStop),
                                .init(color: .black.opacity(Self.edge), location: frame.height / total),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    } else {
                        Self.fullHeightMask.opacity(Double(Self.washTop))
                    }
                }
            }
            .frame(width: frame.width, height: total)
            .offset(y: -topExtension)
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}

/// The glass switch along the top of a tab (Files, Notes, Calendar ...).
/// It is only as wide as its items, and scrolls sideways when they do not fit.
struct GlassSwitch<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    /// Each item's least height. The Bots screens pass 44, the full touch target.
    var minHeight: CGFloat = 38
    let title: (Item) -> String
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row.kGlass(Capsule())
            // Too many to show at once: the chosen one is brought into view.
            ScrollViewReader { scroll in
                ScrollView(.horizontal) { row }
                    .scrollIndicators(.hidden)
                    .onAppear { scroll.scrollTo(selection, anchor: .center) }
                    .onChange(of: selection) { scroll.scrollTo(selection) }
            }
            .kGlass(Capsule())
        }
    }

    private var row: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let on = item == selection
                Button {
                    Haptics.select()
                    withAnimation(reduceMotion ? nil : Motion.snappy) { selection = item }
                } label: {
                    Text(title(item))
                        .font(KFont.ui(15, on ? .semibold : .regular, relativeTo: .subheadline))
                        .foregroundStyle(on ? Palette.ink : Palette.inkDim)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 16)
                        .frame(minHeight: minHeight)
                        .background {
                            if on { Capsule().fill(Palette.ink.opacity(0.15)).matchedGeometryEffect(id: "on", in: ns) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
    }
}

/// Code and tables, which scroll both ways. What is smaller than its page starts at the top left: a scroll view of two
/// directions puts it in the middle, whatever its anchor says.
struct TwoWayScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { page in
            ScrollView([.vertical, .horizontal]) {
                content().frame(minWidth: page.size.width, minHeight: page.size.height, alignment: .topLeading)
            }
            .defaultScrollAnchor(.topLeading)
        }
    }
}

/// A sheet that is exactly as tall as what it holds (up to the full screen, where it scrolls).
struct FittedSheet<Content: View>: View {
    var estimate: CGFloat = 520
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .kSheet([.height(height > 0 ? height : estimate)])
    }
}
