import SwiftUI

/// The Home usage pill opened up, as Jump to opens from the bar: one glass shape. The pill's own glass grows into
/// the panel, down and right from the pill's top-left corner, its corner going from the pill's 20 to
/// `Radius.chromePanel`. The rows are laid out at full size and revealed as the glass grows, never stretched; they
/// fade in with the bar panel's opacity and 0.9 scale. No title and no X: a tap on the dim, a swipe or Escape
/// closes it, and VoiceOver has a Close action.
struct ModelUsageOverlay: View {
    let isOpen: Bool
    let cardFrame: CGRect?
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Wide enough for "Weekly 64% · resets Thu, Dec 10" on one line beside the meter.
    @ScaledMetric(relativeTo: .footnote) private var contentWidth: CGFloat = 318
    /// The rows' own height at full size, so the glass knows what to grow to.
    @State private var contentHeight: CGFloat = 0
    /// The last place the pill was, so the glass can fold back into it after the pill has gone.
    @State private var lastFrame: CGRect?

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.frame(in: .global)
            ZStack {
                ZStack {
                    if isOpen {
                        Rectangle()
                            .fill(Color.black.opacity(0.45))
                            .ignoresSafeArea()
                            .onTapGesture(perform: close)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(Motion.gentle, value: isOpen)

                ZStack(alignment: .topLeading) {
                    if let frame = cardFrame ?? lastFrame {
                        panel(source: frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY), bounds: bounds.size)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .onChange(of: cardFrame) { _, frame in if let frame { lastFrame = frame } }
        .onAppear { if let cardFrame { lastFrame = cardFrame } }
    }

    private func panel(source: CGRect, bounds: CGSize) -> some View {
        let inset: CGFloat = 16
        let available = max(1, bounds.width - 2 * inset)
        // Never narrower than the pill; as wide as the rows need, inside the screen.
        let width = min(available, max(source.width, contentWidth))
        let leading = min(max(inset, source.minX), inset + available - width)
        let open = isOpen
        let glassWidth = open ? width : source.width
        let glassHeight = open ? max(source.height, contentHeight) : source.height
        let corner = open ? Radius.chromePanel : min(source.height / 2, 20)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let spring = reduceMotion ? Motion.gentle : Motion.bouncy

        return ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: glassWidth, height: glassHeight)
                .kGlass(shape, tint: Palette.glassTintStrong)

            ModelUsageRows(isOpen: open, close: close)
                .frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                .opacity(open ? 1 : 0)
                .scaleEffect(open || reduceMotion ? 1 : Motion.chromePanelScale, anchor: .topLeading)
                // Each animated on its own: the rows fade in a little after the glass starts, and out at once.
                .animation(open ? Motion.gentle.delay(reduceMotion ? 0 : 0.06) : .easeOut(duration: 0.16), value: open)
                .frame(width: glassWidth, height: glassHeight, alignment: .topLeading)
                .clipShape(shape)
        }
        .contentShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Model usage")
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
        .accessibilityAction(named: "Close") { close() }
        .accessibilityHidden(!open)
        .offset(x: open ? leading : source.minX, y: source.minY)
        .animation(spring, value: open)
        .animation(Motion.snappy, value: contentHeight)
        // The glass sits on the pill only while it is open or folding back; once folded, the pill shows again.
        .opacity(open ? 1 : 0)
        .animation(open ? nil : .easeIn(duration: 0.1).delay(reduceMotion ? 0.1 : 0.3), value: open)
        .allowsHitTesting(open)
    }
}

/// One row per model group, as the desktop card: the two-ring meter, the name, then "5-hour n% · resets …" and
/// "Weekly n% · resets …". The desktop card lists at most five.
private struct ModelUsageRows: View {
    let isOpen: Bool
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var groups: [ModelUsageGroup]?
    @State private var failed = false
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let groups {
                if groups.isEmpty {
                    note("No models connected yet.")
                }
                ForEach(Array(groups.prefix(5).enumerated()), id: \.element.id) { index, group in
                    if index > 0 {
                        Rectangle().fill(Palette.line).frame(height: 1)
                    }
                    ModelUsageRow(group: group)
                }
            } else if failed {
                note("Could not load model usage.")
            } else {
                note("Reading usage…")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .simultaneousGesture(PanelDismissSwipe(close: close))
        .task(id: isOpen) {
            // Read each time the panel opens; nothing is read while it is folded away.
            guard isOpen else { return }
            do {
                let loaded = try await store.loadModelUsage()
                withAnimation(reduceMotion ? nil : Motion.snappy) { groups = loaded }
            } catch is CancellationError {
            } catch {
                withAnimation(reduceMotion ? nil : Motion.snappy) { failed = true }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(KFont.ui(13, relativeTo: .footnote))
            .foregroundStyle(Palette.inkDim)
            .padding(.vertical, 10)
    }
}

private struct ModelUsageRow: View {
    let group: ModelUsageGroup

    var body: some View {
        let lines = [
            group.hour.map { Line(kind: .hour, text: text("5-hour", $0, group.hourReset)) },
            group.week.map { Line(kind: .week, text: text("Weekly", $0, group.weekReset)) },
        ].compactMap { $0 }

        HStack(spacing: 12) {
            ModelUsageMeter(hour: group.hour, week: group.week)
            VStack(alignment: .leading, spacing: 3) {
                Text(group.name)
                    .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                ForEach(lines, id: \.kind) { line in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(line.kind == .hour ? Palette.working : Palette.gold)
                            .frame(width: 7, height: 7)
                        Text(line.text)
                            .font(KFont.ui(13, relativeTo: .footnote).monospacedDigit())
                            .foregroundStyle(Palette.inkDim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([group.name] + lines.map(\.text)).joined(separator: ", "))
    }

    private struct Line {
        enum Kind { case hour, week }
        let kind: Kind
        let text: String
    }

    private func text(_ label: String, _ percent: Double, _ reset: Date?) -> String {
        let used = "\(label) \(percentText(percent))%"
        guard let reset else { return used }
        return "\(used) · resets \(resetText(reset))"
    }

    /// As the desktop: whole percents, with one decimal under 1%.
    private func percentText(_ percent: Double) -> String {
        if percent > 0 && percent < 1 { return percent.formatted(.number.precision(.fractionLength(1))) }
        return String(Int(percent.rounded()))
    }

    /// Today: the time. Within a day: the weekday and time. Later: the weekday and date.
    private func resetText(_ date: Date) -> String {
        if date <= .now { return "now" }
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if date.timeIntervalSinceNow < 24 * 3600 {
            return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

/// The desktop's two-ring meter, small: outer ring weekly (gold), inner ring 5-hour (blue).
private struct ModelUsageMeter: View {
    let hour: Double?
    let week: Double?

    // Desktop's 44px popover meter: 4px strokes on 19.5px and 13.5px centerline radii.
    private let strokeWidth: CGFloat = 4

    var body: some View {
        ZStack {
            ring(week, diameter: 39, color: Palette.gold)
            ring(hour, diameter: 27, color: Palette.working)
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)
    }

    private func ring(_ percent: Double?, diameter: CGFloat, color: Color) -> some View {
        ZStack {
            Circle().stroke(Palette.line, lineWidth: strokeWidth)
            if let percent, percent > 0 {
                Circle()
                    .trim(from: 0, to: CGFloat(min(100, percent) / 100))
                    .stroke(color, style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: diameter, height: diameter)
    }
}
