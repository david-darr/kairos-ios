import SwiftUI

// Show all on a card that waits for a yes: whatever its text shortens can be read to the end first, on the card when it is
// short, else on a page of its own, drawn in pieces (the desktop allows 250,000 characters in one part).

nonisolated enum WholeText {
    /// More of the card's own text than this is on the page too.
    static let detail = LongText.Limit(characters: 4_000, lines: 80)
    /// A command or path shows four lines.
    static let target = LongText.Limit(characters: 160, lines: 4)
    /// The text of an Inbox row shows eight.
    static let row = LongText.Limit(characters: 280, lines: 8)
    private static let inline = LongText.Limit(characters: 4_000, lines: 80)

    /// What Show all opens for a request, in the order a person reads it.
    static func parts(_ request: PendingRequest) -> [PendingRequest.Part] {
        var parts: [PendingRequest.Part] = []
        if !LongText.fits(request.detail, detail) { parts.append(.init(label: "What it asks", value: request.detail)) }
        // A held step's lines are only its parts, shortened.
        if let long = request.target, request.whole.isEmpty, !LongText.fits(long, target) { parts.append(.init(label: "What it is about", value: long)) }
        return parts + request.whole
    }

    /// Few and short enough to open on the card itself.
    static func opensInPlace(_ parts: [PendingRequest.Part]) -> Bool {
        parts.count <= 6 && parts.allSatisfy { LongText.fits($0.value, inline) }
    }

    nonisolated struct Row: Hashable, Sendable {
        var label: Bool
        var text: String
    }

    /// Every part in rows short enough to be drawn one by one.
    static func rows(_ parts: [PendingRequest.Part]) -> [Row] {
        parts.flatMap { part in
            (part.label.isEmpty ? [] : LongText.pieces(part.label, LongText.pagePiece).map { Row(label: true, text: $0) })
                + LongText.pieces(part.value, LongText.pagePiece).map { Row(label: false, text: $0) }
        }
    }
}

/// Everything a request is about, in full.
struct WholeRequestPage: View {
    let parts: [PendingRequest.Part]
    @State private var rows: [WholeText.Row]?

    var body: some View {
        VStack(spacing: 0) {
            Text("The whole request")
                .font(KFont.ui(20, .semibold, relativeTo: .title3))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
                .padding(.bottom, 10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let rows {
                        ForEach(Array(rows.enumerated()), id: \.offset) { at, row in
                            Text(row.text)
                                .font(row.label ? KFont.ui(13.5, .medium, relativeTo: .footnote) : .system(size: 13, design: .monospaced))
                                .foregroundStyle(row.label ? Palette.inkFaint : Palette.ink)
                                .padding(.top, row.label && at > 0 && !rows[at - 1].label ? 20 : row.label ? 0 : at > 0 && rows[at - 1].label ? 6 : 0)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        ProgressView().tint(Palette.inkDim).frame(maxWidth: .infinity).padding(.top, 60)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .accessibilityIdentifier("whole-page")
        }
        .kSheet()
        .task(id: parts) {
            let parts = parts
            rows = try? await ChatReading.aside { WholeText.rows(parts) }
        }
    }
}
