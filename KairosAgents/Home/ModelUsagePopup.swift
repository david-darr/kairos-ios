import SwiftUI

/// Presents the Home card above the shell while keeping its top edge at the card.
struct ModelUsageOverlay: View {
    let isOpen: Bool
    let cardFrame: CGRect?
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .footnote) private var minimumPanelWidth: CGFloat = 220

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
                        let availableWidth = max(1, bounds.width - 2 * inset)
                        let width = min(availableWidth, max(minimumPanelWidth, source.width))
                        let leading = min(max(inset, source.minX), inset + availableWidth - width)
                        let shape = RoundedRectangle(cornerRadius: Radius.chromePanel, style: .continuous)

                        BottomChromePanel(title: "Model usage", close: close, swipeToClose: true) {
                            ModelUsagePopup(close: close)
                        }
                        .padding(6)
                        .frame(width: width, alignment: .leading)
                        .frame(maxHeight: max(1, bounds.height - source.minY - 12), alignment: .topLeading)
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

/// The panel's layout stays expanded. Its rendered bounds interpolate from the card's bounds.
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
        // The top-left origin stays fixed vertically, so growth and collapse happen below it.
        let width = cardSize.width + (size.width - cardSize.width) * progress
        let height = cardSize.height + (size.height - cardSize.height) * progress
        return ProjectionTransform(CGAffineTransform(
            a: max(1, width) / max(1, size.width), b: 0,
            c: 0, d: max(1, height) / max(1, size.height),
            tx: horizontalOffset * (1 - progress), ty: 0
        ))
    }
}

private struct ModelUsagePopup: View {
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var groups: [ModelUsageGroup]?
    @State private var draggingRows = false
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        ViewThatFits(in: .vertical) {
            rows
                .contentShape(Rectangle())
                .simultaneousGesture(PanelDismissSwipe(close: close))
            ScrollView { rows }
                .scrollBounceBehavior(.basedOnSize)
                .onScrollPhaseChange { _, phase in draggingRows = phase == .interacting }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    let offset = geometry.contentOffset.y + geometry.contentInsets.top
                    let end = geometry.contentSize.height + geometry.contentInsets.top
                        + geometry.contentInsets.bottom - geometry.containerSize.height
                    return offset < -48 || offset > max(0, end) + 48
                } action: { _, pulledPastEdge in
                    if pulledPastEdge && draggingRows { close() }
                }
        }
        .task {
            guard let loaded = try? await store.loadModelUsage() else { return }
            withAnimation(reduceMotion ? nil : Motion.bouncy) { groups = loaded }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let groups {
                if groups.isEmpty {
                    Text("No quota readings available.")
                        .font(KFont.ui(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.inkDim)
                }
                ForEach(groups) { group in
                    ModelUsageRow(name: group.name, hour: group.hour, week: group.week,
                                  hourReset: group.hourReset, weekReset: group.weekReset)
                }
            } else {
                ForEach(store.glance.usage) { usage in
                    ModelUsageRow(name: usage.provider, hour: nil, week: nil,
                                  hourReset: nil, weekReset: nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ModelUsageRow: View {
    let name: String
    let hour: Double?
    let week: Double?
    let hourReset: Date?
    let weekReset: Date?

    var body: some View {
        let hourLabel = hour.map(percentLabel)
        let weekLabel = week.map(percentLabel)
        let summary = [hourLabel.map { "5h \($0)" }, weekLabel.map { "Week \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
        let hourResetLabel = hourReset.map(resetLabel)
        let weekResetLabel = weekReset.map(resetLabel)
        let resetSummary = [hourResetLabel.map { "5h resets \($0)" }, weekResetLabel.map { "Week resets \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
        let spokenLabel = [name, hourLabel.map { "5-hour usage \($0)" }, hourResetLabel.map { "5-hour window resets \($0)" },
                           weekLabel.map { "Weekly usage \($0)" }, weekResetLabel.map { "Weekly window resets \($0)" }]
            .compactMap { $0 }.joined(separator: ", ")

        HStack(spacing: 10) {
            ModelUsageMeter(hour: hour, week: week)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(KFont.ui(15, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink)
                if !summary.isEmpty {
                    Text(summary)
                        .font(KFont.ui(13, relativeTo: .footnote).monospacedDigit())
                        .foregroundStyle(Palette.inkDim)
                }
                if !resetSummary.isEmpty {
                    Text(resetSummary)
                        .font(KFont.ui(12, relativeTo: .caption).monospacedDigit())
                        .foregroundStyle(Palette.inkDim)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    private func percentLabel(_ percent: Double) -> String {
        (percent / 100).formatted(.percent.precision(.fractionLength(0...1)))
    }

    private func resetLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

private struct ModelUsageMeter: View {
    let hour: Double?
    let week: Double?

    // Desktop's 44px popover meter uses 19.5px and 13.5px centerline radii.
    private let strokeWidth: CGFloat = 4
    private let track = Palette.dyn(0xF2E8D8, 0xB8893B, 0.11, 0.28)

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
            Circle().stroke(track, lineWidth: strokeWidth)
            if let percent, percent > 0 {
                Circle()
                    .trim(from: 0, to: CGFloat(percent / 100))
                    .stroke(color, style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: diameter, height: diameter)
    }
}
