import SwiftUI

/// Debug views for the shared design pieces, so the build can take a picture of them.
/// Launch with `-kDebugView design.<name>` (see docs/DEV-GUIDE.md).
enum DesignDebug {
    static func view(_ name: String) -> AnyView? {
        switch name {
        case "blur": return AnyView(BlurSample())
        default: return nil
        }
    }
}

/// A real tab header (`TabHeader`, which draws `HeaderFade`) over a long list. Opened at the top it must look
/// like plain ground; opened scrolled (`-kScrollY 300`) the rows run to the top edge, blurred and dimmed.
private struct BlurSample: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(0..<24, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Row \(index + 1): the weekly ride")
                            .font(KFont.ui(17, .semibold))
                            .foregroundStyle(Palette.ink)
                        Text("Ten city bikes for the staff, picked up on Friday")
                            .font(KFont.ui(14))
                            .foregroundStyle(Palette.inkDim)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .kCard()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            TabHeader(title: "Library") {
                GlassIconButton(symbol: "magnifyingglass", label: "Search") {}
                GlassIconButton(symbol: "plus", label: "New") {}
            }
        }
        .kScreen()
    }
}

#if DEBUG
/// Debug only: `-kScrollY 300` scrolls the screen's main scroll view that far once it has appeared, so a
/// picture can show what a header does over content that has passed under it. It looks at the topmost
/// presented screen, so a sheet scrolls instead of the page behind it.
enum DebugScroll {
    static func run() async {
        guard let text = UserDefaults.standard.string(forKey: "kScrollY"), let offset = Double(text) else { return }
        // A few tries, because a screen may still be laying out; setting the same offset again is harmless.
        for wait in [1.5, 1.0, 1.0] {
            try? await Task.sleep(for: .seconds(wait))
            apply(CGFloat(offset))
        }
    }

    private static func apply(_ offset: CGFloat) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        var best: UIScrollView?
        func visit(_ view: UIView) {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height + 1 {
                let area = scroll.bounds.width * scroll.bounds.height
                if area > (best.map { $0.bounds.width * $0.bounds.height } ?? 0) { best = scroll }
            }
            view.subviews.forEach(visit)
        }
        visit(top.view)
        guard let scroll = best else { return }
        let most = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        scroll.setContentOffset(CGPoint(x: 0, y: min(offset, most) - scroll.adjustedContentInset.top), animated: false)
    }
}
#endif
