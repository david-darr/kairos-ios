import SwiftUI

/// Presents the Home card above the shell while keeping its top edge at the card.
struct ModelUsageOverlay: View {
    let isOpen: Bool
    let cardFrame: CGRect?
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                        let shape = RoundedRectangle(cornerRadius: Radius.chromePanel, style: .continuous)

                        BottomChromePanel(title: "Model usage", close: close, swipeToClose: true) {
                            ModelUsagePopup(close: close)
                        }
                        .padding(6)
                        .frame(width: max(1, bounds.width - 2 * inset), alignment: .leading)
                        .frame(maxHeight: max(1, bounds.height - source.minY - 12), alignment: .topLeading)
                        .kGlass(shape)
                        .contentShape(shape)
                        .accessibilityElement(children: .contain)
                        .accessibilityAddTraits(.isModal)
                        .accessibilityAction(.escape) { close() }
                        .transition(panelTransition(from: source, inset: inset))
                        .offset(x: inset, y: source.minY)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(reduceMotion ? Motion.gentle : Motion.bouncy, value: isOpen)
            }
        }
    }

    private func panelTransition(from source: CGRect, inset: CGFloat) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .modifier(
            active: UsageCardTransform(cardSize: source.size, horizontalOffset: source.minX - inset, progress: 0),
            identity: UsageCardTransform(cardSize: source.size, horizontalOffset: source.minX - inset, progress: 1)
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
        VStack(alignment: .leading, spacing: 14) {
            if let groups {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        groupLabel(group.name)
                        if let hour = group.hour { window("5-hour", percent: hour) }
                        if let week = group.week { window("Weekly", percent: week) }
                    }
                }
            } else {
                ForEach(store.glance.usage) { usage in
                    groupLabel(usage.provider)
                }
            }
        }
    }

    private func groupLabel(_ name: String) -> some View {
        SectionLabel(text: name)
            .accessibilityAddTraits(.isHeader)
    }

    private func window(_ name: String, percent: Double) -> some View {
        let value = (percent / 100).formatted(.percent.precision(.fractionLength(0...1)))
        return HStack(spacing: 8) {
            Text(name)
            Spacer(minLength: 0)
            ProgressView(value: percent, total: 100)
                .tint(Palette.gold)
                .frame(width: 52)
                .accessibilityHidden(true)
            Text(value).monospacedDigit()
        }
        .font(KFont.ui(13, relativeTo: .footnote))
        .foregroundStyle(Palette.inkDim)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}
