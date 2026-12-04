import SwiftUI

struct ModelUsageOverlay: View {
    let isOpen: Bool
    let cardFrame: CGRect?
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.frame(in: .global)
            let panel = CGSize(width: max(1, min(480, bounds.width - 32)),
                               height: max(1, min(620, bounds.height - 40)))
            ZStack {
                ZStack {
                    if isOpen {
                        ChromeBackdrop(blurred: true)
                            .onTapGesture(perform: close)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .animation(Motion.gentle, value: isOpen)

                ZStack {
                    if isOpen {
                        ModelUsagePopup(close: close)
                            .frame(width: panel.width, height: panel.height)
                            .transition(transition(in: bounds, panel: panel))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(reduceMotion ? Motion.gentle : Motion.bouncy, value: isOpen)
            }
        }
    }

    private func transition(in bounds: CGRect, panel: CGSize) -> AnyTransition {
        if reduceMotion { return .opacity }
        let source = cardFrame?.intersection(bounds)
        guard let source, !source.isNull, !source.isEmpty else {
            return .opacity.combined(with: .scale(scale: Motion.chromePanelScale, anchor: .topLeading))
        }
        let collapsed = CardTransform(sourceScale: CGSize(width: min(1, source.width / panel.width),
                                                          height: min(1, source.height / panel.height)),
                                      sourceOffset: CGSize(width: source.midX - bounds.midX,
                                                           height: source.midY - bounds.midY), progress: 0)
        var expanded = collapsed
        expanded.progress = 1
        return .modifier(active: collapsed, identity: expanded).combined(with: .opacity)
    }
}

private struct CardTransform: ViewModifier, Animatable {
    let sourceScale: CGSize
    let sourceOffset: CGSize
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let collapsed = 1 - progress
        let scale = 1 - collapsed * (1 - Motion.chromePanelScale)
        content
            .scaleEffect(x: (sourceScale.width * collapsed + progress) * scale,
                         y: (sourceScale.height * collapsed + progress) * scale)
            .offset(x: sourceOffset.width * collapsed, y: sourceOffset.height * collapsed)
    }
}

private struct ModelUsagePopup: View {
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var groups: [ModelUsageGroup]?
    @State private var failure: String?

    private var store: ChatStore { ChatStore.shared }
    private let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let failure {
                        Text(failure)
                            .font(KFont.ui(14, relativeTo: .footnote))
                            .foregroundStyle(Palette.inkDim)
                    } else if let groups, groups.isEmpty {
                        Text("Your desktop hasn’t reported any model usage yet.")
                            .font(KFont.ui(14, relativeTo: .footnote))
                            .foregroundStyle(Palette.inkDim)
                    } else if let groups {
                        ForEach(groups) { ModelUsageGroupCard(group: $0) }
                    } else {
                        ProgressView("Reading model usage…")
                            .tint(Palette.gold)
                            .foregroundStyle(Palette.inkDim)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .defaultScrollAnchor(.top)
            .scrollBounceBehavior(.always)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top < -52
            } action: { _, pulledDown in
                if pulledDown { close() }
            }
        }
        .background(Palette.ground.opacity(0.82), in: shape)
        .kGlass(shape, tint: Palette.glassTintStrong)
        .contentShape(shape)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
        .task {
            headingFocused = true
            do {
                groups = try await store.loadModelUsage()
            } catch {
                if !Task.isCancelled && !(error is CancellationError) { failure = APIError.plain(error) }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Palette.ink.opacity(0.25))
                .frame(width: 32, height: 4)
                .padding(.top, 9)
                .accessibilityHidden(true)
            HStack(spacing: 12) {
                Text("Model usage")
                    .font(KFont.ui(20, .semibold, relativeTo: .title3))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($headingFocused)
                if store.isSample {
                    Text("Sample data")
                        .font(KFont.ui(12, relativeTo: .caption))
                        .foregroundStyle(Palette.inkFaint)
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Palette.inkDim)
                        .frame(width: 32, height: 32)
                        .background(Palette.ink.opacity(0.1), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: reduceMotion ? 1 : 0.95))
                .accessibilityLabel("Close model usage")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 3)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
            if value.translation.height > 48 && value.translation.height > abs(value.translation.width) { close() }
        })
    }
}

private struct ModelUsageGroupCard: View {
    let group: ModelUsageGroup
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(group.title)
                    .font(KFont.ui(17, .semibold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                let detail = [group.signIn?.plan, group.signIn?.name, group.kindLabel].compactMap { $0 }.joined(separator: " · ")
                if !detail.isEmpty { caption(detail) }
            }

            if let reading = group.reading {
                ForEach(reading.windows.indices, id: \.self) { index in
                    windowRow(reading.windows[index])
                }
            }

            if let status = statusLabel {
                Label(status, systemImage: "info.circle")
                    .font(KFont.ui(13, .medium, relativeTo: .footnote))
                    .foregroundStyle(Palette.goldText)
            }
            if let note = group.reading?.note, !note.isEmpty { caption(note) }

            if !group.models.isEmpty {
                Divider().overlay(Palette.line)
                Text(group.models.count == 1 ? "Model" : "Models")
                    .font(KFont.ui(12, .semibold, relativeTo: .caption))
                    .foregroundStyle(Palette.inkDim)
                ForEach(group.models, id: \.id) { model in
                    VStack(alignment: .leading, spacing: 2) {
                        let name = model.name ?? model.model ?? model.id
                        Text(name)
                            .font(KFont.ui(14, .medium, relativeTo: .subheadline))
                            .foregroundStyle(Palette.ink)
                        if let identifier = model.model, !identifier.isEmpty, identifier != name { caption(identifier) }
                        if let tokens = model.recorded {
                            let periods = [tokens.todayTokens.map { "\($0.formatted()) today" },
                                           tokens.weekTokens.map { "\($0.formatted()) this week" },
                                           tokens.totalTokens.map { "\($0.formatted()) all time" }].compactMap { $0 }
                            if !periods.isEmpty { caption("Tokens used: \(periods.joined(separator: " · "))") }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .kCard(radius: Radius.card, raised: true)
    }

    private var statusLabel: String? {
        switch group.status {
        case "needs_sign_in": "Needs sign-in"
        case "rate_limited": "Usage check rate limited"
        case "unavailable": "Usage unavailable"
        case "no_quota": "No quota reported"
        default: group.reading?.stale == true || group.status == "stale" ? "Stale reading" : nil
        }
    }

    private func windowRow(_ window: ModelUsageReading.Window) -> some View {
        let percent = window.percent.flatMap { $0.isFinite ? min(100, max(0, $0)) : nil }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                if window.name == "5-hour", let percent { UsageRing(percent: Int(percent.rounded())) }
                Text(window.name)
                Spacer(minLength: 6)
                if let percent {
                    Text((percent / 100).formatted(.percent.precision(.fractionLength(0...1))) + " used")
                        .monospacedDigit()
                }
            }
            .font(KFont.ui(14, .medium, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink)

            if window.name != "5-hour", let percent {
                ProgressView(value: percent, total: 100)
                    .tint(percent > 80 ? Palette.danger : Palette.gold)
                    .accessibilityHidden(true)
            }
            if let reset = window.resetsAt {
                let format = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: timeZone)
                caption("Resets \(reset.formatted(format))")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(KFont.ui(12.5, relativeTo: .caption))
            .foregroundStyle(Palette.inkDim)
    }
}
