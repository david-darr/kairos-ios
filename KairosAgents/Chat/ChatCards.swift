import SwiftUI

// The pieces a model chat is drawn from: lines, live work cards and the file stack.

/// Which file the viewer opens on.
struct ViewerStart: Identifiable {
    let id: Int
}

struct UserLine: View {
    let text: String

    var body: some View {
        let head = LongText.head(text, over: LongText.sent, to: LongText.sentHead)
        VStack(alignment: .leading, spacing: 2) {
            Text(head.map { $0 + " …" } ?? text)
                .font(KFont.ui(16.5))
                .foregroundStyle(Palette.ink)
            if head != nil { ShowAll(text: text, sent: true) }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .background(Palette.said, in: RoundedRectangle(cornerRadius: Radius.inset, style: .continuous))
        .frame(maxWidth: 310, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// A message waiting for the desktop: a dashed edge, and what it waits for. Hold it to change it or take it out.
struct WaitingLine: View {
    let text: String
    let away: Bool
    let asks: Bool
    let edit: () -> Void
    let remove: () -> Void
    let send: () -> Void

    private var why: String { asks && !away ? "Sends after you answer" : "Sends when it's back" }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(LongText.short(text))
                .font(KFont.ui(16.5))
                .foregroundStyle(Palette.inkDim)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .contentShape(RoundedRectangle(cornerRadius: Radius.inset, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.inset, style: .continuous)
                    .strokeBorder(Palette.inkFaint, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                .contextMenu {
                    if !away, !asks { Button("Send now", systemImage: "arrow.up", action: send) }
                    Button("Edit", systemImage: "pencil", action: edit)
                    Button("Remove", systemImage: "xmark", role: .destructive, action: remove)
                }
                .frame(maxWidth: 310, alignment: .trailing)
            Label(why, systemImage: "clock")
                .labelStyle(TightLabel())
                .font(KFont.ui(13, relativeTo: .footnote))
                .foregroundStyle(Palette.inkFaint)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(LongText.short(text)). \(why)")
        .accessibilityAction(named: "Edit", edit)
        .accessibilityAction(named: "Remove", remove)
    }

    private struct TightLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 5) {
                configuration.icon.font(.system(size: 11, weight: .medium))
                configuration.title
            }
        }
    }
}

/// Under a chat's header while the desktop does not answer.
struct AwayPill: View {
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Palette.inkFaint).frame(width: 7, height: 7)
            Text("Your desktop is offline")
                .font(KFont.ui(13.5, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 32)
        .kGlass(Capsule())
        .accessibilityElement(children: .combine)
        .transition(.opacity)
    }
}

// MARK: - Live work cards

struct BrowserCard: View {
    var site = "cyclerepair.example"
    /// Take over and Full screen open the desktop's own pages.
    var onTakeOver: () -> Void = {}
    var onFullScreen: () -> Void = {}
    @State private var pointer = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(hex: 0xEFE6D6), Color(hex: 0xD9CDB8)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 9) {
                    Capsule().fill(Palette.night.opacity(0.15)).frame(height: 12)
                    Capsule().fill(Palette.night.opacity(0.22)).frame(width: 190, height: 10)
                    Capsule().fill(Palette.night.opacity(0.12)).frame(width: 130, height: 10)
                    Capsule().fill(Palette.night.opacity(0.12)).frame(width: 160, height: 10)
                }
                .padding(12)
                Circle()
                    .fill(Palette.gold)
                    .frame(width: 14, height: 14)
                    .background(Circle().fill(Palette.gold.opacity(0.3)).frame(width: 30, height: 30))
                    .offset(x: pointer ? 210 : 150, y: pointer ? 52 : 84)
            }
            .frame(height: 122)
            .clipped()

            HStack(spacing: 8) {
                PulsingDot(color: Palette.working, size: 6)
                Text("Browsing · \(site)")
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(Palette.inkDim)
                    .lineLimit(1)
                Spacer(minLength: 4)
                smallButton("Take over", action: onTakeOver)
                smallButton("Full screen", action: onFullScreen)
            }
            .padding(.horizontal, 12)
            .frame(height: 50)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .kCard(radius: 20)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { pointer = true }
        }
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(KFont.ui(12.5, .medium, relativeTo: .caption))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Palette.ink.opacity(0.1), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

struct BackgroundTaskCard: View {
    let title: String
    let progress: Double
    @State private var shown = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Background task", systemImage: "clock")
                    .font(KFont.ui(12.5, relativeTo: .caption))
                    .foregroundStyle(Palette.inkDim)
                Spacer()
                Text("keeps going if you leave").font(KFont.ui(12.5, relativeTo: .caption)).foregroundStyle(Palette.inkFaint)
            }
            Text(title).font(KFont.ui(15.5, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.ink.opacity(0.1))
                    Capsule().fill(Palette.gold).frame(width: geometry.size.width * shown)
                }
            }
            .frame(height: 6)
        }
        .padding(13)
        .kCard(radius: 20)
        .onAppear { withAnimation(.easeOut(duration: 1.1).delay(0.25)) { shown = progress } }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int(progress * 100)) percent")
    }
}

struct SourceCard: View {
    let site: String
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(site).font(KFont.ui(11.5, relativeTo: .caption2)).foregroundStyle(Palette.inkFaint)
                Text(title).font(KFont.ui(14, relativeTo: .footnote)).foregroundStyle(Palette.ink)
            }
            Spacer()
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0xEFE6D6), Color(hex: 0xD9CDB8)], startPoint: .top, endPoint: .bottom))
                .frame(width: 46, height: 34)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        .kCard(radius: 16)
    }
}

/// A drawn stand-in for a file's preview, until real files arrive from the desktop.
struct DocumentArt: View {
    let look: ChatDocument.Look

    var body: some View {
        ZStack {
            switch look {
            case .design:
                LinearGradient(colors: [Color(hex: 0x2E3A44), Color(hex: 0x1D252C)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 10) {
                    Capsule().fill(Palette.goldHi).frame(width: 96, height: 10)
                    Capsule().fill(Palette.cream.opacity(0.3)).frame(width: 150, height: 9)
                    Capsule().fill(Palette.cream.opacity(0.2)).frame(width: 116, height: 9)
                    Capsule().fill(Palette.goldHi.opacity(0.85)).frame(width: 64, height: 22).padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(20)
            case .sheet:
                Color.white
                VStack(spacing: 7) {
                    Rectangle().fill(Color(hex: 0xD8E6D4)).frame(height: 16)
                    ForEach(0..<5, id: \.self) { _ in
                        Rectangle().fill(Palette.night.opacity(0.1)).frame(height: 12)
                    }
                }
                .padding(18)
            case .page:
                Palette.paper
                VStack(alignment: .leading, spacing: 9) {
                    Capsule().fill(Palette.night.opacity(0.4)).frame(width: 120, height: 10)
                    ForEach([0.95, 0.88, 0.92, 0.6, 0.85], id: \.self) { width in
                        Capsule().fill(Palette.night.opacity(0.14)).frame(height: 8).scaleEffect(x: width, anchor: .leading)
                    }
                }
                .padding(20)
            }
        }
    }
}

/// Files arrive as a fanned stack. Swipe the top card and it goes to the back; tap to open the viewer.
struct DocumentStack: View {
    let documents: [ChatDocument]
    let open: (Int) -> Void

    @State private var top = 0
    @State private var drag: CGSize = .zero

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                ForEach((0..<min(3, documents.count)).reversed(), id: \.self) { depth in
                    let index = (top + depth) % documents.count
                    DocumentArt(look: documents[index].look)
                        .frame(width: 236, height: 178)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                        .shadow(color: .black.opacity(0.4), radius: 14, y: 9)
                        .rotationEffect(.degrees(depth == 0 ? Double(drag.width) / 22 : Double(depth) * 3.6))
                        .offset(x: depth == 0 ? drag.width : CGFloat(depth) * 11, y: depth == 0 ? drag.height * 0.3 : CGFloat(depth) * 3)
                        .zIndex(Double(3 - depth))
                }
            }
            .frame(width: 262, height: 196, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { open(top) }
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { drag = $0.translation }
                    .onEnded { value in
                        if abs(value.translation.width) > 70 {
                            Haptics.select()
                            withAnimation(Motion.bouncy) {
                                top = (top + 1) % documents.count
                                drag = .zero
                            }
                        } else {
                            withAnimation(Motion.bouncy) { drag = .zero }
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("\(documents[top].name), \(top + 1) of \(documents.count). Swipe for the next file")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(top) }

            Text("\(top + 1) of \(documents.count)")
                .font(KFont.ui(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.inkFaint)
                .contentTransition(.numericText())
                .padding(.top, 4)
        }
        .padding(.vertical, 6)
    }
}
