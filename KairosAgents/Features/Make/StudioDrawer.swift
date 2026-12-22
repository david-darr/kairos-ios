import SwiftUI

/// Studio's drawer (Last screens boards): a left title, an optional line under it, and what belongs to it, as tall
/// as its contents. `footer` stays at the bottom, within reach of the thumb.
struct StudioDrawer<Content: View, Footer: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @State private var bodyHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(KFont.ui(20, .semibold, relativeTo: .title3)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    if let detail {
                        Text(detail).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.inkDim)
                    }
                }
                .padding(.horizontal, 4)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 30)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
        .kSheet(bodyHeight > 0 ? [.height(bodyHeight + footerHeight)] : [.medium, .large])
    }
}

extension StudioDrawer where Footer == EmptyView {
    init(title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, detail: detail, content: content, footer: { EmptyView() })
    }
}

/// The small spaced heading over a group in a drawer.
struct StudioHeading: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(KFont.ui(11.5, .semibold, relativeTo: .caption2))
            .tracking(1.6)
            .foregroundStyle(Palette.inkFaint)
            .padding(.horizontal, 4)
            .padding(.bottom, -8)
            .accessibilityAddTraits(.isHeader)
    }
}
