import SwiftUI
import UIKit

/// The file viewer: "n of N", Copy and Share, a details pill, the file large on a light panel,
/// thumbnails bottom left, and sideways swipes between files.
struct DocumentViewer: View {
    let documents: [ChatDocument]
    @State var index: Int
    @State private var copied = false

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Text("\(index + 1) of \(documents.count)")
                    .font(KFont.ui(15, .medium, relativeTo: .subheadline))
                    .foregroundStyle(Palette.inkDim)
                    .contentTransition(.numericText())
                HStack(spacing: 4) {
                    Spacer()
                    Button {
                        UIPasteboard.general.string = documents[index].name
                        Haptics.success()
                        withAnimation(Motion.snappy) { copied = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.4))
                            withAnimation(Motion.snappy) { copied = false }
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Copy")
                    ShareLink(item: documents[index].name) {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Share")
                }
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Palette.ink)
            }
            .padding(.top, 28)
            .padding(.horizontal, 12)

            HStack(spacing: 10) {
                Text(documents[index].label).font(KFont.ui(13.5, .medium, relativeTo: .footnote)).foregroundStyle(Palette.ink)
                ForEach(documents[index].details, id: \.self) { detail in
                    Text(detail).font(KFont.ui(13, relativeTo: .footnote)).foregroundStyle(Palette.inkFaint)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .kCard(radius: 14)
            .padding(.horizontal, 16)

            TabView(selection: $index) {
                ForEach(Array(documents.enumerated()), id: \.offset) { offset, document in
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(hex: 0xF4F1EC))
                        DocumentArt(look: document.look)
                            .aspectRatio(document.look == .page ? 0.77 : 1.6, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                            .padding(document.look == .page ? 28 : 0)
                    }
                    .padding(.horizontal, 16)
                    .tag(offset)
                    .accessibilityLabel(document.name)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 8) {
                ForEach(Array(documents.enumerated()), id: \.offset) { offset, document in
                    Button {
                        Haptics.select()
                        withAnimation(Motion.snappy) { index = offset }
                    } label: {
                        DocumentArt(look: document.look)
                            .frame(width: 56, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(offset == index ? Palette.gold : Palette.line, lineWidth: offset == index ? 2 : 1))
                            .scaleEffect(offset == index ? 1.06 : 1)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Show \(document.name)")
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .animation(Motion.snappy, value: index)
    }
}
