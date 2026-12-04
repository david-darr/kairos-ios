import SwiftUI

/// The data shown inside the expanded tab bar.
struct ModelUsagePopup: View {
    @State private var groups: [ModelUsageGroup]?
    private var store: ChatStore { ChatStore.shared }

    var body: some View {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }
                .scrollBounceBehavior(.basedOnSize)
        }
        .task {
            guard let loaded = try? await store.loadModelUsage() else { return }
            withAnimation(Motion.bouncy) { groups = loaded }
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
