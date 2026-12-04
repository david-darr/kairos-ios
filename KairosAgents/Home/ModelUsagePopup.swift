import SwiftUI

/// The Home usage card opened up: the Jump to panel's glass, corner and spring, grown down from the card's own
/// top-left corner and sized to its rows. It shows only what the desktop Home "Model usage" card shows.
struct ModelUsageOverlay: View {
    let isOpen: Bool
    let cardFrame: CGRect?
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Wide enough for "Weekly 64% · resets Thu, Dec 10" on one line beside the meter.
    @ScaledMetric(relativeTo: .footnote) private var contentWidth: CGFloat = 318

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
                    if isOpen, let cardFrame {
                        let source = cardFrame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                        let inset: CGFloat = 16
                        let available = max(1, bounds.width - 2 * inset)
                        // Never narrower than the card; as wide as the rows need, inside the screen.
                        let width = min(available, max(source.width, contentWidth))
                        let leading = min(max(inset, source.minX), inset + available - width)
                        let shape = RoundedRectangle(cornerRadius: Radius.chromePanel, style: .continuous)

                        BottomChromePanel(title: "Model usage", close: close, swipeToClose: true) {
                            ModelUsageRows(close: close)
                        }
                        .padding(6)
                        .frame(width: width, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .kGlass(shape)
                        .contentShape(shape)
                        .accessibilityElement(children: .contain)
                        .accessibilityAddTraits(.isModal)
                        .accessibilityAction(.escape) { close() }
                        .transition(panelTransition(from: source, leading: leading))
                        .offset(x: leading, y: source.minY)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // The same spring as Jump to opening from the bar.
                .animation(reduceMotion ? Motion.gentle : Motion.bouncy, value: isOpen)
            }
        }
    }

    private func panelTransition(from source: CGRect, leading: CGFloat) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .modifier(
            active: UsageCardTransform(cardSize: source.size, horizontalOffset: source.minX - leading, progress: 0),
            identity: UsageCardTransform(cardSize: source.size, horizontalOffset: source.minX - leading, progress: 1)
        )
        .combined(with: .opacity)
    }
}

/// The panel lays out at full size; what is drawn runs from the card's bounds to the panel's, pinned at the top-left,
/// so it grows down and out of the card and folds back into it on close.
private nonisolated struct UsageCardTransform: GeometryEffect {
    let cardSize: CGSize
    let horizontalOffset: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let progress = max(0, self.progress)
        let width = cardSize.width + (size.width - cardSize.width) * progress
        let height = cardSize.height + (size.height - cardSize.height) * progress
        return ProjectionTransform(CGAffineTransform(
            a: max(1, width) / max(1, size.width), b: 0,
            c: 0, d: max(1, height) / max(1, size.height),
            tx: horizontalOffset * (1 - progress), ty: 0
        ))
    }
}

/// One row per model group, as the desktop card: the two-ring meter, the name, then "5-hour n% · resets …" and
/// "Weekly n% · resets …". The desktop card lists at most five.
private struct ModelUsageRows: View {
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
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .simultaneousGesture(PanelDismissSwipe(close: close))
        .task {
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
