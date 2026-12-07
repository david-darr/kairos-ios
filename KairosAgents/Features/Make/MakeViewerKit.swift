import SwiftUI

// The pieces of the full-screen viewer for a design or a made file: the icons inside its floating glass pills,
// its centred empty state, the More sheet, the full-screen cover for a made file, and the New sheet behind
// Make's + button. Everything here acts on the paired desktop's real designs and files.

/// One icon inside a floating glass pill. The pill around it is the glass; this is only the 44 point target.
struct MakeViewerPillIcon: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel(label)
    }
}

/// A centred empty state: a quiet round icon, what is missing, and what to do about it.
struct MakeViewerEmpty: View {
    let symbol: String
    let title: String
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Palette.inkDim)
                .frame(width: 56, height: 56)
                .background(Palette.ink.opacity(0.08), in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(KFont.ui(16.5, .medium, relativeTo: .headline))
                .foregroundStyle(Palette.inkDim)
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .font(KFont.ui(14, relativeTo: .footnote))
                    .foregroundStyle(Palette.inkFaint)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28)
        .accessibilityElement(children: .combine)
    }
}

/// One row of an actions sheet: an icon, a title, a line under it.
struct MakeViewerActionRow: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    var danger = false
    var last = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(danger ? Palette.danger : Palette.ink)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(KFont.ui(16.5))
                        .foregroundStyle(danger ? Palette.danger : Palette.ink)
                    if let detail {
                        Text(detail)
                            .font(KFont.ui(13.5, relativeTo: .footnote))
                            .foregroundStyle(Palette.inkFaint)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if !last { Palette.line.frame(height: 1).padding(.leading, 58) }
            }
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(PressStyle(scale: 0.985))
    }
}

/// Everything else a design can do, behind the viewer's "..." button.
struct MakeDesignMoreSheet: View {
    let title: String
    let version: Int
    /// False while a version is previewed or a change is on its way: the rows that change the design are off.
    let canEdit: Bool
    /// The linked chat's title, if a chat is linked.
    let linked: String?
    let onVersions: () -> Void
    let onUndo: () -> Void
    let onLook: () -> Void
    let onChat: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    var body: some View {
        FittedSheet(estimate: 520) {
            VStack(alignment: .leading, spacing: 14) {
                MakeSheetTitle(title: title, detail: "Version \(version)")
                VStack(spacing: 0) {
                    MakeViewerActionRow(symbol: "clock.arrow.circlepath", title: "Version history",
                                        detail: "Preview, compare or restore an earlier version", action: onVersions)
                    MakeViewerActionRow(symbol: "arrow.uturn.backward", title: "Undo my last edit",
                                        detail: "Steps back over your own latest direct change", action: onUndo)
                        .disabled(!canEdit)
                    MakeViewerActionRow(symbol: "paintpalette", title: "Look and colours",
                                        detail: "The colours, type and corners this design uses", action: onLook)
                        .disabled(!canEdit)
                    MakeViewerActionRow(symbol: "bubble.left.and.bubble.right", title: "Linked chat",
                                        detail: linked.map { "Changes are sent to \($0)" } ?? "Link a chat to ask a model for changes",
                                        last: true, action: onChat)
                }
                .kCard(radius: 20)
                VStack(spacing: 0) {
                    MakeViewerActionRow(symbol: "plus.square.on.square", title: "Duplicate",
                                        detail: "A new design that starts as a copy of this one", action: onDuplicate)
                        .disabled(!canEdit)
                    MakeViewerActionRow(symbol: "trash", title: "Delete", detail: "Moves to Recently deleted for 30 days",
                                        danger: true, last: true, action: onDelete)
                        .disabled(!canEdit)
                }
                .kCard(radius: 20)
                HintLine(text: "Drawing tools, sharing with other people and opening this design on your desktop screen are done in Kairos on your desktop.")
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 20)
        }
    }
}

/// A made file, full screen: the file viewer with a floating close button. Its own share button sits on the right.
struct MakeFileCover: View {
    let files: [DocsLiveFileRef]
    let index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DocsLiveViewer(files: files, index: index)
            .overlay(alignment: .topLeading) {
                GlassIconButton(symbol: "xmark", label: "Close") { dismiss() }
                    .padding(.leading, 16)
                    .padding(.top, 28)
            }
            .kScreen()
    }
}

/// What Make's + button offers. Every row starts something real on the paired desktop.
nonisolated enum MakeCreateChoice: Hashable, Sendable {
    /// POST /api/designs: an empty design, opened at once.
    case blankDesign
    /// A new design chat on the desktop: the person describes it and a model builds the boards.
    case designWithModel
    /// A new chat that makes this kind, from the describe box on Make.
    case describe(MakeHomeKind)
}

struct MakeCreateSheet: View {
    /// The desktop refused this account the Make box: only the design rows can start something.
    let canDescribe: Bool
    /// One line under the rows, when the screen has something to add.
    var note: String? = nil
    let choose: (MakeCreateChoice) -> Void

    var body: some View {
        FittedSheet(estimate: 560) {
            VStack(alignment: .leading, spacing: 14) {
                MakeSheetTitle(title: "New", detail: "Made on your desktop. Open it here when it is ready.")
                VStack(spacing: 0) {
                    MakeViewerActionRow(symbol: "square.dashed", title: "Blank design",
                                        detail: "An empty canvas, open right away") { choose(.blankDesign) }
                    MakeViewerActionRow(symbol: "sparkles", title: "Design with a model",
                                        detail: "Describe it and a model builds the boards", last: true) { choose(.designWithModel) }
                }
                .kCard(radius: 20)
                if canDescribe {
                    VStack(spacing: 0) {
                        ForEach(Array(MakeHomeKind.allCases.enumerated()), id: \.element) { offset, kind in
                            MakeViewerActionRow(symbol: kind.symbol, title: kind.title,
                                                detail: "Describe it and a new chat makes it",
                                                last: offset == MakeHomeKind.allCases.count - 1) { choose(.describe(kind)) }
                        }
                    }
                    .kCard(radius: 20)
                }
                if let note { HintLine(text: note) }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 20)
        }
    }
}
